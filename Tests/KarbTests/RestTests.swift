import AppKit
import SwiftUI
import Testing
@testable import Karb

private typealias Grab = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?

/// Karb runs all day, so whatever it does again and again takes power from the battery.
extension NotchBehaviour {
    @Test func theClockOfASongStopsWithIt() {
        let now = Date.now
        func first(_ on: Bool) -> [Date] { Array(Ticks(every: 0.5, on: on).entries(from: now, mode: .normal).prefix(3)) }
        let three: [Date] = [now, now + 0.5, now + 1]
        #expect(first(true) == three)
        #expect(first(false) == [now])
    }

    /// Under the lock screen the island cannot be seen, and Macs often play music there for hours.
    @Test func nothingGoesOnUnderTheLockScreen() {
        let d = Display.shared
        defer { d.turn(Display.on); d.lock(LockScreenMusic.macIsLocked) }
        d.turn(true); d.lock(false); #expect(d.awake && d.seen)
        d.lock(true); #expect(d.awake && !d.seen, "the music card still needs to know that the screen is on")
        d.turn(false); d.lock(false); #expect(!d.awake && !d.seen, "unlocked by a watch before the screen is on")
        d.turn(true); #expect(d.awake && d.seen)
    }

    /// The screen usually goes dark first and the Mac locks after it. The card was made then, and its words moved on for hours unseen.
    @Test func theLockScreenCardWaitsForTheLight() {
        let d = Display.shared, l = LockScreenMusic.shared, p = Prefs.shared, prefs = p.d
        defer { l.unlock(); p.d = prefs; d.turn(Display.on); d.lock(LockScreenMusic.macIsLocked) }
        p.d.lockMusic = true
        d.turn(false); d.lock(true); l.lock()
        #expect(l.locked && !l.shown)
        d.turn(true); l.lock()
        #expect(l.shown || !Filming.works)
        l.unlock(); #expect(!l.locked && !l.shown)
    }

    @Test func aClosedNotchIgnoresThePointerFarAway() async throws {
        let p = Prefs.shared, prefs = p.d, live = LiveCenter.shared
        let n = NotchController(screen: NSScreen.screens[0]), f = n.panel.frame, far = NSPoint(x: f.midX, y: f.minY - 200)
        defer { n.destroy(); p.d = prefs; live.demo(nil) }
        n.pointer = { far }
        n.mouseMoved(far)
        #expect(!n.cares(about: far) && !n.cares(about: NSPoint(x: f.minX - 5, y: f.maxY - 5)) && !n.busy)
        #expect(n.cares(about: NSPoint(x: f.midX, y: f.maxY - 5)) && n.cares(about: NSPoint(x: f.midX, y: f.maxY)))
        // However large the closed island gets, it stays inside the part of the screen that is watched, and that part is not much larger.
        p.d.musicIsland = .large; p.d.makeRoom = true
        for i in [LiveItem(id: "media", kind: .media), LiveItem(id: "n", kind: .notice(icon: "bell.fill", image: nil, text: "3"), below: "Somebody: a long message")] {
            live.demo(i)
            let s = n.vm.size(.closed)
            let wide = s.width * n.vm.scale, tall = s.height * n.vm.scale
            func fits() -> Bool { n.sensor.frame.width > wide && n.sensor.frame.height > tall && n.sensor.frame.height < tall + 60 }
            for _ in 0..<100 where !fits() { try await Task.sleep(for: .milliseconds(20)) }
            #expect(fits(), "\(n.sensor.frame) around \(s)")
            #expect(n.cares(about: NSPoint(x: f.midX - wide / 2 + 1, y: f.maxY - tall + 1)) && !n.cares(about: NSPoint(x: f.midX, y: f.maxY - tall - 60)))
            // With a browser under it the island is small, and so is the part that is watched.
            for _ in 0..<3 { n.makeRoom({ [CGRect(x: 0, y: 0, width: 4000, height: 2000)] }, animated: false) }
            // A notice keeps its text for the moment it is there.
            #expect(n.vm.crowded && (n.sensor.frame.height < tall + 40) == (i.kind == .media), "\(n.sensor.frame)")
            for _ in 0..<3 { n.makeRoom({ [] }, animated: false) }
            #expect(!n.vm.crowded && n.sensor.frame.height > tall)
        }
        // The pointer has to be noticed when it leaves, so an open notch or one under the pointer wants every move.
        var calls = 0
        n.onBusy = { calls += 1 }
        n.vm.hovering = true
        #expect(calls == 1 && n.busy && n.cares(about: far))
        n.vm.hovering = false
        #expect(!n.busy)
        n.vm.open(.dashboard)
        #expect(calls == 2 && n.busy && n.cares(about: far))
        n.vm.close()
        #expect(!n.busy)
    }

    /// Hearing about every move of the mouse on the whole screen took more power than all the rest.
    @Test func everyMoveIsFollowedOnlyNearTheNotch() {
        let w = PointerWatch(), a = PointerSensor(level: .floating), b = PointerSensor(level: .floating)
        defer { w.needed = { false }; w.pressed = { false }; w.settle(); a.close(); b.close() }
        var near = false, down = false
        w.sensors = { [a, b] }; w.needed = { near }; w.pressed = { down }
        w.settle()
        #expect(!w.following && !a.ignoresMouseEvents && !b.ignoresMouseEvents, "far away, macOS tells when the pointer comes")
        a.onEnter = { near = true; w.follow() }
        a.onEnter()
        #expect(w.following && a.ignoresMouseEvents && b.ignoresMouseEvents, "clicks go to what is underneath")
        w.settle(); #expect(w.following)
        near = false; down = true; w.settle()
        #expect(w.following && a.ignoresMouseEvents, "a file being dragged must not be stopped by something invisible")
        down = false; w.settle()
        #expect(!w.following && !a.ignoresMouseEvents)
    }

    @Test(.enabled(if: Filming.reachable)) func theInvisibleAreaReallyCatchesThePointer() async throws {
        let f = NSScreen.screens[0].visibleFrame, s = PointerSensor(level: .screenSaver), spot = NSPoint(x: f.minX + 20, y: f.minY + 20)
        defer { s.close() }
        s.setFrame(NSRect(x: f.minX, y: f.minY, width: 40, height: 40), display: false); s.orderFrontRegardless()
        s.ignoresMouseEvents = false
        var hit = false
        for _ in 0..<50 where !hit { try await Task.sleep(for: .milliseconds(20)); hit = NSWindow.windowNumber(at: spot, belowWindowWithWindowNumber: 0) == s.windowNumber }
        #expect(hit)
        s.ignoresMouseEvents = true
        for _ in 0..<50 where hit { try await Task.sleep(for: .milliseconds(20)); hit = NSWindow.windowNumber(at: spot, belowWindowWithWindowNumber: 0) == s.windowNumber }
        #expect(!hit, "and lets it through afterwards")
    }

    @Test func theAreaCoversEveryClosedIslandAndHidesWithIt() {
        let n = NotchController(screen: NSScreen.screens[0]), p = Prefs.shared, prefs = p.d
        defer { n.destroy(); p.d = prefs }
        let s = n.sensor.frame, closed = n.vm.size(.closed)
        #expect(s.maxY == n.panel.frame.maxY && s.midX == n.panel.frame.midX && s.width > closed.width * n.vm.scale && s.height > closed.height * n.vm.scale)
        #expect(n.sensor.isVisible && n.sensor.level < n.panel.level && n.sensor.level > .mainMenu)
        let on = NSPoint(x: s.midX, y: s.maxY - 3)
        #expect(n.cares(about: on))
        n.setHidden(true, animated: false)
        #expect(!n.sensor.isVisible && !n.cares(about: on), "nothing is over a video")
        n.setHidden(false, animated: false)
        #expect(n.sensor.isVisible)
    }

    /// Sliding all the time kept the screen busy, so now the bar slides only to another place.
    @Test(.enabled(if: Filming.works)) func theSongBarSlidesOnlyToAnotherPlace() async throws {
        let grab = unsafeBitCast(try #require(dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage")), to: Grab.self)
        let p = Prefs.shared, prefs = p.d, m = MediaService.shared, asks = m.askBrowser, words = LyricsService.shared.ask
        p.d.youtubeMusic = true; p.d.onlineCovers = false; p.d.showLyrics = false
        m.askBrowser = { _, _ in .yes(nil) }
        let w = NSPanel(contentRect: NSRect(origin: NSScreen.screens[0].visibleFrame.origin, size: CGSize(width: 340, height: 30)), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false; w.level = .floating; w.ignoresMouseEvents = true; w.backgroundColor = .black
        defer { w.close(); m.handle(nil); m.askBrowser = asks; LyricsService.shared.ask = words; p.d = prefs }
        func report(at s: Double) { m.handle(NowPlayingReport(bundle: "com.brave.Browser", name: "Brave", title: "Bar", artist: "Test", duration: 100, elapsed: s, stamp: Date.now.timeIntervalSince1970, rate: 1, playing: true)) }
        report(at: 20)
        for _ in 0..<50 where m.track?.title != "Bar" { try await Task.sleep(for: .milliseconds(20)) }
        try #require(m.track?.title == "Bar")
        w.contentView = NSHostingView(rootView: SeekBar(smooth: .red).frame(width: 340, height: 30)); w.orderFrontRegardless()
        /// Where the red part ends, in hundredths of the bar between the two times.
        func film(_ ms: Int) async throws -> [Int] {
            var out: [Int] = []
            let t = ContinuousClock.now
            while t.duration(to: .now) < .milliseconds(ms) {
                if let i = grab(.null, 8, UInt32(w.windowNumber), 1)?.takeRetainedValue(), let row = i.cropping(to: CGRect(x: 0, y: i.height / 2, width: i.width, height: 1)),
                   let c = CGContext(data: nil, width: i.width, height: 1, bitsPerComponent: 8, bytesPerRow: i.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
                    c.draw(row, in: CGRect(x: 0, y: 0, width: i.width, height: 1))
                    let d = c.data!.bindMemory(to: UInt8.self, capacity: i.width * 4)
                    if let end = (0..<i.width).last(where: { d[$0 * 4] > 180 && d[$0 * 4 + 1] < 100 }) { out.append(end * 100 / i.width) }
                }
                try await Task.sleep(for: .milliseconds(15))
            }
            return out
        }
        _ = try await film(400)
        let calm = try await film(1200)
        try #require(calm.count > 10)
        #expect(calm.max()! - calm.min()! <= 2)
        let jumps = m.jumps
        report(at: m.position())
        #expect(m.jumps == jumps)
        report(at: 80)
        #expect(m.jumps == jumps + 1)
        let slide = try await film(900)
        try #require(slide.count > 10)
        #expect(slide.last! - calm.last! > 40)
        #expect(Set(slide.filter { $0 > calm.last! + 5 && $0 < slide.last! - 5 }).count >= 3, "\(slide)")
    }

    /// The card stayed in memory after the Mac was unlocked, and so did closed settings. Their clocks went on for days.
    @Test func whatIsClosedStopsWorking() async throws {
        final class Count { var n = 0 }
        struct Busy: View {
            let count: Count
            var body: some View { TimelineView(.periodic(from: .now, by: 0.03)) { t in let _ = count.n += 1; Text("\(t.date.timeIntervalSince1970)") } }
        }
        func window(_ v: some View) -> NSPanel {
            let w = NSPanel(contentRect: NSRect(x: 10, y: 10, width: 120, height: 30), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false; w.ignoresMouseEvents = true
            w.contentView = FlushHostingView(rootView: v); w.orderFrontRegardless()
            return w
        }
        let a = Count(), b = Count(), byKarb = window(Busy(count: a)), byUser = window(Busy(count: b))
        var told = 0
        byUser.finishWhenClosed { told += 1 }
        for _ in 0..<100 where a.n < 3 || b.n < 3 { try await Task.sleep(for: .milliseconds(20)) }
        try #require(a.n >= 3 && b.n >= 3)
        byKarb.finish(); byUser.close()
        try await Task.sleep(for: .milliseconds(600))
        let before = (a.n, b.n)
        try await Task.sleep(for: .milliseconds(300))
        #expect(a.n == before.0 && b.n == before.1 && told == 1 && byKarb.contentView == nil && byUser.contentView == nil)
    }

    /// Taking the contents away under a cursor used to end the whole app.
    @Test func aWindowMayBeClosedWhileTyping() async throws {
        final class Words: ObservableObject { @Published var text = "" }
        struct Field: View {
            @ObservedObject var words: Words
            @FocusState private var on: Bool
            var body: some View { TextField("Search", text: $words.text).focused($on).onAppear { on = true } }
        }
        for byUser in [false, true] {
            let words = Words(), w = NotchPanel(contentRect: NSRect(x: 10, y: 10, width: 160, height: 40), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            w.contentView = FlushHostingView(rootView: Field(words: words)); w.orderFrontRegardless()
            for _ in 0..<100 where !(w.firstResponder is NSTextView) { try await Task.sleep(for: .milliseconds(20)); w.contentView?.window?.recalculateKeyViewLoop(); w.selectNextKeyView(nil) }
            let editor = try #require(w.firstResponder as? NSTextView)
            editor.insertText("safari", replacementRange: NSRange(location: 0, length: 0))
            try await Task.sleep(for: .milliseconds(50))
            #expect(words.text == "safari")
            // As when an app is chosen with Return: the text goes and the window right after it.
            words.text = ""
            if byUser { w.finishWhenClosed {}; w.close() } else { w.finish() }
            for _ in 0..<100 where w.contentView != nil { try await Task.sleep(for: .milliseconds(20)) }
            #expect(w.contentView == nil && !(w.firstResponder is NSTextView))
        }
    }

    @Test func timesOfASongAreWrittenAsBefore() {
        let times: [(Double, String)] = [(0, "0:00"), (5.4, "0:05"), (9.6, "0:10"), (59.6, "1:00"), (83, "1:23"), (600, "10:00"), (3599.4, "59:59"), (3661, "1:01:01"), (36_000, "10:00:00"), (-3, "0:00")]
        for (t, s) in times { #expect(mmss(t) == s) }
    }
}
