// SpacePilot Settings: first-run setup, updates and uninstall of the driver shipped inside this app (Phase 7).
//
// The app carries everything:
//   Contents/MacOS/spp-daemon                                 the driver
//   Contents/Library/LaunchAgents/io.github.ostryjr.spp-daemon.plist   registered with SMAppService.agent
//   Contents/Resources/3DconnexionClient.framework            copied to /Library/Frameworks (admin password)
// Only the copy in an Applications folder sets things up; a copy run from the .dmg or the build folder only shows why.

import AppKit
import ServiceManagement
import SwiftUI

enum Install {
    static let agentLabel = "io.github.ostryjr.spp-daemon"
    static let agentPlistName = agentLabel + ".plist"
    static let frameworkPath = "/Library/Frameworks/3DconnexionClient.framework"
    static let frameworkIDPrefix = "io.github.ostryjr.spacepilot-mac"
    static let frameworkBinary = "/Versions/A/3DconnexionClient"
    static var legacyPlist: String { NSHomeDirectory() + "/Library/LaunchAgents/" + agentPlistName }
    static var legacyBinary: String { NSHomeDirectory() + "/Library/Application Support/spp/bin/spp-daemon" }
    static var bundledFramework: String { Bundle.main.bundlePath + "/Contents/Resources/3DconnexionClient.framework" }
    static var agent: SMAppService { SMAppService.agent(plistName: agentPlistName) }
    static var appBuild: String { Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "" }
    private static var fm: FileManager { .default }

    // MARK: state

    enum Location: Equatable { case applications, translocated, elsewhere }
    static var location: Location {
        let p = Bundle.main.bundlePath
        if p.contains("/AppTranslocation/") || p.hasPrefix("/Volumes/") { return .translocated }
        if p.hasPrefix("/Applications/") || p.hasPrefix(NSHomeDirectory() + "/Applications/") { return .applications }
        return .elsewhere
    }

    enum Framework: Equatable { case missing, foreign, current, outdated }
    static var framework: Framework {
        guard fm.fileExists(atPath: frameworkPath) else { return .missing }
        let info = NSDictionary(contentsOfFile: frameworkPath + "/Resources/Info.plist")
        guard (info?["CFBundleIdentifier"] as? String)?.hasPrefix(frameworkIDPrefix) == true else { return .foreign }
        // Same bytes as the framework this app carries? (built ad-hoc signed without a timestamp, so it's reproducible)
        return fm.contentsEqual(atPath: frameworkPath + frameworkBinary, andPath: bundledFramework + frameworkBinary)
            ? .current : .outdated
    }

    /// The install.sh setup (LaunchAgent in ~/Library/LaunchAgents, daemon in Application Support).
    static var hasLegacyInstall: Bool { fm.fileExists(atPath: legacyPlist) || fm.fileExists(atPath: legacyBinary) }

    static let appBundleID = "io.github.ostryjr.spacepilot-settings"
    /// An older copy of this app in ~/Applications (where install.sh put it up to 1.1), while this one runs from
    /// /Applications. Left alone it could still open at login next to this one.
    static var oldAppCopy: String? {
        let old = NSHomeDirectory() + "/Applications/SpacePilot Settings.app"
        guard Bundle.main.bundlePath.hasPrefix("/Applications/"),
              URL(fileURLWithPath: old).standardizedFileURL != Bundle.main.bundleURL.standardizedFileURL,
              Bundle(path: old)?.bundleIdentifier == appBundleID else { return nil }
        return old
    }

    // MARK: actions

    @discardableResult
    static func run(_ tool: String, _ args: [String]) -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return -1 }
        p.waitUntilExit()
        return p.terminationStatus
    }

    /// Stops and removes the install.sh daemon. Both would use the same launchd label and fight over the device.
    static func removeLegacyInstall() {
        if fm.fileExists(atPath: legacyPlist) {
            run("/bin/launchctl", ["bootout", "gui/\(getuid())/\(agentLabel)"])
            try? fm.removeItem(atPath: legacyPlist)
        }
        try? fm.removeItem(atPath: legacyBinary)
    }

    /// Registers (or re-registers) the driver with launchd. Returns an error text or nil.
    /// Right after the install.sh agent (same label) is removed, macOS's background-task database keeps its old record
    /// for up to about a minute and refuses the new one ("Operation not permitted", log: "Job is not allowed to
    /// bootstrap"), so this retries for up to ~90 s.
    static func startDriver() async -> String? {
        if hasLegacyInstall { removeLegacyInstall() }
        var lastError = "unknown error"
        for attempt in 0..<18 {
            if attempt > 0 { try? await Task.sleep(for: .seconds(5)) }
            do {
                if agent.status == .enabled {                                   // re-register = restart from this copy
                    try? await agent.unregister()
                    try? await Task.sleep(for: .seconds(1))
                }
                try agent.register()
            } catch {
                if agent.status == .requiresApproval { return nil }        // the Setup step shows what to do
                lastError = error.localizedDescription
                continue
            }
            // Registering right after an update can still launch against the old copy's signature: launchd logs
            // "Launch Constraint Violation" and drops the job. So only count it once the driver really runs.
            for _ in 0..<12 {
                if driverRunning { UserDefaults.standard.set(thisCopy, forKey: registeredCopyKey); return nil }
                if agent.status == .requiresApproval { return nil }
                try? await Task.sleep(for: .milliseconds(500))
            }
            lastError = "it was registered but didn't start (macOS still had the previous version's signature)"
        }
        return "Couldn't start the driver: \(lastError)"
    }

    /// launchd reports the driver's job as running.
    static var driverRunning: Bool {
        let p = Process(), pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        p.arguments = ["print", "gui/\(getuid())/\(agentLabel)"]
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return false }
        let out = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        p.waitUntilExit()
        return out.contains("\tstate = running")
    }

    /// Restarts the running driver (after the app was replaced by a newer build).
    static func restartDriver() { run("/bin/launchctl", ["kickstart", "-k", "gui/\(getuid())/\(agentLabel)"]) }

    /// This copy of the app: its build and the bundle's file number (a replaced app is a new file).
    static var thisCopy: String {
        let inode = (try? fm.attributesOfItem(atPath: Bundle.main.bundlePath)[.systemFileNumber] as? Int) ?? 0
        return "\(appBuild)-\(inode)"
    }
    private static let registeredCopyKey = "driverRegisteredForCopy"

    /// After the app is replaced (an update), launchd still points at the old copy: it logs "Could not find and/or
    /// execute program … Contents/MacOS/spp-daemon", the job "needs LWCR update" and never starts. Re-registering from
    /// the new copy fixes that, so it's done once per copy, at launch.
    static func reRegisterIfNewCopy() async {
        guard location == .applications, !hasLegacyInstall, agent.status == .enabled,
              UserDefaults.standard.string(forKey: registeredCopyKey) != thisCopy else { return }
        _ = await startDriver()
    }

    /// Runs a shell script as root after the standard macOS password dialog. Returns an error text, or nil if it worked.
    static func runAsAdmin(_ script: String) -> String? {
        let escaped = script.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        var err: NSDictionary?
        NSAppleScript(source: "do shell script \"\(escaped)\" with administrator privileges")?.executeAndReturnError(&err)
        guard let err else { return nil }
        if (err[NSAppleScript.errorNumber] as? Int) == -128 { return "Cancelled." }
        return err[NSAppleScript.errorMessage] as? String ?? "Failed."
    }

    private static func quoted(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }

    /// Shell guard: stop if a framework that isn't ours (3DxWare's) is in place. Checked again as root, right before acting.
    private static let refuseForeign = """
        dst=\(quoted(frameworkPath)); \
        if [ -e "$dst" ] && ! /usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$dst/Resources/Info.plist" 2>/dev/null \
        | /usr/bin/grep -q '^\(frameworkIDPrefix)'; then echo 'The installed framework is not ours (3DxWare?).' >&2; exit 3; fi;
        """

    /// Copies the bundled framework to /Library/Frameworks, without the quarantine flag of a downloaded app.
    static func installFramework() -> String? {
        guard framework != .foreign else { return "3Dconnexion's framework is installed; remove 3DxWare first." }
        return runAsAdmin(refuseForeign + " /bin/rm -rf \"$dst\" && /usr/bin/ditto --noqtn \(quoted(bundledFramework)) \"$dst\"")
    }

    // MARK: Fusion add-in (views on the QuickView keys)

    static var addinPath: String { NSHomeDirectory() + "/Library/Application Support/Autodesk/Autodesk Fusion 360/API/AddIns/SpacePilot" }
    static var bundledAddin: String { Bundle.main.bundlePath + "/Contents/Resources/SpacePilot" }
    enum Addin: Equatable { case missing, current, outdated }
    static var addin: Addin {
        let file = "/SpacePilot.py"
        guard fm.fileExists(atPath: addinPath + file) else { return .missing }
        return fm.contentsEqual(atPath: addinPath + file, andPath: bundledAddin + file)
            && fm.contentsEqual(atPath: addinPath + "/SpacePilot.manifest", andPath: bundledAddin + "/SpacePilot.manifest")
            ? .current : .outdated
    }
    /// Copies the add-in into Fusion's add-ins folder (no password: it's in your Library). Fusion starts it at its next
    /// launch (the manifest says runOnStartup).
    static func installAddin() -> String? {
        do {
            try fm.createDirectory(atPath: (addinPath as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            if fm.fileExists(atPath: addinPath) { try fm.removeItem(atPath: addinPath) }
            try fm.copyItem(atPath: bundledAddin, toPath: addinPath)
            return nil
        } catch { return "Couldn't install the Fusion add-in: \(error.localizedDescription)" }
    }
    /// Only removes our add-in (checked by its manifest ID).
    static func removeAddin() {
        let manifest = (try? String(contentsOfFile: addinPath + "/SpacePilot.manifest", encoding: .utf8)) ?? ""
        if manifest.contains("6e2184e7-6de2-4196-9405-f6fb5c313027") { try? fm.removeItem(atPath: addinPath) }
    }

    static func removeFramework() -> String? {
        guard framework == .current || framework == .outdated else { return nil }
        return runAsAdmin(refuseForeign + " /bin/rm -rf \"$dst\"")
    }

    /// Quits the old ~/Applications copy (matched by path, never this app), moves it to the Bin, and points
    /// "Open at login" at this copy if it was on.
    static func removeOldAppCopy() -> String? {
        guard let old = oldAppCopy else { return nil }
        let oldURL = URL(fileURLWithPath: old).standardizedFileURL
        for app in NSRunningApplication.runningApplications(withBundleIdentifier: appBundleID)
        where app.bundleURL?.standardizedFileURL == oldURL && app != NSRunningApplication.current {
            app.terminate()
        }
        Thread.sleep(forTimeInterval: 0.5)
        do { try fm.trashItem(at: oldURL, resultingItemURL: nil) } catch {
            return "Couldn't move the old copy to the Bin: \(error.localizedDescription)"
        }
        if SMAppService.mainApp.status == .enabled {
            try? SMAppService.mainApp.unregister()
            try? SMAppService.mainApp.register()
        }
        return nil
    }

    /// `SpacePilotSettings --unregister` (used by uninstall.sh): takes the driver and this app's login item off
    /// macOS's lists. Only the app can do that; the framework and settings are left to the script.
    static func unregisterAll() -> String {
        var out: [String] = []
        do { try agent.unregister(); out.append("driver: unregistered") } catch {
            out.append(agent.status == .notRegistered ? "driver: not registered" : "driver: \(error.localizedDescription)")
        }
        if SMAppService.mainApp.status != .notRegistered {
            out.append((try? SMAppService.mainApp.unregister()) != nil ? "open at login: off" : "open at login: couldn't turn off")
        }
        return out.joined(separator: "\n")
    }

    /// Removes everything this app installed. Returns problems (empty = all removed).
    static func uninstall(deleteSettings: Bool) -> [String] {
        var problems: [String] = []
        if let e = removeFramework() { return ["Framework: \(e) Nothing was removed."] }
        removeLegacyInstall()
        removeAddin()
        do { try agent.unregister() } catch {
            if agent.status != .notRegistered { problems.append("Driver: \(error.localizedDescription)") }
        }
        try? SMAppService.mainApp.unregister()
        if deleteSettings {
            for p in ["/Library/Application Support/spp", "/Library/Logs/spp-daemon.log", "/Library/Logs/spp-framework.log"] {
                try? fm.removeItem(atPath: NSHomeDirectory() + p)
            }
        }
        return problems
    }

    /// One line per check, for `SpacePilotSettings --setup-status` (development and tests).
    static func describe() -> String {
        """
        app: \(Bundle.main.bundlePath) (build \(appBuild)), location: \(location)
        legacy install.sh setup: \(hasLegacyInstall)
        old app copy: \(oldAppCopy ?? "none")
        driver agent: \(agent.status.text)
        framework: \(framework)
        fusion add-in: \(addin)
        """
    }
}

extension SMAppService.Status {
    var text: String {
        switch self {
        case .notRegistered: "not registered"
        case .enabled: "enabled"
        case .requiresApproval: "waiting for approval in Login Items"
        case .notFound: "not found in the app"
        @unknown default: "unknown"
        }
    }
}

// MARK: - Setup panel (General tab)

/// Snapshot of every check, refreshed by the store's 1 s poll.
struct SetupState: Equatable {
    var location = Install.location
    var legacy = Install.hasLegacyInstall
    var oldCopy = Install.oldAppCopy
    var agent = Install.agent.status
    var framework = Install.framework
    var addin = Install.addin

    func done(running: Bool, permission: Bool) -> Bool {
        location == .applications && !legacy && oldCopy == nil && agent == .enabled && running && framework == .current && addin == .current && permission
    }
}

struct SetupSection: View {
    @EnvironmentObject var store: Store
    @State private var busy = false
    @State private var message: String?

    var body: some View {
        let s = store.setup
        let running = store.status?.alive == true
        Section {
            if s.location != .applications {
                step(.blocked, "Move the app to Applications",
                     s.location == .translocated
                        ? "Drag SpacePilot Settings from the disk image to the Applications folder, then open it from there."
                        : "This copy runs from \(Bundle.main.bundlePath). Only the copy in Applications sets up the driver.")
            } else if s.framework == .foreign {
                step(.blocked, "3Dconnexion's driver (3DxWare) is installed",
                     "Remove it with 3Dconnexion's own uninstaller (keep its .dmg to go back), then open this app again.")
            } else {
                if s.oldCopy != nil {
                    step(.todo, "Remove the old app copy",
                         "An older SpacePilot Settings is in your home folder's Applications. If it opens at login, turn that off "
                         + "in it first (General → Open at login). Then this quits it and moves it to the Bin.",
                         button: "Move to Bin") { act { Install.removeOldAppCopy() } }
                }
                driverStep(s, running: running)
                frameworkStep(s)
                addinStep(s)
                permissionStep(running: running)
                Label("In Autodesk Fusion: Preferences → General → SpaceMouse driver = Legacy, then restart Fusion.",
                      systemImage: "info.circle").font(.caption).foregroundStyle(.secondary)
            }
            if let message { Text(message).font(.caption).foregroundStyle(.orange) }
        } header: { Label("Setup", systemImage: "wrench.and.screwdriver") }
    }

    @ViewBuilder private func driverStep(_ s: SetupState, running: Bool) -> some View {
        if s.legacy {
            step(.todo, "Replace the older driver install",
                 "The driver installed by install.sh is replaced by the one inside this app.",
                 button: "Replace") { start() }
        } else {
            switch s.agent {
            case .enabled where running:
                step(.ok, "Driver running", "Starts automatically when you log in.")
            case .enabled:
                step(.todo, "Driver not running", "It's registered but hasn't reported in.", button: "Restart") { start() }
            case .requiresApproval:
                step(.todo, "Allow the driver in Login Items",
                     "System Settings → General → Login Items & Extensions → Allow in the Background: turn on spp-daemon.",
                     button: "Open Login Items") { SMAppService.openSystemSettingsLoginItems() }
            default:
                step(.todo, "Start the driver", "Runs in the background and starts at login.", button: "Start") { start() }
            }
        }
    }

    @ViewBuilder private func frameworkStep(_ s: SetupState) -> some View {
        switch s.framework {
        case .current:
            step(.ok, "Fusion support installed", "/Library/Frameworks/3DconnexionClient.framework")
        case .outdated:
            step(.todo, "Update Fusion support", "A newer version of the framework comes with this app. Asks for your password.",
                 button: "Update") { act { Install.installFramework() } }
        default:
            step(.todo, "Install Fusion support",
                 "Copies the 3DconnexionClient framework that Fusion loads to /Library/Frameworks. Asks for your password.",
                 button: "Install") { act { Install.installFramework() } }
        }
    }

    @ViewBuilder private func addinStep(_ s: SetupState) -> some View {
        switch s.addin {
        case .current:
            step(.ok, "Fusion views add-in installed",
                 "QuickView keys change Fusion's view. Fusion starts it at launch (Shift+S → Add-Ins shows it).")
        case .outdated:
            step(.todo, "Update the Fusion views add-in", "A newer version comes with this app. Restart Fusion afterwards.",
                 button: "Update") { act { Install.installAddin() } }
        case .missing:
            step(.todo, "Install the Fusion views add-in",
                 "Lets the QuickView keys (Top, Front, Right, ISO, roll) change Fusion's view. Restart Fusion afterwards.",
                 button: "Install") { act { Install.installAddin() } }
        }
    }

    @ViewBuilder private func permissionStep(running: Bool) -> some View {
        if !running {
            step(.waiting, "Keystroke permission", "Checked once the driver runs.")
        } else if store.status?.permission == true {
            step(.ok, "Keystroke permission granted", "Buttons can send keyboard shortcuts.")
        } else {
            step(.todo, "Allow keystrokes",
                 "System Settings → Privacy & Security → Accessibility: turn on spp-daemon. Needed for buttons that send shortcuts.",
                 button: "Open Accessibility") {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
            }
        }
    }

    private func start() {
        busy = true
        message = "Starting the driver… (after replacing an older install this can take up to a minute)"
        Task { @MainActor in
            message = await Install.startDriver()
            busy = false
            store.refreshSetup()
        }
    }

    private func act(_ f: @escaping () -> String?) {
        busy = true
        message = nil
        DispatchQueue.main.async {
            message = f()
            busy = false
            store.refreshSetup()
        }
    }

    enum StepState { case ok, todo, waiting, blocked }

    private func step(_ state: StepState, _ title: String, _ detail: String,
                      button: String? = nil, action: (() -> Void)? = nil) -> some View {
        let (icon, color): (String, Color) = switch state {
        case .ok: ("checkmark.circle.fill", .green)
        case .todo: ("arrow.right.circle.fill", .orange)
        case .waiting: ("clock", .secondary)
        case .blocked: ("exclamationmark.octagon.fill", .red)
        }
        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: icon).foregroundStyle(color)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            if let button, let action { Button(button, action: action).disabled(busy) }
        }
    }
}

// MARK: - Uninstall (General tab → App)

struct UninstallButton: View {
    @State private var confirm = false
    @State private var deleteSettings = false
    @State private var problems: [String] = []

    var body: some View {
        Button(role: .destructive) { confirm = true } label: { Label("Uninstall the driver…", systemImage: "trash") }
            .disabled(Install.location != .applications)
            .sheet(isPresented: $confirm) { sheet }
    }

    private var sheet: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Uninstall the SpacePilot driver?", systemImage: "trash").font(.headline)
            Text("Stops the driver and removes it from login, and removes the Fusion framework from /Library/Frameworks "
                 + "(asks for your password). Then drag SpacePilot Settings to the Bin.")
                .fixedSize(horizontal: false, vertical: true)
            Toggle("Also delete my settings and logs", isOn: $deleteSettings)
            ForEach(problems, id: \.self) { Text($0).font(.caption).foregroundStyle(.orange) }
            HStack {
                Spacer()
                Button("Cancel") { confirm = false }.keyboardShortcut(.cancelAction)
                Button("Uninstall", role: .destructive) {
                    problems = Install.uninstall(deleteSettings: deleteSettings)
                    if problems.isEmpty {
                        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
                        NSApp.terminate(nil)
                    }
                }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 420)
    }
}
