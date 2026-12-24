import AppKit
import SwiftUI
import Testing
@testable import Karb

/// Black and white lines one dot wide: what matters is that shrinking makes them grey instead of picking some of them.
@MainActor private func stripes(_ w: Int, _ h: Int) -> NSImage {
    let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.setFillColor(.white); c.fill([CGRect(x: 0, y: 0, width: w, height: h)])
    c.setFillColor(.black); c.fill(stride(from: 0, to: w, by: 2).map { CGRect(x: $0, y: 0, width: 1, height: h) })
    return NSImage(cgImage: c.makeImage()!, size: NSSize(width: w, height: h))
}

@MainActor @Test func detailedCoversShrinkWithoutNoise() throws {
    for (w, h, px) in [(640, 640, 92), (300, 300, 44), (640, 640, 252), (1280, 720, 92)] {
        let s = try #require(SmoothCover.shrink(stripes(w, h), px))
        #expect(min(s.width, s.height) == px && abs(Double(s.width) / Double(s.height) - Double(w) / Double(h)) < 0.02)
        let r = NSBitmapImageRep(cgImage: s), y = s.height / 2
        let row = (4..<(s.width - 4)).map { r.colorAt(x: $0, y: y)!.redComponent }
        #expect(row.min()! > 0.35 && row.max()! < 0.65, "\(w)x\(h) to \(px): \(row.min()!) to \(row.max()!)")
    }
}

@MainActor @Test func smallCoversStayAndCopiesAreMadeOnce() {
    let big = stripes(640, 640), tiny = stripes(40, 40)
    #expect(SmoothCover.fit(tiny, 46, 2) === tiny)
    let a = SmoothCover.fit(big, 46, 2)
    #expect(a !== big && a.size == NSSize(width: 46, height: 46) && SmoothCover.fit(big, 46, 2) === a && SmoothCover.fit(big, 22, 2) !== a)
}
