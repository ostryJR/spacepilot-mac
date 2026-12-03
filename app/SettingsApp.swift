// SpacePilot Settings: menu bar app for spp-daemon (Phase 4).
// Edits ~/Library/Application Support/spp/config.json (shared Config type from daemon/Model.swift), tells the daemon
// to reload (SIGHUP), and shows live status from status.json written by the daemon.

import AppKit
import ServiceManagement
import SwiftUI

private let statusPath = NSHomeDirectory() + "/Library/Application Support/spp/status.json"

struct DaemonStatus: Decodable, Equatable {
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
    var build: String?          // build of the app the daemon runs from ("" for a development binary)
    var alive = false           // set by Store.poll from `updated` (not in the file)

    enum CodingKeys: String, CodingKey {
        case pid, updated, device, permission, frontApp, clients, speed, lockRotation, lockTranslation, dominant, paused, build
    }
}

@MainActor
final class Store: ObservableObject {
    @Published var config = Config.load(Config.defaultPath).0
    @Published var status: DaemonStatus?
    @Published var loginItem = SMAppService.mainApp.status == .enabled
    @Published var setup = SetupState()
    private var restartedForUpdate = false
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
        // Publish only real changes: every publish re-renders the open tab (the Buttons tab has ~40 controls), and the
        // daemon rewrites its timestamp every second.
        var new: DaemonStatus?
        if let d = FileManager.default.contents(atPath: statusPath), var s = try? JSONDecoder().decode(DaemonStatus.self, from: d) {
            s.alive = Date().timeIntervalSince1970 - s.updated < 6
            s.updated = 0
            new = s
        }
        if new != status { status = new }
        if pendingSave == nil {
            let disk = Config.load(Config.defaultPath).0
            if disk != config { config = disk }
        }
        pollCount += 1
        if pollCount % 5 == 1 { refreshSetup() }   // asks smd and compares the framework: not every second
        // The app was replaced by a newer build while the old driver kept running: restart it from the new app.
        if !restartedForUpdate, setup.location == .applications, setup.agent == .enabled,
           let s = status, s.alive, let b = s.build, !b.isEmpty, b != Install.appBuild {
            restartedForUpdate = true
            Install.restartDriver()
        }
    }

    private var pollCount = 0

    func refreshSetup() {
        let s = SetupState()
        if s != setup { setup = s }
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
        let args = CommandLine.arguments
        if args.contains("--unregister") { print(Install.unregisterAll()); exit(0) }   // for uninstall.sh
        if args.contains("--setup-status") { print(Install.describe()); exit(0) }   // developer aids
        if !args.contains("--snapshot") && !args.contains("--start-driver") {
            Task { @MainActor in await Install.reRegisterIfNewCopy() }   // after an update
        }
        if args.contains("--start-driver") {
            Task { @MainActor in print(await Install.startDriver() ?? "driver: \(Install.agent.status.text)"); exit(0) }
            return
        }
        if let i = CommandLine.arguments.firstIndex(of: "--snapshot"), i + 1 < CommandLine.arguments.count {
            snapshot(to: CommandLine.arguments[i + 1])   // developer aid: render each tab to PNG, then quit
            return
        }
        if !launchedAsLoginItem { showSettings() }   // opened by the Menu key or by hand
    }

    private func snapshot(to dir: String) {
        let tabs: [(String, AnyView)] = ["general", "axes", "buttons", "about"].map { ($0, AnyView(SettingsView(tab: $0))) }
            + [("menu", AnyView(MenuContent().padding()))]
        for (name, view) in tabs {
            let size = name == "menu" ? NSSize(width: 300, height: 330) : NSSize(width: 1000, height: 700)
            let host = NSHostingView(rootView: view.environmentObject(store).frame(width: size.width, height: size.height)
                .background(Color(nsColor: .windowBackgroundColor)))
            let w = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false)
            w.contentView = host
            w.layoutIfNeeded()
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.4))
            guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { continue }
            host.cacheDisplay(in: host.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(dir)/\(name).png"))
        }
        NSApp.terminate(nil)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSettings()                               // Menu key pressed again while running
        return false
    }

    func showSettings() {
        closeMenuBarPanel()
        if window == nil {
            let size = NSSize(width: 1000, height: 700)
            let host = NSHostingController(rootView: SettingsView().environmentObject(store).frame(minWidth: size.width, minHeight: size.height))
            let w = NSWindow(contentViewController: host)
            w.title = "SpacePilot Settings"
            w.isReleasedWhenClosed = false
            w.setContentSize(size)          // final size first, so centring uses it (was: centred while still small)
            window = w
        }
        if let w = window, !w.isVisible { place(w) }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    /// Centres the window on the screen with the mouse pointer, kept inside the visible area.
    private func place(_ w: NSWindow) {
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) ?? NSScreen.main else { return }
        let vis = screen.visibleFrame
        var f = w.frame
        f.size.width = min(f.width, vis.width)
        f.size.height = min(f.height, vis.height)
        f.origin.x = vis.midX - f.width / 2
        f.origin.y = vis.midY - f.height / 2
        w.setFrame(f, display: false)
    }

    /// Closes the MenuBarExtra popover (it doesn't close by itself when we open another window).
    func closeMenuBarPanel() {
        for w in NSApp.windows where w.className.contains("MenuBarExtra") && w.isVisible { w.orderOut(nil) }
    }
}

@main
struct SpacePilotSettingsApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        MenuBarExtra {
            MenuContent().environmentObject(delegate.store)
        } label: {
            Image(systemName: appSymbol)
        }
        .menuBarExtraStyle(.window)
    }
}

/// The app's one symbol: menu bar icon and About tab.
let appSymbol = "cube.transparent"

/// Inset of every tab's content inside the tab box (matches the grouped Form of the General tab).
let tabInset: CGFloat = 20

// MARK: - menu bar popover

struct MenuContent: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            StatusLines()
            Divider()
            HStack {
                Image(systemName: "speedometer")
                Slider(value: store.binding(\.speed), in: Config.minSpeed...Config.maxSpeed)
                Text(String(format: "%.2f", store.config.speed)).monospacedDigit().frame(width: 36)
            }
            MenuSwitch(title: "Rotation", icon: "arrow.triangle.2.circlepath",
                       isOn: Binding(get: { !store.config.lockRotation }, set: { v in store.update { $0.lockRotation = !v } }))
            MenuSwitch(title: "Pan / Zoom", icon: "move.3d",
                       isOn: Binding(get: { !store.config.lockTranslation }, set: { v in store.update { $0.lockTranslation = !v } }))
            MenuSwitch(title: "Dominant axis", icon: "scope", isOn: store.binding(\.dominant))
            MenuSwitch(title: "Pause driver", icon: "pause.circle", isOn: store.binding(\.paused))
            Divider()
            HStack {
                Button { dismiss(); AppDelegate.shared.showSettings() } label: { Label("Settings…", systemImage: "gearshape") }
                Spacer()
                Button { NSApp.terminate(nil) } label: { Label("Quit", systemImage: "power") }
            }
        }
        .toggleStyle(.switch)
        .padding(14)
        .frame(width: 300)
    }
}

/// Icon + title on the left, switch on the right (keeps the popover's switches in one column).
struct MenuSwitch: View {
    let title: String
    let icon: String
    @Binding var isOn: Bool
    var body: some View {
        HStack {
            Label(title, systemImage: icon)
            Spacer()
            Toggle("", isOn: $isOn).labelsHidden().toggleStyle(.switch).controlSize(.small)
        }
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

struct AboutTab: View {
    private func info(_ key: String) -> String { Bundle.main.infoDictionary?[key] as? String ?? "?" }
    private var version: String { "\(info("CFBundleShortVersionString")) (\(info("CFBundleVersion")))" }


    var body: some View {
        ScrollView { content }
    }

    private var content: some View {
        VStack(spacing: 10) {
            Image(systemName: appSymbol).font(.system(size: 40, weight: .light)).foregroundStyle(.tint)
            Text("SpacePilot Settings").font(.title2.weight(.semibold))
            Text("spacepilot-mac · version \(info("CFBundleShortVersionString")) · build \(info("CFBundleVersion")) · built \(info("SPPBuildDate")) from git commit #\(info("SPPGitCommit"))")
                .foregroundStyle(.secondary).textSelection(.enabled)
            Label("An open-source, user-space driver that makes the discontinued 3Dconnexion SpacePilot Pro work on Apple Silicon Macs.",
                  systemImage: "info.circle.fill")
                .fixedSize(horizontal: false, vertical: true)
                .labelStyle(AlignedIconLabel())
                .panel()
                .frame(maxWidth: 480)

            Label {
                Text("Unofficial. ").bold()
                    + Text("Not affiliated with, endorsed by, or supported by 3Dconnexion or Logitech. "
                           + "3Dconnexion, SpacePilot and 3DxWare are trademarks of their respective owners. Contains no 3Dconnexion code.")
            } icon: { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
            .fixedSize(horizontal: false, vertical: true)
            .labelStyle(AlignedIconLabel())
            .panel()
            .frame(maxWidth: 480)

            VStack(alignment: .leading, spacing: 8) {
                Text("Credits").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Label("Mikolaj Ostrowski", systemImage: "person.fill")
                Label { Link("github.com/ostryJR/spacepilot-mac", destination: URL(string: "https://github.com/ostryJR/spacepilot-mac")!) }
                    icon: { Image(systemName: "chevron.left.forwardslash.chevron.right") }
                Label { Link("mikolaj.p.ostrowski@gmail.com", destination: URL(string: "mailto:mikolaj.p.ostrowski@gmail.com")!) }
                    icon: { Image(systemName: "envelope.fill") }
                Label("Created with Claude (Anthropic)", systemImage: "sparkles")
            }
            .labelStyle(AlignedIconLabel())
            .panel()
            .frame(maxWidth: 480)

            Text("Licensed under the GNU General Public License v3.0 or later.").font(.caption).foregroundStyle(.secondary)
        }
        .padding(.top, 4)
        .frame(maxWidth: .infinity)
    }
}

struct SettingsView: View {
    @State var tab = "general"
    var body: some View {
        TabView(selection: $tab) {
            GeneralTab().tabItem { Label("General", systemImage: "gearshape") }.tag("general")
            AxesTab().padding(tabInset).tabItem { Label("Axes", systemImage: "move.3d") }.tag("axes")
            ButtonsTab().padding(tabInset).tabItem { Label("Buttons", systemImage: "keyboard") }.tag("buttons")
            AboutTab().padding(tabInset).tabItem { Label("About", systemImage: "info.circle") }.tag("about")
        }
        .padding()
    }
}

struct GeneralTab: View {
    @EnvironmentObject var store: Store
    var body: some View {
        Form {
            if !store.setup.done(running: store.status?.alive == true, permission: store.status?.permission == true) {
                SetupSection()
            }
            Section { StatusLines() } header: { Label("Status", systemImage: "info.circle") }
            Section {
                LabeledContent {
                    Image(systemName: "tortoise").foregroundStyle(.secondary)
                    Slider(value: store.binding(\.speed), in: Config.minSpeed...Config.maxSpeed)
                    Image(systemName: "hare").foregroundStyle(.secondary)
                    Text(String(format: "%.2f", store.config.speed)).monospacedDigit().frame(width: 40)
                } label: { Label("Speed", systemImage: "speedometer") }
                LabeledContent {
                    Slider(value: Binding(get: { Double(store.config.deadzone) }, set: { v in store.update { $0.deadzone = Int(v) } }),
                           in: 0...100, step: 1)
                    Text("\(store.config.deadzone)").monospacedDigit().frame(width: 40)
                } label: { Label("Deadzone", systemImage: "circle.dotted") }
                LabeledContent {
                    Picker("", selection: store.binding(\.outputHz)) {
                        Text("Device (~31 Hz)").tag(0.0)
                        Text("60 Hz").tag(60.0)
                        Text("90 Hz").tag(90.0)
                        Text("120 Hz").tag(120.0)
                    }.labelsHidden()
                } label: { Label("Update rate", systemImage: "waveform.path") }
                LabeledContent {
                    Image(systemName: "sun.min").foregroundStyle(.secondary)
                    Slider(value: Binding(get: { Double(store.config.lcdBrightness) }, set: { v in store.update { $0.lcdBrightness = Int(v) } }),
                           in: 0...100, step: 5)
                    Image(systemName: "sun.max").foregroundStyle(.secondary)
                    Text("\(store.config.lcdBrightness)%").monospacedDigit().frame(width: 40)
                } label: { Label("LCD brightness", systemImage: "sun.max") }
                Picker(selection: store.binding(\.lcdScreenSaver)) {
                    Text("Off").tag(0)
                    Text("after 1 min").tag(1)
                    Text("after 5 min").tag(5)
                    Text("after 10 min").tag(10)
                    Text("after 30 min").tag(30)
                } label: { Label("Turn LCD off when idle", systemImage: "moon.zzz") }
                Toggle(isOn: store.binding(\.puckLight)) { Label("Puck light (blue ring)", systemImage: "lightbulb") }
                Toggle(isOn: Binding(get: { !store.config.lockRotation }, set: { v in store.update { $0.lockRotation = !v } })) { Label("Rotation enabled", systemImage: "arrow.triangle.2.circlepath") }
                Toggle(isOn: Binding(get: { !store.config.lockTranslation }, set: { v in store.update { $0.lockTranslation = !v } })) { Label("Pan / Zoom enabled", systemImage: "move.3d") }
                Toggle(isOn: store.binding(\.dominant)) { Label("Dominant axis only", systemImage: "scope") }
                Toggle(isOn: store.binding(\.paused)) { Label("Pause driver", systemImage: "pause.circle") }
            } header: { Label("Motion", systemImage: "move.3d") }
            Section {
                Toggle(isOn: Binding(get: { store.loginItem }, set: { store.setLoginItem($0) })) { Label("Open SpacePilot Settings at login", systemImage: "power.circle") }
                UninstallButton()
                Text("Settings are saved immediately to ~/Library/Application Support/spp/config.json.")
                    .font(.caption).foregroundStyle(.secondary)
            } header: { Label("App", systemImage: "app") }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)   // the Form's own background showed as a lighter band under the tabs
    }
}

// MARK: - shortcut recorder

/// Click, then press a key combination (or a single modifier key) to record it.
struct ShortcutField: View {
    let action: ButtonAction
    var autoStart = false            // start listening as soon as it appears (keystroke pop-up)
    let onChange: (ButtonAction) -> Void
    @State private var recording = false
    @State private var monitor: Any?
    @State private var lastModifier: String?

    var body: some View {
        Button(recording ? "Press keys…" : display(action)) { recording ? stop() : start() }
            .frame(minWidth: 140)
            .onAppear { if autoStart { start() } }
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
