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

    func close() {
        guard isOpen else { return }
        isOpen = false
        iface?.destroy()
        iface = nil; outPipe = nil; inPipe = nil; keyBuf = nil; frameBuf = nil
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

// MARK: - screens

struct LCDState: Equatable {
    var page = 0
    var dark = false
    var appName = "—"
    var speed = 1.0
    var rotationOn = true
    var panZoomOn = true
    var dominant = false
    var paused = false
    var device = true
    var mapping: [String: ButtonAction] = [:]
}

enum LCDScreen {
    static let pages = ["Status", "Function keys", "QuickView"]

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
            draw(ctx, s)
            NSGraphicsContext.restoreGraphicsState()
        }
        return px
    }

    private static let bg = NSColor(red: 0.07, green: 0.08, blue: 0.10, alpha: 1)
    private static let accent = NSColor(red: 0.25, green: 0.6, blue: 1, alpha: 1)
    private static let dim = NSColor(white: 0.6, alpha: 1)

    private static func text(_ str: String, _ p: CGPoint, _ size: CGFloat, _ color: NSColor = .white,
                             weight: NSFont.Weight = .regular, maxWidth: CGFloat = 300) {
        let a: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color]
        var s = NSAttributedString(string: str, attributes: a)
        var t = str
        while s.size().width > maxWidth && t.count > 2 {   // ellipsize long names
            t = String(t.dropLast(2)) + "…"
            s = NSAttributedString(string: t, attributes: a)
        }
        s.draw(at: p)
    }

    private static func draw(_ ctx: CGContext, _ s: LCDState) {
        bg.setFill()
        CGRect(x: 0, y: 0, width: lcdW, height: lcdH).fill()
        // header: page title + page dots
        NSColor(white: 0.16, alpha: 1).setFill()
        CGRect(x: 0, y: 0, width: lcdW, height: 30).fill()
        text(pages[s.page], CGPoint(x: 10, y: 6), 15, weight: .semibold)
        for i in 0..<pages.count {
            (i == s.page ? accent : NSColor(white: 0.4, alpha: 1)).setFill()
            NSBezierPath(ovalIn: CGRect(x: CGFloat(lcdW - 16 - (pages.count - 1 - i) * 14), y: 11, width: 8, height: 8)).fill()
        }
        switch s.page {
        case 1: functionKeys(s)
        case 2: quickView(s)
        default: status(s)
        }
        // footer hint
        text("◀ ▶ page   ▲ ▼ speed   MENU settings", CGPoint(x: 10, y: CGFloat(lcdH) - 20), 10.5, dim)
    }

    private static func status(_ s: LCDState) {
        text("Active app", CGPoint(x: 12, y: 38), 11, dim)
        text(s.appName, CGPoint(x: 12, y: 52), 22, weight: .bold, maxWidth: 296)
        // speed bar (0.05 … 2 shown on a 0 … 2 scale)
        text("Speed", CGPoint(x: 12, y: 92), 11, dim)
        text(String(format: "%.2f×", s.speed), CGPoint(x: 250, y: 90), 14, weight: .semibold)
        NSColor(white: 0.22, alpha: 1).setFill()
        NSBezierPath(roundedRect: CGRect(x: 12, y: 112, width: 296, height: 12), xRadius: 6, yRadius: 6).fill()
        accent.setFill()
        let w = max(12, min(296, 296 * s.speed / 2))
        NSBezierPath(roundedRect: CGRect(x: 12, y: 112, width: w, height: 12), xRadius: 6, yRadius: 6).fill()
        // navigation states
        let pills: [(String, Bool)] = [("Rotation", s.rotationOn), ("Pan & Zoom", s.panZoomOn), ("Dominant", s.dominant)]
        for (i, p) in pills.enumerated() {
            let r = CGRect(x: 12 + CGFloat(i) * 100, y: 140, width: 94, height: 30)
            (p.1 ? NSColor(red: 0.15, green: 0.55, blue: 0.3, alpha: 1) : NSColor(white: 0.22, alpha: 1)).setFill()
            NSBezierPath(roundedRect: r, xRadius: 8, yRadius: 8).fill()
            text(p.0, CGPoint(x: r.minX + 8, y: r.minY + 4), 11, weight: .semibold)
            text(p.1 ? "on" : "off", CGPoint(x: r.minX + 8, y: r.minY + 16), 9, p.1 ? .white : dim)
        }
        if s.paused {
            NSColor(red: 0.75, green: 0.2, blue: 0.2, alpha: 1).setFill()
            NSBezierPath(roundedRect: CGRect(x: 12, y: 180, width: 296, height: 26), xRadius: 6, yRadius: 6).fill()
            text("DRIVER PAUSED", CGPoint(x: 100, y: 184), 13, weight: .bold)
        }
    }

    private static func describe(_ a: ButtonAction?) -> String {
        guard let a, a.action != "none" else { return "—" }
        if a.action == "key" {
            let sym: [String: String] = ["control": "⌃", "ctrl": "⌃", "option": "⌥", "alt": "⌥", "shift": "⇧", "command": "⌘", "cmd": "⌘"]
            return (a.modifiers ?? []).map { sym[$0.lowercased()] ?? $0 }.joined() + (a.key ?? "?").uppercased()
        }
        let names = ["speedUp": "Speed up", "speedDown": "Speed down", "speedReset": "Speed reset",
                     "toggleRotation": "Rotation on/off", "toggleTranslation": "Pan/Zoom on/off",
                     "toggleDominant": "Dominant on/off", "openSettings": "Settings"]
        return names[a.action] ?? a.action
    }

    private static func rows(_ s: LCDState, _ items: [(String, String, String, String)]) {
        text(s.appName, CGPoint(x: 12, y: 36), 11, dim)
        text("press", CGPoint(x: 64, y: 52), 9, dim)
        text("hold", CGPoint(x: 190, y: 52), 9, accent)
        for (i, it) in items.enumerated() {
            let y = 66 + CGFloat(i) * 28
            NSColor(white: 0.2, alpha: 1).setFill()
            NSBezierPath(roundedRect: CGRect(x: 12, y: y, width: 44, height: 22), xRadius: 5, yRadius: 5).fill()
            text(it.0, CGPoint(x: 18, y: y + 3), 12, weight: .bold, maxWidth: 34)
            text(describe(s.mapping[it.1]), CGPoint(x: 64, y: y + 3), 12, maxWidth: 118)
            text(it.2, CGPoint(x: 190, y: y + 4), 9, accent, weight: .bold)
            text(describe(s.mapping[it.3]), CGPoint(x: 232, y: y + 3), 12, maxWidth: 80)
        }
    }

    private static func functionKeys(_ s: LCDState) {
        rows(s, [("1", "1", "6", "6"), ("2", "2", "7", "7"), ("3", "3", "8", "8"), ("4", "4", "9", "9"), ("5", "5", "10", "10")])
    }

    private static func quickView(_ s: LCDState) {
        rows(s, [("T", "Top", "B", "Bottom"), ("F", "Front", "BK", "Back"), ("R", "Right", "L", "Left"),
                 ("ISO1", "ISO1", "ISO2", "ISO2"), ("90°", "Roll CW", "↺", "Roll CCW")])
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
