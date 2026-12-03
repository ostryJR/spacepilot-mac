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

/// Fusion views (through the SpacePilot add-in), in their own submenu.
let viewChoices: [ActionChoice] = viewActions.map { ActionChoice(id: $0.id, title: $0.title, icon: $0.icon) }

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
    .init(id: "nextProfile", title: "Next profile for this app", icon: "square.stack"),
]
/// The driver functions, shown under "More" in the action menu (Nothing and Keystroke stay at the top level).
let moreChoices = actionChoices.filter { $0.id != "none" && $0.id != "key" }
let inheritChoice = ActionChoice(id: "inherit", title: "Same as All apps", icon: "arrow.uturn.backward")

func choice(for id: String) -> ActionChoice {
    id == "inherit" ? inheritChoice : (actionChoices + viewChoices).first { $0.id == id } ?? actionChoices[0]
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

extension KeySpec {
    /// Mapping key of the long press: the firmware's own secondary button, or a driver-timed "<key>:hold".
    var holdName: String { hold ?? press + ":hold" }
    var doubleName: String { press + ":double" }
    var isModifier: Bool { ["Ctrl", "Alt", "Shift"].contains(press) }
}

private let holdColor = Color(red: 0.25, green: 0.6, blue: 1)
private let doubleColor = Color(red: 0.95, green: 0.6, blue: 0.2)

/// Column headers over the gesture rows: what the key does, and its name on the LCD.
struct GestureHeader: View {
    let leading: CGFloat
    var body: some View {
        HStack(spacing: 6) {
            Color.clear.frame(width: leading + gestureTagW, height: 1)
            Text("Action").frame(maxWidth: .infinity, alignment: .leading)
            Label("Name on the LCD", systemImage: "character.cursor.ibeam").frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.caption2.weight(.semibold))
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .padding(.horizontal, 4)
    }
}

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

// MARK: - Buttons tab (layout from the user's sketch: cluster diagram with leader lines to a text column)

struct ButtonsTab: View {
    @EnvironmentObject var store: Store
    @State private var profile = ""   // "" = all apps, else bundle ID

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ProfileBar(profile: $profile)
            ScrollView {
            HStack(alignment: .top, spacing: 10) {
                VStack(spacing: 10) {
                    Card(title: "Function keys", icon: "square.grid.2x2") {
                        CalloutCross(tl: k.f1, tr: k.f2, center: k.f5, br: k.f4, bl: k.f3, profile: profile)
                    }
                    Card(title: "Keys", icon: "command") {
                        VStack(spacing: 2) {
                            GestureHeader(leading: 52)
                            ForEach([k.esc, k.ctrl, k.alt, k.shift, k.menu, k.fit]) { KeyRow(spec: $0, profile: profile) }
                        }
                    }
                }
                VStack(spacing: 10) {
                    Card(title: "QuickView", icon: "cube") {
                        CalloutCross(tl: k.roll, tr: k.top, center: k.iso, br: k.right, bl: k.front, profile: profile)
                    }
                    Card(title: "Navigation", icon: "slider.horizontal.3") {
                        VStack(spacing: 2) {
                            GestureHeader(leading: 122)
                            KeyRow(spec: k.dominant, profile: profile, caption: "Dominant")
                            KeyRow(spec: k.panzoom, profile: profile, caption: "Pan & Zoom")
                            KeyRow(spec: k.rotation, profile: profile, caption: "Rotation")
                            KeyRow(spec: k.minus, profile: profile, caption: "Speed −")
                            KeyRow(spec: k.plus, profile: profile, caption: "Speed +")
                        }
                    }
                }
            }
            }
            HStack(spacing: 14) {
                Label("press and hold", systemImage: "timer").foregroundStyle(Color(red: 0.25, green: 0.6, blue: 1))
                if store.config.doubleClick {
                    Label("double-click", systemImage: "2.circle").foregroundStyle(doubleColor)
                }
                Text("Click an action to change it; type a name to show it on the LCD instead of the shortcut.").foregroundStyle(.secondary)
            }
            .font(.caption)
            Spacer(minLength: 0)
        }
    }
}

struct ProfileBar: View {
    @EnvironmentObject var store: Store
    @Binding var profile: String
    @State private var renaming = false
    @State private var newName = ""

    private var cfg: Config { store.config }
    /// Bundle IDs that have profiles, sorted by app name.
    private var bundles: [String] {
        Array(Set(cfg.apps.keys.map { cfg.bundle(ofProfile: $0) })).sorted { appName($0) < appName($1) }
    }
    private func appName(_ id: String) -> String {
        cfg.profileKeys(for: id).compactMap { cfg.apps[$0]?.appName }.first
            ?? (cfg.apps[id]?.name).flatMap { $0 == "Default" ? nil : $0 } ?? NSRunningApplication.runningApplications(withBundleIdentifier: id).first?.localizedName ?? id
    }
    private func isActive(_ key: String) -> Bool { cfg.activeProfileKey(for: cfg.bundle(ofProfile: key)) == key }

    var body: some View {
        HStack(spacing: 10) {
            Label("Profile", systemImage: "square.stack")
            // one menu: pick a profile, add an app or another profile for it, rename, activate, remove
            Menu {
                Picker("Profile", selection: $profile) {
                    Label("All apps", systemImage: "globe").tag("")
                    ForEach(bundles, id: \.self) { id in
                        let keys = cfg.profileKeys(for: id)
                        ForEach(keys, id: \.self) { k in
                            Label(keys.count > 1 ? "\(appName(id)) · \(cfg.profileName(k))\(isActive(k) ? "  (in use)" : "")"
                                                 : appName(id),
                                  systemImage: keys.count > 1 && isActive(k) ? "checkmark.circle" : "app").tag(k)
                        }
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
                Divider()
                Menu {
                    ForEach(runningApps(), id: \.0) { id, name in
                        Button(name) {
                            var key = ""
                            store.update { key = $0.addProfile(for: id, appName: name) }
                            profile = key
                        }
                        .disabled(!cfg.profileKeys(for: id).isEmpty)
                    }
                } label: { Label("Add app", systemImage: "plus") }
                if !profile.isEmpty {
                    let id = cfg.bundle(ofProfile: profile), app = appName(id)
                    Button { addAnother(id, app, copy: nil) } label: { Label("New profile for \(app)", systemImage: "plus.square.on.square") }
                    Button { addAnother(id, app, copy: profile) } label: { Label("Duplicate this profile", systemImage: "doc.on.doc") }
                    if !isActive(profile) {
                        Button { let k = profile; store.update { $0.activeProfiles[id] = k } } label: {
                            Label("Use this profile for \(app)", systemImage: "checkmark.circle")
                        }
                    }
                    Button { newName = cfg.profileName(profile); renaming = true } label: { Label("Rename profile…", systemImage: "pencil") }
                    Divider()
                    Button(role: .destructive) {
                        let k = profile
                        profile = ""
                        store.update { c in
                            c.apps[k] = nil
                            if c.activeProfiles[id] == k { c.activeProfiles[id] = nil }
                        }
                    } label: { Label("Remove this profile", systemImage: "trash") }
                }
            } label: {
                Label(profile.isEmpty ? "All apps" : cfg.profileTitle(profile), systemImage: profile.isEmpty ? "globe" : "app")
            }
            .fixedSize()
            if !profile.isEmpty, cfg.profileKeys(for: cfg.bundle(ofProfile: profile)).count > 1 {
                if isActive(profile) {
                    Label("In use", systemImage: "checkmark.circle.fill").foregroundStyle(.green).font(.callout)
                } else {
                    Button("Use this profile") { let k = profile; store.update { $0.activeProfiles[$0.bundle(ofProfile: k)] = k } }
                }
            }
            Spacer()
            Divider().frame(height: 18)
            Label("Double-click actions", systemImage: "2.circle")
            Toggle("", isOn: store.binding(\.doubleClick)).toggleStyle(.switch).labelsHidden()
                .help("Off: no double-click column, and single presses react instantly. On: every key can also have a double-click action (its single press then waits ~0.3 s).")
        }
        .panel(padding: 10)
        .alert("Rename profile", isPresented: $renaming) {
            TextField("Name", text: $newName)
            Button("Rename") {
                let k = profile, n = newName.trimmingCharacters(in: .whitespaces)
                if !n.isEmpty { store.update { $0.apps[k]?.name = n } }
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    private func addAnother(_ id: String, _ app: String, copy: String?) {
        var key = ""
        store.update { key = $0.addProfile(for: id, appName: app, copyFrom: copy) }
        profile = key
    }

    private func runningApps() -> [(String, String)] {
        NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0.bundleIdentifier != nil }
            .map { ($0.bundleIdentifier!, $0.localizedName ?? $0.bundleIdentifier!) }
            .sorted { $0.1 < $1.1 }
    }
}

/// The 90° roll key's icon, as printed on the device: a square, a white arrow round its bottom-left corner (tail under
/// the square, head pointing up), and the same arrow mirrored across the diagonal in blue round the top-right corner
/// (tail at the right, head at the top pointing left).
func drawRollIcon(_ ctx: GraphicsContext, at c: CGPoint, scale k: CGFloat = 1, ink: Color, accent: Color) {
    let r = 8.5 * k, sq = 4.5 * k    // arrow radius: a small gap round the square
    ctx.stroke(Path(roundedRect: CGRect(x: c.x - sq, y: c.y - sq, width: 2 * sq, height: 2 * sq), cornerRadius: 1.2 * k),
               with: .color(ink), lineWidth: 1.4 * k)
    func arrow(_ m: @escaping (CGPoint) -> CGPoint, _ color: Color) {
        let pt = { (x: CGFloat, y: CGFloat) -> CGPoint in let q = m(CGPoint(x: x, y: y)); return CGPoint(x: c.x + q.x, y: c.y + q.y) }
        var arc = Path()
        arc.move(to: pt(1 * k, r))                                   // tail: under the square
        arc.addQuadCurve(to: pt(-r, -0.5 * k), control: pt(-r, r))    // round the bottom-left corner, up the left side
        ctx.stroke(arc, with: .color(color), style: StrokeStyle(lineWidth: 1.1 * k, lineCap: .round))
        var head = Path()                                              // head pointing up
        head.move(to: pt(-r, -3.6 * k))
        head.addLine(to: pt(-r - 2.3 * k, -0.3 * k))
        head.addLine(to: pt(-r + 2.3 * k, -0.3 * k))
        head.closeSubpath()
        ctx.fill(head, with: .color(color))
    }
    arrow({ $0 }, ink)
    arrow({ CGPoint(x: $0.y, y: $0.x) }, accent)   // mirror across the top-left ↔ bottom-right diagonal
}

struct RollIcon: View {
    var size: CGFloat = 26
    var body: some View {
        Canvas { ctx, sz in
            drawRollIcon(ctx, at: CGPoint(x: sz.width / 2, y: sz.height / 2), scale: sz.width / 26,
                         ink: .white, accent: Color(red: 0.25, green: 0.6, blue: 1))
        }
        .frame(width: size, height: size)
    }
}

/// The panel look shared by all tabs (like a grouped Form section).
struct Panel: ViewModifier {
    var padding: CGFloat = 12
    func body(content: Content) -> some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.045)))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.primary.opacity(0.08)))
    }
}

extension View {
    func panel(padding: CGFloat = 12) -> some View { modifier(Panel(padding: padding)) }
}

/// Label with a fixed-width icon column, so texts line up whatever the symbol's width.
struct AlignedIconLabel: LabelStyle {
    var width: CGFloat = 22
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 8) {
            configuration.icon.frame(width: width)
            configuration.title
        }
    }
}

/// One option row inside a panel: icon + title (+ note) on the left, control on the right (like the General tab).
struct OptionRow<Control: View>: View {
    let title: String
    let icon: String
    var note: String? = nil
    @ViewBuilder let control: Control
    var body: some View {
        HStack {
            Label {
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                    if let note { Text(note).font(.caption).foregroundStyle(.secondary) }
                }
            } icon: { Image(systemName: icon) }
            .labelStyle(AlignedIconLabel())
            Spacer()
            control
        }
    }
}

/// A compact card for one physical group of keys.
struct Card<Content: View>: View {
    let title: String
    let icon: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: icon).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            content
        }
        .panel(padding: 10)
    }
}

/// The device's 5-key cross drawn as one block (four quadrants + centre key), with leader lines to a column of
/// text lines, top to bottom: top-left, top-right, centre, bottom-right, bottom-left (as in the user's sketch).
struct CalloutCross: View {
    @EnvironmentObject var store: Store
    let tl: KeySpec, tr: KeySpec, center: KeySpec, br: KeySpec, bl: KeySpec
    let profile: String

    private let d: CGFloat = 92          // diagram size
    private var rowH: CGFloat { groupHeight(store.config.doubleClick) }   // one key's group of gesture rows
    private let textX: CGFloat = 132     // where the text column starts

    var body: some View {
        let keys = [tl, tr, center, br, bl]
        let height = max(d + 16, rowH * 5)
        let y0 = (height - d) / 2
        // key anchor points (fractions of the diagram) in row order
        let anchors: [CGPoint] = [.init(x: 0.27, y: 0.27), .init(x: 0.73, y: 0.27), .init(x: 0.5, y: 0.5),
                                  .init(x: 0.73, y: 0.73), .init(x: 0.27, y: 0.73)]
        ZStack(alignment: .topLeading) {
            Canvas { ctx, _ in
                let ink = GraphicsContext.Shading.color(.secondary)
                // the block: rounded square, cross dividers that stop at the centre key, centre key
                let outer = Path(roundedRect: CGRect(x: 1, y: y0, width: d, height: d), cornerRadius: 16)
                ctx.stroke(outer, with: ink, lineWidth: 1.3)
                let c = CGPoint(x: 1 + d / 2, y: y0 + d / 2), half: CGFloat = 15
                var div = Path()
                div.move(to: CGPoint(x: c.x, y: y0)); div.addLine(to: CGPoint(x: c.x, y: c.y - half))
                div.move(to: CGPoint(x: c.x, y: c.y + half)); div.addLine(to: CGPoint(x: c.x, y: y0 + d))
                div.move(to: CGPoint(x: 1, y: c.y)); div.addLine(to: CGPoint(x: c.x - half, y: c.y))
                div.move(to: CGPoint(x: c.x + half, y: c.y)); div.addLine(to: CGPoint(x: 1 + d, y: c.y))
                ctx.stroke(div, with: ink, lineWidth: 1.1)
                ctx.stroke(Path(roundedRect: CGRect(x: c.x - half, y: c.y - half, width: 2 * half, height: 2 * half), cornerRadius: 6),
                           with: ink, lineWidth: 1.3)
                // labels inside the block: label + blue long-press subscript as one text, centred in each key
                let blue = Color(red: 0.25, green: 0.6, blue: 1)    // long-press label, printed in blue on the device
                for (i, key) in keys.enumerated() {
                    let p = CGPoint(x: 1 + anchors[i].x * d, y: y0 + anchors[i].y * d)
                    if key.id == "roll" {
                        drawRollIcon(ctx, at: p, ink: .primary, accent: blue)
                    } else if key.label.count > 2, let sub = key.sub {   // ISO1 over ISO2, as printed on the key
                        let f = Font.system(size: 8.5, weight: .bold, design: .rounded)
                        ctx.draw(Text(key.label).font(f), at: CGPoint(x: p.x, y: p.y - 5))
                        ctx.draw(Text(sub).font(f).foregroundColor(blue), at: CGPoint(x: p.x, y: p.y + 6))
                    } else {
                        var t = Text(key.label).font(.system(size: 12, weight: .bold, design: .rounded))
                        if let sub = key.sub {
                            t = t + Text(sub).font(.system(size: 8, weight: .bold, design: .rounded)).foregroundColor(blue).baselineOffset(-3)
                        }
                        ctx.draw(t, at: p)
                    }
                }
                // leader lines start at the small dot in each key's outer corner (like the dots on the device)
                let inset: CGFloat = 9
                let starts: [CGPoint] = [CGPoint(x: 1 + inset, y: y0 + inset), CGPoint(x: 1 + d - inset, y: y0 + inset),
                                         CGPoint(x: c.x + half, y: c.y),
                                         CGPoint(x: 1 + d - inset, y: y0 + d - inset), CGPoint(x: 1 + inset, y: y0 + d - inset)]
                for i in 0..<5 {
                    let k = starts[i]
                    let rowY = rowH * (CGFloat(i) + 0.5) + (height - rowH * 5) / 2
                    let end = CGPoint(x: textX - 6, y: rowY)
                    ctx.fill(Path(ellipseIn: CGRect(x: k.x - 1.8, y: k.y - 1.8, width: 3.6, height: 3.6)), with: .color(.secondary))
                    var path = Path()
                    path.move(to: k)
                    // right-angled routes, so they stay clean whatever the row height (2 or 3 gesture rows per key)
                    switch i {
                    case 0, 4:   // top-left / bottom-left: straight up / down past the block to the row, then right
                        path.addLine(to: CGPoint(x: k.x, y: end.y))
                    case 1, 3:   // top-right / bottom-right: right, up / down to the row, then right
                        path.addLine(to: CGPoint(x: 1 + d + 12, y: k.y))
                        path.addLine(to: CGPoint(x: 1 + d + 12, y: end.y))
                    default:     // centre: straight across
                        break
                    }
                    path.addLine(to: end)
                    ctx.stroke(path, with: .color(.secondary.opacity(0.8)), lineWidth: 0.8)
                    ctx.fill(Path(ellipseIn: CGRect(x: end.x - 1.5, y: end.y - 1.5, width: 3, height: 3)), with: .color(.secondary))
                }
            }
            .frame(width: textX, height: height)
            VStack(alignment: .leading, spacing: 0) {
                ForEach(keys) { key in
                    KeyLine(spec: key, profile: profile).frame(height: rowH)
                }
            }
            .padding(.top, (height - rowH * 5) / 2)
            .padding(.leading, textX)
            // column headers: press, long press, double-click
            GestureHeader(leading: 34)
            .padding(.leading, textX)
            .offset(y: -16)
        }
        .frame(height: height, alignment: .topLeading)
        .padding(.top, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// One text line of a callout: key name, press action, ⏱ hold action. Click to edit.
struct KeyLine: View {
    @EnvironmentObject var store: Store
    let spec: KeySpec
    let profile: String

    var body: some View {
        HStack(spacing: 6) {
            Text(spec.symbol == nil ? spec.label : "90°").font(.caption.weight(.bold)).frame(width: 34, alignment: .leading)
            GestureRows(spec: spec, profile: profile)
        }
        .padding(.horizontal, 4)
    }
}

let gestureLineH: CGFloat = 22
let gestureTagW: CGFloat = 16
/// Height of one key's group: press + hold (+ double-click) rows, plus a gap to the next key.
func groupHeight(_ double: Bool) -> CGFloat { let n: CGFloat = double ? 3 : 2; return n * gestureLineH + (n - 1) * 2 + 8 }

/// One key's gestures, one row each: press, ⏱ hold, ② double-click. Each row: action pill + name on the LCD.
struct GestureRows: View {
    @EnvironmentObject var store: Store
    let spec: KeySpec
    let profile: String

    var body: some View {
        VStack(spacing: 2) {
            line(nil, spec.press, hold: false)
            line("timer", spec.holdName, hold: true, note: spec.holdNote)
            if store.config.doubleClick {
                line("2.circle", spec.doubleName, hold: false, double: true, note: spec.doubleNote)
            }
        }
    }

    private func line(_ icon: String?, _ name: String, hold: Bool, double: Bool = false, note: String? = nil) -> some View {
        HStack(spacing: 6) {
            Group {
                if let icon {
                    Image(systemName: icon).font(.caption2).foregroundStyle(double ? doubleColor : holdColor)
                        .help(double ? "double-click" : "press and hold")
                } else {
                    Color.clear
                }
            }
            .frame(width: gestureTagW - 6)
            ActionPill(name: name, profile: profile, hold: false, note: note).frame(maxWidth: .infinity)
            NameField(name: name, profile: profile).frame(maxWidth: .infinity)
        }
        .foregroundStyle(.primary)
        .frame(height: gestureLineH)
    }
}

/// The name an action shows on the LCD ("Extrude" instead of E). Empty = the LCD shows the shortcut or function,
/// which the placeholder shows. Typing a name for an action inherited from All apps copies it into this profile.
/// A key with no action can be named too (stored as "none" + label): crossed out, and the LCD ignores it until an
/// action is assigned (the pill keeps the name then).
struct NameField: View {
    @EnvironmentObject var store: Store
    let name: String
    let profile: String
    @FocusState private var editing: Bool
    // Typed text stays local and is saved on Return or when the field loses focus: saving per keystroke changed
    // the shared config and re-rendered the whole Buttons tab on every key (laggy typing).
    @State private var text = ""

    private var own: ButtonAction? {
        profile.isEmpty ? store.config.buttons[name] : store.config.apps[profile]?.buttons[name]
    }
    private var effective: ButtonAction? { own ?? (profile.isEmpty ? nil : store.config.buttons[name]) }
    private var stored: String { own?.label ?? "" }

    var body: some View {
        let a = effective
        let unset = a == nil || a?.action == "none"
        let shown = unset ? "" : (a!.name ?? (a!.action == "key" ? shortcutText(a!) : choice(for: a!.action).title))
        TextField("", text: $text, prompt: Text(shown))
            .textFieldStyle(.roundedBorder)
            .font(.caption)
            .controlSize(.small)
            .focused($editing)
            .onSubmit { set(text) }
            .onChange(of: editing) { _, now in if !now { set(text) } }
            .onAppear { text = stored }
            .onChange(of: stored) { _, new in if !editing { text = new } }   // profile switch, other edits
            .onDisappear { if text != stored { set(text) } }
            .foregroundStyle(unset ? .secondary : .primary)
            .overlay(alignment: .leading) {
                // text fields ignore .strikethrough: draw the line over the name (hidden while editing)
                if unset, !editing, !text.isEmpty {
                    Text(text).font(.caption).foregroundStyle(.clear)
                        .overlay(Rectangle().fill(.secondary).frame(height: 1))
                        .padding(.leading, 5).lineLimit(1).allowsHitTesting(false)
                }
            }
            .help(unset ? "No action assigned: this name isn't shown on the LCD until you assign one."
                        : "Name on the SpacePilot's screen. Empty: it shows “\(shown)”.")
    }

    private func set(_ text: String) {
        guard text != stored else { return }
        var a = effective ?? .fn("none")
        let label: String? = text.isEmpty ? nil : text   // trimmed when shown (ButtonAction.name)
        if own == nil && label == nil { return }
        a.label = label
        store.update { c in
            if profile.isEmpty { c.buttons[name] = a } else { c.apps[profile]?.buttons[name] = a }
        }
    }
}

/// One compact row with a small key cap (keys, navigation). Click to edit.
struct KeyRow: View {
    @EnvironmentObject var store: Store
    let spec: KeySpec
    let profile: String
    var caption: String? = nil

    var body: some View {
        HStack(spacing: 8) {
            KeyCap(spec: spec, small: true)
            if let caption { Text(caption).font(.caption).frame(width: 62, alignment: .leading) }
            GestureRows(spec: spec, profile: profile)
        }
        .frame(height: groupHeight(store.config.doubleClick))
        .padding(.horizontal, 4)
    }
}

extension KeySpec {
    /// Small hint shown under the hold editor (only where it matters).
    var holdNote: String? {
        isModifier ? "With a hold action, \(press) becomes a tap key: it can no longer be held down while you click." : nil
    }
    var doubleNote: String? {
        isModifier ? "With a double-click action, \(press) becomes a tap key: it can no longer be held down while you click."
                   : "A single press of this key then waits about 0.3 s for a possible second press."
    }
}

/// The key cap, styled after the device: dark key, white label, blue long-press label.
struct KeyCap: View {
    let spec: KeySpec
    var small = false

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            RoundedRectangle(cornerRadius: 6)
                .fill(LinearGradient(colors: [Color(white: 0.32), Color(white: 0.16)], startPoint: .top, endPoint: .bottom))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color(white: 0.45), lineWidth: 0.5))
                .shadow(color: .black.opacity(0.3), radius: 1, y: 1)
            Group {
                if spec.id == "roll" {
                    RollIcon(size: small ? 18 : 24)
                } else if let s = spec.symbol {
                    Image(systemName: s).font(.system(size: 13, weight: .semibold))
                } else {
                    Text(spec.label).font(.system(size: spec.label.count > 2 ? 9 : 14, weight: .semibold, design: .rounded))
                }
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            if let sub = spec.sub, spec.id != "roll" {
                Text(sub).font(.system(size: 8, weight: .bold, design: .rounded))
                    .foregroundStyle(Color(red: 0.25, green: 0.6, blue: 1)).padding(3)
            }
        }
        .frame(width: small ? (spec.wide ? 40 : 26) : (spec.wide ? 46 : 34), height: small ? 20 : 30)
        .scaleEffect(small ? 0.92 : 1)
    }
}

/// One line: icon + what a button does in this profile.
/// An action shown as a small button-like pill with a chevron, so it's obvious it can be clicked.
/// One action as a clickable pill. The pill itself is the menu: Nothing / Keystroke… / More ▸ (driver functions).
/// Keystroke… opens a small recorder that listens at once and closes when the keys are pressed.
struct ActionPill: View {
    @EnvironmentObject var store: Store
    let name: String
    let profile: String
    let hold: Bool
    var double = false
    var compact = false
    var note: String? = nil
    @State private var recording = false
    @State private var hover = false

    private var current: ButtonAction? {
        profile.isEmpty ? store.config.buttons[name] : store.config.apps[profile]?.buttons[name]
    }
    private func set(_ new: ButtonAction?) {
        var a = new
        if a != nil, a!.label == nil { a!.label = current?.label }   // a new action keeps the key's name
        store.update { c in
            if profile.isEmpty { c.buttons[name] = a ?? .fn("none") } else { c.apps[profile]?.buttons[name] = a }
        }
    }
    private var selected: String { current?.action ?? (profile.isEmpty ? "none" : "inherit") }

    var body: some View {
        Menu {
            if !profile.isEmpty { item(inheritChoice) { set(nil) } }
            item(choice(for: "none")) { set(.fn("none")) }
            item(choice(for: "key")) { recording = true }
            Divider()
            Menu {
                ForEach(viewChoices) { c in item(c) { set(.fn(c.id)) } }
            } label: { Label("Fusion view", systemImage: "cube") }
            Menu {
                ForEach(moreChoices) { c in item(c) { set(.fn(c.id)) } }
            } label: { Label("More", systemImage: "ellipsis.circle") }
        } label: {
            HStack(spacing: 3) {
                ActionSummary(name: name, profile: profile, hold: hold, double: double, compact: compact)
                Spacer(minLength: 4)
                Image(systemName: "chevron.down").font(.system(size: 7, weight: .bold)).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: 5).fill(recording ? Color.accentColor.opacity(0.25) : Color.primary.opacity(hover ? 0.16 : 0.07)))
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(recording ? Color.accentColor : Color.primary.opacity(hover ? 0.3 : 0.15)))
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .modifier(Hoverable(hover: $hover))
        .help(note ?? "")
        .popover(isPresented: $recording, arrowEdge: .bottom) {
            ShortcutField(action: current?.action == "key" ? current! : .key("a"), autoStart: true) { a in
                set(a)
                recording = false
            }
            .padding(8)
        }
    }

    private func item(_ c: ActionChoice, _ act: @escaping () -> Void) -> some View {
        Button(action: act) { Label(c.title, systemImage: selected == c.id ? "checkmark" : c.icon) }
    }
}

/// Hover highlight + pointing-hand cursor for clickable rows.
struct Hoverable: ViewModifier {
    @Binding var hover: Bool
    func body(content: Content) -> some View {
        content.onHover { inside in
            hover = inside
            if inside { NSCursor.pointingHand.push() } else { NSCursor.pop() }
        }
    }
}

struct ActionSummary: View {
    @EnvironmentObject var store: Store
    let name: String
    let profile: String
    let hold: Bool               // long-press function (marked with a timer icon)
    var double = false           // double-click function (marked with "2")
    var compact = false          // narrow column: "—" instead of "Assign…"

    var body: some View {
        let own = profile.isEmpty ? store.config.buttons[name] : store.config.apps[profile]?.buttons[name]
        let effective = own ?? store.config.buttons[name]
        let a = effective ?? .fn("none")
        let c = choice(for: a.action)
        HStack(spacing: 3) {
            if hold { Image(systemName: "timer").font(.caption2).foregroundStyle(holdColor).help("press and hold") }
            if double { Image(systemName: "2.circle").font(.caption2).foregroundStyle(doubleColor).help("double-click") }
            if a.action != "none" { Image(systemName: c.icon).font(.caption).frame(width: 14) }
            if a.action == "none" {
                // no ViewThatFits here: measuring dozens of pills put the window into a constant re-layout loop
                Text(compact ? "—" : "Assign…").font(.caption).lineLimit(1)
            } else {
                Text(a.action == "key" ? shortcutText(a) : c.title).font(.caption).lineLimit(1).truncationMode(.tail)
            }
            if !profile.isEmpty && own == nil {
                Image(systemName: "arrow.uturn.backward").font(.caption2).foregroundStyle(.tertiary).help("Same as All apps")
            }
        }
        .foregroundStyle(a.action == "none" ? .secondary : .primary)
    }
}

/// Picker (with icons) + shortcut recorder for one button name.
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
            VStack(spacing: 10) {
                OptionRow(title: "Dominant axis only", icon: "scope", note: "only the strongest of the six axes moves the view") {
                    Toggle("", isOn: store.binding(\.dominant)).toggleStyle(.switch).labelsHidden()
                }
                Divider()
                OptionRow(title: "Swap zoom direction", icon: "arrow.up.and.down.and.arrow.left.and.right",
                          note: "forward/back ↔ up/down: the other push of the cap zooms") {
                    Toggle("", isOn: store.binding(\.zoomUpDown)).toggleStyle(.switch).labelsHidden()
                }
                Divider()
                OptionRow(title: "Reset axes", icon: "arrow.counterclockwise", note: "all speeds back to 1.0, nothing inverted") {
                    Button("Reset") {
                        store.update { $0.scale = Array(repeating: 1, count: 6); $0.invert = Array(repeating: false, count: 6) }
                    }
                }
            }
            .panel()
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
        .panel()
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
                .frame(width: 48, height: 36)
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
    // single colour: follows the text colour, so it works in light and dark mode
    private static let blue = Color.primary
    private static let dark = Color.primary.opacity(0.35)

    var body: some View {
        Canvas { ctx, size in
            // the 100 × 74 design sits in a 120 × 94 box, so arrow heads near the edge are never clipped
            let s = min(size.width / 120, size.height / 94)
            ctx.translateBy(x: (size.width - 120 * s) / 2, y: (size.height - 94 * s) / 2)
            ctx.scaleBy(x: s, y: s)
            ctx.translateBy(x: 10, y: 10)
            func pt(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x, y: y) }

            // arrows behind the cap
            switch motion {
            case .panY: arrow(&ctx, from: pt(72, 16), to: pt(88, 6), width: 9)
            default: break
            }

            // the cap (drawn at 80 % around its centre, so the arrows read clearly at small sizes)
            ctx.drawLayer { c in
                c.translateBy(x: 50, y: 40)
                c.scaleBy(x: 0.8, y: 0.8)
                c.translateBy(x: -50, y: -40)
                // the cap itself shows the tilt: rocked sideways (Ry) or pitched toward you (Rx)
                if motion == .tiltY {
                    c.translateBy(x: 50, y: 56); c.rotate(by: .degrees(-14)); c.translateBy(x: -50, y: -56)
                }
                let pitched = motion == .tiltX
                let line = Color.primary.opacity(0.95)
                var body = Path()
                body.move(to: pt(28, 24))
                body.addQuadCurve(to: pt(24, 52), control: pt(35, 38))
                body.addQuadCurve(to: pt(76, 52), control: pt(50, 65))
                body.addQuadCurve(to: pt(72, 24), control: pt(65, 38))
                body.closeSubpath()
                c.stroke(body, with: .color(line), lineWidth: 3.2)
                // pitched toward the viewer: more of the top surface is visible
                let top = Path(ellipseIn: pitched ? CGRect(x: 28, y: 13, width: 44, height: 20) : CGRect(x: 28, y: 19, width: 44, height: 10))
                c.stroke(top, with: .color(line), lineWidth: 3.2)
                var groove = Path()
                groove.move(to: pt(44, 32))
                groove.addQuadCurve(to: pt(44, 49), control: pt(42.5, 40.5))
                c.stroke(groove, with: .color(line), lineWidth: 2)
            }
            // arrows in front of the cap
            switch motion {
            case .panX:
                arrow(&ctx, from: pt(26, 38), to: pt(3, 38), width: 14)
                arrow(&ctx, from: pt(74, 38), to: pt(97, 38), width: 14)
            case .zoom:
                arrow(&ctx, from: pt(50, 11), to: pt(50, -8), width: 14)
                arrow(&ctx, from: pt(50, 64), to: pt(50, 82), width: 14)
            case .panY:
                arrow(&ctx, from: pt(38, 52), to: pt(18, 68), width: 14)
            case .tiltX:
                curved(&ctx, from: pt(84, 2), ctrl: pt(110, 32), to: pt(84, 64), width: 11, head: true, both: true)   // ")" beside the cap: rocks front ↔ back
            case .tiltY:
                curved(&ctx, from: pt(12, 26), ctrl: pt(50, -22), to: pt(88, 26), width: 11, head: true, both: true)
            case .twist:
                curved(&ctx, from: pt(92, 34), ctrl: pt(92, 74), to: pt(40, 70), width: 11, head: true, both: true)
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
