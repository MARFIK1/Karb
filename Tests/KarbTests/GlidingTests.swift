import AppKit
import SwiftUI
import Testing
@testable import Karb

private typealias Grab = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?

@MainActor private func panel(_ size: CGSize, _ view: NSView) -> NSPanel {
    let w = NSPanel(contentRect: NSRect(origin: NSScreen.screens[0].visibleFrame.origin, size: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    w.isReleasedWhenClosed = false; w.level = .floating; w.ignoresMouseEvents = true; w.backgroundColor = .black
    w.contentView = view; w.orderFrontRegardless()
    return w
}
@MainActor private func find(_ v: NSView?) -> GlidingLines.LinesView? { v.flatMap { v in v as? GlidingLines.LinesView ?? v.subviews.lazy.compactMap(find).first } }

/// The words of a song on the lock screen.
extension NotchBehaviour {
    /// They used to jump to the next line in a tenth of a second and only then changed their brightness.
    @Test(.enabled(if: Filming.works)) func wordsGlideToTheNextLine() async throws {
        let grab = unsafeBitCast(try #require(dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage")), to: Grab.self)
        // Only one line can be seen. It takes two rows.
        let lines = (0..<8).map { LyricLine(id: $0, time: Double($0), text: $0 == 3 ? "██████ ██████" : " ") }
        let v = GlidingLines.LinesView(), w = panel(CGSize(width: 150, height: 150), v), words = GlidingLines.Words(lines: lines)
        defer { w.close() }
        v.layoutSubtreeIfNeeded()
        v.show(words, place: 2, dimmed: false, still: false)
        let one = try #require(v.rows[2]?.bounds.height), two = try #require(v.rows[3]?.bounds.height)
        #expect(two > one * 1.8, "\(one) and \(two)")
        /// The middle of the line in points from the top, and how bright it is.
        func look() -> (y: Double, light: Int)? {
            guard let i = grab(.null, 8, UInt32(w.windowNumber), 1)?.takeRetainedValue(), let c = CGContext(data: nil, width: i.width, height: i.height, bitsPerComponent: 8, bytesPerRow: i.width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
            c.draw(i, in: CGRect(x: 0, y: 0, width: i.width, height: i.height))
            let d = c.data!.bindMemory(to: UInt8.self, capacity: i.width * i.height), x = i.width / 8, rows = (0..<i.height).filter { d[$0 * i.width + x] > 40 }
            guard let a = rows.first, let b = rows.last else { return nil }
            return (Double(a + b + 1) / 2 * 150 / Double(i.height), Int(rows.map { d[$0 * i.width + x] }.max()!))
        }
        try await Task.sleep(for: .milliseconds(400))
        let from = try #require(look())
        #expect(abs(from.y - ((150 - one) * 0.36 + one + 18 * 0.6 + two / 2)) < 2, "below the spot, there at once: \(from)")
        v.show(words, place: 3, dimmed: false, still: false)
        var seen: [(ms: Int, y: Double, light: Int)] = []
        let t = ContinuousClock.now
        while t.duration(to: .now) < .milliseconds(1000) {
            if let s = look() { seen.append((Int(t.duration(to: .now) / .milliseconds(1)), s.y, s.light)) }
            try await Task.sleep(for: .milliseconds(12))
        }
        let to = try #require(seen.last), way = from.y - to.y
        // The line being sung has its middle a bit above the middle of the card: 36% of the room that is left.
        #expect(abs(to.y - ((150 - two) * 0.36 + two / 2)) < 1.5, "a line of two rows ends in the same spot: \(to)")
        #expect(from.light < 140 && to.light > 240 && seen.contains { $0.light > from.light + 25 && $0.light < 225 }, "turns bright on the way: \(seen.map(\.light))")
        #expect(zip(seen, seen.dropFirst()).allSatisfy { $1.y <= $0.y + 0.6 }, "never back: \(seen.map { "\($0.ms):\(Int($0.y * 10))" }.joined(separator: " "))")
        let begins = seen.first { from.y - $0.y > way * 0.1 }?.ms ?? 0, ends = seen.first { from.y - $0.y > way * 0.9 }?.ms ?? 0
        #expect(ends - begins >= 200 && ends < 800, "takes its time: \(begins)–\(ends) ms")
        // With less motion it is there at once.
        v.show(words, place: 2, dimmed: false, still: true)
        try await Task.sleep(for: .milliseconds(120))
        #expect(abs((look()?.y ?? 0) - from.y) < 0.6)
    }

    /// Working out all the words of the song for every step of the way took most of the power that Karb used on the lock screen.
    @Test func onlyWordsNearTheSpotAreDrawn() async throws {
        func line(_ i: Int) -> LyricLine {
            var text = "Line \(i)"
            if i % 7 == 3 { text = "" } else if i % 5 == 0 { text += ", and it goes on for so long that it needs another row" }
            return LyricLine(id: i, time: Double(i) * 2, text: text)
        }
        let lines: [LyricLine] = (0..<200).map(line)
        let v = GlidingLines.LinesView(), w = panel(CGSize(width: 348, height: 150), v), words = GlidingLines.Words(lines: lines)
        defer { w.close() }
        var clicked: Int?
        v.tapped = { clicked = $0.id }
        v.layoutSubtreeIfNeeded()
        v.show(words, place: 40, dimmed: false, still: false)
        func bright() -> [Int] { v.rows.filter { $0.value.opacity > 0.9 }.keys.sorted() }
        func texts() -> [String] { (v.accessibilityChildren() ?? []).compactMap { ($0 as? NSAccessibilityElement)?.accessibilityValue() as? String } }
        #expect(v.rows.count < 9 && bright() == [40], "\(v.rows.keys.sorted())")
        let silent = v.rows.keys.filter { $0 % 7 == 3 }.count
        #expect(texts().contains { $0.hasPrefix("Line 40,") })
        #expect(texts().count == v.rows.count - silent)
        // One step needs only the line that comes into sight.
        let before = v.rows
        v.show(words, place: 41, dimmed: false, still: false)
        #expect(bright() == [41] && before.allSatisfy { v.rows[$0.key] === $0.value } && v.rows.count <= before.count + 2)
        #expect(v.column.animationKeys()?.count == 1, "macOS does the moving")
        // Paused: everything stays where it is, only a little darker.
        let at = v.column.position
        v.show(words, place: 41, dimmed: true, still: false)
        #expect(v.column.position == at && v.rows[41]!.opacity < 0.9 && v.rows[41]!.opacity > 0.8)
        v.show(words, place: 41, dimmed: false, still: false)
        #expect(v.rows.values.allSatisfy { CATransform3DIsAffine($0.transform) }, "otherwise pictures of the window show them in full size")
        // A long way and back. What was needed only for the way goes away with a later step.
        let t = ContinuousClock.now
        v.show(words, place: 190, dimmed: false, still: false)
        // The machines on GitHub are slow, so there only the result counts.
        #expect(bright() == [190] && (!Filming.works || t.duration(to: .now) < .milliseconds(400)))
        try await Task.sleep(for: .milliseconds(1600))
        v.show(words, place: 191, dimmed: false, still: false)
        #expect(bright() == [191] && v.rows.count < 12, "\(v.rows.keys.sorted())")
        // A click on a line goes to its place in the song.
        func click(_ y: CGFloat) -> Int? {
            clicked = nil
            for (type, does) in [(NSEvent.EventType.leftMouseDown, v.mouseDown), (.leftMouseUp, v.mouseUp)] {
                does(NSEvent.mouseEvent(with: type, location: NSPoint(x: 4, y: y), modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
            }
            return clicked
        }
        let h = v.rows[191]!.bounds.height, middle = 150 - (150 - h) * 0.36 - h / 2
        #expect(click(middle) == 191 && click(middle - h - 18 * 0.6) == 192)
        #expect(v.hitTest(NSPoint(x: 20, y: middle)) === v && v.hitTest(NSPoint(x: 340, y: middle)) == nil, "beside the words nothing happens")
        // Other words are there at once, and without times there is nothing to click on.
        v.show(.init(lines: Array(lines.prefix(30)), timed: false), place: 12, dimmed: false, still: false)
        #expect(v.rows.count < 9 && v.column.animationKeys() == nil && Set(v.rows.values.map(\.opacity)).count == 1 && v.hitTest(NSPoint(x: 20, y: middle)) == nil)
    }

    @Test func theWordsWakeUpWhenALineBegins() {
        let l = [0, 4, 9.5, 9.5, 30].enumerated().map { LyricLine(id: $0.offset, time: $0.element, text: "x") }, plain = (0..<40).map { LyricLine(id: $0, time: 0, text: "x") }
        let begins = LyricsService.begins(l, timed: true, 60)
        #expect(LyricsService.index(l, begins[1] + 0.01) == 1 && LyricsService.index(l, begins[1] - 0.01) == 0 && LyricsService.index(l, begins[4] + 0.01) == 4 && LyricsService.index(l, begins[4] - 0.01) == 3)
        let about = LyricsService.begins(plain, timed: false, 200)
        for i in 1..<40 { #expect(LyricsService.about(plain, about[i] + 0.01, 200) == i && LyricsService.about(plain, about[i] - 0.01, 200) == i - 1) }
        let now = Date.now
        let dates: [Date] = [now + 3, now - 1, now + 2], then: [Date] = [now, now + 2, now + 3]
        #expect(Moments(dates: dates).entries(from: now, mode: .normal) == then)
    }

    /// Also after going to another place in the song and after a pause.
    @Test(.enabled(if: Filming.works)) func theCardIsOnTimeWithTheSong() async throws {
        let m = MediaService.shared, asks = m.askBrowser, ask = LyricsService.shared.ask, p = Prefs.shared, prefs = p.d
        p.d.youtubeMusic = true; p.d.onlineCovers = false; p.d.showLyrics = false
        m.askBrowser = { _, _ in .yes(nil) }
        func report(at s: Double, playing: Bool = true) { m.handle(NowPlayingReport(bundle: "com.brave.Browser", name: "Brave", title: "Wake", artist: "Test", duration: 100, elapsed: s, stamp: Date.now.timeIntervalSince1970, playing: playing)) }
        report(at: 20)
        for _ in 0..<50 where m.track?.title != "Wake" { try await Task.sleep(for: .milliseconds(20)) }
        try #require(m.track?.title == "Wake")
        let lines = (0..<100).map { LyricLine(id: $0, time: Double($0) * 0.7, text: "Line \($0)") }
        let w = panel(CGSize(width: 300, height: 150), FlushHostingView(rootView: LyricsView(size: 18, given: lines)))
        defer { w.close(); m.handle(nil); m.askBrowser = asks; LyricsService.shared.ask = ask; p.d = prefs }
        /// How far from its line each change comes, in seconds of the song.
        func changes(_ ms: Int) async throws -> [Double] {
            var out: [Double] = [], last = find(w.contentView)?.place
            let t = ContinuousClock.now
            while t.duration(to: .now) < .milliseconds(ms) {
                if let n = find(w.contentView)?.place, n != last { out.append(m.position() - lines[n].time); last = n }
                try await Task.sleep(for: .milliseconds(5))
            }
            return out
        }
        _ = try await changes(300)
        let first = try await changes(2200)
        #expect(first.count >= 3 && first.allSatisfy { abs($0 + 0.28) < 0.09 }, "\(first)")
        report(at: 50.3)
        try await Task.sleep(for: .milliseconds(100))
        #expect(find(w.contentView)?.place == LyricsService.index(lines, m.position() + 0.1))
        let later = try await changes(1600)
        #expect(later.count >= 2 && later.allSatisfy { abs($0 + 0.28) < 0.09 }, "\(later)")
        report(at: m.position(), playing: false)
        #expect(try await changes(900).count <= 1 && !m.playing)
        report(at: m.position())
        let again = try await changes(1600)
        #expect(again.count >= 2 && again.allSatisfy { abs($0 + 0.28) < 0.09 }, "\(again)")
    }
}
