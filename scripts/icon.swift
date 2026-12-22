// Draws the app icon: swift scripts/icon.swift <output.iconset>
import AppKit
let out = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
for (pt, scale) in [(16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)] {
    let px = pt * scale, s = CGFloat(px) / 1024
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let t = NSAffineTransform(); t.scale(by: s); t.concat()
    let body = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 186, yRadius: 186)
    NSGradient(colors: [NSColor(srgbRed: 1, green: 0.66, blue: 0.36, alpha: 1), NSColor(srgbRed: 0.93, green: 0.33, blue: 0.36, alpha: 1)])!.draw(in: body, angle: -90)
    body.addClip()
    NSColor.black.setFill()
    NSBezierPath(roundedRect: NSRect(x: 292, y: 640, width: 440, height: 420), xRadius: 90, yRadius: 90).fill()
    NSColor.white.setFill()
    for (i, h) in [120, 220, 160, 90].enumerated() { NSBezierPath(roundedRect: NSRect(x: 372 + i * 78, y: 400 - h / 2, width: 44, height: h), xRadius: 22, yRadius: 22).fill() }
    NSGraphicsContext.restoreGraphicsState()
    try rep.representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent("icon_\(pt)x\(pt)\(scale == 2 ? "@2x" : "").png"))
}
