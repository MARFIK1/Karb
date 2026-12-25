import AppKit
import Testing
@testable import Karb

/// The computers at GitHub are too slow to draw every frame in time, and moving pictures say nothing there.
enum Filming {
    static let works = !NSScreen.screens.isEmpty && ProcessInfo.processInfo.environment["GITHUB_ACTIONS"] == nil && Display.on
    /// The lock screen lies above every window, so the pointer cannot reach any of them.
    static var reachable: Bool { works && !LockScreenMusic.macIsLocked }
}

private typealias Grab = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?

/// Coloured dots outside the island. Its shadow is black, and its smoothed edge may take on a colour from inside, so dots
/// right beside it do not count.
private func strayDots(_ i: CGImage) -> Int {
    let w = i.width, h = i.height
    guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return 0 }
    c.draw(i, in: CGRect(x: 0, y: 0, width: w, height: h))
    let p = c.data!.bindMemory(to: UInt8.self, capacity: w * h * 4)
    func solid(_ x: Int, _ y: Int) -> Bool { x >= 0 && y >= 0 && x < w && y < h && p[(y * w + x) * 4 + 3] >= 240 }
    var n = 0
    // Every second dot in both directions is enough and four times quicker.
    for y in stride(from: 0, to: h, by: 2) { for x in stride(from: 0, to: w, by: 2) {
        let o = (y * w + x) * 4
        if p[o + 3] < 240, p[o] > 12 || p[o + 1] > 12 || p[o + 2] > 12, !solid(x - 3, y), !solid(x + 3, y), !solid(x, y - 3), !solid(x, y + 3) { n += 1 }
    } }
    return n
}

/// True if the black shape has its rounded lower corners.
private func rounded(_ i: CGImage) -> Bool {
    let w = i.width, h = i.height
    guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
    c.draw(i, in: CGRect(x: 0, y: 0, width: w, height: h))
    let p = c.data!.bindMemory(to: UInt8.self, capacity: w * h * 4)
    func solid(_ x: Int, _ y: Int) -> Bool { x >= 0 && y >= 0 && x < w && y < h && p[(y * w + x) * 4 + 3] >= 240 }
    var left = w / 2, right = w / 2, bottom = 40
    while solid(left - 1, 40) { left -= 1 }
    while solid(right + 1, 40) { right += 1 }
    while solid(w / 2, bottom + 1) { bottom += 1 }
    return right > left && !solid(left + 3, bottom - 3) && !solid(right - 3, bottom - 3)
}

extension NotchBehaviour {
    /// Icons used to show below the island while it closed. With KARB_FRAMES=<folder> every frame is saved for looking at.
    @MainActor @Test(.enabled(if: Filming.works)) func nothingShowsOutsideWhileOpeningAndClosing() async throws {
        let grab = unsafeBitCast(try #require(dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage")), to: Grab.self)
        let folder = ProcessInfo.processInfo.environment["KARB_FRAMES"].map { URL(fileURLWithPath: $0) }
        let p = Prefs.shared, prefs = p.d
        StarterSet.work.apply(to: &p.d, fresh: true); p.d.frameMode = .off; LayoutHistory.shared.clear()
        LiveCenter.shared.demo(LiveItem(id: "media", kind: .media))
        let n = NotchController(screen: NSScreen.screens[0]), f = n.panel.frame
        defer { n.destroy(); p.d = prefs; LayoutHistory.shared.clear(); LiveCenter.shared.demo(nil) }
        func film(_ name: String, _ change: () -> Void) async throws -> Int {
            var shots: [(ms: Int, image: CGImage)] = []
            change()
            let t = ContinuousClock.now
            while t.duration(to: .now) < .milliseconds(500) {
                if let i = grab(.null, 8, UInt32(n.panel.windowNumber), 1)?.takeRetainedValue() { shots.append((Int(t.duration(to: .now) / .milliseconds(1)), i)) }
                try await Task.sleep(for: .milliseconds(12))
            }
            if let d = folder?.appendingPathComponent(name) {
                try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
                for s in shots { try NSBitmapImageRep(cgImage: s.image).representation(using: .png, properties: [:])!.write(to: d.appendingPathComponent(String(format: "%03d.png", s.ms))) }
            }
            return shots.map { strayDots($0.image) }.max() ?? 0
        }
        // The pointer rests on the island, which opens by itself, and is then told to open once more while it still grows.
        n.pointer = { NSPoint(x: f.midX, y: f.maxY - 60) }
        try await Task.sleep(for: .milliseconds(300))
        let opening = try await film("open") { n.vm.open(.dashboard) }
        #expect(opening < 25, "\(opening) dots")
        try await Task.sleep(for: .milliseconds(300))
        n.pointer = { NSPoint(x: f.midX, y: f.minY - 200) }
        let closing = try await film("close") { n.vm.close() }
        #expect(closing < 25, "\(closing) dots")
    }

    /// Opened in the first moment after it appears, for example when Karb starts under the pointer, the island used to lose its
    /// shape every time, and widgets showed on the wallpaper.
    @MainActor @Test(.enabled(if: Filming.works)) func theIslandKeepsItsShapeWhenOpenedAsItAppears() async throws {
        let grab = unsafeBitCast(try #require(dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage")), to: Grab.self)
        let p = Prefs.shared, prefs = p.d
        StarterSet.work.apply(to: &p.d, fresh: true); p.d.frameMode = .off; LayoutHistory.shared.clear()
        LiveCenter.shared.demo(LiveItem(id: "media", kind: .media))
        defer { p.d = prefs; LayoutHistory.shared.clear(); LiveCenter.shared.demo(nil) }
        for wait in [30, 90, 150] {
            let n = NotchController(screen: NSScreen.screens[0]), f = n.panel.frame
            defer { n.destroy() }
            n.pointer = { NSPoint(x: f.midX, y: f.maxY - 60) }
            try await Task.sleep(for: .milliseconds(wait))
            n.vm.open(.dashboard)
            var shots: [CGImage] = []
            let t = ContinuousClock.now
            // A busy computer may need longer for the first frame.
            while t.duration(to: .now) < .milliseconds(330) || (shots.count < 6 && t.duration(to: .now) < .seconds(5)) {
                if let i = grab(.null, 8, UInt32(n.panel.windowNumber), 1)?.takeRetainedValue() { shots.append(i) }
                try await Task.sleep(for: .milliseconds(12))
            }
            let square = shots.filter { !rounded($0) }.count, dots = shots.map(strayDots).max() ?? 0
            if let d = ProcessInfo.processInfo.environment["KARB_FRAMES"].map({ URL(fileURLWithPath: $0).appendingPathComponent("appears-\(wait)") }) {
                try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
                for (k, s) in shots.enumerated() { try NSBitmapImageRep(cgImage: s).representation(using: .png, properties: [:])!.write(to: d.appendingPathComponent(String(format: "%03d.png", k))) }
            }
            #expect(shots.count > 5 && square == 0 && dots < 25, "opened after \(wait) ms: \(square) of \(shots.count) frames without corners, \(dots) dots")
        }
    }
}
