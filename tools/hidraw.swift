// hidraw — Phase 0 helper for the SpacePilot Pro project.
//
//   hidraw list                          every HID device macOS knows about
//   hidraw descriptor [match] [--out F]  report descriptor(s) as hex
//   hidraw read [match] [options]        print every input report with a timestamp
//   hidraw guided [match] [--out F]      interactive axis + button capture → JSONL log
//
// match:   --vid 0x046d --pid 0xc629    (the defaults for read/guided/descriptor)
//          --any                         drop the VID/PID filter
// options: --seize          open with kIOHIDOptionsTypeSeizeDevice (exclusive)
//          --duration SEC   stop after SEC seconds
//          --out FILE       also write every report to FILE as JSON lines
//          --quiet          don't print reports (use with --out)
//
// Uses only Apple's public IOKit HID API and never writes to the device.
// Byte 0 of each printed report is the report ID (macOS includes it in the buffer
// for devices that use numbered reports).

import Foundation
import IOKit
import IOKit.hid

setvbuf(stdout, nil, _IOLBF, 0)

// MARK: - small helpers

func die(_ msg: String) -> Never {
    FileHandle.standardError.write(("hidraw: " + msg + "\n").data(using: .utf8)!)
    exit(1)
}

func usage() -> Never {
    print("""
    usage: hidraw list
           hidraw descriptor [--vid V] [--pid P | --any] [--out FILE]
           hidraw read       [--vid V] [--pid P | --any] [--seize] [--duration S] [--out FILE] [--quiet]
           hidraw guided     [--vid V] [--pid P | --any] [--seize] [--out FILE]
    defaults: --vid 0x046d --pid 0xc629 (SpacePilot Pro)
    """)
    exit(2)
}

func parseNumber(_ s: String) -> Int? {
    let t = s.lowercased()
    return t.hasPrefix("0x") ? Int(t.dropFirst(2), radix: 16) : Int(t)
}

private let hexDigits = Array("0123456789abcdef".utf8)
func hexString(_ bytes: [UInt8], separator: Bool = true) -> String {
    var out = [UInt8]()
    out.reserveCapacity(bytes.count * 3)
    for (i, b) in bytes.enumerated() {
        if separator && i > 0 { out.append(0x20) }
        out.append(hexDigits[Int(b >> 4)])
        out.append(hexDigits[Int(b & 0xF)])
    }
    return String(decoding: out, as: UTF8.self)
}

func ioErr(_ r: IOReturn) -> String {
    let code = UInt32(bitPattern: r)
    let names: [UInt32: String] = [
        0xe000_02c0: "kIOReturnNoDevice",
        0xe000_02c1: "kIOReturnNotPrivileged",
        0xe000_02c5: "kIOReturnExclusiveAccess: another process or driver has seized the device",
        0xe000_02cd: "kIOReturnNotOpen",
        0xe000_02e2: "kIOReturnNotPermitted: macOS privacy block; allow your terminal app under "
            + "System Settings → Privacy & Security → Input Monitoring, then restart it",
        0xe000_02f0: "kIOReturnNotFound",
    ]
    return String(format: "0x%08x", code) + (names[code].map { " (\($0))" } ?? "")
}

var timebase = mach_timebase_info_data_t()
mach_timebase_info(&timebase)
let startTicks = mach_absolute_time()
func seconds(_ ticks: UInt64) -> Double {
    Double(Int64(bitPattern: ticks &- startTicks)) * Double(timebase.numer) / Double(timebase.denom) / 1e9
}

// MARK: - options

struct Options {
    var command = ""
    var vid: Int? = 0x046d
    var pid: Int? = 0xc629
    var explicitMatch = false
    var seize = false
    var duration: Double?
    var out: String?
    var quiet = false
}

func parseArgs() -> Options {
    var o = Options()
    var args = Array(CommandLine.arguments.dropFirst())
    guard !args.isEmpty else { usage() }
    o.command = args.removeFirst()
    while !args.isEmpty {
        let a = args.removeFirst()
        func value() -> String {
            guard !args.isEmpty else { die("missing value for \(a)") }
            return args.removeFirst()
        }
        switch a {
        case "--vid":
            guard let v = parseNumber(value()) else { die("bad --vid") }
            o.vid = v; o.explicitMatch = true
        case "--pid":
            guard let v = parseNumber(value()) else { die("bad --pid") }
            o.pid = v; o.explicitMatch = true
        case "--any": o.vid = nil; o.pid = nil; o.explicitMatch = true
        case "--seize": o.seize = true
        case "--duration":
            guard let d = Double(value()) else { die("bad --duration") }
            o.duration = d
        case "--out", "--jsonl": o.out = value()
        case "--quiet": o.quiet = true
        case "-h", "--help": usage()
        default: die("unknown option \(a)")
        }
    }
    return o
}

// MARK: - device properties

func prop(_ d: IOHIDDevice, _ k: String) -> CFTypeRef? { IOHIDDeviceGetProperty(d, k as CFString) }
func num(_ d: IOHIDDevice, _ k: String) -> Int? { (prop(d, k) as? NSNumber)?.intValue }
func str(_ d: IOHIDDevice, _ k: String) -> String? { prop(d, k) as? String }
func bytes(_ d: IOHIDDevice, _ k: String) -> [UInt8]? { (prop(d, k) as? Data).map { [UInt8]($0) } }

func shortName(_ d: IOHIDDevice) -> String {
    String(format: "%04x:%04x/%x:%x", num(d, kIOHIDVendorIDKey) ?? 0, num(d, kIOHIDProductIDKey) ?? 0,
           num(d, kIOHIDPrimaryUsagePageKey) ?? 0, num(d, kIOHIDPrimaryUsageKey) ?? 0)
}

func describe(_ d: IOHIDDevice) -> String {
    var lines = [String]()
    lines.append(String(format: "%04x:%04x  %@ / %@", num(d, kIOHIDVendorIDKey) ?? 0, num(d, kIOHIDProductIDKey) ?? 0,
                        str(d, kIOHIDManufacturerKey) ?? "?", str(d, kIOHIDProductKey) ?? "?"))
    var pairs = [String]()
    if let arr = prop(d, kIOHIDDeviceUsagePairsKey) as? [[String: Any]] {
        for p in arr {
            let page = (p[kIOHIDDeviceUsagePageKey] as? NSNumber)?.intValue ?? 0
            let use = (p[kIOHIDDeviceUsageKey] as? NSNumber)?.intValue ?? 0
            pairs.append(String(format: "%x:%x", page, use))
        }
    }
    lines.append("    transport=\(str(d, kIOHIDTransportKey) ?? "?")"
        + String(format: " location=0x%08x", num(d, kIOHIDLocationIDKey) ?? 0)
        + " version=\(num(d, kIOHIDVersionNumberKey).map { String(format: "0x%04x", $0) } ?? "?")"
        + " usages=[\(pairs.joined(separator: " "))]")
    lines.append("    maxReport in/out/feature=\(num(d, kIOHIDMaxInputReportSizeKey) ?? 0)/"
        + "\(num(d, kIOHIDMaxOutputReportSizeKey) ?? 0)/\(num(d, kIOHIDMaxFeatureReportSizeKey) ?? 0)"
        + " reportDescriptor=\(bytes(d, kIOHIDReportDescriptorKey)?.count ?? 0) bytes")
    return lines.joined(separator: "\n")
}

func makeManager(_ o: Options, matchAll: Bool) -> IOHIDManager {
    let m = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
    var match = [String: Any]()
    if !matchAll {
        if let v = o.vid { match[kIOHIDVendorIDKey] = v }
        if let p = o.pid { match[kIOHIDProductIDKey] = p }
    }
    IOHIDManagerSetDeviceMatching(m, match.isEmpty ? nil : match as CFDictionary)
    return m
}

func devices(_ m: IOHIDManager) -> [IOHIDDevice] {
    guard let set = IOHIDManagerCopyDevices(m) else { return [] }
    return (set as NSSet).allObjects.map { $0 as! IOHIDDevice }
        .sorted { (num($0, kIOHIDLocationIDKey) ?? 0, shortName($0)) < (num($1, kIOHIDLocationIDKey) ?? 0, shortName($1)) }
}

// MARK: - report decoding hints (prior-art guess, verified in Phase 0)

func payload(_ id: UInt32, _ b: [UInt8]) -> [UInt8] {
    (id != 0 && b.first == UInt8(truncatingIfNeeded: id)) ? Array(b.dropFirst()) : b
}

func int16s(_ p: [UInt8]) -> [Int] {
    stride(from: 0, to: p.count - 1, by: 2).map { Int(Int16(bitPattern: UInt16(p[$0]) | UInt16(p[$0 + 1]) << 8)) }
}

func hint(_ id: UInt32, _ b: [UInt8]) -> String {
    let p = payload(id, b)
    if (id == 1 || id == 2) && p.count % 2 == 0 && p.count <= 12 {
        return "int16le: " + int16s(p).map { String(format: "%6d", $0) }.joined(separator: " ")
    }
    var bits = [Int]()
    for (i, v) in p.enumerated() { for k in 0..<8 where v & (1 << k) != 0 { bits.append(i * 8 + k) } }
    return bits.isEmpty ? "bits: none" : "bits: " + bits.map(String.init).joined(separator: ",")
}

// MARK: - capture state

final class Capture {
    let lock = NSLock()
    var quiet = false
    var log: FileHandle?
    var names: [UnsafeMutableRawPointer: String] = [:]
    var last: [String: [UInt8]] = [:]
    var counts: [String: Int] = [:]
    // guided mode
    var windowLabel: String?
    var window: [(key: String, id: UInt32, bytes: [UInt8])] = []
    var motionKeys = Set<String>()
    var buttonMode = false
    var rising: [(key: String, byte: Int, bit: Int)] = []

    func writeLog(_ line: String) {
        guard let log else { return }
        log.write((line + "\n").data(using: .utf8)!)
    }

    func logEvent(_ dict: [String: Any]) {
        var d = dict
        d["t"] = (seconds(mach_absolute_time()) * 1e6).rounded() / 1e6
        if let data = try? JSONSerialization.data(withJSONObject: d, options: [.sortedKeys]),
           let s = String(data: data, encoding: .utf8) {
            lock.lock(); writeLog(s); lock.unlock()
        }
    }

    func attach(_ dev: IOHIDDevice) {
        lock.lock(); defer { lock.unlock() }
        let ptr = Unmanaged.passUnretained(dev).toOpaque()
        let name = shortName(dev)
        names[ptr] = name
        print("+ attached \(name)\n" + describe(dev))
        if let desc = bytes(dev, kIOHIDReportDescriptorKey) {
            writeLog("{\"event\":\"attach\",\"dev\":\"\(name)\",\"descriptor\":\"\(hexString(desc, separator: false))\"}")
        }
    }

    func detach(_ dev: IOHIDDevice) {
        lock.lock(); defer { lock.unlock() }
        let ptr = Unmanaged.passUnretained(dev).toOpaque()
        print("- removed \(names[ptr] ?? shortName(dev))")
        writeLog("{\"event\":\"remove\",\"dev\":\"\(names[ptr] ?? "?")\"}")
        names[ptr] = nil
    }

    func report(_ sender: UnsafeMutableRawPointer?, _ id: UInt32, _ b: [UInt8], _ ticks: UInt64) {
        lock.lock(); defer { lock.unlock() }
        let dev = sender.flatMap { names[$0] } ?? "?"
        let key = "\(dev)#\(id)"
        let t = seconds(ticks)
        counts[key, default: 0] += 1
        if !quiet {
            print(String(format: "%11.6f  %@  id=%02x len=%2d  ", t, dev, id, b.count) + hexString(b) + "   " + hint(id, b))
        }
        writeLog(String(format: "{\"t\":%.6f,\"dev\":\"%@\",\"id\":%u,\"hex\":\"%@\"%@}", t, dev, id,
                        hexString(b, separator: false), windowLabel.map { ",\"step\":\"\($0)\"" } ?? ""))
        if windowLabel != nil { window.append((key, id, b)) }
        if buttonMode {
            let prev = last[key] ?? [UInt8](repeating: 0, count: b.count)
            for i in 0..<b.count {
                let up = b[i] & ~(i < prev.count ? prev[i] : 0)
                for k in 0..<8 where up & (1 << k) != 0 { rising.append((key, i, k)) }
            }
        }
        last[key] = b
    }

    func startWindow(_ label: String) {
        lock.lock(); windowLabel = label; window = []; lock.unlock()
    }

    /// Ends a guided-mode window and summarises what moved during it.
    func endWindow() -> String {
        lock.lock(); defer { lock.unlock() }
        let w = window
        windowLabel = nil
        window = []
        if w.isEmpty { return "no reports" }
        var parts = [String]()
        let keys = Array(Set(w.map { $0.key })).sorted()
        for key in keys {
            let rows = w.filter { $0.key == key }
            let p0 = payload(rows[0].id, rows[0].bytes)
            var desc = "\(key) n=\(rows.count)"
            if p0.count % 2 == 0 && p0.count >= 2 {
                var peak = [Int](repeating: 0, count: p0.count / 2)
                for r in rows {
                    for (i, v) in int16s(payload(r.id, r.bytes)).enumerated() where i < peak.count && abs(v) > abs(peak[i]) {
                        peak[i] = v
                    }
                }
                desc += " peak int16le [" + peak.map { String(format: "%+6d", $0) }.joined(separator: " ") + "]"
                if peak.contains(where: { abs($0) > 20 }) { motionKeys.insert(key) }
            } else {
                var changed = Set<Int>()
                for r in rows { for (i, v) in payload(r.id, r.bytes).enumerated() where i < p0.count && v != p0[i] { changed.insert(i) } }
                desc += " changed bytes \(changed.sorted())"
            }
            parts.append(desc)
        }
        return parts.joined(separator: "\n      ")
    }

    func setButtonMode(_ on: Bool) {
        lock.lock(); buttonMode = on; rising = []; lock.unlock()
    }

    func takeRising() -> [(key: String, byte: Int, bit: Int)] {
        lock.lock(); defer { rising = []; lock.unlock() }
        return rising
    }

    func summary() -> String {
        lock.lock(); defer { lock.unlock() }
        if counts.isEmpty { return "no input reports received" }
        return "reports received: " + counts.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: "  ")
    }
}

let capture = Capture()

// MARK: - commands

func cmdList(_ o: Options) {
    let m = makeManager(o, matchAll: !o.explicitMatch)
    let devs = devices(m)
    if devs.isEmpty { print("no HID devices matched") }
    for d in devs { print(describe(d)) }
}

func cmdDescriptor(_ o: Options) {
    let m = makeManager(o, matchAll: false)
    let devs = devices(m)
    if devs.isEmpty { die("no matching HID device (is it plugged in? try `hidraw list`)") }
    var out = ""
    for d in devs {
        guard let desc = bytes(d, kIOHIDReportDescriptorKey) else { continue }
        out += "# \(shortName(d)) \(str(d, kIOHIDProductKey) ?? "") (\(desc.count) bytes)\n"
        for off in stride(from: 0, to: desc.count, by: 16) {
            out += hexString(Array(desc[off..<min(off + 16, desc.count)])) + "\n"
        }
    }
    print(out, terminator: "")
    if let path = o.out {
        do { try out.write(toFile: path, atomically: true, encoding: .utf8) } catch { die("cannot write \(path): \(error)") }
    }
}

func openForReading(_ o: Options) -> IOHIDManager {
    let m = makeManager(o, matchAll: false)
    let matchCB: IOHIDDeviceCallback = { _, _, _, dev in capture.attach(dev) }
    let removeCB: IOHIDDeviceCallback = { _, _, _, dev in capture.detach(dev) }
    let reportCB: IOHIDReportWithTimeStampCallback = { _, _, sender, _, id, report, len, ts in
        capture.report(sender, id, Array(UnsafeBufferPointer(start: report, count: len)), ts)
    }
    IOHIDManagerRegisterDeviceMatchingCallback(m, matchCB, nil)
    IOHIDManagerRegisterDeviceRemovalCallback(m, removeCB, nil)
    IOHIDManagerRegisterInputReportWithTimeStampCallback(m, reportCB, nil)
    IOHIDManagerScheduleWithRunLoop(m, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
    let opts = IOOptionBits(o.seize ? kIOHIDOptionsTypeSeizeDevice : kIOHIDOptionsTypeNone)
    let r = IOHIDManagerOpen(m, opts)
    let target = o.vid.map { String(format: "%04x", $0) } ?? "*"
    let ptarget = o.pid.map { String(format: "%04x", $0) } ?? "*"
    print("listening for \(target):\(ptarget)\(o.seize ? " (seize)" : ""); IOHIDManagerOpen → \(r == kIOReturnSuccess ? "ok" : ioErr(r))")
    if r != kIOReturnSuccess && devices(m).isEmpty == false {
        print("! open failed; reports may not arrive. If 3DconnexionHelper is running, quit it first.")
    }
    if devices(m).isEmpty { print("  (no matching device yet — plug it in; hot-plug is handled)") }
    return m
}

func installStop(_ o: Options, extra: (() -> Void)? = nil) {
    let finish = {
        extra?()
        print("\n" + capture.summary())
        if let path = o.out { print("log: \(path)") }
        exit(0)
    }
    signal(SIGINT, SIG_IGN)
    let src = DispatchSource.makeSignalSource(signal: SIGINT, queue: .main)
    src.setEventHandler(handler: finish)
    src.resume()
    sigSource = src
    if let d = o.duration { DispatchQueue.main.asyncAfter(deadline: .now() + d, execute: finish) }
}
var sigSource: DispatchSourceSignal?

func openLog(_ o: Options) {
    guard let path = o.out else { return }
    FileManager.default.createFile(atPath: path, contents: nil)
    guard let h = FileHandle(forWritingAtPath: path) else { die("cannot write \(path)") }
    capture.log = h
}

func cmdRead(_ o: Options) {
    capture.quiet = o.quiet
    openLog(o)
    capture.logEvent(["event": "start", "mode": "read", "seize": o.seize])
    let m = openForReading(o)
    _ = m
    print("hint column assumes the prior-art layout (ID 1/2 = 3 × int16 LE, others = bitmask) — unverified.")
    installStop(o)
    CFRunLoopRun()
}

let axisSteps: [(String, String)] = [
    ("rest", "Take your hand OFF the cap (baseline)"),
    ("slide_right", "Slide the cap to the RIGHT"),
    ("slide_left", "Slide the cap to the LEFT"),
    ("slide_away", "Slide the cap AWAY from you"),
    ("slide_toward", "Slide the cap TOWARDS you"),
    ("pull_up", "PULL the cap UP"),
    ("push_down", "PUSH the cap DOWN"),
    ("tilt_away", "TILT the cap forward (front edge down, away from you)"),
    ("tilt_toward", "TILT the cap backward (towards you)"),
    ("tilt_right", "TILT the cap to the RIGHT (right edge down)"),
    ("tilt_left", "TILT the cap to the LEFT"),
    ("twist_cw", "TWIST the cap CLOCKWISE (seen from above)"),
    ("twist_ccw", "TWIST the cap COUNTER-CLOCKWISE"),
]

func guidedScript(_ o: Options) {
    print("""

    ── Guided capture ─────────────────────────────────────────────────────────
    Part 1: puck axes (\(axisSteps.count) steps). Sit in front of the SpacePilot Pro as you
    normally would (LCD facing you). For each step: press Enter, put your hand on
    the cap within ~1 s and HOLD the motion with moderate force until the
    summary appears (3 s). Do only that ONE motion.
    """)
    for (i, step) in axisSteps.enumerated() {
        print("\n[\(i + 1)/\(axisSteps.count)] \(step.1).  Press Enter to record…", terminator: "")
        guard readLine() != nil else { return }
        capture.logEvent(["event": "step_start", "step": step.0, "instruction": step.1])
        capture.startWindow(step.0)
        Thread.sleep(forTimeInterval: 3.0)
        let s = capture.endWindow()
        capture.logEvent(["event": "step_end", "step": step.0])
        print("    → \(s)\n    release.")
    }

    print("""

    Part 2: buttons. Keep your hand off the cap. For each button: press and release
    it ONCE, then type the label printed on it (e.g. 1, Fit, T, Esc, Menu, +) and press
    Enter. Type `skip` to discard a mistaken press and `done` when every button is done.
    """)
    var table = [(String, String)]()
    while true {
        capture.setButtonMode(true)
        print("button> ", terminator: "")
        guard let line = readLine()?.trimmingCharacters(in: .whitespaces) else { break }
        if line.lowercased() == "done" { break }
        let hits = capture.takeRising()
        if line.lowercased() == "skip" || line.isEmpty { continue }
        let motion = capture.motionKeys
        let real = hits.filter { !motion.contains($0.key) }
        let use = real.isEmpty ? hits : real
        if use.isEmpty {
            print("  nothing detected for \(line). Press the button, THEN type the label.")
            continue
        }
        let desc = use.map { "\($0.key) byte\($0.byte) bit\($0.bit)" }.joined(separator: ", ")
        print("  \(line): \(desc)\(real.isEmpty ? "  (only motion reports changed; check)" : "")")
        table.append((line, desc))
        capture.logEvent(["event": "button", "label": line,
                          "hits": use.map { ["key": $0.key, "byte": $0.byte, "bit": $0.bit] }])
    }
    capture.setButtonMode(false)
    print("\nButtons recorded: \(table.count)")
    for (l, d) in table { print("  \(l.padding(toLength: 8, withPad: " ", startingAt: 0)) \(d)") }
}

func cmdGuided(_ o: Options) {
    var o = o
    if o.out == nil {
        let f = DateFormatter(); f.dateFormat = "yyyyMMdd-HHmmss"
        o.out = "capture-\(f.string(from: Date())).jsonl"
    }
    capture.quiet = true
    openLog(o)
    capture.logEvent(["event": "start", "mode": "guided", "seize": o.seize])
    let m = openForReading(o)
    _ = m
    installStop(o)
    Thread.detachNewThread {
        Thread.sleep(forTimeInterval: 0.5)
        guidedScript(o)
        capture.logEvent(["event": "end"])
        DispatchQueue.main.async {
            print("\n" + capture.summary())
            print("log saved to \(o.out!)")
            exit(0)
        }
    }
    CFRunLoopRun()
}

// MARK: - main

let opts = parseArgs()
switch opts.command {
case "list": cmdList(opts)
case "descriptor": cmdDescriptor(opts)
case "read": cmdRead(opts)
case "guided": cmdGuided(opts)
default: usage()
}
