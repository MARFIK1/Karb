import AppKit
import SwiftUI
import Testing
@testable import Karb

@MainActor private func soon(_ ok: () -> Bool) async -> Bool {
    for _ in 0..<200 { if ok() { return true }; try? await Task.sleep(for: .milliseconds(20)) }
    return false
}

/// A timer that makes no sound and never puts the Mac to sleep.
@MainActor private final class Quiet {
    let t: Countdown
    var sounds = 0, slept = 0, looks = 0
    init(file: String? = nil) {
        t = Countdown(file: file)
        t.waits = (gap: 0.05, bed: 0.3, late: 3600)
        t.sound = { [weak self] in self?.sounds += 1 }
        t.sleepNow = { [weak self] in self?.slept += 1 }
        t.onNews = { [weak self] in self?.looks += 1 }
    }
}

@Suite(.serialized) @MainActor struct TimerBehaviour {
    @Test func countsPausesAndGoesOn() async throws {
        let q = Quiet(), t = q.t
        defer { t.off() }
        #expect(t.stage == .off && !t.counting && !t.holding)
        t.start(600)
        #expect(t.stage == .running && t.counting && t.holding && !t.isLong && t.left() > 599 && t.left() <= 600)
        t.pause()
        let left = t.left()
        #expect(t.stage == .paused && t.ends == nil && !t.holding) // the Mac may fall asleep meanwhile
        try await Task.sleep(for: .milliseconds(150))
        #expect(t.left() == left)
        t.add(); #expect(t.left() == left + 60 && t.total == left + 60)
        t.resume(); #expect(t.stage == .running && t.holding && abs(t.left() - left - 60) < 0.1)
        t.add(); #expect(abs(t.left() - left - 120) < 0.1)
        t.start(3600, sleeps: true) // another one takes its place
        #expect(t.isLong && t.sleeps && t.total == 3600 && t.left() > 3599)
        t.off(); #expect(t.stage == .off && !t.holding && t.left() == 0)
        t.add(); t.resume(); t.pause(); #expect(t.stage == .off)
        #expect(q.sounds == 0 && q.slept == 0 && q.looks == 0)
    }

    @Test func ringsUntilSomebodyComes() async throws {
        let q = Quiet(), t = q.t
        defer { t.off() }
        t.start(0.15)
        #expect(await soon { t.stage == .over } && q.sounds >= 1 && q.looks == 1 && t.holding)
        t.read(); #expect(t.stage == .over) // the notch closed just as it rang, so nobody has read it
        #expect(await soon { q.sounds >= 3 } && t.rings == q.sounds)
        t.hush()
        let n = q.sounds
        try await Task.sleep(for: .milliseconds(250))
        #expect(q.sounds == n && t.stage == .over && !t.holding) // the message is still there
        t.read(); #expect(t.stage == .off)
        // Nobody comes: half a minute at most, and then only the message stays.
        q.sounds = 0; t.waits.gap = 0.01; t.start(0.05)
        #expect(await soon { q.sounds == Countdown.mostRings && !t.holding } && t.stage == .over)
        try await Task.sleep(for: .milliseconds(150)); #expect(q.sounds == Countdown.mostRings)
        t.start(60); #expect(t.stage == .running) // "+1 min"
        #expect(Double(Countdown.mostRings) * Countdown.shared.waits.gap <= 30 && q.slept == 0)
    }

    @Test func putsTheMacToSleepUnlessSomebodyMinds() async throws {
        let q = Quiet(), t = q.t
        defer { t.off() }
        t.start(0.1, sleeps: true)
        #expect(await soon { t.stage == .over } && q.slept == 0 && t.title == tr("Good night"))
        t.hush(); t.read(); #expect(t.stage == .over) // looking at it does not stop it
        #expect(await soon { q.slept == 1 } && t.stage == .off && !t.holding)
        t.start(0.1, sleeps: true)
        #expect(await soon { t.stage == .over })
        t.off() // "Stay awake"
        try await Task.sleep(for: .milliseconds(500))
        #expect(q.slept == 1 && q.sounds == 0)
    }

    /// The lid was closed, and the timer could not end in time.
    @Test func afterTheMacWakes() {
        let q = Quiet(), t = q.t
        defer { t.off() }
        t.start(600); t.catchUp(); #expect(t.stage == .running)
        t.catchUp(.now.addingTimeInterval(1200)); #expect(t.stage == .over && q.sounds == 1)
        t.start(600); t.catchUp(.now.addingTimeInterval(600 + 7200)); #expect(t.stage == .off && q.sounds == 1)
        t.start(600, sleeps: true); t.catchUp(.now.addingTimeInterval(601)); #expect(t.stage == .off && q.slept == 0) // not again in the morning
        t.start(600, sleeps: true); t.finish(.now.addingTimeInterval(700)); #expect(t.stage == .off && q.slept == 0)
        t.start(600); t.finish(.now.addingTimeInterval(300)); #expect(t.stage == .running) // too early
        t.start(600); t.pause(); t.catchUp(.now.addingTimeInterval(7200)); #expect(t.stage == .paused)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["KARB_DATA_DIR"] != nil)) func survivesARestart() {
        let file = "timer-test-\(UUID().uuidString).json"
        func again() -> Quiet { let q = Quiet(file: file); q.t.restore(); return q }
        let a = Quiet(file: file); a.t.start(600, sleeps: true)
        let b = again(); #expect(b.t.stage == .running && b.t.sleeps && b.t.total == 600 && abs(b.t.left() - a.t.left()) < 0.01 && b.t.holding)
        a.t.pause()
        let c = again(); #expect(c.t.stage == .paused && abs(c.t.left() - a.t.left()) < 0.01 && !c.t.holding)
        a.t.off(); #expect(again().t.stage == .off)
        for q in [a, b, c] { q.t.off() }
        try? FileManager.default.removeItem(at: Store.dir.appendingPathComponent(file))
    }
}

@MainActor @Test func timerNumbersAndLengths() {
    #expect(Countdown.length(300) == "5 min" && Countdown.length(3600) == "1 h" && Countdown.length(4200) == "1 h 10 min" && Countdown.length(5) == "1 min")
    #expect(TimeRuler.minutes(at: -50) == 1 && TimeRuler.minutes(at: 4) == 1 && TimeRuler.minutes(at: 196) == 60 && TimeRuler.minutes(at: 900) == 60 && TimeRuler.minutes(at: 100) == 31)
    // Wakes up exactly when another number is due, and not after the end.
    let end = Date(timeIntervalSinceReferenceDate: 1000)
    let all = Array(Seconds(ends: end).entries(from: end.addingTimeInterval(-3.4), mode: .normal)).map { $0.timeIntervalSince(end) }
    #expect(all.count == 5 && zip(all, [-3.4, -3, -2, -1, 0]).allSatisfy { abs($0 - $1) < 0.01 })
    #expect(Array(Seconds(ends: end, on: false).entries(from: end.addingTimeInterval(-3), mode: .normal)).count == 1)
    #expect(Array(Seconds(ends: nil).entries(from: end, mode: .normal)).count == 1)
}

/// Only the numbers that change move.
@MainActor @Test func digitsRollOneByOne() {
    let v = RollingDigits.DigitsView(frame: NSRect(x: 0, y: 0, width: 60, height: 14))
    let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 80, height: 30), styleMask: .borderless, backing: .buffered, defer: true)
    w.isReleasedWhenClosed = false
    w.contentView?.addSubview(v)
    v.update("10:00", 11, .white, roll: true)
    let first = v.digits
    #expect(first.count == 5 && first.allSatisfy { $0.animation(forKey: "roll") == nil })
    v.update("9:59", 11, .white, roll: true)
    #expect(v.digits.count == 4 && v.digits[1] === first[2] && v.digits[0].animation(forKey: "roll") != nil && v.digits[1].animation(forKey: "roll") == nil)
    let second = v.digits
    v.update("9:58", 11, .white, roll: true)
    #expect(v.digits[0] === second[0] && v.digits[2] === second[2] && v.digits[3] !== second[3] && v.layer?.sublayers?.count == 5) // the old number is still fading
    v.update("9:57", 11, .white, roll: false) // Reduce motion
    #expect(v.digits[3].animation(forKey: "roll") == nil && v.layer?.sublayers?.count == 4)
}

@MainActor @Test func theBellSwingsWithEverySound() async {
    let v = RingingBell.BellView(40), color = NSColor.orange.cgColor
    let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 80, height: 80), styleMask: .borderless, backing: .buffered, defer: true)
    w.isReleasedWhenClosed = false
    v.update("bell.fill", color, 1, still: false); #expect(v.swings == 0)
    w.contentView?.addSubview(v)
    v.update("bell.fill", color, 2, still: false); #expect(v.swings == 0) // the island is still opening
    #expect(await soon { v.swings > 0 } && v.swings == 1)
    v.update("bell.fill", color, 2, still: false); #expect(v.swings == 1)
    v.update("bell.fill", color, 3, still: true); #expect(v.swings == 1) // Reduce motion
    v.update("bell.fill", color, 4, still: false); #expect(v.swings == 2)
    v.update("moon.fill", color, 5, still: false); #expect(v.swings == 2)
}

/// These use what the whole app shares, so they wait for each other.
extension NotchBehaviour {
    @Test(.enabled(if: !NSScreen.screens.isEmpty)) func theIslandShowsIt() {
        let t = Countdown.shared, l = LiveCenter.shared, p = Prefs.shared, saved = p.d
        p.d = PrefsData(); p.d.musicIsland = .small
        defer { t.demo(.off); l.demo(nil); p.d = saved }
        let vm = NotchVM(screen: NSScreen.screens[0], width: 1512, notch: CGSize(width: 185, height: 32))
        l.demo(LiveItem(id: "media", kind: .media))
        let bars = vm.size.width
        t.demo(.running, left: 90)
        #expect(vm.size.width > bars && vm.barsWidth == 36) // its numbers need more room than the bars
        t.demo(.running, left: 4000, of: 5400); #expect(vm.barsWidth == 48)
        l.demo(nil)
        t.demo(.over)
        #expect(l.current?.kind == .bell && l.current.map { vm.isLarge($0) } == true)
        #expect(vm.size.height == vm.notch.height + NotchVM.largeSize.height)
        vm.crowded = true
        #expect(l.current.map { vm.isLarge($0) } == false && l.current.flatMap { vm.below($0) } == t.title)
        vm.crowded = false; vm.mode = .open
        #expect(vm.noticeHeight == NotchVM.noticeBar)
        t.demo(.off); #expect(vm.noticeHeight == 0 && l.current?.kind != .bell)
    }

    /// Real clicks: the first button of the question starts five minutes, and the last one of the strip takes the timer back.
    @Test(.enabled(if: !NSScreen.screens.isEmpty)) func oneClickStartsATimer() async throws {
        _ = NSApplication.shared
        let t = Countdown.shared, p = Prefs.shared, prefs = p.d
        p.d = PrefsData()
        let n = NotchController(screen: NSScreen.screens[0]), f = n.panel.frame, vm = n.vm
        defer { n.destroy(); t.off(); p.d = prefs }
        n.pointer = { NSPoint(x: f.midX, y: f.maxY - 60) }
        vm.open(.dashboard); n.panel.ignoresMouseEvents = false
        vm.ask(.timer, seconds: 30)
        try await Task.sleep(for: .milliseconds(900))
        func click(_ x: CGFloat) async throws {
            let y = vm.size.height * vm.scale - (NotchVM.noticeBar / 2 + 5) * vm.scale
            for e in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                n.panel.sendEvent(try #require(NSEvent.mouseEvent(with: e, location: NSPoint(x: x, y: f.height - y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: n.panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)))
            }
            try await Task.sleep(for: .milliseconds(30))
        }
        var x = f.width / 2 - 330
        while t.stage == .off, x < f.width / 2 + 330 { try await click(x); x += 12 }
        #expect(t.stage == .running && t.total == 300 && !t.sleeps)
        #expect(await soon { vm.asking == nil })
        try await Task.sleep(for: .milliseconds(400))
        x = f.width / 2 + 330
        while t.stage == .running, x > f.width / 2 - 330 { try await click(x); x -= 12 }
        #expect(t.stage == .off)
        // Along the ruler to its end, and then on to Start.
        vm.ask(.minutes, seconds: 30)
        try await Task.sleep(for: .milliseconds(400))
        x = f.width / 2 - 330
        while t.stage == .off, x < f.width / 2 + 330 { try await click(x); x += 12 }
        #expect(t.stage == .running && t.total >= 3000 && t.total == Double(p.d.timerMinutes) * 60)
    }
}
