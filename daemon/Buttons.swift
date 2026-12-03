// spp-daemon: turns SpacePilot Pro buttons into keystrokes or driver functions (Phase 4).
// Fusion registers for axes only, so, like 3DxWare in Legacy mode, the driver has to act on buttons itself.

import AppKit
import ApplicationServices
import Carbon.HIToolbox
import Foundation

/// Keys that a real Mac keyboard sends with the "fn" (secondary function) flag; some apps ignore them without it.
private let fnKeys: Set<String> = ["f1", "f2", "f3", "f4", "f5", "f6", "f7", "f8", "f9", "f10", "f11", "f12",
                                   "left", "right", "up", "down", "home", "end", "pageup", "pagedown", "forwarddelete"]

/// Modifier flags held by SpacePilot buttons, added to every mouse/keyboard event by the event tap.
private var heldModifiers = CGEventFlags()
private var modifierTap: CFMachPort?

/// Executes button actions. Keystrokes mirror the button: key down on press, key up on release.
/// Modifier keys (Shift/Ctrl/Alt/Cmd) are held "for real": while the button is down an event tap adds the flag
/// to the user's mouse clicks and keys, because a synthetic modifier event alone doesn't change them.
final class ButtonActions {
    /// Called for driver functions (speed, locks, settings); returns a log line.
    var onFunction: ((String) -> String)?
    private var held: [Int: (code: CGKeyCode, flags: CGEventFlags, modifier: CGEventFlags)] = [:]
    private let source = CGEventSource(stateID: .hidSystemState)
    private var warnedPermission = false

    static func hasPermission() -> Bool { CGPreflightPostEventAccess() }
    static func requestPermission() -> Bool { CGRequestPostEventAccess() }

    func handle(old: UInt32, new: UInt32, mapping: [String: ButtonAction]) {
        for bit in 0..<31 {
            let m: UInt32 = 1 << bit
            guard (old ^ new) & m != 0, let name = buttonNames[bit] else { continue }
            let down = new & m != 0
            if !down, let h = held.removeValue(forKey: bit) {   // release whatever we pressed for this button
                if !h.modifier.isEmpty {
                    heldModifiers.subtract(h.modifier)
                    postModifierChange(h.code)
                } else {
                    post(h.code, down: false, flags: h.flags)
                }
                continue
            }
            guard down, let a = mapping[name] else { continue }
            switch a.action {
            case "key":
                guard let k = a.key?.lowercased(), let code = keyCodes[k] else {
                    log("button \(name): unknown key '\(a.key ?? "")'")
                    continue
                }
                var flags = (a.modifiers ?? []).reduce(CGEventFlags()) { $0.union(modifierFlags[$1.lowercased()] ?? []) }
                if fnKeys.contains(k) { flags.insert(.maskSecondaryFn) }
                if let mod = modifierFlags[k] {          // the button IS a modifier key: hold it
                    guard ensureTap() else { continue }
                    heldModifiers.insert(mod)
                    postModifierChange(code)
                    held[bit] = (code, flags, mod)
                } else {
                    post(code, down: true, flags: flags)
                    held[bit] = (code, flags, [])
                }
                log("button \(name) → key \(([String](a.modifiers ?? []) + [k]).joined(separator: "+"))")
            case "none":
                break
            default:
                log("button \(name) → \(onFunction?(a.action) ?? a.action)")
            }
        }
    }

    /// Runs an action once as a tap (gesture actions: hold, double-click, delayed single click).
    func tap(_ a: ButtonAction, name: String) {
        switch a.action {
        case "key":
            guard let k = a.key?.lowercased(), let code = keyCodes[k] else { log("\(name): unknown key '\(a.key ?? "")'"); return }
            var flags = (a.modifiers ?? []).reduce(CGEventFlags()) { $0.union(modifierFlags[$1.lowercased()] ?? []) }
            if fnKeys.contains(k) { flags.insert(.maskSecondaryFn) }
            if let m = modifierFlags[k] { flags.insert(m) }
            post(code, down: true, flags: flags)
            post(code, down: false, flags: flags.subtracting(modifierFlags[k] ?? []))
            log("\(name) → key \(([String](a.modifiers ?? []) + [k]).joined(separator: "+")) (tap)")
        case "none": break
        default: log("\(name) → \(onFunction?(a.action) ?? a.action)")
        }
    }

    /// Releases every key we hold (device unplugged, daemon exiting).
    func releaseAll() {
        for (_, h) in held where h.modifier.isEmpty { post(h.code, down: false, flags: h.flags) }
        if !heldModifiers.isEmpty {
            heldModifiers = []
            postModifierChange(CGKeyCode(kVK_Shift))
        }
        held.removeAll()
    }

    private func permitted() -> Bool {
        if Self.hasPermission() { return true }
        if !warnedPermission {
            warnedPermission = true
            log("keystrokes need permission: System Settings → Privacy & Security → Accessibility → enable spp-daemon "
                + "(prompt requested: \(Self.requestPermission()))")
        }
        return false
    }

    private func post(_ code: CGKeyCode, down: Bool, flags: CGEventFlags) {
        guard permitted(), let e = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down) else { return }
        e.flags = flags.union(heldModifiers)
        e.post(tap: .cghidEventTap)
    }

    /// A "modifiers changed" event, so apps that watch modifier state (e.g. for drag behaviour) notice.
    private func postModifierChange(_ code: CGKeyCode) {
        guard permitted(), let e = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: !heldModifiers.isEmpty)
        else { return }
        e.type = .flagsChanged
        e.flags = heldModifiers
        e.post(tap: .cghidEventTap)
    }

    /// Installs (once) a session event tap that ORs the held modifiers into mouse and keyboard events.
    private func ensureTap() -> Bool {
        if modifierTap != nil { return true }
        guard permitted() else { return false }
        let types: [CGEventType] = [.leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp, .otherMouseDown,
                                    .otherMouseUp, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged,
                                    .mouseMoved, .scrollWheel, .keyDown, .keyUp]
        let mask = types.reduce(CGEventMask(0)) { $0 | (1 << CGEventMask($1.rawValue)) }
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                          eventsOfInterest: mask, callback: { _, type, event, _ in
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                if let t = modifierTap { CGEvent.tapEnable(tap: t, enable: true) }
            } else if !heldModifiers.isEmpty {
                event.flags = event.flags.union(heldModifiers)
            }
            return Unmanaged.passUnretained(event)
        }, userInfo: nil) else {
            log("could not create the modifier event tap (Accessibility permission?)")
            return false
        }
        let src = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), src, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        modifierTap = tap
        log("modifier event tap installed")
        return true
    }
}

/// Opens the settings app (the Menu key's default, like 3DxWare's Menu key opening its control panel): the app this
/// daemon lives in, else wherever macOS knows the app by its bundle ID, else the usual install folders.
func openSettingsApp() -> String {
    var url: URL? = Bundle.main.bundleURL.pathExtension == "app" ? Bundle.main.bundleURL : nil
    if url == nil { url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "io.github.ostryjr.spacepilot-settings") }
    if url == nil {
        url = ["/Applications/SpacePilot Settings.app", NSHomeDirectory() + "/Applications/SpacePilot Settings.app"]
            .first(where: { FileManager.default.fileExists(atPath: $0) }).map { URL(fileURLWithPath: $0) }
    }
    guard let url else { return "openSettings: SpacePilot Settings.app not found" }
    NSWorkspace.shared.openApplication(at: url, configuration: .init())
    return "openSettings: opened \(url.path)"
}
