// spp-daemon: press / hold / double-click per button.
//
// - Hold: keys with a firmware long press (1–5, T, F, R, ISO1, 90°) already report it as a separate button
//   ("6"…"10", Bottom, Back, Left, ISO2, Roll CCW). For every other key the driver times the hold ("<name>:hold").
// - Double-click: two taps within `doubleWindow` ("<name>:double"), for any key.
// Opt-in: a key with no hold/double action assigned bypasses this engine completely (instant, and modifier keys
// stay real held modifiers). A managed key fires its actions as taps.

import Foundation

/// Primary button → the button its firmware long press reports.
let firmwareHold: [String: String] = ["1": "6", "2": "7", "3": "8", "4": "9", "5": "10", "Top": "Bottom", "Front": "Back",
                                      "Right": "Left", "ISO1": "ISO2", "Roll CW": "Roll CCW"]

extension Dictionary where Key == String, Value == ButtonAction {
    func assigned(_ name: String) -> ButtonAction? {
        guard let a = self[name], a.action != "none" else { return nil }
        return a
    }
}

final class GestureEngine {
    var holdTime = 0.5       // s held → hold action (driver-timed keys only)
    var doubleWindow = 0.3   // s between taps → double-click
    /// Runs an action as a tap: (mapping key such as "Esc:hold", action).
    var run: ((String, ButtonAction) -> Void)?

    private struct Down { var consumed = false; var holdTimer: DispatchWorkItem? }
    private var down: [Int: Down] = [:]
    private var pendingSingle: [Int: DispatchWorkItem] = [:]

    /// Whether this button is handled here (it has a hold or double-click action) for the given mapping.
    static func manages(_ name: String, _ m: [String: ButtonAction]) -> Bool {
        m.assigned(name + ":double") != nil || (firmwareHold[name] == nil && m.assigned(name + ":hold") != nil)
    }

    func press(_ bit: Int, _ name: String, _ m: [String: ButtonAction]) {
        var d = Down()
        if firmwareHold[name] == nil, let h = m.assigned(name + ":hold") {
            let w = DispatchWorkItem { [weak self] in
                guard let self, var s = self.down[bit], !s.consumed else { return }
                s.consumed = true
                self.down[bit] = s
                self.pendingSingle.removeValue(forKey: bit)?.cancel()
                self.run?(name + ":hold", h)
            }
            d.holdTimer = w
            DispatchQueue.main.asyncAfter(deadline: .now() + holdTime, execute: w)
        }
        down[bit] = d
    }

    func release(_ bit: Int, _ name: String, _ m: [String: ButtonAction]) {
        guard let d = down.removeValue(forKey: bit) else { return }
        d.holdTimer?.cancel()
        if d.consumed { return }
        let single = m.assigned(name)
        if let dbl = m.assigned(name + ":double") {
            if let p = pendingSingle.removeValue(forKey: bit) {   // second tap in time → double-click
                p.cancel()
                run?(name + ":double", dbl)
                return
            }
            let w = DispatchWorkItem { [weak self] in          // no second tap → single click
                self?.pendingSingle[bit] = nil
                if let single { self?.run?(name, single) }
            }
            pendingSingle[bit] = w
            DispatchQueue.main.asyncAfter(deadline: .now() + doubleWindow, execute: w)
        } else if let single {
            run?(name, single)
        }
    }

    func reset() {
        for (_, d) in down { d.holdTimer?.cancel() }
        for (_, p) in pendingSingle { p.cancel() }
        down.removeAll()
        pendingSingle.removeAll()
    }
}
