// spp-daemon: turns SpacePilot Pro buttons into keystrokes or driver functions (Phase 4).
// Fusion registers for axes only, so, like 3DxWare in Legacy mode, the driver has to act on buttons itself.

import ApplicationServices
import Carbon.HIToolbox
import Foundation

/// Key names usable in config.json → macOS virtual key codes.
let keyCodes: [String: CGKeyCode] = {
    var m: [String: CGKeyCode] = [
        "escape": CGKeyCode(kVK_Escape), "return": CGKeyCode(kVK_Return), "tab": CGKeyCode(kVK_Tab),
        "space": CGKeyCode(kVK_Space), "delete": CGKeyCode(kVK_Delete), "forwarddelete": CGKeyCode(kVK_ForwardDelete),
        "left": CGKeyCode(kVK_LeftArrow), "right": CGKeyCode(kVK_RightArrow), "up": CGKeyCode(kVK_UpArrow),
        "down": CGKeyCode(kVK_DownArrow), "home": CGKeyCode(kVK_Home), "end": CGKeyCode(kVK_End),
        "pageup": CGKeyCode(kVK_PageUp), "pagedown": CGKeyCode(kVK_PageDown),
        "shift": CGKeyCode(kVK_Shift), "control": CGKeyCode(kVK_Control), "option": CGKeyCode(kVK_Option),
        "command": CGKeyCode(kVK_Command), "minus": CGKeyCode(kVK_ANSI_Minus), "equal": CGKeyCode(kVK_ANSI_Equal),
        "comma": CGKeyCode(kVK_ANSI_Comma), "period": CGKeyCode(kVK_ANSI_Period), "slash": CGKeyCode(kVK_ANSI_Slash),
    ]
    let letters: [(String, Int)] = [
        ("a", kVK_ANSI_A), ("b", kVK_ANSI_B), ("c", kVK_ANSI_C), ("d", kVK_ANSI_D), ("e", kVK_ANSI_E), ("f", kVK_ANSI_F),
        ("g", kVK_ANSI_G), ("h", kVK_ANSI_H), ("i", kVK_ANSI_I), ("j", kVK_ANSI_J), ("k", kVK_ANSI_K), ("l", kVK_ANSI_L),
        ("m", kVK_ANSI_M), ("n", kVK_ANSI_N), ("o", kVK_ANSI_O), ("p", kVK_ANSI_P), ("q", kVK_ANSI_Q), ("r", kVK_ANSI_R),
        ("s", kVK_ANSI_S), ("t", kVK_ANSI_T), ("u", kVK_ANSI_U), ("v", kVK_ANSI_V), ("w", kVK_ANSI_W), ("x", kVK_ANSI_X),
        ("y", kVK_ANSI_Y), ("z", kVK_ANSI_Z), ("0", kVK_ANSI_0), ("1", kVK_ANSI_1), ("2", kVK_ANSI_2), ("3", kVK_ANSI_3),
        ("4", kVK_ANSI_4), ("5", kVK_ANSI_5), ("6", kVK_ANSI_6), ("7", kVK_ANSI_7), ("8", kVK_ANSI_8), ("9", kVK_ANSI_9),
        ("f1", kVK_F1), ("f2", kVK_F2), ("f3", kVK_F3), ("f4", kVK_F4), ("f5", kVK_F5), ("f6", kVK_F6), ("f7", kVK_F7),
        ("f8", kVK_F8), ("f9", kVK_F9), ("f10", kVK_F10), ("f11", kVK_F11), ("f12", kVK_F12),
    ]
    for (k, v) in letters { m[k] = CGKeyCode(v) }
    return m
}()

let modifierFlags: [String: CGEventFlags] = [
    "shift": .maskShift, "control": .maskControl, "ctrl": .maskControl, "option": .maskAlternate, "alt": .maskAlternate,
    "command": .maskCommand, "cmd": .maskCommand,
]

/// Executes button actions. Keystrokes mirror the button: key down on press, key up on release, so the
/// SpacePilot's Esc/Ctrl/Alt/Shift act like held keyboard keys.
final class ButtonActions {
    /// Called for driver functions (speed, locks); returns a log line.
    var onFunction: ((String) -> String)?
    private var held: [Int: (code: CGKeyCode, flags: CGEventFlags)] = [:]   // bit → key currently down
    private let source = CGEventSource(stateID: .combinedSessionState)
    private var warnedPermission = false

    static func hasPermission() -> Bool { CGPreflightPostEventAccess() }

    /// Asks macOS to show the permission prompt (once). Returns the current state.
    static func requestPermission() -> Bool { CGRequestPostEventAccess() }

    func handle(old: UInt32, new: UInt32, mapping: [String: ButtonAction]) {
        for bit in 0..<31 {
            let m: UInt32 = 1 << bit
            guard (old ^ new) & m != 0, let name = buttonNames[bit] else { continue }
            let down = new & m != 0
            if !down, let h = held.removeValue(forKey: bit) {   // release whatever we pressed for this button
                post(h.code, down: false, flags: h.flags)
                continue
            }
            guard down, let a = mapping[name] else { continue }
            switch a.action {
            case "key":
                guard let k = a.key?.lowercased(), let code = keyCodes[k] else {
                    log("button \(name): unknown key '\(a.key ?? "")'")
                    continue
                }
                let flags = (a.modifiers ?? []).reduce(CGEventFlags()) { $0.union(modifierFlags[$1.lowercased()] ?? []) }
                post(code, down: true, flags: flags)
                held[bit] = (code, flags)
                log("button \(name) → key \(([String](a.modifiers ?? []) + [k]).joined(separator: "+"))")
            case "none":
                break
            default:
                log("button \(name) → \(onFunction?(a.action) ?? a.action)")
            }
        }
    }

    /// Releases every key we hold (device unplugged, daemon exiting).
    func releaseAll() {
        for (_, h) in held { post(h.code, down: false, flags: h.flags) }
        held.removeAll()
    }

    private func post(_ code: CGKeyCode, down: Bool, flags: CGEventFlags) {
        if !Self.hasPermission() {
            if !warnedPermission {
                warnedPermission = true
                log("keystrokes need permission: System Settings → Privacy & Security → Accessibility → enable spp-daemon "
                    + "(prompt requested: \(Self.requestPermission()))")
            }
            return
        }
        guard let e = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down) else { return }
        if !flags.isEmpty { e.flags = flags }
        e.post(tap: .cghidEventTap)
    }
}
