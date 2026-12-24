import AppKit
import SwiftUI
import Testing
@testable import Karb

private typealias Grab = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?

@MainActor @Test func barsStandStillWithReduceMotion() {
    let v = MusicBars.BarsView(frame: NSRect(x: 0, y: 0, width: 22, height: 16)), red = NSColor.red.cgColor
    v.layout()
    func heights() -> Set<CGFloat> { Set(v.layer!.sublayers!.map(\.bounds.height)) }
    v.update(red, true, still: true); #expect(!v.moving && heights().count == 4)
    v.update(red, false, still: true); #expect(!v.moving && heights().count == 1)
    v.update(red, true, still: false); #expect(v.moving)
}

extension NotchBehaviour {
    /// Growing covers the middle long before the far corner. Fading covers both equally at every moment.
    @MainActor @Test(.enabled(if: Filming.works)) func reduceMotionFadesInsteadOfGrowing() async throws {
        let grab = unsafeBitCast(try #require(dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage")), to: Grab.self)
        let p = Prefs.shared, prefs = p.d
        StarterSet.work.apply(to: &p.d, fresh: true); p.d.frameMode = .off; LayoutHistory.shared.clear()
        LiveCenter.shared.demo(LiveItem(id: "media", kind: .media))
        defer { Motion.shared.forced = nil; p.d = prefs; LayoutHistory.shared.clear(); LiveCenter.shared.demo(nil) }
        func film(_ n: NotchController, _ name: String, _ change: () -> Void) async throws -> (unevenness: Int, frames: Int) {
            let folder = ProcessInfo.processInfo.environment["KARB_FRAMES"].map { URL(fileURLWithPath: $0).appendingPathComponent(name) }
            if let folder { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
            var shots: [(Int, CGImage)] = []
            // Going through the pictures of the last film held everything up, and an animation started right after it would jump to its end.
            try await Task.sleep(for: .milliseconds(300))
            change()
            let t = ContinuousClock.now
            while t.duration(to: .now) < .milliseconds(450) {
                if let i = grab(.null, 8, UInt32(n.panel.windowNumber), 1)?.takeRetainedValue() { shots.append((Int(t.duration(to: .now) / .milliseconds(1)), i)) }
                try await Task.sleep(for: .milliseconds(10))
            }
            let open = n.vm.size(.open), k = n.vm.scale, y = n.vm.size(.closed).height + 12
            var worst = 0
            for (ms, i) in shots {
                let r = NSBitmapImageRep(cgImage: i), s = CGFloat(i.width) / n.panel.frame.width * k, mid = CGFloat(i.width) / 2
                func alpha(_ x: CGFloat) -> Int { Int((r.colorAt(x: Int(x), y: Int(y * s))?.alphaComponent ?? 0) * 255) }
                worst = max(worst, abs(alpha(mid) - alpha(mid - (open.width / 2 - 40) * s)))
                if let folder { try r.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent(String(format: "%03d.png", ms))) }
            }
            return (worst, shots.count)
        }
        for reduced in [true, false] {
            Motion.shared.forced = reduced
            let n = NotchController(screen: NSScreen.screens[0]), f = n.panel.frame
            defer { n.destroy() }
            n.pointer = { NSPoint(x: f.midX, y: f.minY - 200) }
            let opening = try await film(n, "\(reduced ? "calm" : "usual")-open") { n.vm.open(.dashboard); n.vm.pinned = true }
            let closing = try await film(n, "\(reduced ? "calm" : "usual")-close") { n.vm.pinned = false; n.vm.close() }
            print("reduced \(reduced): opening \(opening), closing \(closing)")
            #expect(opening.frames > 5 && closing.frames > 5)
            if reduced { #expect(opening.unevenness < 40 && closing.unevenness < 40) } else { #expect(opening.unevenness > 150 && closing.unevenness > 150) }
            #expect(n.vm.mode == .closed)
        }
    }
}
