// lcdtest: Phase 5 probe. Does the SpacePilot Pro's LCD module (USB IF0 "SpacePilot PRO LCM") accept frames in
// the Logitech G19 LCD format?
//
// Frame format (from the LGPL-3.0 Logitech-G19-Linux-Daemon, logitech/g19.py; the G19 LCD device 046d:c229 has the
// same IF0 layout as the SpacePilot Pro: EP 0x81 interrupt IN = display keys (2 bytes), EP 0x02 bulk OUT = display):
//   512-byte header: 10 0F 00 58 02 00 00 00 00 00 00 3F 01 EF 00 0F, then bytes 0x10..0xFF, then 0x00..0xFF
//   + 320×240 pixels, RGB565 little-endian, column-major (x outer, y inner)  →  154,112 bytes per frame.
// Only the display frame is sent (no control/vendor requests). Uses Apple's public IOUSBHost API.
//
// usage: lcdtest [bars | text | solid R G B] [--listen SECONDS] [--hid]
//   --hid  also watch the HID interface (IF1) while listening: input reports and the vendor feature reports
//          5–11, 19, 20 (read-only GET_REPORT every 100 ms). The daemon must be stopped (it seizes IF1);
//          `make lcd-keys` does that and restarts it afterwards.

import AppKit
import Foundation
import IOKit.hid
import IOUSBHost

setvbuf(stdout, nil, _IOLBF, 0)
// HID-side state. Declared up here: top-level globals in main.swift are initialised in file order as the script runs.
var hidManager: IOHIDManager?
var hidDevice: IOHIDDevice?
var lastFeature: [UInt32: [UInt8]] = [:]
var hidStart = Date()

let W = 320, H = 240
var args = Array(CommandLine.arguments.dropFirst())
func opt(_ n: String) -> String? {
    guard let i = args.firstIndex(of: n), i + 1 < args.count else { return nil }
    defer { args.removeSubrange(i...(i + 1)) }
    return args[i + 1]
}
let listen = Double(opt("--listen") ?? "0") ?? 0
let watchHID = args.contains("--hid")
// --init: replay exactly what the Windows driver was observed to send (captures/windows-lcdkeys-20261202.pcapng):
// vendor OUT req 0x0a to IF0 with 64 00 00 00 00 00 00 00 f4, HID feature 0x13 = 1a, HID output 4 = 01 every 5 s.
let doInit = args.contains("--init")
args.removeAll { $0 == "--hid" || $0 == "--init" }
let mode = args.first ?? "bars"

// MARK: - image → RGB565 column-major

func rgb565(_ r: UInt8, _ g: UInt8, _ b: UInt8) -> UInt16 {
    (UInt16(r >> 3) << 11) | (UInt16(g >> 2) << 5) | UInt16(b >> 3)
}

/// Draws into a 320×240 RGBA bitmap (top-left origin) and returns RGBA bytes.
func render(_ draw: (CGContext) -> Void) -> [UInt8] {
    var px = [UInt8](repeating: 0, count: W * H * 4)
    px.withUnsafeMutableBytes { buf in
        let ctx = CGContext(data: buf.baseAddress, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W * 4,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.translateBy(x: 0, y: CGFloat(H))   // flip so y grows downward like the display
        ctx.scaleBy(x: 1, y: -1)
        draw(ctx)
    }
    return px
}

func frame(fromRGBA px: [UInt8]) -> [UInt8] {
    var f: [UInt8] = [0x10, 0x0F, 0x00, 0x58, 0x02, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x3F, 0x01, 0xEF, 0x00, 0x0F]
    for i in 16..<256 { f.append(UInt8(i)) }
    for i in 0..<256 { f.append(UInt8(i)) }
    f.reserveCapacity(512 + W * H * 2)
    for x in 0..<W {
        for y in 0..<H {
            let o = (y * W + x) * 4
            let v = rgb565(px[o], px[o + 1], px[o + 2])
            f.append(UInt8(v & 0xFF))
            f.append(UInt8(v >> 8))
        }
    }
    return f
}

let image: [UInt8]
switch mode {
case "solid":
    let c = args.dropFirst().compactMap { UInt8($0) }
    guard c.count == 3 else { print("usage: lcdtest solid R G B"); exit(2) }
    image = render { $0.setFillColor(red: CGFloat(c[0]) / 255, green: CGFloat(c[1]) / 255, blue: CGFloat(c[2]) / 255, alpha: 1)
        $0.fill(CGRect(x: 0, y: 0, width: W, height: H)) }
case "text":
    image = render { ctx in
        ctx.setFillColor(red: 0.08, green: 0.09, blue: 0.12, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: W, height: H))
        ctx.setStrokeColor(red: 0.2, green: 0.55, blue: 1, alpha: 1)
        ctx.setLineWidth(3)
        ctx.stroke(CGRect(x: 4, y: 4, width: W - 8, height: H - 8))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        func text(_ s: String, _ y: CGFloat, _ size: CGFloat, _ color: NSColor) {
            let a: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: size, weight: .semibold), .foregroundColor: color]
            let str = NSAttributedString(string: s, attributes: a)
            str.draw(at: CGPoint(x: (CGFloat(W) - str.size().width) / 2, y: y))
        }
        text("spacepilot-mac", 60, 30, .white)
        text("LCD test · G19 frame format", 110, 16, NSColor(red: 0.45, green: 0.75, blue: 1, alpha: 1))
        text("top-left ↖  red · green · blue ↘ bottom-right", 150, 12, .lightGray)
        NSGraphicsContext.restoreGraphicsState()
        // orientation markers: red top-left, green centre, blue bottom-right
        ctx.setFillColor(red: 1, green: 0, blue: 0, alpha: 1); ctx.fill(CGRect(x: 10, y: 10, width: 24, height: 24))
        ctx.setFillColor(red: 0, green: 1, blue: 0, alpha: 1); ctx.fill(CGRect(x: 148, y: 190, width: 24, height: 24))
        ctx.setFillColor(red: 0, green: 0, blue: 1, alpha: 1); ctx.fill(CGRect(x: W - 34, y: H - 34, width: 24, height: 24))
    }
default:  // "bars": 8 vertical colour bars, left to right: white yellow cyan green magenta red blue black
    let bars: [(CGFloat, CGFloat, CGFloat)] = [(1, 1, 1), (1, 1, 0), (0, 1, 1), (0, 1, 0), (1, 0, 1), (1, 0, 0), (0, 0, 1), (0, 0, 0)]
    image = render { ctx in
        for (i, c) in bars.enumerated() {
            ctx.setFillColor(red: c.0, green: c.1, blue: c.2, alpha: 1)
            ctx.fill(CGRect(x: i * W / 8, y: 0, width: W / 8, height: H))
        }
    }
}
let bytes = frame(fromRGBA: image)
print("frame: \(mode), \(bytes.count) bytes (512 header + \(W)×\(H)×2)")

// MARK: - USB

let dict = IOUSBHostInterface.__createMatchingDictionary(
    withVendorID: 0x046d, productID: 0xc629, bcdDevice: nil, interfaceNumber: 0, configurationValue: 1,
    interfaceClass: nil, interfaceSubclass: nil, interfaceProtocol: nil, speed: nil, productIDArray: nil)
let service = IOServiceGetMatchingService(kIOMainPortDefault, dict.takeRetainedValue())
guard service != 0 else { print("SpacePilot Pro LCD interface (IF0) not found"); exit(1) }
let queue = DispatchQueue(label: "lcd")
do {
    let iface = try IOUSBHostInterface(__ioService: service, options: [], queue: queue, interestHandler: nil)
    IOObjectRelease(service)
    print("IF0 opened")
    let out = try iface.copyPipe(withAddress: 0x02)
    let buf = try iface.ioData(withCapacity: bytes.count)
    bytes.withUnsafeBytes { memcpy(buf.mutableBytes, $0.baseAddress, bytes.count) }
    var sent: UInt = 0
    let t0 = Date()
    do {
        try out.__sendIORequest(with: buf, bytesTransferred: &sent, completionTimeout: 2)
        print(String(format: "bulk OUT 0x02: OK, %lu of %d bytes in %.1f ms", sent, bytes.count, Date().timeIntervalSince(t0) * 1000))
    } catch {
        print("bulk OUT 0x02 failed after \(sent) bytes: \(error)")
    }
    if listen > 0 {
        let inPipe = try iface.copyPipe(withAddress: 0x81)
        // exactly wMaxPacketSize (2): a 2-byte report is a FULL packet, so a bigger request would wait for 32 of them
        let kbuf = try iface.ioData(withCapacity: 2)
        print("listening on EP 0x81 (LCD keys) for \(listen) s…")
        // interrupt endpoints take async requests without a timeout (a sync request with timeout → kIOReturnBadArgument)
        let start = Date()
        var last: [UInt8] = []
        var reads = 0
        func arm() {
            do {
                try inPipe.enqueueIORequest(with: kbuf, completionTimeout: 0) { status, n in
                    guard status == kIOReturnSuccess else {
                        if status != kIOReturnAborted {
                            print(String(format: "%6.2f s  EP 0x81 error 0x%08x; re-arming", Date().timeIntervalSince(start), UInt32(bitPattern: status)))
                            arm()
                        }
                        return
                    }
                    reads += 1
                    let d = Array(UnsafeRawBufferPointer(start: kbuf.bytes, count: Int(n)))
                    if d != last {
                        print(String(format: "%6.2f s  EP 0x81: ", Date().timeIntervalSince(start)) + d.map { String(format: "%02x", $0) }.joined(separator: " "))
                        last = d
                    }
                    arm()
                }
            } catch { print("EP 0x81 enqueue failed: \(error)") }
        }
        if doInit {
            let req = IOUSBDeviceRequest(bmRequestType: 0x41, bRequest: 0x0a, wValue: 0, wIndex: 0, wLength: 9)
            let payload: [UInt8] = [0x64, 0, 0, 0, 0, 0, 0, 0, 0xf4]
            let d = NSMutableData(bytes: payload, length: payload.count)
            var n: UInt = 0
            do {
                try iface.__send(req, data: d, bytesTransferred: &n, completionTimeout: 2)
                print("init: vendor req 0x0a (brightness 0x64) OK, \(n) bytes")
            } catch { print("init: vendor req 0x0a failed: \(error)") }
        }
        queue.sync { arm() }
        if watchHID { startHIDWatch(start) }
        var nextKeepAlive = Date()
        let end = Date().addingTimeInterval(listen)
        var nextBeat = Date().addingTimeInterval(10)
        while Date() < end {
            RunLoop.main.run(until: min(end, Date().addingTimeInterval(0.1)))
            if watchHID && !doInit { pollFeatures(start) }
            if doInit, watchHID, let dev = hidDevice, Date() >= nextKeepAlive {
                if lastFeature[0x13] == nil {   // once: feature 0x13 = 1a
                    var f: [UInt8] = [0x13, 0x1a]
                    let r = IOHIDDeviceSetReport(dev, kIOHIDReportTypeFeature, 0x13, &f, 2)
                    print(String(format: "init: feature 0x13 = 1a → 0x%08x", UInt32(bitPattern: r)))
                    lastFeature[0x13] = f
                }
                var o: [UInt8] = [0x04, 0x01]
                let r = IOHIDDeviceSetReport(dev, kIOHIDReportTypeOutput, 0x04, &o, 2)
                print(String(format: "%6.2f s  keep-alive: output 4 = 01 → 0x%08x", Date().timeIntervalSince(start), UInt32(bitPattern: r)))
                nextKeepAlive = Date().addingTimeInterval(5)
            }
            if Date() >= nextBeat {
                print(String(format: "%6.2f s  …still listening (EP 0x81 completed reads: %d)", Date().timeIntervalSince(start), reads))
                nextBeat = Date().addingTimeInterval(10)
            }
        }
        print("done. EP 0x81 completed reads: \(reads)")
    }
    iface.destroy()
} catch {
    print("USB error: \(error)")
    exit(1)
}

// MARK: - HID side (IF1): input reports + vendor feature reports


func startHIDWatch(_ start: Date) {
    hidStart = start
    let m = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
    IOHIDManagerSetDeviceMatching(m, [kIOHIDVendorIDKey: 0x046d, kIOHIDProductIDKey: 0xc629] as CFDictionary)
    IOHIDManagerRegisterInputReportWithTimeStampCallback(m, { _, _, _, _, id, report, len, _ in
        let b = Array(UnsafeBufferPointer(start: report, count: len))
        if id == 3 || (id != 1 && id != 2) {   // motion is noise here; show buttons and anything unexpected
            print(String(format: "%6.2f s  HID input id %u: ", Date().timeIntervalSince(hidStart), id) + b.map { String(format: "%02x", $0) }.joined(separator: " "))
        }
    }, nil)
    // keep the device from the matching callback (casting the CopyDevices set left a dangling reference)
    IOHIDManagerRegisterDeviceMatchingCallback(m, { _, _, _, dev in hidDevice = dev }, nil)
    IOHIDManagerScheduleWithRunLoop(m, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
    let r = IOHIDManagerOpen(m, IOOptionBits(kIOHIDOptionsTypeNone))
    hidManager = m
    RunLoop.main.run(until: Date().addingTimeInterval(0.3))   // let the matching callback run
    print(String(format: "HID (IF1) open: 0x%08x, device %@", UInt32(bitPattern: r), hidDevice == nil ? "not found" : "found"))
    if r != kIOReturnSuccess { print("  (is spp-daemon running? it seizes IF1; use `make lcd-keys`)") }
}

func pollFeatures(_ start: Date) {
    guard let d = hidDevice else { return }
    for id: UInt32 in [5, 6, 7, 8, 9, 10, 11, 19, 20] {
        var buf = [UInt8](repeating: 0, count: 64)
        var len = CFIndex(buf.count)
        let r = IOHIDDeviceGetReport(d, kIOHIDReportTypeFeature, CFIndex(id), &buf, &len)
        let v = r == kIOReturnSuccess ? Array(buf.prefix(len)) : [UInt8(0xEE)]
        if lastFeature[id] != v {
            let what = r == kIOReturnSuccess ? v.map { String(format: "%02x", $0) }.joined(separator: " ")
                                             : String(format: "error 0x%08x", UInt32(bitPattern: r))
            print(String(format: "%6.2f s  feature %2u: ", Date().timeIntervalSince(start), id) + what)
            lastFeature[id] = v
        }
    }
}
