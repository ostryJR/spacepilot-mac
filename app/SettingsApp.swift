// SpacePilot Settings: menu bar app for spp-daemon (Phase 4).
// Edits ~/Library/Application Support/spp/config.json (shared Config type from daemon/Model.swift), tells the daemon
// to reload (SIGHUP), and shows live status from status.json written by the daemon.

import AppKit
import ServiceManagement
import SwiftUI

private let statusPath = NSHomeDirectory() + "/Library/Application Support/spp/status.json"

struct DaemonStatus: Decodable {
    var pid: Int32
    var updated: Double
    var device: Bool
    var permission: Bool
    var frontApp: String
    var clients: [String]
    var speed: Double
    var lockRotation: Bool
    var lockTranslation: Bool
    var dominant: Bool
    var paused: Bool
    var alive: Bool { Date().timeIntervalSince1970 - updated < 6 }
}

@MainActor
final class Store: ObservableObject {
    @Published var config = Config.load(Config.defaultPath).0
    @Published var status: DaemonStatus?
    @Published var loginItem = SMAppService.mainApp.status == .enabled
    private var pendingSave: DispatchWorkItem?
    private var timer: Timer?

    init() {
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.poll() }
        }
        poll()
    }

    /// Picks up status and changes the daemon made itself (e.g. speed via the +/− keys).
    func poll() {
        if let d = FileManager.default.contents(atPath: statusPath) {
            status = try? JSONDecoder().decode(DaemonStatus.self, from: d)
        }
        if pendingSave == nil {
            let disk = Config.load(Config.defaultPath).0
            if disk != config { config = disk }
        }
    }

    func update(_ change: (inout Config) -> Void) {
        change(&config)
        pendingSave?.cancel()
        let w = DispatchWorkItem { [weak self] in
            guard let self else { return }
            _ = self.config.save(Config.defaultPath)
            if let s = self.status, s.alive { kill(s.pid, SIGHUP) }
            self.pendingSave = nil
        }
        pendingSave = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: w)
    }

    func binding<T>(_ kp: WritableKeyPath<Config, T>) -> Binding<T> {
        Binding(get: { self.config[keyPath: kp] }, set: { v in self.update { $0[keyPath: kp] = v } })
    }

    func setLoginItem(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch { NSLog("login item: \(error)") }
        loginItem = SMAppService.mainApp.status == .enabled
    }
}

/// Owns the settings window. It's an AppKit window (not a SwiftUI `Window` scene) so it can be shown from
/// anywhere: the menu, a relaunch, or the SpacePilot's Menu key. The daemon "opens" the app, and if it's already
/// running macOS sends a reopen event.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    static private(set) var shared: AppDelegate!
    let store = Store()
    private var window: NSWindow?
    private var launchedAsLoginItem = false

    override init() {
        super.init()
        AppDelegate.shared = self
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        let ev = NSAppleEventManager.shared().currentAppleEvent
        launchedAsLoginItem = ev?.eventID == AEEventID(kAEOpenApplication)
            && ev?.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == OSType(keyAELaunchedAsLogInItem)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if !launchedAsLoginItem { showSettings() }   // opened by the Menu key or by hand
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSettings()                               // Menu key pressed again while running
        return false
    }

    func showSettings() {
        if window == nil {
            let w = NSWindow(contentViewController: NSHostingController(
                rootView: SettingsView().environmentObject(store).frame(minWidth: 620, minHeight: 520)))
            w.title = "SpacePilot Settings"
            w.isReleasedWhenClosed = false
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

@main
struct SpacePilotSettingsApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        MenuBarExtra {
            MenuContent().environmentObject(delegate.store)
        } label: {
            Image(systemName: "cube.transparent")
        }
        .menuBarExtraStyle(.window)
    }
}

// MARK: - menu bar popover

struct MenuContent: View {
    @EnvironmentObject var store: Store

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            StatusLines()
            Divider()
            HStack {
                Text("Speed")
                Slider(value: store.binding(\.speed), in: 0.05...2)
                Text(String(format: "%.2f", store.config.speed)).monospacedDigit().frame(width: 36)
            }
            Toggle("Rotation", isOn: Binding(get: { !store.config.lockRotation }, set: { v in store.update { $0.lockRotation = !v } }))
            Toggle("Pan / Zoom", isOn: Binding(get: { !store.config.lockTranslation }, set: { v in store.update { $0.lockTranslation = !v } }))
            Toggle("Dominant axis", isOn: store.binding(\.dominant))
            Toggle("Pause driver", isOn: store.binding(\.paused))
            Divider()
            HStack {
                Button("Settings…") { AppDelegate.shared.showSettings() }
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
            }
        }
        .toggleStyle(.switch)
        .padding(14)
        .frame(width: 300)
    }
}

struct StatusLines: View {
    @EnvironmentObject var store: Store
    var body: some View {
        let s = store.status
        VStack(alignment: .leading, spacing: 3) {
            Label(s?.alive == true ? "Driver running" : "Driver not running", systemImage: "circle.fill")
                .foregroundStyle(s?.alive == true ? .green : .red)
            Label(s?.device == true ? "SpacePilot Pro connected" : "SpacePilot Pro not connected", systemImage: "cube")
            if s?.alive == true && s?.permission == false {
                Label("Keystrokes need Accessibility permission", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            }
            if let c = s?.clients, !c.isEmpty {
                Label("Apps: " + c.joined(separator: ", "), systemImage: "app.connected.to.app.below.fill").lineLimit(2)
            }
        }
        .font(.callout)
    }
}

// MARK: - settings window

struct SettingsView: View {
    var body: some View {
        TabView {
            GeneralTab().tabItem { Label("General", systemImage: "gearshape") }
            AxesTab().tabItem { Label("Axes", systemImage: "move.3d") }
            ButtonsTab().tabItem { Label("Buttons", systemImage: "keyboard") }
        }
        .padding()
    }
}

struct GeneralTab: View {
    @EnvironmentObject var store: Store
    var body: some View {
        Form {
            Section("Status") { StatusLines() }
            Section("Motion") {
                LabeledContent("Speed") {
                    Slider(value: store.binding(\.speed), in: 0.05...2)
                    Text(String(format: "%.2f", store.config.speed)).monospacedDigit().frame(width: 40)
                }
                LabeledContent("Deadzone") {
                    Slider(value: Binding(get: { Double(store.config.deadzone) }, set: { v in store.update { $0.deadzone = Int(v) } }),
                           in: 0...100, step: 1)
                    Text("\(store.config.deadzone)").monospacedDigit().frame(width: 40)
                }
                LabeledContent("Update rate") {
                    Picker("", selection: store.binding(\.outputHz)) {
                        Text("Device (~31 Hz)").tag(0.0)
                        Text("60 Hz").tag(60.0)
                        Text("90 Hz").tag(90.0)
                        Text("120 Hz").tag(120.0)
                    }.labelsHidden()
                }
                Toggle("Rotation enabled", isOn: Binding(get: { !store.config.lockRotation }, set: { v in store.update { $0.lockRotation = !v } }))
                Toggle("Pan / Zoom enabled", isOn: Binding(get: { !store.config.lockTranslation }, set: { v in store.update { $0.lockTranslation = !v } }))
                Toggle("Dominant axis only", isOn: store.binding(\.dominant))
                Toggle("Pause driver", isOn: store.binding(\.paused))
            }
            Section("App") {
                Toggle("Open SpacePilot Settings at login", isOn: Binding(get: { store.loginItem }, set: { store.setLoginItem($0) }))
                Text("Settings are saved immediately to ~/Library/Application Support/spp/config.json.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

struct AxesTab: View {
    @EnvironmentObject var store: Store
    private let names = ["Pan left/right (X)", "Pan forward/back (Y)", "Zoom / push-pull (Z)",
                         "Tilt forward/back (Rx)", "Tilt left/right (Ry)", "Twist (Rz)"]
    var body: some View {
        Form {
            Section("Per axis") {
                ForEach(0..<6, id: \.self) { i in
                    LabeledContent(names[i]) {
                        Slider(value: Binding(get: { store.config.scale[i] }, set: { v in store.update { $0.scale[i] = v } }), in: 0...3)
                        Text(String(format: "%.2f", store.config.scale[i])).monospacedDigit().frame(width: 40)
                        Toggle("Invert", isOn: Binding(get: { store.config.invert[i] }, set: { v in store.update { $0.invert[i] = v } }))
                            .toggleStyle(.checkbox)
                    }
                }
            }
            Button("Reset axes") { store.update { $0.scale = Array(repeating: 1, count: 6); $0.invert = Array(repeating: false, count: 6) } }
        }
        .formStyle(.grouped)
    }
}

// MARK: - buttons

private let buttonGroups: [(String, [(String, String)])] = [
    ("Standard", [("Menu", ""), ("Fit", "")]),
    ("Views (short press / hold)", [("Top", "T"), ("Bottom", "hold T"), ("Front", "F"), ("Back", "hold F"),
                                    ("Right", "R"), ("Left", "hold R"), ("ISO1", "ISO1"), ("ISO2", "hold ISO1"),
                                    ("Roll CW", "rotate key"), ("Roll CCW", "hold rotate key")]),
    ("Function keys (short press / hold)", [("1", ""), ("2", ""), ("3", ""), ("4", ""), ("5", ""),
                                            ("6", "hold 1"), ("7", "hold 2"), ("8", "hold 3"), ("9", "hold 4"), ("10", "hold 5")]),
    ("Keyboard modifiers", [("Esc", ""), ("Ctrl", ""), ("Alt", ""), ("Shift", "")]),
    ("Navigation settings", [("Dominant", "top"), ("Pan/Zoom", "middle"), ("Rotation", "bottom"), ("+", "speed"), ("−", "speed")]),
]

private let functionChoices: [(String, String)] = [
    ("none", "Nothing"), ("key", "Keystroke…"), ("speedUp", "Speed up"), ("speedDown", "Speed down"),
    ("speedReset", "Speed reset"), ("toggleRotation", "Toggle rotation"), ("toggleTranslation", "Toggle pan/zoom"),
    ("toggleDominant", "Toggle dominant"), ("openSettings", "Open these settings"),
]

struct ButtonsTab: View {
    @EnvironmentObject var store: Store
    @State private var profile = ""   // "" = all apps, else bundle ID

    var body: some View {
        VStack(alignment: .leading) {
            HStack {
                Picker("Profile", selection: $profile) {
                    Text("All apps").tag("")
                    ForEach(store.config.apps.keys.sorted(), id: \.self) { id in
                        Text(store.config.apps[id]?.name ?? id).tag(id)
                    }
                }
                .frame(maxWidth: 320)
                Menu("Add app") {
                    ForEach(runningApps(), id: \.0) { id, name in
                        Button(name) {
                            store.update { if $0.apps[id] == nil { $0.apps[id] = AppProfile(name: name, buttons: [:]) } }
                            profile = id
                        }
                    }
                }
                .frame(width: 100)
                if !profile.isEmpty {
                    Button("Remove profile", role: .destructive) {
                        let id = profile
                        profile = ""
                        store.update { $0.apps[id] = nil }
                    }
                }
            }
            Text(profile.isEmpty ? "Applies everywhere unless an app profile overrides it."
                                 : "Only for this app. \"Same as All apps\" inherits the global setting.")
                .font(.caption).foregroundStyle(.secondary)
            Form {
                ForEach(buttonGroups, id: \.0) { group in
                    Section(group.0) {
                        ForEach(group.1, id: \.0) { name, hint in
                            ButtonRow(name: name, hint: hint, profile: profile)
                        }
                    }
                }
            }
            .formStyle(.grouped)
        }
    }

    private func runningApps() -> [(String, String)] {
        NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0.bundleIdentifier != nil }
            .map { ($0.bundleIdentifier!, $0.localizedName ?? $0.bundleIdentifier!) }
            .sorted { $0.1 < $1.1 }
    }
}

struct ButtonRow: View {
    @EnvironmentObject var store: Store
    let name: String
    let hint: String
    let profile: String

    private var current: ButtonAction? {
        profile.isEmpty ? store.config.buttons[name] : store.config.apps[profile]?.buttons[name]
    }

    private func set(_ a: ButtonAction?) {
        store.update { c in
            if profile.isEmpty {
                c.buttons[name] = a ?? .fn("none")
            } else {
                c.apps[profile]?.buttons[name] = a
            }
        }
    }

    var body: some View {
        LabeledContent {
            HStack {
                Picker("", selection: Binding(get: { current?.action ?? (profile.isEmpty ? "none" : "inherit") }, set: { v in
                    switch v {
                    case "inherit": set(nil)
                    case "key": set(.key(current?.key ?? "a", current?.modifiers))
                    default: set(.fn(v))
                    }
                })) {
                    if !profile.isEmpty { Text("Same as All apps").tag("inherit") }
                    ForEach(functionChoices, id: \.0) { Text($0.1).tag($0.0) }
                }
                .labelsHidden()
                .frame(width: 180)
                if current?.action == "key" {
                    ShortcutField(action: current!) { set($0) }
                }
            }
        } label: {
            VStack(alignment: .leading) {
                Text(name)
                if !hint.isEmpty { Text(hint).font(.caption).foregroundStyle(.secondary) }
            }
        }
    }
}

/// Click, then press a key combination (or a single modifier key) to record it.
struct ShortcutField: View {
    let action: ButtonAction
    let onChange: (ButtonAction) -> Void
    @State private var recording = false
    @State private var monitor: Any?
    @State private var lastModifier: String?

    var body: some View {
        Button(recording ? "Press keys…" : display(action)) { recording ? stop() : start() }
            .frame(minWidth: 140)
            .onDisappear { stop() }
    }

    private func display(_ a: ButtonAction) -> String {
        let symbols: [String: String] = ["control": "⌃", "option": "⌥", "shift": "⇧", "command": "⌘",
                                         "ctrl": "⌃", "alt": "⌥", "cmd": "⌘"]
        let mods = (a.modifiers ?? []).map { symbols[$0.lowercased()] ?? $0 }.joined()
        return mods + (a.key ?? "?").uppercased()
    }

    private func start() {
        recording = true
        lastModifier = nil
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { e in
            if e.type == .keyDown {
                guard let k = keyNames[CGKeyCode(e.keyCode)] else { return nil }
                var mods: [String] = []
                if e.modifierFlags.contains(.control) { mods.append("control") }
                if e.modifierFlags.contains(.option) { mods.append("option") }
                if e.modifierFlags.contains(.shift) { mods.append("shift") }
                if e.modifierFlags.contains(.command) { mods.append("command") }
                onChange(.key(k, mods.isEmpty ? nil : mods))
                stop()
            } else {
                // a modifier pressed and released on its own records that modifier key
                let k = keyNames[CGKeyCode(e.keyCode)]
                let down = !e.modifierFlags.intersection([.control, .option, .shift, .command]).isEmpty
                if down { lastModifier = k } else if let m = lastModifier, m == k {
                    onChange(.key(m))
                    stop()
                }
            }
            return nil
        }
    }

    private func stop() {
        recording = false
        if let m = monitor { NSEvent.removeMonitor(m) }
        monitor = nil
    }
}
