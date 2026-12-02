// spp-daemon: device model, report parsing, configuration and processing (no I/O).
// Report format: docs/device/reports.md (our own black-box observations).

import Foundation

/// Axes in the device's own frame: X right, Y toward the user, Z down (right-handed); rotations
/// follow the right-hand rule about the same axes. Conversion to an app's frame happens in Phase 3.
enum Axis: Int, CaseIterable {
    case tx, ty, tz, rx, ry, rz
    var name: String { ["tx", "ty", "tz", "rx", "ry", "rz"][rawValue] }
}

/// One 6-DoF sample plus the button bitmask.
struct Frame: Equatable {
    var axes = [Int](repeating: 0, count: 6)
    var buttons: UInt32 = 0
    var isZero: Bool { axes.allSatisfy { $0 == 0 } }
}

/// Report ID 3 payload bit → name (dual-function keys: the firmware sends the second bit when held).
let buttonNames: [Int: String] = [
    0: "Menu", 1: "Fit", 2: "Top", 3: "Left", 4: "Right", 5: "Front", 6: "Bottom", 7: "Back",
    8: "Roll CW", 9: "Roll CCW", 10: "ISO1", 11: "ISO2", 12: "1", 13: "2", 14: "3", 15: "4", 16: "5",
    17: "6", 18: "7", 19: "8", 20: "9", 21: "10", 22: "Esc", 23: "Alt", 24: "Shift", 25: "Ctrl",
    26: "Rotation", 27: "Pan/Zoom", 28: "Dominant", 29: "+", 30: "−",
]

func buttonList(_ mask: UInt32) -> String {
    (0..<32).filter { mask & (1 << $0) != 0 }.map { buttonNames[$0] ?? "bit\($0)" }.joined(separator: "+")
}

/// Turns raw HID input reports into frames and button events.
struct ReportParser {
    enum Event: Equatable {
        case motion(Frame)                       // complete translation+rotation pair
        case buttons(old: UInt32, new: UInt32)   // ID 3 changed
    }

    private(set) var current = Frame()

    /// `bytes` is the report buffer as macOS delivers it (byte 0 = report ID).
    mutating func feed(id: UInt32, bytes: [UInt8]) -> Event? {
        let p = (bytes.first == UInt8(truncatingIfNeeded: id)) ? Array(bytes.dropFirst()) : bytes
        switch id {
        case 1, 2:
            guard p.count >= 6 else { return nil }
            let base = id == 1 ? 0 : 3
            for i in 0..<3 {
                let v = Int(Int16(bitPattern: UInt16(p[2 * i]) | UInt16(p[2 * i + 1]) << 8))
                current.axes[base + i] = max(-512, min(512, v))
            }
            // The device sends ID 1 then ID 2 eight ms later; publish when the pair is complete.
            return id == 2 ? .motion(current) : nil
        case 3:
            guard p.count >= 4 else { return nil }
            let v = UInt32(p[0]) | UInt32(p[1]) << 8 | UInt32(p[2]) << 16 | UInt32(p[3]) << 24
            let old = current.buttons
            current.buttons = v & 0x7FFF_FFFF
            return old == current.buttons ? nil : .buttons(old: old, new: current.buttons)
        default:
            return nil
        }
    }
}

/// What a button does. `action`: "key" (press `key` with optional `modifiers` while the button is held),
/// "speedUp", "speedDown", "speedReset", "toggleRotation", "toggleTranslation", "toggleDominant", "none".
struct ButtonAction: Codable, Equatable {
    var action: String
    var key: String?
    var modifiers: [String]?

    static func key(_ k: String, _ mods: [String]? = nil) -> ButtonAction { ButtonAction(action: "key", key: k, modifiers: mods) }
    static func fn(_ a: String) -> ButtonAction { ButtonAction(action: a, key: nil, modifiers: nil) }
}

struct AppProfile: Codable, Equatable {
    var name: String?
    var buttons: [String: ButtonAction]
}

/// User settings, stored as JSON in ~/Library/Application Support/spp/config.json.
struct Config: Codable, Equatable {
    /// Defaults for every app. Keys are button names (`buttonNames`). Views and 1–10 have no default
    /// keystroke because Fusion has no fixed shortcuts for them; assign your own.
    static let defaultButtons: [String: ButtonAction] = [
        "Esc": .key("escape"), "Ctrl": .key("control"), "Alt": .key("option"), "Shift": .key("shift"),
        "+": .fn("speedUp"), "−": .fn("speedDown"),
        "Rotation": .fn("toggleRotation"), "Pan/Zoom": .fn("toggleTranslation"), "Dominant": .fn("toggleDominant"),
        "Fit": .key("f6"),   // Fusion: "Fit" (verify; reassign if your shortcut differs)
        "Menu": .fn("openSettings"),   // like 3DxWare: Menu opens the driver settings
    ]

    var buttons = Config.defaultButtons                      // global mapping
    var apps: [String: AppProfile] = [:]                     // per bundle ID, overrides `buttons`

    /// Effective mapping for an app: global defaults, overridden by the app's own entries.
    /// Double-click actions ("<button>:double") are dropped unless `doubleClick` is on (opt-in).
    func mapping(for bundleID: String?) -> [String: ButtonAction] {
        var m = buttons
        if let id = bundleID, let p = apps[id] { m = m.merging(p.buttons) { _, app in app } }
        return doubleClick ? m : m.filter { !$0.key.hasSuffix(":double") }
    }

    func save(_ path: String) -> String {
        do {
            try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent,
                                                    withIntermediateDirectories: true)
            try json().write(toFile: path, atomically: true, encoding: .utf8)
            return "saved \(path)"
        } catch { return "save failed: \(error)" }
    }

    var speed = 1.0                                          // global multiplier
    var deadzone = 15                                        // raw counts (of ±500), per axis
    var scale = [Double](repeating: 1, count: 6)             // per axis: tx ty tz rx ry rz
    var invert = [Bool](repeating: false, count: 6)          // per axis
    var lockTranslation = false
    var lockRotation = false
    var dominant = false                                     // only the strongest axis passes
    var outputHz = 60.0                                      // steady re-send rate while moving (0 = device rate)
    var paused = false                                       // no motion or button actions while paused
    var lcdBrightness = 100                                  // LCD backlight 0…100 %
    var puckLight = true                                     // blue LED ring under the puck
    var doubleClick = false                                  // opt-in: double-click actions per button

    init() {}

    init(from d: Decoder) throws {  // every key optional, so old config files keep working
        let c = try d.container(keyedBy: CodingKeys.self)
        let def = Config()
        speed = try c.decodeIfPresent(Double.self, forKey: .speed) ?? def.speed
        deadzone = try c.decodeIfPresent(Int.self, forKey: .deadzone) ?? def.deadzone
        scale = try c.decodeIfPresent([Double].self, forKey: .scale) ?? def.scale
        invert = try c.decodeIfPresent([Bool].self, forKey: .invert) ?? def.invert
        lockTranslation = try c.decodeIfPresent(Bool.self, forKey: .lockTranslation) ?? def.lockTranslation
        lockRotation = try c.decodeIfPresent(Bool.self, forKey: .lockRotation) ?? def.lockRotation
        dominant = try c.decodeIfPresent(Bool.self, forKey: .dominant) ?? def.dominant
        outputHz = max(0, min(240, try c.decodeIfPresent(Double.self, forKey: .outputHz) ?? def.outputHz))
        paused = try c.decodeIfPresent(Bool.self, forKey: .paused) ?? def.paused
        lcdBrightness = max(0, min(100, try c.decodeIfPresent(Int.self, forKey: .lcdBrightness) ?? def.lcdBrightness))
        puckLight = try c.decodeIfPresent(Bool.self, forKey: .puckLight) ?? def.puckLight
        doubleClick = try c.decodeIfPresent(Bool.self, forKey: .doubleClick) ?? def.doubleClick
        // file entries overlay the defaults, so adding one mapping doesn't drop the others
        let fileButtons = try c.decodeIfPresent([String: ButtonAction].self, forKey: .buttons) ?? [:]
        buttons = def.buttons.merging(fileButtons) { _, f in f }
        apps = try c.decodeIfPresent([String: AppProfile].self, forKey: .apps) ?? [:]
        if scale.count != 6 { scale = def.scale }
        if invert.count != 6 { invert = def.invert }
        deadzone = max(0, min(400, deadzone))
        speed = max(0, min(10, speed))
    }

    static var defaultPath: String {
        NSHomeDirectory() + "/Library/Application Support/spp/config.json"
    }

    static func load(_ path: String) -> (Config, String) {
        guard let data = FileManager.default.contents(atPath: path) else { return (Config(), "no config file, using defaults") }
        do { return (try JSONDecoder().decode(Config.self, from: data), "loaded \(path)") }
        catch { return (Config(), "config error (\(error)), using defaults") }
    }

    func json() -> String {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return String(data: (try? e.encode(self)) ?? Data(), encoding: .utf8) ?? "{}"
    }
}

/// Applies deadzone, locks, dominant axis, invert, per-axis scale and speed. Output is in the same
/// units as the input (≈ ±500 at full deflection, times scale × speed), clamped to Int16.
func process(_ f: Frame, _ cfg: Config) -> Frame {
    var out = f
    let dz = cfg.deadzone
    for i in 0..<6 {
        let v = f.axes[i]
        // deadzone with rescaling, so full deflection still reaches ±500
        out.axes[i] = abs(v) <= dz ? 0 : (v > 0 ? 1 : -1) * (abs(v) - dz) * 500 / max(1, 500 - dz)
    }
    if cfg.lockTranslation { for i in 0..<3 { out.axes[i] = 0 } }
    if cfg.lockRotation { for i in 3..<6 { out.axes[i] = 0 } }
    if cfg.dominant, let m = (0..<6).max(by: { abs(out.axes[$0]) < abs(out.axes[$1]) }) {
        for i in 0..<6 where i != m { out.axes[i] = 0 }
    }
    for i in 0..<6 {
        var v = Double(out.axes[i]) * cfg.scale[i] * cfg.speed
        if cfg.invert[i] { v = -v }
        out.axes[i] = Int(max(-32767, min(32767, v.rounded())))
    }
    return out
}

func describe(_ f: Frame) -> String {
    let a = f.axes.map { String(format: "%+5d", $0) }
    return "T[\(a[0]) \(a[1]) \(a[2])]  R[\(a[3]) \(a[4]) \(a[5])]" + (f.buttons != 0 ? "  btn \(buttonList(f.buttons))" : "")
}
