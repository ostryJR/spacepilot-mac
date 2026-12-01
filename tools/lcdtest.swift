// lcdtest: Phase 5 probe. Does the SpacePilot Pro's LCD module (USB IF0 "SpacePilot PRO LCM") accept frames in
// the Logitech G19 LCD format?
//
// Frame format (from the LGPL-3.0 Logitech-G19-Linux-Daemon, logitech/g19.py; the G19 LCD device 046d:c229 has the
// same IF0 layout as the SpacePilot Pro: EP 0x81 interrupt IN = display keys (2 bytes), EP 0x02 bulk OUT = display):
//   512-byte header: 10 0F 00 58 02 00 00 00 00 00 00 3F 01 EF 00 0F, then bytes 0x10..0xFF, then 0x00..0xFF
//   + 320×240 pixels, RGB565 little-endian, column-major (x outer, y inner)  →  154,112 bytes per frame.
// Only the display frame is sent (no control/vendor requests). Uses Apple's public IOUSBHost API.
//
// usage: lcdtest [bars | text | solid R G B] [--listen SECONDS]

import AppKit
import Foundation
import IOUSBHost

setvbuf(stdout, nil, _IOLBF, 0)
let W = 320, H = 240
var args = Array(CommandLine.arguments.dropFirst())
func opt(_ n: String) -> String? {
    guard let i = args.firstIndex(of: n), i + 1 < args.count else { return nil }
    defer { args.removeSubrange(i...(i + 1)) }
    return args[i + 1]
}
let listen = Double(opt("--listen") ?? "0") ?? 0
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
        let kbuf = try iface.ioData(withCapacity: 64)
        print("listening on EP 0x81 (LCD keys) for \(listen) s…")
        // interrupt endpoints take async requests without a timeout (a sync request with timeout → kIOReturnBadArgument)
        let start = Date()
        var last: [UInt8] = []
        func arm() {
            try? inPipe.enqueueIORequest(with: kbuf, completionTimeout: 0) { status, n in
                guard status == kIOReturnSuccess else { return }
                let d = Array(UnsafeRawBufferPointer(start: kbuf.bytes, count: Int(n)))
                if d != last {
                    print(String(format: "%6.2f s  EP 0x81: ", Date().timeIntervalSince(start)) + d.map { String(format: "%02x", $0) }.joined(separator: " "))
                    last = d
                }
                arm()
            }
        }
        queue.sync { arm() }
        Thread.sleep(forTimeInterval: listen)
    }
    iface.destroy()
} catch {
    print("USB error: \(error)")
    exit(1)
}
