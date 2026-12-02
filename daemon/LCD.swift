// spp-daemon: the SpacePilot Pro's colour LCD (USB IF0 "SpacePilot PRO LCM") — our own screens + the keys around it.
//
// Protocol (docs/phase5.md, observed on our device): frames in the Logitech G19 LCD format on bulk OUT 0x02
// (512-byte header + 320×240 RGB565 little-endian, column-major); keys on interrupt IN 0x81 as 2-byte reports.
// No initialisation is needed (tested 2026-12-02). Reads must be exactly 2 bytes (= wMaxPacketSize).

import AppKit
import Foundation
import IOUSBHost

let lcdW = 320, lcdH = 240

enum LCDKey: String { case up, down, left, right, ok, home, back, light, menu }

private let keyBits: [(UInt16, LCDKey)] = [(0x0080, .up), (0x0040, .down), (0x0020, .left), (0x0010, .right),
                                           (0x0008, .ok), (0x0004, .home), (0x0002, .back), (0x0001, .menu),
                                           (0x0200, .light)]

// MARK: - USB side

final class LCDController {
    /// Called on the main queue for each key press (not release).
    var onKey: ((LCDKey) -> Void)?
    private(set) var isOpen = false
    private var iface: IOUSBHostInterface?
    private var outPipe: IOUSBHostPipe?
    private var inPipe: IOUSBHostPipe?
    private var keyBuf: NSMutableData?
    private var frameBuf: NSMutableData?
    private var lastKeys: UInt16 = 0
    private let queue = DispatchQueue(label: "spp-lcd")
    private var pendingFrame: [UInt8]?
    private var sending = false

    func open() -> String {
        guard !isOpen else { return "LCD already open" }
        let dict = IOUSBHostInterface.__createMatchingDictionary(
            withVendorID: NSNumber(value: SpaceDevice.vendorID), productID: NSNumber(value: SpaceDevice.productID),
            bcdDevice: nil, interfaceNumber: 0, configurationValue: 1, interfaceClass: nil, interfaceSubclass: nil,
            interfaceProtocol: nil, speed: nil, productIDArray: nil)
        let service = IOServiceGetMatchingService(kIOMainPortDefault, dict.takeRetainedValue())
        guard service != 0 else { return "LCD interface not found" }
        defer { IOObjectRelease(service) }
        do {
            let i = try IOUSBHostInterface(__ioService: service, options: [], queue: queue, interestHandler: nil)
            outPipe = try i.copyPipe(withAddress: 0x02)
            inPipe = try i.copyPipe(withAddress: 0x81)
            keyBuf = try i.ioData(withCapacity: 2)   // exactly one full packet, or the read never completes
            frameBuf = try i.ioData(withCapacity: 512 + lcdW * lcdH * 2)
            iface = i
            isOpen = true
            lastKeys = 0
            queue.async { self.armKeys() }
            return "LCD open"
        } catch {
            return "LCD open failed: \(error.localizedDescription)"
        }
    }

    /// LCD backlight 0…100 %. Exactly the request 3DxWare sends on Windows (vendor OUT 0x0a to IF0,
    /// `64 00 00 00 00 00 00 00 f4` for 100 %); only the first byte (the brightness, per the G19 reference) varies.
    func setBrightness(_ percent: Int) {
        queue.async {
            guard self.isOpen, let i = self.iface else { return }
            let v = UInt8(max(0, min(100, percent)))
            let req = IOUSBDeviceRequest(bmRequestType: 0x41, bRequest: 0x0a, wValue: 0, wIndex: 0, wLength: 9)
            let payload: [UInt8] = [v, 0, 0, 0, 0, 0, 0, 0, 0xf4]
            let d = NSMutableData(bytes: payload, length: payload.count)
            var n: UInt = 0
            do { try i.__send(req, data: d, bytesTransferred: &n, completionTimeout: 1) }
            catch { log("LCD brightness failed: \(error.localizedDescription)") }
        }
    }

    /// Tears down on the LCD queue (after any frame in flight), so send/armKeys never see half-freed objects.
    func close() {
        queue.sync {
            guard isOpen else { return }
            isOpen = false
            iface?.destroy()
            iface = nil; outPipe = nil; inPipe = nil; keyBuf = nil; frameBuf = nil
            pendingFrame = nil
        }
    }

    private func armKeys() {
        guard isOpen, let pipe = inPipe, let buf = keyBuf else { return }
        do {
            try pipe.enqueueIORequest(with: buf, completionTimeout: 0) { [weak self] status, n in
                guard let self, self.isOpen else { return }
                if status == kIOReturnSuccess, n >= 2 {
                    let b = buf.bytes.assumingMemoryBound(to: UInt8.self)
                    let v = UInt16(b[0]) | UInt16(b[1]) << 8
                    let pressed = v & ~self.lastKeys
                    self.lastKeys = v
                    for (bit, key) in keyBits where pressed & bit != 0 {
                        DispatchQueue.main.async { self.onKey?(key) }
                    }
                } else if status == kIOReturnAborted || status == kIOReturnNoDevice || status == kIOReturnNotResponding {
                    return
                }
                self.armKeys()
            }
        } catch {
            log("LCD key read failed: \(error.localizedDescription)")
        }
    }

    /// Sends a frame (latest wins if one is already being sent).
    func send(_ frame: [UInt8]) {
        queue.async {
            self.pendingFrame = frame
            guard !self.sending else { return }
            self.sending = true
            while let f = self.pendingFrame, self.isOpen, let pipe = self.outPipe, let buf = self.frameBuf {
                self.pendingFrame = nil
                f.withUnsafeBytes { memcpy(buf.mutableBytes, $0.baseAddress, min(f.count, buf.length)) }
                var sent: UInt = 0
                do { try pipe.__sendIORequest(with: buf, bytesTransferred: &sent, completionTimeout: 2) }
                catch { log("LCD frame send failed: \(error.localizedDescription)") }
            }
            self.sending = false
        }
    }
}

// MARK: - screens (layout after 3DxWare's function-key applet, modernised; follows macOS light/dark)

struct LCDPopup: Equatable {
    var icon: String     // SF Symbol
    var title: String
    var id = 0           // bumps so identical consecutive pop-ups still redraw/expire correctly
}

struct LCDState: Equatable {
    var page = 0
    var dark = false            // screen switched off with the LCD light key (black frame)
    var darkTheme = true        // follows macOS appearance
    var appName = "—"
    var speed = 1.0
    var rotationOn = true
    var panZoomOn = true
    var dominant = false
    var paused = false
    var mapping: [String: ButtonAction] = [:]
    var popup: LCDPopup?
    var brightness = 100
    var puckLight = true
    var menuOpen = false        // on-device quick settings (LCD menu key)
    var saver = false           // screen saver: dark screen with a small drifting clock
    var saverTime = ""          // "HH:mm" shown by the screen saver
    var saverSlot = 0           // position index, changes every minute (no burn-in)
    var menuIndex = 0
}

/// Rows of the on-device quick-settings menu.
enum LCDMenuItem: Int, CaseIterable {
    case speed, brightness, puckLight, rotation, panZoom, dominant, pause, macSettings
    var title: String {
        ["Speed", "LCD brightness", "Puck light", "Rotation", "Pan & Zoom", "Dominant axis", "Pause driver", "Open settings on Mac"][rawValue]
    }
    var icon: String {
        ["speedometer", "sun.max", "lightbulb", "arrow.triangle.2.circlepath", "move.3d", "scope", "pause.circle", "macbook"][rawValue]
    }
}

/// Reads the current macOS appearance (works from a LaunchAgent; "Auto" is reflected too).
func systemIsDark() -> Bool {
    // UserDefaults(suiteName: globalDomain) returns nil, so read the global domain through CFPreferences,
    // synchronising first so a live light/dark switch is seen immediately.
    CFPreferencesAppSynchronize(kCFPreferencesAnyApplication)
    return (CFPreferencesCopyAppValue("AppleInterfaceStyle" as CFString, kCFPreferencesAnyApplication) as? String) == "Dark"
}

private struct Theme {
    let bg, panel, panelEdge, header, text, dim, accent, on, off: NSColor
    let dbl = NSColor(red: 0.95, green: 0.6, blue: 0.2, alpha: 1)   // double-click actions
    let highlight = NSColor(red: 0.95, green: 0.6, blue: 0.2, alpha: 1)   // a mode that is ON (dominant axis)
    let neutral = NSColor(white: 0.45, alpha: 1)                         // a mode that is simply OFF (not an error)
    static let dark = Theme(bg: NSColor(white: 0.06, alpha: 1), panel: NSColor(red: 0.11, green: 0.13, blue: 0.17, alpha: 1),
                            panelEdge: NSColor(white: 0.28, alpha: 1), header: NSColor(white: 0.12, alpha: 1),
                            text: .white, dim: NSColor(white: 0.6, alpha: 1),
                            accent: NSColor(red: 0.35, green: 0.62, blue: 1, alpha: 1),
                            on: NSColor(red: 0.2, green: 0.68, blue: 0.35, alpha: 1), off: NSColor(red: 0.85, green: 0.25, blue: 0.25, alpha: 1))
    static let light = Theme(bg: NSColor(white: 0.93, alpha: 1), panel: .white, panelEdge: NSColor(white: 0.78, alpha: 1),
                             header: NSColor(white: 0.86, alpha: 1), text: NSColor(white: 0.08, alpha: 1), dim: NSColor(white: 0.42, alpha: 1),
                             accent: NSColor(red: 0.0, green: 0.42, blue: 0.9, alpha: 1),
                             on: NSColor(red: 0.16, green: 0.62, blue: 0.3, alpha: 1), off: NSColor(red: 0.82, green: 0.2, blue: 0.2, alpha: 1))
}

enum LCDScreen {
    static let pages = ["Function keys", "QuickView", "Status"]
    private static let pageIcons = ["square.grid.2x2", "cube", "gauge.with.dots.needle.50percent"]

    static func frame(_ s: LCDState) -> [UInt8] { toFrame(render(s)) }

    static func render(_ s: LCDState) -> [UInt8] {
        var px = [UInt8](repeating: 0, count: lcdW * lcdH * 4)
        px.withUnsafeMutableBytes { buf in
            let ctx = CGContext(data: buf.baseAddress, width: lcdW, height: lcdH, bitsPerComponent: 8, bytesPerRow: lcdW * 4,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.translateBy(x: 0, y: CGFloat(lcdH))
            ctx.scaleBy(x: 1, y: -1)
            ctx.setFillColor(gray: 0, alpha: 1)
            ctx.fill(CGRect(x: 0, y: 0, width: lcdW, height: lcdH))
            guard !s.dark else { return }
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
            if s.saver { saver(s) } else { draw(s, s.darkTheme ? .dark : .light) }
            NSGraphicsContext.restoreGraphicsState()
        }
        return px
    }

    // MARK: drawing helpers

    private static func text(_ str: String, _ p: CGPoint, _ size: CGFloat, _ color: NSColor,
                             weight: NSFont.Weight = .regular, maxWidth: CGFloat = 300, center: Bool = false) {
        let a: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color]
        var s = NSAttributedString(string: str, attributes: a)
        var t = str
        while s.size().width > maxWidth && t.count > 2 {
            t = String(t.dropLast(2)) + "…"
            s = NSAttributedString(string: t, attributes: a)
        }
        s.draw(at: center ? CGPoint(x: p.x - s.size().width / 2, y: p.y) : p)
    }

    private static func symbol(_ name: String, _ r: CGRect, _ color: NSColor, weight: NSFont.Weight = .semibold) {
        let cfg = NSImage.SymbolConfiguration(pointSize: r.height, weight: weight).applying(.init(paletteColors: [color]))
        guard let img = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(cfg) else { return }
        let sz = img.size
        let scale = min(r.width / sz.width, r.height / sz.height)
        let d = CGSize(width: sz.width * scale, height: sz.height * scale)
        img.draw(in: CGRect(x: r.midX - d.width / 2, y: r.midY - d.height / 2, width: d.width, height: d.height),
                 from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }

    private static func panel(_ r: CGRect, _ t: Theme, radius: CGFloat = 9) {
        let p = NSBezierPath(roundedRect: r, xRadius: radius, yRadius: radius)
        t.panel.setFill(); p.fill()
        t.panelEdge.setStroke(); p.lineWidth = 1; p.stroke()
    }

    static func describe(_ a: ButtonAction?) -> String {
        guard let a, a.action != "none" else { return "—" }
        if a.action == "key" {
            let sym: [String: String] = ["control": "⌃", "ctrl": "⌃", "option": "⌥", "alt": "⌥", "shift": "⇧", "command": "⌘", "cmd": "⌘"]
            let names: [String: String] = ["escape": "Esc", "control": "Ctrl", "option": "Alt", "shift": "Shift", "command": "Cmd",
                                           "space": "Space", "return": "Return", "tab": "Tab", "delete": "Delete"]
            let k = a.key ?? "?"
            return (a.modifiers ?? []).map { sym[$0.lowercased()] ?? $0 }.joined() + (names[k] ?? k.uppercased())
        }
        let names = ["speedUp": "Speed up", "speedDown": "Speed down", "speedReset": "Speed reset",
                     "toggleRotation": "Rotation on/off", "toggleTranslation": "Pan/Zoom on/off",
                     "toggleDominant": "Dominant on/off", "openSettings": "Settings",
                     "nextProfile": "Next profile"]
        return names[a.action] ?? a.action
    }

    // MARK: layout

    private static func draw(_ s: LCDState, _ t: Theme) {
        t.bg.setFill()
        CGRect(x: 0, y: 0, width: lcdW, height: lcdH).fill()

        // header: page icon | app name | rotation, pan/zoom, dominant badges (green on, red off)
        t.header.setFill()
        CGRect(x: 0, y: 0, width: lcdW, height: 34).fill()
        let pi = CGRect(x: 6, y: 4, width: 26, height: 26)
        let pib = NSBezierPath(roundedRect: pi, xRadius: 6, yRadius: 6)
        t.panelEdge.setStroke(); pib.lineWidth = 1.2; pib.stroke()
        symbol(s.menuOpen ? "slider.horizontal.3" : pageIcons[s.page], pi.insetBy(dx: 5, dy: 5), t.text)
        t.panelEdge.setFill()
        CGRect(x: 38, y: 6, width: 1, height: 22).fill()
        text(s.menuOpen ? "Quick settings" : s.appName, CGPoint(x: 46, y: 8), 15, t.text, weight: .semibold, maxWidth: 160)
        let badges: [(String, Bool)] = [("arrow.triangle.2.circlepath", s.rotationOn), ("move.3d", s.panZoomOn), ("scope", s.dominant)]
        for (i, b) in badges.enumerated() {
            let r = CGRect(x: CGFloat(lcdW) - 6 - CGFloat(3 - i) * 34 + 2, y: 5, width: 30, height: 24)
            // rotation / pan-zoom: green on, red locked; dominant is a mode: orange on, grey off (red would read as an error)
            (i == 2 ? (b.1 ? t.highlight : t.neutral) : (b.1 ? t.on : t.off)).setFill()
            NSBezierPath(roundedRect: r, xRadius: 5, yRadius: 5).fill()
            symbol(b.0, r.insetBy(dx: 7, dy: 5), .white)
        }

        if s.menuOpen {
            menu(s, t)
            if let p = s.popup { popup(p, t) }
            return
        }
        switch s.page {
        case 0: cross(s, t, tl: ("1", "1", "6", "6"), tr: ("2", "2", "7", "7"), c: ("5", "5", "10", "10"),
                      bl: ("3", "3", "8", "8"), br: ("4", "4", "9", "9"))
        case 1: cross(s, t, tl: ("90°", "Roll CW", "↺", "Roll CCW"), tr: ("T", "Top", "B", "Bottom"), c: ("ISO1", "ISO1", "ISO2", "ISO2"),
                      bl: ("F", "Front", "BK", "Back"), br: ("R", "Right", "L", "Left"))
        default: status(s, t)
        }

        // footer: long-press legend, page position
        if s.menuOpen {
            text("twist / ▲▼ select   slide / ◀▶ adjust   OK   BACK close", CGPoint(x: 8, y: CGFloat(lcdH) - 20), 10.5, t.dim)
        } else if s.page < 2 {
            symbol("timer", CGRect(x: 8, y: CGFloat(lcdH) - 19, width: 12, height: 12), t.accent)
            text("long press", CGPoint(x: 24, y: CGFloat(lcdH) - 20), 10.5, t.accent)
            // the mapping has no ":double" entries while double-click is disabled (Config.mapping(for:))
            if s.mapping.contains(where: { $0.key.hasSuffix(":double") && $0.value.action != "none" }) {
                text("2× double-click", CGPoint(x: 96, y: CGFloat(lcdH) - 20), 10.5, t.dbl)
            }
        }
        if !s.menuOpen {
            text("◀  \(s.page + 1)/\(pages.count)  ▶", CGPoint(x: CGFloat(lcdW) - 60, y: CGFloat(lcdH) - 20), 10.5, t.dim)
        }

        if let p = s.popup { popup(p, t) }
    }

    /// Four quadrants + centre box, mirroring the device's 5-key cross. Each entry: (press label, press button,
    /// hold label, hold button).
    private typealias Entry = (String, String, String, String)
    private static func cross(_ s: LCDState, _ t: Theme, tl: Entry, tr: Entry, c: Entry, bl: Entry, br: Entry) {
        let top: CGFloat = 40, w: CGFloat = 152, h: CGFloat = 84, gap: CGFloat = 4
        let quads: [(CGRect, Entry, Bool)] = [
            (CGRect(x: 6, y: top, width: w, height: h), tl, true),
            (CGRect(x: 6 + w + gap, y: top, width: w, height: h), tr, true),
            (CGRect(x: 6, y: top + h + gap, width: w, height: h), bl, false),
            (CGRect(x: 6 + w + gap, y: top + h + gap, width: w, height: h), br, false)]
        for (r, e, upper) in quads {
            panel(r, t)
            // text sits in the half of the quadrant that the centre box doesn't cover
            let lines: CGFloat = s.mapping.assigned(e.1 + ":double") != nil ? 3 : 2
            let y0 = upper ? r.minY + 7 : r.maxY - (lines == 3 ? 52 : 42)
            entry(e, CGPoint(x: r.minX + 8, y: y0), s, t, width: r.width - 14)
        }
        let three = s.mapping.assigned(c.1 + ":double") != nil
        let cr = CGRect(x: 78, y: top + h - 30 + gap / 2, width: 164, height: 60)
        let shadow = NSBezierPath(roundedRect: cr.insetBy(dx: -3, dy: -3), xRadius: 11, yRadius: 11)
        t.bg.setFill(); shadow.fill()
        panel(cr, t, radius: 10)
        entry(c, CGPoint(x: cr.minX + 10, y: cr.minY + (three ? 5 : 9)), s, t, width: cr.width - 18)
    }

    private static func entry(_ e: Entry, _ p: CGPoint, _ s: LCDState, _ t: Theme, width: CGFloat) {
        let col: CGFloat = max(e.0.count, e.2.count) > 2 ? 44 : 34   // room for "ISO1"/"ISO2"
        let double = s.mapping.assigned(e.1 + ":double")
        let step: CGFloat = double != nil ? 16 : 20
        let size: CGFloat = double != nil ? 11.5 : 13
        text(e.0, p, size, t.text, weight: .bold)
        text(describe(s.mapping[e.1]), CGPoint(x: p.x + col, y: p.y), size, t.text, maxWidth: width - col)
        text(e.2, CGPoint(x: p.x, y: p.y + step), size, t.accent, weight: .bold)
        text(describe(s.mapping[e.3]), CGPoint(x: p.x + col, y: p.y + step), size, t.accent, maxWidth: width - col)
        if let d = double {
            text("2×", CGPoint(x: p.x, y: p.y + 2 * step), size, t.dbl, weight: .bold)
            text(describe(d), CGPoint(x: p.x + col, y: p.y + 2 * step), size, t.dbl, maxWidth: width - col)
        }
    }

    private static func status(_ s: LCDState, _ t: Theme) {
        panel(CGRect(x: 6, y: 40, width: 308, height: 74), t)
        symbol("speedometer", CGRect(x: 16, y: 50, width: 18, height: 18), t.dim)
        text("Speed", CGPoint(x: 40, y: 50), 13, t.dim)
        text(String(format: "%.2f×", s.speed), CGPoint(x: 268, y: 46), 20, t.text, weight: .bold, center: true)
        let bar = CGRect(x: 16, y: 86, width: 288, height: 12)
        t.panelEdge.setFill(); NSBezierPath(roundedRect: bar, xRadius: 6, yRadius: 6).fill()
        t.accent.setFill()
        NSBezierPath(roundedRect: CGRect(x: bar.minX, y: bar.minY, width: max(12, min(bar.width, bar.width * s.speed / 2)), height: bar.height),
                     xRadius: 6, yRadius: 6).fill()
        let rows: [(String, String, Bool)] = [("arrow.triangle.2.circlepath", "Rotation", s.rotationOn),
                                              ("move.3d", "Pan & Zoom", s.panZoomOn), ("scope", "Dominant axis", s.dominant)]
        for (i, r) in rows.enumerated() {
            let y = 122 + CGFloat(i) * 30
            symbol(r.0, CGRect(x: 14, y: y + 3, width: 18, height: 18), t.text)
            text(r.1, CGPoint(x: 40, y: y + 3), 14, t.text)
            let pill = CGRect(x: 250, y: y + 3, width: 58, height: 20)
            (i == 2 ? (r.2 ? t.highlight : t.neutral) : (r.2 ? t.on : t.off)).setFill()
            NSBezierPath(roundedRect: pill, xRadius: 10, yRadius: 10).fill()
            text(r.2 ? "ON" : "OFF", CGPoint(x: pill.midX, y: pill.minY + 2), 12, .white, weight: .bold, center: true)
        }
        if s.paused {
            t.off.setFill()
            NSBezierPath(roundedRect: CGRect(x: 6, y: 40, width: 308, height: 26), xRadius: 6, yRadius: 6).fill()
            text("DRIVER PAUSED", CGPoint(x: 160, y: 44), 14, .white, weight: .bold, center: true)
        }
    }

    /// Screen saver: black screen, a small dim clock + the app symbol, moved to another spot every minute.
    private static func saver(_ s: LCDState) {
        let spots: [CGPoint] = [CGPoint(x: 70, y: 60), CGPoint(x: 220, y: 150), CGPoint(x: 110, y: 170),
                                CGPoint(x: 230, y: 70), CGPoint(x: 160, y: 110), CGPoint(x: 80, y: 120)]
        let p = spots[((s.saverSlot % spots.count) + spots.count) % spots.count]
        let dim = NSColor(white: 0.55, alpha: 1)
        symbol("cube.transparent", CGRect(x: p.x - 9, y: p.y - 26, width: 18, height: 18), dim)
        text(s.saverTime, CGPoint(x: p.x, y: p.y - 4), 22, dim, weight: .light, center: true)
    }

    private static func menu(_ s: LCDState, _ t: Theme) {
        for item in LCDMenuItem.allCases {
            let y = 37 + CGFloat(item.rawValue) * 22
            let r = CGRect(x: 6, y: y, width: 308, height: 20)
            let sel = item.rawValue == s.menuIndex
            let path = NSBezierPath(roundedRect: r, xRadius: 6, yRadius: 6)
            (sel ? t.accent : t.panel).setFill(); path.fill()
            if !sel { t.panelEdge.setStroke(); path.lineWidth = 1; path.stroke() }
            let fg = sel ? NSColor.white : t.text
            symbol(item.icon, CGRect(x: 14, y: y + 3, width: 15, height: 14), fg)
            text(item.title, CGPoint(x: 40, y: y + 2), 12.5, fg, weight: sel ? .semibold : .regular)
            let value: String
            switch item {
            case .speed: value = String(format: "◀ %.2f× ▶", s.speed)
            case .brightness: value = "◀ \(s.brightness)% ▶"
            case .puckLight: value = s.puckLight ? "ON" : "OFF"
            case .rotation: value = s.rotationOn ? "ON" : "OFF"
            case .panZoom: value = s.panZoomOn ? "ON" : "OFF"
            case .dominant: value = s.dominant ? "ON" : "OFF"
            case .pause: value = s.paused ? "PAUSED" : "OFF"
            case .macSettings: value = "OK"
            }
            let flag: Bool? = item == .rotation ? s.rotationOn : item == .panZoom ? s.panZoomOn : item == .dominant ? s.dominant
                : item == .puckLight ? s.puckLight : nil
            let on = flag == true, off = flag == false
            let onColor = item == .dominant ? t.highlight : t.on, offColor = item == .dominant ? t.neutral : t.off
            text(value, CGPoint(x: 268, y: y + 2), 12, sel ? .white : on ? onColor : off ? offColor : t.dim, weight: .bold, center: true)
        }
    }

    private static func popup(_ p: LCDPopup, _ t: Theme) {
        let r = CGRect(x: 40, y: 66, width: 240, height: 100)
        let back = NSBezierPath(roundedRect: r.insetBy(dx: -3, dy: -3), xRadius: 14, yRadius: 14)
        t.bg.withAlphaComponent(0.85).setFill(); back.fill()
        let b = NSBezierPath(roundedRect: r, xRadius: 12, yRadius: 12)
        t.panel.setFill(); b.fill()
        t.accent.setStroke(); b.lineWidth = 2; b.stroke()
        symbol(p.icon, CGRect(x: r.midX - 16, y: r.minY + 14, width: 32, height: 30), t.accent)
        text(p.title, CGPoint(x: r.midX, y: r.minY + 56), 19, t.text, weight: .bold, maxWidth: 224, center: true)
    }

    /// PNG of a page (for `spp-daemon lcd-preview`).
    static func png(_ s: LCDState) -> Data? {
        var px = render(s)
        return px.withUnsafeMutableBytes { buf -> Data? in
            var planes: [UnsafeMutablePointer<UInt8>?] = [buf.baseAddress!.assumingMemoryBound(to: UInt8.self)]
            let rep = NSBitmapImageRep(bitmapDataPlanes: &planes, pixelsWide: lcdW, pixelsHigh: lcdH, bitsPerSample: 8,
                                       samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                       bytesPerRow: lcdW * 4, bitsPerPixel: 32)
            return rep?.representation(using: .png, properties: [:])
        }
    }

    /// RGBA (top-left origin) → G19 frame: 512-byte header + RGB565 LE, column-major.
    private static func toFrame(_ px: [UInt8]) -> [UInt8] {
        var f: [UInt8] = [0x10, 0x0F, 0x00, 0x58, 0x02, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x3F, 0x01, 0xEF, 0x00, 0x0F]
        for i in 16..<256 { f.append(UInt8(i)) }
        for i in 0..<256 { f.append(UInt8(i)) }
        f.reserveCapacity(512 + lcdW * lcdH * 2)
        for x in 0..<lcdW {
            for y in 0..<lcdH {
                let o = (y * lcdW + x) * 4
                let v = (UInt16(px[o] >> 3) << 11) | (UInt16(px[o + 1] >> 2) << 5) | UInt16(px[o + 2] >> 3)
                f.append(UInt8(v & 0xFF))
                f.append(UInt8(v >> 8))
            }
        }
        return f
    }
}
