// spp-daemon: user-space driver core for the SpacePilot Pro (Phase 2 MVP).
//
//   spp-daemon run [--debug] [--no-seize] [--config FILE] [--duration S] [--socket PATH] [--all-clients]
//   spp-daemon replay CAPTURE.jsonl [--config FILE]   feed a hidraw capture through parser + processing
//   spp-daemon replay-serve CAPTURE.jsonl [--socket PATH] [--all-clients] [--rate X]
//                                                     serve a recorded capture over IPC in real time (tests)
//   spp-daemon selftest                               check the processing maths
//   spp-daemon print-config [--config FILE]
//
// Logs go to stdout. `run` without a terminal (started by launchd from inside the app) appends them to
// ~/Library/Logs/spp-daemon.log itself, because a LaunchAgent plist shipped inside the app can't name a home folder.
// Frames go to our 3DconnexionClient.framework over a Unix socket (IPC.swift). Button actions are Phase 4.

import AppKit
import Foundation

setvbuf(stdout, nil, _IOLBF, 0)

let isoFmt: DateFormatter = {
    let f = DateFormatter()
    f.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
    return f
}()
func log(_ s: String) { print("\(isoFmt.string(from: Date())) \(s)") }

/// Build number of the app this daemon ships in ("" for a bare development binary). Read once at startup, so after
/// the app is replaced by a newer one the settings app can see that the running daemon is still the old build.
let daemonBuild = Bundle.main.bundleURL.pathExtension == "app"
    ? (Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "") : ""

var args = Array(CommandLine.arguments.dropFirst())
let command = args.isEmpty ? "run" : args.removeFirst()
func option(_ name: String) -> String? {
    guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
    return args[i + 1]
}
let configPath = option("--config") ?? Config.defaultPath
let socketPath = option("--socket") ?? Wire.defaultSocketPath

func startIPC() -> IPCServer {
    let s = IPCServer(path: socketPath)
    s.sendToAll = args.contains("--all-clients")
    do { log(try s.start()) } catch { log("IPC disabled: \(error.localizedDescription)") }
    return s
}

// MARK: - run

final class Daemon {
    var config: Config
    var parser = ReportParser()
    let device: SpaceDevice
    let ipc = startIPC()
    let actions = ButtonActions()
    let gestures = GestureEngine()
    var gestureBits: UInt32 = 0          // buttons whose press went to the gesture engine
    var frontAppName = "—"               // localized name of the frontmost app (LCD header)
    let lcd = LCDController()
    var lcdState = LCDState()
    private var lcdLastSent: LCDState?
    private var lcdPrevPage = 0
    var lcdAppliedBrightness = -1
    var lastActivity = Date()            // last puck motion / button / LCD key (screen saver)
    var saveWork: DispatchWorkItem?
    var debug: Bool
    var lastPrint = Date.distantPast
    var lastOut = Frame()
    var frames = 0

    init(config: Config, seize: Bool, debug: Bool) {
        self.config = config
        self.debug = debug
        device = SpaceDevice(seize: seize)
    }

    func start() {
        device.onAttach = { [weak self] in
            log("device attached: \($0)")
            self?.writeStatus()
            // the LCD interface registers a moment after the HID one
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                guard let self else { return }
                log(self.lcd.open())
                self.lcd.setBrightness(self.config.lcdBrightness)
                self.device.setPuckLight(self.puckLightWanted)
                self.lcdAppliedBrightness = self.config.lcdBrightness
                self.redrawLCD(force: true)
            }
        }
        device.onDetach = { [weak self] in
            log("device removed")
            self?.lcd.close()
            self?.lcdLastSent = nil
            defer { self?.writeStatus() }
            self?.actions.releaseAll()      // never leave a modifier key stuck down
            self?.gestures.reset()
            self?.gestureBits = 0
            self?.parser = ReportParser()   // forget a half-pair / held buttons
        }
        actions.onFunction = { [weak self] in self?.driverFunction($0) ?? $0 }
        gestures.run = { [weak self] name, a in
            self?.actions.tap(a, name: name)
            self?.showPopup(for: a)
        }
        lcd.onKey = { [weak self] in self?.handleLCDKey($0) }
        ipc.onFocus = { [weak self] name, _ in
            self?.frontAppName = name
            self?.redrawLCD()
        }
        frontAppName = NSWorkspace.shared.frontmostApplication?.localizedName ?? "—"
        lcdState.darkTheme = systemIsDark()
        DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name("AppleInterfaceThemeChangedNotification"), object: nil, queue: .main
        ) { [weak self] _ in
            self?.lcdState.darkTheme = systemIsDark()
            self?.redrawLCD()
        }
        if ButtonActions.hasPermission() {
            log("keystroke permission (Accessibility): granted")
        } else {   // ask right away, so spp-daemon shows up in the Accessibility list before any key is pressed
            log("keystroke permission (Accessibility): not granted yet, prompt requested: \(ButtonActions.requestPermission())")
        }
        device.onReport = { [weak self] id, bytes in self?.handle(id, bytes) }
        log(device.start())
        // status.json for the settings app: written on changes and as a 2 s heartbeat
        let hb = DispatchSource.makeTimerSource(queue: .main)
        hb.schedule(deadline: .now() + 1, repeating: 2, leeway: .milliseconds(200))
        var beats = 0
        hb.setEventHandler { [weak self] in
            guard let self else { return }
            self.writeStatus()
            beats += 1
            if beats % 3 == 0 { self.device.setPuckLight(self.puckLightWanted) }   // ~every 6 s, as 3DxWare repeats it
            self.updateScreenSaver()
        }
        hb.resume()
        heartbeat = hb
    }

    private var heartbeat: DispatchSourceTimer?

    // MARK: LCD screen saver

    /// The puck's blue ring: on when enabled in the settings, but off whenever the LCD is off
    /// (idle turn-off, or switched off with the LCD light key).
    var puckLightWanted: Bool { config.puckLight && !lcdState.saver && !lcdState.dark }
    private var puckLightApplied: Bool?

    /// Any puck motion, device button or LCD key: ends the screen saver.
    func activity() {
        lastActivity = Date()
        guard lcdState.saver else { return }
        lcdState.saver = false
        device.setPuckLight(puckLightWanted)
        lcdAppliedBrightness = -1          // redrawLCD restores the configured backlight
        redrawLCD()
    }

    /// Called by the 2 s heartbeat: switches the display off (black frame, backlight 0) after `lcdScreenSaver`
    /// idle minutes. Any activity turns it back on (activity()).
    func updateScreenSaver() {
        let minutes = config.lcdScreenSaver
        if lcdState.saver && minutes == 0 { activity(); return }   // setting switched off while the display is off
        guard !lcdState.saver, minutes > 0, !lcdState.dark, !lcdState.menuOpen,
              Date().timeIntervalSince(lastActivity) >= Double(minutes) * 60, lcd.isOpen else { return }
        lcdState.saver = true
        lcdState.popup = nil
        lcd.setBrightness(0)
        device.setPuckLight(false)          // the blue ring under the puck goes off with the display
        lcdAppliedBrightness = config.lcdBrightness   // so redrawLCD doesn't put the backlight back on
        redrawLCD()
        log("LCD off (idle \(minutes) min)")
    }
    static let statusPath = NSHomeDirectory() + "/Library/Application Support/spp/status.json"

    func writeStatus() {
        let s: [String: Any] = [
            "pid": Int(getpid()), "updated": Date().timeIntervalSince1970, "device": device.connected > 0,
            "permission": ButtonActions.hasPermission(), "frontApp": ipc.frontBundleID ?? "",
            "clients": ipc.clients.values.map { "\($0.name) [\($0.pid)]" }.sorted(),
            "speed": config.speed, "lockRotation": config.lockRotation, "lockTranslation": config.lockTranslation,
            "dominant": config.dominant, "paused": config.paused, "build": daemonBuild,
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: s, options: [.sortedKeys]) else { return }
        try? data.write(to: URL(fileURLWithPath: Self.statusPath), options: .atomic)
        redrawLCD()
    }

    // MARK: LCD

    /// Sends a new LCD frame if anything shown has changed (or when forced).
    func redrawLCD(force: Bool = false) {
        guard lcd.isOpen else { return }
        if puckLightWanted != puckLightApplied {                 // LCD went off/on (key, idle) or the setting changed
            puckLightApplied = puckLightWanted
            device.setPuckLight(puckLightWanted)
        }
        lcdState.speed = config.speed
        lcdState.rotationOn = !config.lockRotation
        lcdState.panZoomOn = !config.lockTranslation
        lcdState.dominant = config.dominant
        lcdState.paused = config.paused
        lcdState.mapping = config.mapping(for: ipc.frontBundleID)
        // header: the app name, plus the active profile's name when the app has several profiles
        if let id = ipc.frontBundleID, config.profileKeys(for: id).count > 1, let k = config.activeProfileKey(for: id) {
            lcdState.appName = "\(frontAppName) · \(config.profileName(k))"
        } else {
            lcdState.appName = frontAppName
        }
        lcdState.brightness = config.lcdBrightness
        lcdState.puckLight = config.puckLight
        if config.lcdBrightness != lcdAppliedBrightness {       // from the settings app, the menu, or a config edit
            lcdAppliedBrightness = config.lcdBrightness
            lcd.setBrightness(config.lcdBrightness)
        }
        guard force || lcdState != lcdLastSent else { return }
        lcdLastSent = lcdState
        lcd.send(LCDScreen.frame(lcdState))
    }

    private var popupCounter = 0

    // Puck control of the quick-settings menu:
    //  • twist (Rz) scrolls: clockwise = down, counter-clockwise = up
    //  • slide left/right (Tx) changes the selected value: speed/brightness −/+, on/off rows left = OFF, right = ON
    // One step when the motion passes the threshold, then repeats while held. Only the stronger of the two counts.
    private struct MenuStepper {
        var dir = 0
        var next = Date.distantPast
        /// Returns −1/+1 when a step should happen now, 0 otherwise.
        mutating func update(_ v: Int, enabled: Bool) -> Int {
            let d = !enabled ? 0 : v > Self.on ? 1 : v < -Self.on ? -1 : abs(v) < Self.off ? 0 : dir
            if d == 0 { dir = 0; return 0 }
            let now = Date()
            guard d != dir || now >= next else { return 0 }
            next = now.addingTimeInterval(d != dir ? Self.firstRepeat : Self.repeatEvery)
            dir = d
            return d
        }
        static let on = 110            // raw counts of ±500 (~22 %)
        static let off = 55            // hysteresis: released below this
        static let firstRepeat = 0.28  // s before auto-repeat starts
        static let repeatEvery = 0.14  // s between steps while held (~7 per second)
    }
    private var scrollStepper = MenuStepper()
    private var valueStepper = MenuStepper()

    func menuScroll(_ raw: Frame) {
        let rz = raw.axes[5], tx = raw.axes[0]
        let twistWins = abs(rz) >= abs(tx)
        let scroll = scrollStepper.update(rz, enabled: twistWins)
        let value = valueStepper.update(tx, enabled: !twistWins)
        if scroll != 0 {
            let n = LCDMenuItem.allCases.count
            lcdState.menuIndex = (lcdState.menuIndex + scroll + n) % n
            redrawLCD()
        }
        if value != 0 { menuChangeValue(right: value > 0) }
    }

    /// Slide left/right on the selected quick-settings row.
    func menuChangeValue(right: Bool) {
        let item = LCDMenuItem.allCases[lcdState.menuIndex]
        func set(_ current: Bool, _ toggle: String) { if current != right { _ = driverFunction(toggle) } }
        switch item {
        case .speed, .brightness: handleMenuKey(right ? .right : .left)
        case .rotation: set(!config.lockRotation, "toggleRotation")
        case .panZoom: set(!config.lockTranslation, "toggleTranslation")
        case .dominant: set(config.dominant, "toggleDominant")
        case .puckLight, .pause:
            let current = item == .puckLight ? config.puckLight : config.paused
            if current != right { handleMenuKey(.ok) }
        case .macSettings: return
        }
        redrawLCD()
    }

    /// Centre pop-up on the LCD for ~1.2 s, like 3DxWare's (shows the state *after* the action).
    func showPopup(for a: ButtonAction) {
        let p: LCDPopup
        switch a.action {
        case "key": p = LCDPopup(icon: "keyboard", title: LCDScreen.describe(a))
        case "speedUp", "speedDown", "speedReset": p = LCDPopup(icon: "speedometer", title: String(format: "Speed %.2f×", config.speed))
        case "toggleRotation": p = LCDPopup(icon: "arrow.triangle.2.circlepath", title: "Rotation " + (config.lockRotation ? "off" : "on"))
        case "toggleTranslation": p = LCDPopup(icon: "move.3d", title: "Pan & Zoom " + (config.lockTranslation ? "off" : "on"))
        case "toggleDominant": p = LCDPopup(icon: "scope", title: "Dominant " + (config.dominant ? "on" : "off"))
        case "openSettings": p = LCDPopup(icon: "gearshape", title: "Settings")
        case let id where viewAction(id) != nil: p = LCDPopup(icon: "cube", title: viewAction(id)!.title)
        case "nextProfile":
            let k = config.activeProfileKey(for: ipc.frontBundleID)
            p = LCDPopup(icon: "square.stack", title: k.map { config.profileName($0) } ?? "No other profile")
        default: return
        }
        popupCounter += 1
        let id = popupCounter
        lcdState.popup = LCDPopup(icon: p.icon, title: p.title, id: id)
        redrawLCD()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            guard let self, self.lcdState.popup?.id == id else { return }
            self.lcdState.popup = nil
            self.redrawLCD()
        }
    }

    func handleLCDKey(_ k: LCDKey) {
        log("LCD key \(k.rawValue)")
        if lcdState.saver { activity(); return }          // first key only ends the screen saver
        lastActivity = Date()
        if lcdState.dark && k != .light { lcdState.dark = false; redrawLCD(); return }   // first key just wakes the screen
        if lcdState.menuOpen { handleMenuKey(k); redrawLCD(); return }
        let n = LCDScreen.pages.count
        func go(_ p: Int) { lcdPrevPage = lcdState.page; lcdState.page = p }
        switch k {
        case .left: go((lcdState.page + n - 1) % n)
        case .right: go((lcdState.page + 1) % n)
        case .up: _ = driverFunction("speedUp"); showPopup(for: .fn("speedUp"))
        case .down: _ = driverFunction("speedDown"); showPopup(for: .fn("speedDown"))
        case .home: go(lcdState.page == 2 ? 0 : 2)          // toggles between Status and the first page
        case .back: go(lcdPrevPage)
        case .menu: lcdState.menuOpen = true; lcdState.menuIndex = 0   // on-device quick settings
        case .light: lcdState.dark.toggle()
        case .ok: break
        }
        redrawLCD()
    }

    /// On-device quick settings: ▲▼ select, OK toggle/activate, ◀▶ speed, Back / LCD menu close, Home → Status.
    func handleMenuKey(_ k: LCDKey) {
        let items = LCDMenuItem.allCases
        let item = items[lcdState.menuIndex]
        switch k {
        case .up: lcdState.menuIndex = (lcdState.menuIndex + items.count - 1) % items.count
        case .down: lcdState.menuIndex = (lcdState.menuIndex + 1) % items.count
        case .left where item == .speed: _ = driverFunction("speedDown")
        case .right where item == .speed: _ = driverFunction("speedUp")
        case .left where item == .brightness, .right where item == .brightness:
            config.lcdBrightness = max(0, min(100, config.lcdBrightness + (k == .right ? 10 : -10)))
            log("LCD brightness \(config.lcdBrightness)%; config \(config.save(configPath))")
            writeStatus()
        case .ok:
            switch item {
            case .speed: _ = driverFunction("speedReset")
            case .puckLight:
                config.puckLight.toggle()
                device.setPuckLight(puckLightWanted)
                log("puck light \(config.puckLight ? "on" : "off"); config \(config.save(configPath))")
                writeStatus()
            case .brightness:
                config.lcdBrightness = config.lcdBrightness > 0 ? 0 : 100
                log("LCD brightness \(config.lcdBrightness)%; config \(config.save(configPath))")
                writeStatus()
            case .rotation: _ = driverFunction("toggleRotation")
            case .panZoom: _ = driverFunction("toggleTranslation")
            case .dominant: _ = driverFunction("toggleDominant")
            case .pause:
                config.paused.toggle()
                log("config \(config.save(configPath))")
                writeStatus()
            case .macSettings: log(openSettingsApp()); lcdState.menuOpen = false
            }
        case .back, .menu: lcdState.menuOpen = false
        case .home: lcdState.menuOpen = false; lcdPrevPage = lcdState.page; lcdState.page = 2
        case .light: lcdState.dark = true
        default: break
        }
    }


    func handle(_ id: UInt32, _ bytes: [UInt8]) {
        guard let ev = parser.feed(id: id, bytes: bytes) else { return }
        switch ev {
        case .motion(let raw):
            frames += 1
            if !raw.isZero { activity() }
            if lcdState.menuOpen {        // the puck navigates the LCD quick-settings menu instead of the app
                menuScroll(raw)
                lastOut = Frame()
                emit(lastOut)              // one zero frame to the app, then silence
                return
            }
            let out = config.paused ? Frame() : process(raw, config)
            lastOut = out
            emit(out)
            armMotionWatchdog(moving: !out.isZero)
            if debug, out.isZero || Date().timeIntervalSince(lastPrint) > 0.1 {
                lastPrint = Date()
                log("motion  \(describe(out))   raw \(describe(raw))")
            }
        case .buttons(let old, let new):
            let pressed = new & ~old, released = old & ~new
            activity()
            if pressed != 0 { log("button down \(buttonList(pressed))") }
            if released != 0 { log("button up   \(buttonList(released))") }
            ipc.send(buttons: parser.current)
            let mapping = config.mapping(for: ipc.frontBundleID)
            // keys with a hold / double-click action go through the gesture engine; the rest act instantly as before
            var managed: UInt32 = 0
            for bit in 0..<31 where (old | new) & (1 << bit) != 0 {
                if let name = buttonNames[bit], GestureEngine.manages(name, mapping) { managed |= 1 << bit }
            }
            // A button stays with the handler that got its press (the mapping can change while it is held, e.g. on an
            // app switch). Paused: no new presses, but releases still go through, so nothing stays held.
            let toGestures = pressed & managed & (config.paused ? 0 : ~0)
            let routed = (gestureBits & old) | toGestures
            let allowedNew = config.paused ? new & old : new
            actions.handle(old: old & ~routed, new: allowedNew & ~routed, mapping: mapping)
            if !config.paused {
                for bit in 0..<31 where pressed & ~routed & (1 << bit) != 0 {
                    if let name = buttonNames[bit], let a = mapping.assigned(name) { showPopup(for: a) }
                }
            }
            for bit in 0..<31 {
                let m: UInt32 = 1 << bit
                guard let name = buttonNames[bit] else { continue }
                if toGestures & m != 0 { gestureBits |= m; gestures.press(bit, name, mapping) }
                if released & gestureBits & m != 0 { gestureBits &= ~m; gestures.release(bit, name, mapping) }
            }
        }
    }

    /// The device reports at an uneven ~31 Hz (24–32 ms apart). While the cap is off-centre we re-send the latest
    /// frame on a steady clock (config.outputHz), so apps get evenly spaced updates. At rest: one zero frame, then
    /// silence (IPCServer drops repeated zeros).
    private var outTimer: DispatchSourceTimer?
    private var motionWatchdog: DispatchWorkItem?

    /// While moving, the device reports every ~32 ms and ends with an all-zero pair. If it goes silent with the last
    /// frame non-zero (a lost final report), apps would keep "navigating" (Fusion keeps its orbit cursor) and the
    /// output timer would keep re-sending: after 0.2 s of silence, stop and log it.
    private func armMotionWatchdog(moving: Bool) {
        motionWatchdog?.cancel()
        motionWatchdog = nil
        guard moving else { return }
        let w = DispatchWorkItem { [weak self] in
            guard let self, !self.lastOut.isZero else { return }
            log("motion: device silent for 0.2 s while moving (last \(describe(self.lastOut))); sending stop")
            self.lastOut = Frame()
            self.emit(self.lastOut)
        }
        motionWatchdog = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: w)
    }

    func emit(_ f: Frame) {
        ipc.send(motion: f)
        if f.isZero || config.outputHz <= 0 {
            outTimer?.cancel()
            outTimer = nil
            return
        }
        guard outTimer == nil else { return }
        let t = DispatchSource.makeTimerSource(queue: .main)
        let period = 1.0 / config.outputHz
        t.schedule(deadline: .now() + period, repeating: period, leeway: .milliseconds(1))
        t.setEventHandler { [weak self] in
            guard let self else { return }
            self.ipc.send(motion: self.lastOut)
        }
        t.resume()
        outTimer = t
    }

    /// Driver functions bound to buttons. Changes are saved to config.json (debounced).
    func driverFunction(_ name: String) -> String {
        if name == "openSettings" { return openSettingsApp() }
        if let v = viewAction(name) { return FusionAddin.send(v.command) }
        switch name {
        case "nextProfile":
            guard let k = config.cycleProfile(for: ipc.frontBundleID) else { return "nextProfile: front app has fewer than two profiles" }
            redrawLCD()
            log("profile → \(config.profileTitle(k))")
        case "speedUp": config.speed = min(Config.maxSpeed, (config.speed * 1.25 * 100).rounded() / 100)
        case "speedDown": config.speed = max(Config.minSpeed, (config.speed / 1.25 * 100).rounded() / 100)
        case "speedReset": config.speed = Config.defaultSpeed
        case "toggleRotation": config.lockRotation.toggle()
        case "toggleTranslation": config.lockTranslation.toggle()
        case "toggleDominant": config.dominant.toggle()
        default: return "unknown action '\(name)'"
        }
        saveWork?.cancel()
        let w = DispatchWorkItem { [weak self] in   // saves the live config, so it never writes back stale values
            guard let self else { return }
            log("config \(self.config.save(configPath))")
        }
        saveWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: w)
        writeStatus()
        return "\(name): speed \(config.speed), rotation \(config.lockRotation ? "locked" : "on"), "
            + "pan/zoom \(config.lockTranslation ? "locked" : "on"), dominant \(config.dominant ? "on" : "off")"
    }

    /// Before exiting: let go of every key and modifier we hold.
    func shutdown() {
        actions.releaseAll()
        gestures.reset()
        gestureBits = 0
        saveWork?.perform()
    }

    func reloadConfig() {
        saveWork?.cancel()                 // the file now wins over a pending save of older in-memory values
        saveWork = nil
        let (c, msg) = Config.load(configPath)
        config = c
        log("config: \(msg)")
        device.setPuckLight(puckLightWanted)
        writeStatus()
    }
}

func runDaemon() {
    if isatty(1) == 0 {   // launched by launchd: log to the usual file ourselves
        let logPath = NSHomeDirectory() + "/Library/Logs/spp-daemon.log"
        if freopen(logPath, "a", stdout) != nil {
            setvbuf(stdout, nil, _IOLBF, 0)
            dup2(fileno(stdout), 2)
        }
    }
    let (cfg, msg) = Config.load(configPath)
    log("spp-daemon starting (pid \(getpid()), build \(daemonBuild.isEmpty ? "dev" : daemonBuild), \(Bundle.main.bundlePath)); config: \(msg)")
    let d = Daemon(config: cfg, seize: !args.contains("--no-seize"), debug: args.contains("--debug"))
    d.start()

    // SIGHUP reloads the config, SIGINT/SIGTERM exit cleanly (the seize ends with the process).
    var sources: [DispatchSourceSignal] = []
    // SIGUSR1 toggles the motion debug log (launchctl kill SIGUSR1 gui/$UID/io.github.ostryjr.spp-daemon).
    for sig in [SIGHUP, SIGINT, SIGTERM, SIGUSR1] {
        signal(sig, SIG_IGN)
        let s = DispatchSource.makeSignalSource(signal: sig, queue: .main)
        s.setEventHandler {
            if sig == SIGHUP { d.reloadConfig(); return }
            if sig == SIGUSR1 { d.debug.toggle(); log("debug log \(d.debug ? "on" : "off")"); return }
            log("exiting (\(sig == SIGINT ? "SIGINT" : "SIGTERM")); frames seen: \(d.frames)")
            d.shutdown()
            exit(0)
        }
        s.resume()
        sources.append(s)
    }
    if let s = option("--duration"), let t = Double(s) {
        DispatchQueue.main.asyncAfter(deadline: .now() + t) {
            log("duration reached; frames seen: \(d.frames)")
            d.shutdown()
            exit(0)
        }
    }
    withExtendedLifetime((d, sources)) { CFRunLoopRun() }
}

// MARK: - replay

func replay(_ path: String) {
    guard let text = try? String(contentsOfFile: path, encoding: .utf8) else {
        print("cannot read \(path)")
        exit(1)
    }
    let (cfg, _) = Config.load(configPath)
    var parser = ReportParser()
    var step = "-"
    var peaks: [String: [Int]] = [:]
    var order: [String] = []
    var presses: [String] = []
    for line in text.split(separator: "\n") {
        guard let obj = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
              let hex = obj["hex"] as? String, let id = (obj["id"] as? NSNumber)?.uint32Value else { continue }
        step = (obj["step"] as? String) ?? "-"
        var bytes = [UInt8]()
        var i = hex.startIndex
        while i < hex.endIndex, let j = hex.index(i, offsetBy: 2, limitedBy: hex.endIndex) {
            bytes.append(UInt8(hex[i..<j], radix: 16) ?? 0)
            i = j
        }
        switch parser.feed(id: id, bytes: bytes) {
        case .motion(let raw)?:
            let out = process(raw, cfg)
            if peaks[step] == nil { peaks[step] = [Int](repeating: 0, count: 6); order.append(step) }
            for k in 0..<6 where abs(out.axes[k]) > abs(peaks[step]![k]) { peaks[step]![k] = out.axes[k] }
        case .buttons(let old, let new)?:
            let p = new & ~old
            if p != 0 { presses.append(buttonList(p)) }
        default: break
        }
    }
    print("step            peak processed  tx    ty    tz    rx    ry    rz   dominant")
    for s in order where s != "-" {
        let p = peaks[s]!
        let m = (0..<6).max(by: { abs(p[$0]) < abs(p[$1]) })!
        print(s.padding(toLength: 30, withPad: " ", startingAt: 0) + p.map { String(format: "%+6d", $0) }.joined()
              + "   \(p[m] >= 0 ? "+" : "-")\(Axis(rawValue: m)!.name)")
    }
    print("button presses (\(presses.count)): \(presses.joined(separator: ", "))")
}

// MARK: - replay-serve (test the IPC + framework path without the device)

func replayServe(_ path: String) {
    guard let text = try? String(contentsOfFile: path, encoding: .utf8) else {
        print("cannot read \(path)")
        exit(1)
    }
    var items: [(t: Double, id: UInt32, bytes: [UInt8])] = []
    for line in text.split(separator: "\n") {
        guard let o = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
              let hex = o["hex"] as? String, let id = (o["id"] as? NSNumber)?.uint32Value,
              let t = (o["t"] as? NSNumber)?.doubleValue else { continue }
        var bytes = [UInt8]()
        var i = hex.startIndex
        while let j = hex.index(i, offsetBy: 2, limitedBy: hex.endIndex), i < hex.endIndex {
            bytes.append(UInt8(hex[i..<j], radix: 16) ?? 0)
            i = j
        }
        items.append((t, id, bytes))
    }
    let rate = Double(option("--rate") ?? "1") ?? 1
    let ipc = startIPC()
    let cfg = Config.load(configPath).0
    log("replay-serve: \(items.count) reports at \(rate)× speed; waiting 2 s for clients")
    Thread.detachNewThread {
        Thread.sleep(forTimeInterval: 2)
        var parser = ReportParser()
        var sent = 0
        for (k, it) in items.enumerated() {
            if k > 0 { Thread.sleep(forTimeInterval: min(0.5, max(0, (it.t - items[k - 1].t) / rate))) }
            let ev = parser.feed(id: it.id, bytes: it.bytes)
            DispatchQueue.main.sync {
                switch ev {
                case .motion(let raw)?: ipc.send(motion: process(raw, cfg)); sent += 1
                case .buttons?: ipc.send(buttons: parser.current)
                default: break
                }
            }
        }
        DispatchQueue.main.async {
            log("replay-serve done: \(sent) motion frames sent to \(ipc.clients.count) client(s)")
            exit(0)
        }
    }
    withExtendedLifetime(ipc) { CFRunLoopRun() }
}

// MARK: - selftest

func selftest() -> Bool {
    var ok = true
    func check(_ name: String, _ cond: Bool) {
        print("\(cond ? "ok  " : "FAIL") \(name)")
        ok = ok && cond
    }
    var p = ReportParser()
    check("ID1 alone emits nothing", p.feed(id: 1, bytes: [1, 0x2c, 0x01, 0xf6, 0xff, 0, 0]) == nil)
    let e = p.feed(id: 2, bytes: [2, 0, 0, 0, 0, 0x0a, 0])
    check("ID2 completes pair: tx=300 ty=-10 rz=10", e == .motion(Frame(axes: [300, -10, 0, 0, 0, 10], buttons: 0)))
    check("buttons: Fit pressed", p.feed(id: 3, bytes: [3, 0x02, 0, 0, 0]) == .buttons(old: 0, new: 2))
    check("buttons: unchanged report emits nothing", p.feed(id: 3, bytes: [3, 0x02, 0, 0, 0]) == nil)
    check("button names: +/−", buttonList(1 << 29 | 1 << 30) == "+" + "+" + "−")

    var c = Config()
    c.speed = 1          // the motion maths below is checked at 1×
    c.deadzone = 20
    check("deadzone zeroes small values", process(Frame(axes: [20, -19, 0, 0, 0, 0]), c).axes == [0, 0, 0, 0, 0, 0])
    check("deadzone rescales: 500 stays 500", process(Frame(axes: [500, 0, 0, 0, 0, -500]), c).axes == [500, 0, 0, 0, 0, -500])
    c.invert[1] = true
    c.scale[3] = 2
    c.speed = 0.5
    check("invert + scale + speed", process(Frame(axes: [0, 260, 0, 260, 0, 0]), c).axes == [0, -125, 0, 250, 0, 0])
    c = Config()
    c.speed = 1
    c.deadzone = 0
    c.dominant = true
    check("dominant keeps only the largest axis", process(Frame(axes: [100, -300, 50, 0, 200, 0]), c).axes == [0, -300, 0, 0, 0, 0])
    c = Config()
    c.speed = 1
    c.deadzone = 0
    c.lockRotation = true
    check("rotation lock", process(Frame(axes: [1, 2, 3, 4, 5, 6]), c).axes == [1, 2, 3, 0, 0, 0])
    let json = #"{"speed": 0.45, "invert": [true]}"#
    let decoded = try? JSONDecoder().decode(Config.self, from: Data(json.utf8))
    check("config: partial JSON keeps defaults, bad array ignored", decoded?.speed == 0.45 && decoded?.invert == Config().invert)
    var zc = Config()
    zc.deadzone = 0
    zc.speed = 1
    zc.zoomUpDown = true
    check("zoom direction swap: forward/back ↔ up/down", process(Frame(axes: [1, 200, -300, 4, 5, 6]), zc).axes == [1, -300, 200, 4, 5, 6])
    let named = try? JSONDecoder().decode(ButtonAction.self, from: Data(#"{"action":"key","key":"e","label":" Extrude "}"#.utf8))
    check("action names: decode, trimmed, shown on the LCD instead of the shortcut",
          named?.name == "Extrude" && LCDScreen.describe(named) == "Extrude"
          && LCDScreen.describe(.key("e")) == "E" && ButtonAction.key("e").name == nil
          && LCDScreen.describe(ButtonAction(action: "none", label: "Fillet")) == "—")
    check("Fusion views: QuickView defaults, LCD names, add-in commands",
          Config.defaultButtons["Top"] == .fn("viewTop") && Config.defaultButtons["Roll CCW"] == .fn("rollCCW")
          && LCDScreen.describe(.fn("viewIso2")) == "Iso view 2" && viewAction("viewFront")?.command == "view front"
          && Set(viewActions.map(\.id)).count == viewActions.count)
    let saverCfg = try? JSONDecoder().decode(Config.self, from: Data(#"{"lcdScreenSaver": 10}"#.utf8))
    check("config: screen saver defaults to 5 min, decodes, clamps",
          Config().lcdScreenSaver == 5 && decoded?.lcdScreenSaver == 5 && saverCfg?.lcdScreenSaver == 10
          && (try? JSONDecoder().decode(Config.self, from: Data(#"{"lcdScreenSaver": -3}"#.utf8)))?.lcdScreenSaver == 0)
    check("buttons: defaults present", Config().buttons["+"] == .fn("speedUp") && Config().buttons["Shift"] == .key("shift"))
    let bj = #"{"buttons": {"Top": {"action": "key", "key": "t", "modifiers": ["cmd"]}, "Fit": {"action": "none"}},"#
        + #" "apps": {"com.autodesk.fusion360": {"buttons": {"Top": {"action": "key", "key": "f5"}}}}}"#
    let bc = try? JSONDecoder().decode(Config.self, from: Data(bj.utf8))
    check("buttons: file entries overlay defaults", bc?.buttons["Top"] == .key("t", ["cmd"]) && bc?.buttons["Shift"] == .key("shift")
          && bc?.buttons["Fit"] == .fn("none"))
    check("buttons: per-app override wins, others inherited",
          bc?.mapping(for: "com.autodesk.fusion360")["Top"] == .key("f5") && bc?.mapping(for: "com.autodesk.fusion360")["+"] == .fn("speedUp")
          && bc?.mapping(for: "other.app")["Top"] == .key("t", ["cmd"]))
    do {
        let g = GestureEngine()
        g.holdTime = 0.08; g.doubleWindow = 0.08
        var fired: [String] = []
        g.run = { name, _ in fired.append(name) }
        let m: [String: ButtonAction] = ["Esc": .key("escape"), "Esc:hold": .fn("speedReset"), "Esc:double": .key("z"),
                                         "1": .key("a"), "1:double": .key("b")]
        func pump(_ t: Double) { CFRunLoopRunInMode(.defaultMode, t, false) }
        g.press(22, "Esc", m); pump(0.01); g.release(22, "Esc", m); pump(0.15)
        check("gesture: single click fires after the double-click window", fired == ["Esc"])
        fired = []
        g.press(22, "Esc", m); g.release(22, "Esc", m); pump(0.02); g.press(22, "Esc", m); g.release(22, "Esc", m); pump(0.15)
        check("gesture: double-click", fired == ["Esc:double"])
        fired = []
        g.press(22, "Esc", m); pump(0.15); g.release(22, "Esc", m); pump(0.15)
        check("gesture: driver-timed hold", fired == ["Esc:hold"])
        fired = []
        g.press(12, "1", m); pump(0.15); g.release(12, "1", m); pump(0.15)
        check("gesture: firmware-hold key has no driver hold (long press → single)", fired == ["1"])
        var oc = Config(); oc.buttons["Esc:double"] = .key("z")
        check("double-click is opt-in (off by default, dropped from the mapping)", oc.mapping(for: nil)["Esc:double"] == nil)
        oc.doubleClick = true
        check("double-click on → kept in the mapping", oc.mapping(for: nil)["Esc:double"] == .key("z"))
        do {   // several profiles per app
            var pc = Config()
            pc.apps["com.x"] = AppProfile(name: "X App", buttons: ["1": .key("a")])        // older config: name = app name
            check("profiles: legacy profile is active and named Default",
                  pc.activeProfileKey(for: "com.x") == "com.x" && pc.profileName("com.x") == "Default" && pc.mapping(for: "com.x")["1"] == .key("a"))
            let k2 = pc.addProfile(for: "com.x", appName: "X App", copyFrom: "com.x")
            pc.apps[k2]?.buttons["1"] = .key("b")
            check("profiles: a new profile becomes active", pc.activeProfileKey(for: "com.x") == k2 && pc.mapping(for: "com.x")["1"] == .key("b"))
            check("profiles: cycle wraps", pc.cycleProfile(for: "com.x") == "com.x" && pc.mapping(for: "com.x")["1"] == .key("a")
                  && pc.cycleProfile(for: "com.x") == k2)
            check("profiles: title shows app and profile", pc.profileTitle(k2) == "X App · Profile 2")
            check("profiles: other apps unaffected", pc.mapping(for: "com.y")["1"] == nil && pc.cycleProfile(for: "com.y") == nil)
        }
        check("gesture: unassigned keys bypass the engine", !GestureEngine.manages("Shift", m) && GestureEngine.manages("Esc", m))
    }
    check("keys: every default key name is known", Config.defaultButtons.values.allSatisfy { $0.action != "key" || keyCodes[$0.key!] != nil })
    return ok
}

// MARK: - dispatch

switch command {
case "run": runDaemon()
case "replay":
    guard let f = args.first else { print("usage: spp-daemon replay CAPTURE.jsonl"); exit(2) }
    replay(f)
case "replay-serve":
    guard let f = args.first else { print("usage: spp-daemon replay-serve CAPTURE.jsonl"); exit(2) }
    replayServe(f)
case "selftest": exit(selftest() ? 0 : 1)
case "lcd-preview":   // render the LCD pages to PNG with a sample state, in both themes
    let dir = args.first ?? "."
    var st = LCDState()
    st.appName = "Autodesk Fusion"
    st.speed = 0.5
    st.dominant = false
    var previewConfig = Config.load(configPath).0
    if args.contains("--sample-gestures") { previewConfig.doubleClick = true }
    st.mapping = previewConfig.mapping(for: "com.autodesk.fusion360")
    if args.contains("--sample-gestures") {   // show what double-click labels look like
        st.mapping["1"] = .key("e"); st.mapping["1:double"] = .key("e", ["shift"])
        st.mapping["5"] = .fn("speedReset"); st.mapping["5:double"] = .fn("toggleDominant")
        st.mapping["4:double"] = .key("z", ["command"])
    }
    for theme in [true, false] {
        st.darkTheme = theme
        for p in 0..<LCDScreen.pages.count {
            st.page = p
            try? LCDScreen.png(st)?.write(to: URL(fileURLWithPath: "\(dir)/lcd-\(theme ? "dark" : "light")-page\(p).png"))
        }
    }
    st.darkTheme = true; st.page = 1
    st.popup = LCDPopup(icon: "scope", title: "Dominant on")
    try? LCDScreen.png(st)?.write(to: URL(fileURLWithPath: "\(dir)/lcd-popup.png"))
    st.popup = nil; st.menuOpen = true; st.menuIndex = 3
    for theme in [true, false] {
        st.darkTheme = theme
        try? LCDScreen.png(st)?.write(to: URL(fileURLWithPath: "\(dir)/lcd-\(theme ? "dark" : "light")-menu.png"))
    }
    st.menuOpen = false; st.saver = true
    try? LCDScreen.png(st)?.write(to: URL(fileURLWithPath: "\(dir)/lcd-dark-saver.png"))
    st.saver = false; st.dominant = true; st.page = 2
    try? LCDScreen.png(st)?.write(to: URL(fileURLWithPath: "\(dir)/lcd-dark-status-dominant.png"))
    print("wrote previews to \(dir)")
case "print-config": print(Config.load(configPath).0.json())
default:
    print("usage: spp-daemon run [--debug] [--no-seize] [--config FILE] [--duration S] | replay FILE | selftest | print-config")
    exit(2)
}
