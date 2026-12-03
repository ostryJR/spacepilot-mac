// make-icon: draws the app icon (the app's cube symbol on a dark rounded square) into an .iconset folder.
//   make-icon OUT.iconset        then: iconutil -c icns -o AppIcon.icns OUT.iconset
import AppKit

let out = CommandLine.arguments.dropFirst().first ?? "AppIcon.iconset"
try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)

func render(_ px: Int) -> Data? {
    guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                                     samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                     bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
    rep.size = NSSize(width: px, height: px)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(px)
    // macOS icon grid: 824/1024 body with a 100/1024 margin, corner radius ≈ 185/1024
    let body = NSRect(x: s * 100 / 1024, y: s * 100 / 1024, width: s * 824 / 1024, height: s * 824 / 1024)
    let shape = NSBezierPath(roundedRect: body, xRadius: s * 185 / 1024, yRadius: s * 185 / 1024)
    NSGradient(starting: NSColor(srgbRed: 0.17, green: 0.20, blue: 0.27, alpha: 1),
               ending: NSColor(srgbRed: 0.07, green: 0.08, blue: 0.12, alpha: 1))?.draw(in: shape, angle: -90)
    NSColor(white: 1, alpha: 0.08).setStroke()
    shape.lineWidth = max(1, s / 256)
    shape.stroke()
    let blue = NSColor(srgbRed: 0.22, green: 0.52, blue: 1.0, alpha: 1)
    let config = NSImage.SymbolConfiguration(pointSize: s * 0.40, weight: s < 64 ? .semibold : .regular)
        .applying(NSImage.SymbolConfiguration(paletteColors: [blue]))
    if let sym = NSImage(systemSymbolName: "cube.transparent", accessibilityDescription: nil)?.withSymbolConfiguration(config) {
        let sz = sym.size
        sym.draw(in: NSRect(x: (s - sz.width) / 2, y: (s - sz.height) / 2, width: sz.width, height: sz.height))
    }
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])
}

for base in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = scale == 1 ? "icon_\(base)x\(base).png" : "icon_\(base)x\(base)@2x.png"
        guard let png = render(base * scale) else { fatalError("render failed") }
        try png.write(to: URL(fileURLWithPath: "\(out)/\(name)"))
    }
}
