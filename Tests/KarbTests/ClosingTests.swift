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

/// The right edge of the island and how far the numbers beside the camera are from it, in dots. Nil while nothing bright is there.
private func numbers(_ i: CGImage, _ k: CGFloat, from half: CGFloat) -> (edge: Int, gap: Int)? {
    let w = i.width, h = Int(32 * k)
    guard let part = i.cropping(to: CGRect(x: 0, y: 0, width: w, height: h)),
          let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
    c.draw(part, in: CGRect(x: 0, y: 0, width: w, height: h))
    let p = c.data!.bindMemory(to: UInt8.self, capacity: w * h * 4), row = Int(15 * k), first = w / 2 + Int(half * k)
    guard let edge = (first..<w).last(where: { p[(row * w + $0) * 4 + 3] > 200 }) else { return nil }
    for x in stride(from: edge, to: first, by: -1) {
        for y in Int(4 * k)..<Int(30 * k) where p[(y * w + x) * 4] > 120 { return (edge, edge - x) }
    }
    return nil
}

extension NotchBehaviour {
    /// The numbers used to wait where they are in the end while the island was still on its way there.
    @MainActor @Test(.enabled(if: Filming.works)) func whatIsBesideTheCameraMovesWithTheIsland() async throws {
        let grab = unsafeBitCast(try #require(dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage")), to: Grab.self)
        let p = Prefs.shared, prefs = p.d, t = Countdown.shared, m = MediaService.shared, old = (m.track, m.playing)
        p.d = PrefsData(); p.d.frameMode = .off
        let n = NotchController(screen: NSScreen.screens[0]), k = n.panel.backingScaleFactor
        n.pointer = { NSPoint(x: 0, y: 0) }
        // It stands still, because every digit has another width and the next second would look like a jump.
        t.start(900); t.pause()
        defer { n.destroy(); t.off(); p.d = prefs; (m.track, m.playing) = old }
        func film(_ change: @MainActor () -> Void) async throws -> [(edge: Int, gap: Int)] {
            try await Task.sleep(for: .milliseconds(700))
            var shots: [CGImage] = []
            change()
            let c = ContinuousClock.now
            while c.duration(to: .now) < .milliseconds(700) {
                if let i = grab(.null, 8, UInt32(n.panel.windowNumber), 1)?.takeRetainedValue() { shots.append(i) }
                try await Task.sleep(for: .milliseconds(8))
            }
            return shots.compactMap { numbers($0, k, from: n.vm.notch.width / 2 + 2) }
        }
        let near = Int(2 * k)
        for song in [false, true] {
            if song { m.track = Track(title: "Song", artist: "Band", album: "", duration: 200, id: "x"); m.playing = true }
            var moving: [(edge: Int, gap: Int)] = [], end = (edge: 0, gap: 0)
            // A busy computer catches only a few frames of one closing.
            for _ in 0..<8 where moving.count <= 3 {
                // Without the pin it closes by itself, because the pointer is elsewhere.
                n.vm.open(.dashboard); n.vm.pinned = true
                let closing = try await film { n.vm.pinned = false; n.vm.close() }
                end = try #require(closing.last)
                // The icons of the open notch are gone before the island is this small.
                moving += closing.filter { $0.edge > end.edge + 6 && $0.edge < end.edge + Int(70 * k) }
            }
            #expect(moving.count > 3 && moving.allSatisfy { abs($0.gap - end.gap) <= near }, "closing \(moving), in the end \(end)")
            let hovered = try await film { Karb.withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) { n.vm.hovering = true } }
            #expect((hovered.last?.edge ?? 0) > end.edge + 6 && hovered.allSatisfy { abs($0.gap - end.gap) <= near }, "under the pointer \(hovered)")
            n.vm.hovering = false
        }
        // With less room the numbers move a little closer to the edge, and do not jump there.
        let less = try await film { Karb.withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) { n.vm.crowded = true } }
        #expect(less.count > 5 && zip(less, less.dropFirst()).allSatisfy { $1.gap <= $0.gap + 2 && $1.gap >= $0.gap - Int(5 * k) }, "less room \(less)")
    }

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
