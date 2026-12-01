// SpacePilot Settings: graphical Axes and Buttons tabs. The layout mirrors the SpacePilot Pro as shown in its
// feature guide (3DX-500157): left wing ESC/CTRL/ALT, SHIFT, function-key cross 1–5 (hold = 6–10), MENU;
// right wing −/+, navigation keys (Dominant top, Pan & Zoom middle, Rotation bottom), QuickView cross
// (90° rotate, T/B, ISO1/ISO2, F/BK, R/L), FIT.

import AppKit
import SwiftUI

// MARK: - actions and their icons

struct ActionChoice: Identifiable {
    let id: String
    let title: String
    let icon: String
}

let actionChoices: [ActionChoice] = [
    .init(id: "none", title: "Nothing", icon: "nosign"),
    .init(id: "key", title: "Keystroke…", icon: "keyboard"),
    .init(id: "speedUp", title: "Speed up", icon: "hare"),
    .init(id: "speedDown", title: "Speed down", icon: "tortoise"),
    .init(id: "speedReset", title: "Speed reset", icon: "gauge.with.dots.needle.50percent"),
    .init(id: "toggleRotation", title: "Toggle rotation", icon: "arrow.triangle.2.circlepath"),
    .init(id: "toggleTranslation", title: "Toggle pan / zoom", icon: "move.3d"),
    .init(id: "toggleDominant", title: "Toggle dominant axis", icon: "scope"),
    .init(id: "openSettings", title: "Open these settings", icon: "gearshape"),
]
let inheritChoice = ActionChoice(id: "inherit", title: "Same as All apps", icon: "arrow.uturn.backward")

func choice(for id: String) -> ActionChoice {
    id == "inherit" ? inheritChoice : actionChoices.first { $0.id == id } ?? actionChoices[0]
}

func shortcutText(_ a: ButtonAction) -> String {
    let symbols: [String: String] = ["control": "⌃", "ctrl": "⌃", "option": "⌥", "alt": "⌥", "shift": "⇧",
                                     "command": "⌘", "cmd": "⌘"]
    let names: [String: String] = ["escape": "esc", "control": "⌃ ctrl", "option": "⌥ opt", "shift": "⇧ shift",
                                   "command": "⌘ cmd", "space": "space", "return": "↩", "tab": "⇥", "delete": "⌫",
                                   "left": "←", "right": "→", "up": "↑", "down": "↓"]
    let mods = (a.modifiers ?? []).map { symbols[$0.lowercased()] ?? $0 }.joined()
    let k = a.key ?? "?"
    return mods + (names[k] ?? k.uppercased())
}

// MARK: - key model (physical keys)

struct KeySpec: Identifiable {
    let id: String
    let label: String            // printed on the key (white)
    var sub: String? = nil       // long-press label (blue)
    var symbol: String? = nil    // SF Symbol instead of text
    let press: String            // button name for a short press
    var hold: String? = nil      // button name for a long press (dual-function keys)
    var wide = false
}

private let k = (
    esc: KeySpec(id: "esc", label: "ESC", press: "Esc", wide: true),
    ctrl: KeySpec(id: "ctrl", label: "CTRL", press: "Ctrl", wide: true),
    alt: KeySpec(id: "alt", label: "ALT", press: "Alt", wide: true),
    shift: KeySpec(id: "shift", label: "SHIFT", press: "Shift", wide: true),
    menu: KeySpec(id: "menu", label: "MENU", press: "Menu", wide: true),
    fit: KeySpec(id: "fit", label: "FIT", press: "Fit", wide: true),
    minus: KeySpec(id: "minus", label: "−", press: "−"),
    plus: KeySpec(id: "plus", label: "+", press: "+"),
    dominant: KeySpec(id: "dom", label: "", symbol: "scope", press: "Dominant", wide: true),
    panzoom: KeySpec(id: "pz", label: "", symbol: "move.3d", press: "Pan/Zoom", wide: true),
    rotation: KeySpec(id: "rot", label: "", symbol: "arrow.triangle.2.circlepath", press: "Rotation", wide: true),
    f1: KeySpec(id: "f1", label: "1", sub: "6", press: "1", hold: "6"),
    f2: KeySpec(id: "f2", label: "2", sub: "7", press: "2", hold: "7"),
    f3: KeySpec(id: "f3", label: "3", sub: "8", press: "3", hold: "8"),
    f4: KeySpec(id: "f4", label: "4", sub: "9", press: "4", hold: "9"),
    f5: KeySpec(id: "f5", label: "5", sub: "10", press: "5", hold: "10"),
    roll: KeySpec(id: "roll", label: "", sub: "↺", symbol: "rotate.right", press: "Roll CW", hold: "Roll CCW"),
    top: KeySpec(id: "top", label: "T", sub: "B", press: "Top", hold: "Bottom"),
    iso: KeySpec(id: "iso", label: "ISO1", sub: "ISO2", press: "ISO1", hold: "ISO2"),
    front: KeySpec(id: "front", label: "F", sub: "BK", press: "Front", hold: "Back"),
    right: KeySpec(id: "right", label: "R", sub: "L", press: "Right", hold: "Left")
)

// MARK: - Buttons tab

struct ButtonsTab: View {
    @EnvironmentObject var store: Store
    @State private var profile = ""   // "" = all apps, else bundle ID

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ProfileBar(profile: $profile)
            ScrollView {
                HStack(alignment: .top, spacing: 14) {
                    VStack(spacing: 12) {   // left wing
                        Cluster(title: "Keyboard modifiers", icon: "command") {
                            HStack(alignment: .top, spacing: 8) {
                                VStack(spacing: 6) {
                                    KeyTile(spec: k.esc, profile: profile)
                                    KeyTile(spec: k.ctrl, profile: profile)
                                    KeyTile(spec: k.alt, profile: profile)
                                }
                                KeyTile(spec: k.shift, profile: profile)
                            }
                        }
                        Cluster(title: "Function keys · hold for 6–10", icon: "square.grid.2x2") {
                            Cross(tl: k.f1, tr: k.f2, center: k.f5, bl: k.f3, br: k.f4, profile: profile)
                        }
                        Cluster(title: "Menu", icon: "list.bullet") { KeyTile(spec: k.menu, profile: profile) }
                    }
                    .frame(maxWidth: .infinity)
                    VStack(spacing: 12) {   // right wing
                        Cluster(title: "Speed", icon: "speedometer") {
                            HStack(spacing: 8) {
                                KeyTile(spec: k.minus, profile: profile)
                                KeyTile(spec: k.plus, profile: profile)
                            }
                        }
                        Cluster(title: "Navigation settings", icon: "slider.horizontal.3") {
                            VStack(spacing: 6) {
                                KeyTile(spec: k.dominant, profile: profile, caption: "Dominant")
                                KeyTile(spec: k.panzoom, profile: profile, caption: "Pan & Zoom")
                                KeyTile(spec: k.rotation, profile: profile, caption: "Rotation")
                            }
                        }
                        Cluster(title: "QuickView · hold for the opposite view", icon: "cube") {
                            Cross(tl: k.roll, tr: k.top, center: k.iso, bl: k.front, br: k.right, profile: profile)
                        }
                        Cluster(title: "Fit", icon: "arrow.up.left.and.arrow.down.right") { KeyTile(spec: k.fit, profile: profile) }
                    }
                    .frame(maxWidth: .infinity)
                }
                .padding(.bottom, 8)
            }
            Label("press and hold", systemImage: "timer").font(.caption).foregroundStyle(Color(red: 0.25, green: 0.6, blue: 1))
            Text("Click a key to change what it does. Keys around the LCD aren't available yet (they belong to the LCD module).")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct ProfileBar: View {
    @EnvironmentObject var store: Store
    @Binding var profile: String

    var body: some View {
        HStack {
            Image(systemName: profile.isEmpty ? "globe" : "app.badge")
            Picker("Profile", selection: $profile) {
                Label("All apps", systemImage: "globe").tag("")
                ForEach(store.config.apps.keys.sorted(), id: \.self) { id in
                    Label(store.config.apps[id]?.name ?? id, systemImage: "app").tag(id)
                }
            }
            .frame(maxWidth: 300)
            Menu {
                ForEach(runningApps(), id: \.0) { id, name in
                    Button(name) {
                        store.update { if $0.apps[id] == nil { $0.apps[id] = AppProfile(name: name, buttons: [:]) } }
                        profile = id
                    }
                }
            } label: { Label("Add app", systemImage: "plus.app") }
            .fixedSize()
            if !profile.isEmpty {
                Button(role: .destructive) {
                    let id = profile
                    profile = ""
                    store.update { $0.apps[id] = nil }
                } label: { Label("Remove", systemImage: "trash") }
            }
            Spacer()
        }
    }

    private func runningApps() -> [(String, String)] {
        NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0.bundleIdentifier != nil }
            .map { ($0.bundleIdentifier!, $0.localizedName ?? $0.bundleIdentifier!) }
            .sorted { $0.1 < $1.1 }
    }
}

/// A card for one physical group of keys.
struct Cluster<Content: View>: View {
    let title: String
    let icon: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: icon).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            content.frame(maxWidth: .infinity)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.quaternary))
    }
}

/// The diagonal 5-key cross used for the function keys and QuickView keys on the device.
struct Cross: View {
    let tl: KeySpec, tr: KeySpec, center: KeySpec, bl: KeySpec, br: KeySpec
    let profile: String

    var body: some View {
        Grid(horizontalSpacing: 4, verticalSpacing: 4) {
            GridRow {
                KeyTile(spec: tl, profile: profile, compact: true)
                Color.clear.frame(width: 1, height: 1)
                KeyTile(spec: tr, profile: profile, compact: true)
            }
            GridRow {
                Color.clear.frame(width: 1, height: 1)
                KeyTile(spec: center, profile: profile, compact: true)
                Color.clear.frame(width: 1, height: 1)
            }
            GridRow {
                KeyTile(spec: bl, profile: profile, compact: true)
                Color.clear.frame(width: 1, height: 1)
                KeyTile(spec: br, profile: profile, compact: true)
            }
        }
        .fixedSize()
    }
}

/// One physical key: a key cap drawn like the device's, plus what it does. Click to edit.
struct KeyTile: View {
    @EnvironmentObject var store: Store
    let spec: KeySpec
    let profile: String
    var caption: String? = nil
    var compact = false          // summary under the key cap (used in the 5-key crosses)
    @State private var editing = false

    var body: some View {
        Button { editing = true } label: {
            Group {
                if compact {
                    VStack(spacing: 3) {
                        KeyCap(spec: spec)
                        ActionSummary(name: spec.press, profile: profile, hold: false)
                        if let h = spec.hold { ActionSummary(name: h, profile: profile, hold: true) }
                    }
                    .frame(width: 112)
                } else {
                    HStack(spacing: 8) {
                        KeyCap(spec: spec)
                        VStack(alignment: .leading, spacing: 1) {
                            if let caption { Text(caption).font(.caption.weight(.medium)) }
                            ActionSummary(name: spec.press, profile: profile, hold: false)
                            if let h = spec.hold { ActionSummary(name: h, profile: profile, hold: true) }
                        }
                        Spacer(minLength: 0)
                    }
                    .frame(minWidth: 120)
                }
            }
            .padding(5)
            .contentShape(Rectangle())
            .background(RoundedRectangle(cornerRadius: 8).fill(editing ? Color.accentColor.opacity(0.12) : .clear))
        }
        .buttonStyle(.plain)
        .popover(isPresented: $editing, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    KeyCap(spec: spec)
                    Text(caption ?? spec.press).font(.headline)
                }
                ActionEditor(name: spec.press, profile: profile, title: spec.hold == nil ? "Press" : "Short press")
                if let h = spec.hold { ActionEditor(name: h, profile: profile, title: "Press and hold (\(h))") }
            }
            .padding(14)
            .frame(width: 330)
        }
    }
}

/// The key cap, styled after the device: dark key, white label, blue long-press label.
struct KeyCap: View {
    let spec: KeySpec

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            RoundedRectangle(cornerRadius: 6)
                .fill(LinearGradient(colors: [Color(white: 0.32), Color(white: 0.16)], startPoint: .top, endPoint: .bottom))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color(white: 0.45), lineWidth: 0.5))
                .shadow(color: .black.opacity(0.3), radius: 1, y: 1)
            Group {
                if let s = spec.symbol {
                    Image(systemName: s).font(.system(size: 13, weight: .semibold))
                } else {
                    Text(spec.label).font(.system(size: spec.label.count > 2 ? 9 : 14, weight: .semibold, design: .rounded))
                }
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            if let sub = spec.sub {
                Text(sub).font(.system(size: 8, weight: .bold, design: .rounded))
                    .foregroundStyle(Color(red: 0.25, green: 0.6, blue: 1)).padding(3)
            }
        }
        .frame(width: spec.wide ? 46 : 34, height: 30)
    }
}

/// One line: icon + what a button does in this profile.
struct ActionSummary: View {
    @EnvironmentObject var store: Store
    let name: String
    let profile: String
    let hold: Bool               // long-press function (marked with a timer icon)

    var body: some View {
        let own = profile.isEmpty ? store.config.buttons[name] : store.config.apps[profile]?.buttons[name]
        let effective = own ?? store.config.buttons[name]
        let a = effective ?? .fn("none")
        let c = choice(for: a.action)
        HStack(spacing: 3) {
            if hold { Image(systemName: "timer").font(.caption2).foregroundStyle(Color(red: 0.25, green: 0.6, blue: 1)).help("press and hold") }
            if a.action != "none" { Image(systemName: c.icon).font(.caption).frame(width: 14) }
            Text(a.action == "key" ? shortcutText(a) : a.action == "none" ? "—" : c.title).font(.caption).lineLimit(1)
                .truncationMode(.middle)
            if !profile.isEmpty && own == nil {
                Image(systemName: "arrow.uturn.backward").font(.caption2).foregroundStyle(.tertiary).help("Same as All apps")
            }
        }
        .foregroundStyle(a.action == "none" ? .secondary : .primary)
    }
}

/// Picker (with icons) + shortcut recorder for one button name.
struct ActionEditor: View {
    @EnvironmentObject var store: Store
    let name: String
    let profile: String
    let title: String

    private var current: ButtonAction? {
        profile.isEmpty ? store.config.buttons[name] : store.config.apps[profile]?.buttons[name]
    }

    private func set(_ a: ButtonAction?) {
        store.update { c in
            if profile.isEmpty { c.buttons[name] = a ?? .fn("none") } else { c.apps[profile]?.buttons[name] = a }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.subheadline.weight(.semibold))
            HStack {
                Picker("", selection: Binding(get: { current?.action ?? (profile.isEmpty ? "none" : "inherit") }, set: { v in
                    switch v {
                    case "inherit": set(nil)
                    case "key": set(.key(current?.key ?? "a", current?.modifiers))
                    default: set(.fn(v))
                    }
                })) {
                    if !profile.isEmpty { Label(inheritChoice.title, systemImage: inheritChoice.icon).tag(inheritChoice.id) }
                    ForEach(actionChoices) { Label($0.title, systemImage: $0.icon).tag($0.id) }
                }
                .labelsHidden()
                .frame(width: 190)
                if current?.action == "key" { ShortcutField(action: current!) { set($0) } }
            }
        }
    }
}

// MARK: - Axes tab

struct AxisSpec {
    let index: Int
    let title: String
    let detail: String
    let motion: CapMotion
}

private let translationAxes = [
    AxisSpec(index: 0, title: "Pan left / right", detail: "slide the cap sideways (X)", motion: .panX),
    AxisSpec(index: 1, title: "Pan forward / back", detail: "slide the cap away or toward you (Y)", motion: .panY),
    AxisSpec(index: 2, title: "Zoom", detail: "pull the cap up or push it down (Z)", motion: .zoom),
]
private let rotationAxes = [
    AxisSpec(index: 3, title: "Tilt forward / back", detail: "rock the cap toward or away from you (Rx)", motion: .tiltX),
    AxisSpec(index: 4, title: "Tilt left / right", detail: "rock the cap sideways (Ry)", motion: .tiltY),
    AxisSpec(index: 5, title: "Twist", detail: "turn the cap clockwise or counter-clockwise (Rz)", motion: .twist),
]

struct AxesTab: View {
    @EnvironmentObject var store: Store

    var body: some View {
        VStack(spacing: 12) {
            HStack(alignment: .top, spacing: 14) {
                AxisCard(title: "Pan & Zoom", icon: "move.3d", axes: translationAxes,
                         enabled: Binding(get: { !store.config.lockTranslation }, set: { v in store.update { $0.lockTranslation = !v } }))
                AxisCard(title: "Rotation", icon: "arrow.triangle.2.circlepath", axes: rotationAxes,
                         enabled: Binding(get: { !store.config.lockRotation }, set: { v in store.update { $0.lockRotation = !v } }))
            }
            HStack {
                Toggle(isOn: store.binding(\.dominant)) { Label("Dominant axis only", systemImage: "scope") }
                Spacer()
                Button {
                    store.update { $0.scale = Array(repeating: 1, count: 6); $0.invert = Array(repeating: false, count: 6) }
                } label: { Label("Reset axes", systemImage: "arrow.counterclockwise") }
            }
            .toggleStyle(.switch)
            Spacer()
        }
    }
}

struct AxisCard: View {
    @EnvironmentObject var store: Store
    let title: String
    let icon: String
    let axes: [AxisSpec]
    @Binding var enabled: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(title, systemImage: icon).font(.headline)
                Spacer()
                Toggle("", isOn: $enabled).toggleStyle(.switch).labelsHidden().help(enabled ? "Enabled" : "Locked")
            }
            ForEach(axes, id: \.index) { a in
                AxisRow(axis: a).opacity(enabled ? 1 : 0.4)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.quaternary))
    }
}

struct AxisRow: View {
    @EnvironmentObject var store: Store
    let axis: AxisSpec

    var body: some View {
        let i = axis.index
        HStack(alignment: .center, spacing: 10) {
            CapIcon(motion: axis.motion)
                .scaleEffect(x: store.config.invert[i] ? -1 : 1)
                .frame(width: 84, height: 62)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.92)))
                .help(store.config.invert[i] ? "inverted" : "")
            VStack(alignment: .leading, spacing: 3) {
                Text(axis.title).font(.subheadline.weight(.medium))
                Text(axis.detail).font(.caption2).foregroundStyle(.secondary)
                HStack(spacing: 6) {
                    Image(systemName: "tortoise").font(.caption2).foregroundStyle(.secondary)
                    Slider(value: Binding(get: { store.config.scale[i] }, set: { v in store.update { $0.scale[i] = v } }), in: 0...3)
                    Image(systemName: "hare").font(.caption2).foregroundStyle(.secondary)
                    Text(String(format: "%.1f×", store.config.scale[i])).font(.caption.monospacedDigit()).frame(width: 34)
                    Toggle(isOn: Binding(get: { store.config.invert[i] }, set: { v in store.update { $0.invert[i] = v } })) {
                        Image(systemName: "arrow.left.arrow.right")
                    }
                    .toggleStyle(.button)
                    .help("Invert this axis")
                }
            }
        }
    }
}

// MARK: - controller-cap motion icons (our own drawing, in the style of the device's feature guide)

enum CapMotion { case panX, panY, zoom, tiltX, tiltY, twist }

/// A white controller cap with blue 3D arrows showing one motion. Drawn in a 100 × 74 unit box.
struct CapIcon: View {
    let motion: CapMotion
    private static let blue = Color(red: 0.14, green: 0.56, blue: 0.79)
    private static let dark = Color(red: 0.05, green: 0.27, blue: 0.42)

    var body: some View {
        Canvas { ctx, size in
            let s = min(size.width / 100, size.height / 74)
            ctx.translateBy(x: (size.width - 100 * s) / 2, y: (size.height - 74 * s) / 2)
            ctx.scaleBy(x: s, y: s)
            func pt(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x, y: y) }

            // arrows behind the cap
            switch motion {
            case .panY: arrow(&ctx, from: pt(80, 13), to: pt(64, 22), width: 5)
            case .twist: curved(&ctx, from: pt(24, 46), ctrl: pt(50, 70), to: pt(80, 50), width: 6, head: false)
            default: break
            }

            // the cap: body with a waist, top rim, groove
            let line = Color(white: 0.35)
            var body = Path()
            body.move(to: pt(28, 24))
            body.addQuadCurve(to: pt(24, 52), control: pt(35, 38))
            body.addQuadCurve(to: pt(76, 52), control: pt(50, 65))
            body.addQuadCurve(to: pt(72, 24), control: pt(65, 38))
            body.closeSubpath()
            ctx.fill(body, with: .color(.white))
            ctx.stroke(body, with: .color(line), lineWidth: 1.2)
            let top = Path(ellipseIn: CGRect(x: 28, y: 19, width: 44, height: 10))
            ctx.fill(top, with: .color(.white))
            ctx.stroke(top, with: .color(line), lineWidth: 1.2)
            ctx.stroke(Path(ellipseIn: CGRect(x: 33, y: 20.5, width: 34, height: 6)), with: .color(Color(white: 0.6)), lineWidth: 0.8)
            var groove = Path()
            groove.move(to: pt(44, 32))
            groove.addQuadCurve(to: pt(44, 49), control: pt(42.5, 40.5))
            ctx.stroke(groove, with: .color(line), lineWidth: 1)

            // arrows in front of the cap
            switch motion {
            case .panX:
                arrow(&ctx, from: pt(26, 38), to: pt(3, 38), width: 8)
                arrow(&ctx, from: pt(74, 38), to: pt(97, 38), width: 8)
            case .zoom:
                arrow(&ctx, from: pt(50, 16), to: pt(50, 0), width: 8)
                arrow(&ctx, from: pt(50, 60), to: pt(50, 74), width: 8)
            case .panY:
                arrow(&ctx, from: pt(38, 52), to: pt(18, 68), width: 8)
            case .tiltX:
                curved(&ctx, from: pt(64, 4), ctrl: pt(48, 6), to: pt(44, 34), width: 7, head: true)
            case .tiltY:
                curved(&ctx, from: pt(22, 30), ctrl: pt(50, -14), to: pt(78, 30), width: 6, head: true, both: true)
            case .twist:
                curved(&ctx, from: pt(84, 40), ctrl: pt(82, 66), to: pt(54, 66), width: 7, head: true)
            }
        }
    }

    /// Straight arrow with a darker offset copy for a 3D look.
    private func arrow(_ ctx: inout GraphicsContext, from a: CGPoint, to b: CGPoint, width w: Double) {
        let path = Self.arrowPath(from: a, to: b, width: w)
        ctx.fill(path.offsetBy(dx: 1.2, dy: 1.4), with: .color(Self.dark))
        ctx.fill(path, with: .color(Self.blue))
    }

    static func arrowPath(from a: CGPoint, to b: CGPoint, width w: Double) -> Path {
        let dx = b.x - a.x, dy = b.y - a.y, len = max(0.001, hypot(dx, dy))
        let ux = dx / len, uy = dy / len, nx = -uy, ny = ux
        let headLen = min(len * 0.55, w * 1.5), hw = w * 1.05, sw = w * 0.42
        let base = CGPoint(x: b.x - ux * headLen, y: b.y - uy * headLen)
        var p = Path()
        p.move(to: CGPoint(x: a.x + nx * sw, y: a.y + ny * sw))
        p.addLine(to: CGPoint(x: base.x + nx * sw, y: base.y + ny * sw))
        p.addLine(to: CGPoint(x: base.x + nx * hw, y: base.y + ny * hw))
        p.addLine(to: b)
        p.addLine(to: CGPoint(x: base.x - nx * hw, y: base.y - ny * hw))
        p.addLine(to: CGPoint(x: base.x - nx * sw, y: base.y - ny * sw))
        p.addLine(to: CGPoint(x: a.x - nx * sw, y: a.y - ny * sw))
        p.closeSubpath()
        return p
    }

    /// Curved band along a quadratic curve, with an arrow head at the end (and optionally the start).
    private func curved(_ ctx: inout GraphicsContext, from a: CGPoint, ctrl c: CGPoint, to b: CGPoint, width w: Double,
                        head: Bool, both: Bool = false) {
        func point(_ t: Double) -> CGPoint {
            let u = 1 - t
            return CGPoint(x: u * u * a.x + 2 * u * t * c.x + t * t * b.x, y: u * u * a.y + 2 * u * t * c.y + t * t * b.y)
        }
        let t0 = both ? 0.16 : 0.0, t1 = head ? 0.84 : 1.0
        var band = Path()
        band.move(to: point(t0))
        for i in 1...24 { band.addLine(to: point(t0 + (t1 - t0) * Double(i) / 24)) }
        let stroke = StrokeStyle(lineWidth: w * 0.84, lineCap: .butt, lineJoin: .round)
        ctx.stroke(band.offsetBy(dx: 1.2, dy: 1.4), with: .color(Self.dark), style: stroke)
        ctx.stroke(band, with: .color(Self.blue), style: stroke)
        var heads: [(CGPoint, CGPoint)] = []
        if head { heads.append((point(0.80), b)) }
        if both { heads.append((point(0.20), a)) }
        for (from, tip) in heads {
            let h = Self.arrowPath(from: from, to: tip, width: w)
            ctx.fill(h.offsetBy(dx: 1.2, dy: 1.4), with: .color(Self.dark))
            ctx.fill(h, with: .color(Self.blue))
        }
    }
}
