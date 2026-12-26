import AppKit
import IOKit.pwr_mgt
import SwiftUI

/// An ordinary timer, as for pasta. When the time is up it rings, or puts the Mac to sleep.
@MainActor final class Countdown: ObservableObject {
    static let shared = Countdown(file: "timer.json")

    enum Stage { case off, running, paused, over }
    @Published private(set) var stage = Stage.off
    /// Seconds from the start to the end.
    @Published private(set) var total = 0.0
    /// Nil unless it runs.
    @Published private(set) var ends: Date?
    /// At the end the Mac goes to sleep, and nothing rings.
    @Published private(set) var sleeps = false
    /// Goes up with every sound, so that the bell swings along.
    @Published private(set) var rings = 0

    /// What is left while it does not run.
    private var rest = 0.0
    private var timer: Timer?
    private var ringing: Task<Void, Never>?, bedtime: Task<Void, Never>?
    private var overSince = Date.distantPast
    private var hushed = false
    private var assertion: IOPMAssertionID = 0
    private(set) var holding = false
    private let file: String?

    /// Seconds: between two sounds, before the Mac goes to sleep, and how long ago the time may have run out while the Mac slept
    /// or Karb was not there. Shorter in tests.
    var waits = (gap: 2.0, bed: 10.0, late: 3600.0)
    /// Half a minute in all.
    static let mostRings = 15
    /// Later than this many seconds, the Mac must have slept in between.
    static let slack = 5.0
    /// The island may lie over a window, so somebody has to look at the windows before it grows.
    var onNews: () -> Void = {}
    /// Replaced in tests.
    var sound: () -> Void = { if !Demo.active { NSSound(named: "Glass")?.play() } }
    var sleepNow: () -> Void = { Task { await Shell.run("/usr/bin/pmset", ["sleepnow"]) } }

    init(file: String? = nil) { self.file = file }

    /// Karb restarts for an update, and a timer that runs must not get lost.
    func start() {
        guard !Demo.active else { return }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.catchUp() } }
        restore()
    }

    /// It runs or waits.
    var counting: Bool { stage == .running || stage == .paused }
    var isLong: Bool { total >= 3600 }

    func left(at date: Date = .now) -> Double { max(0, ends?.timeIntervalSince(date) ?? rest) }

    // MARK: Buttons

    func start(_ seconds: Double, sleeps: Bool = false) {
        calm()
        withAnimation(.spring(response: 0.38, dampingFraction: 0.82)) {
            total = seconds; rest = 0; self.sleeps = sleeps
            ends = .now.addingTimeInterval(seconds)
            stage = .running
        }
        arm()
        save()
    }
    func pause() {
        guard stage == .running else { return }
        rest = left()
        timer?.invalidate()
        withAnimation(.easeOut(duration: 0.15)) { ends = nil; stage = .paused }
        hold(false)
        save()
    }
    func resume() {
        guard stage == .paused else { return }
        withAnimation(.easeOut(duration: 0.15)) { ends = .now.addingTimeInterval(rest); stage = .running }
        arm()
        save()
    }
    func add(_ seconds: Double = 60) {
        guard counting else { return }
        if let e = ends { ends = e.addingTimeInterval(seconds); arm() } else { rest += seconds }
        total = max(total, left())
        save()
    }
    func off() {
        calm()
        rest = 0
        withAnimation(.spring(response: 0.36, dampingFraction: 0.86)) { stage = .off; ends = nil }
        save()
    }

    // MARK: The end

    private func arm() {
        timer?.invalidate()
        hold(true)
        let t = Timer(timeInterval: max(0.01, left()), repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.finish() } }
        // Also while a menu is open or something is dragged.
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func finish(_ now: Date = .now) {
        guard stage == .running, let e = ends else { return }
        // Timers can fire early after a clock change.
        if left(at: now) > 0.3 { arm(); return }
        // It can also come right after the Mac wakes, before anybody has said that it slept.
        let late = now.timeIntervalSince(e)
        if late > (sleeps ? Self.slack : waits.late) { off(); return }
        timer?.invalidate()
        overSince = .now
        hushed = false
        // Before the island opens: a bell that is only just being made would miss it.
        if !sleeps { rings += 1 }
        withAnimation(.spring(response: 0.42, dampingFraction: 0.72)) { stage = .over; ends = nil; onNews() }
        save()
        if sleeps {
            bedtime = Task { [weak self, waits] in
                try? await Task.sleep(for: .seconds(waits.bed))
                guard let self, !Task.isCancelled else { return }
                // Closing the lid was quicker.
                let slept = Date.now.timeIntervalSince(self.overSince) > waits.bed + Self.slack
                self.off()
                if !slept { self.sleepNow() }
            }
        } else {
            // The first one at once, even if the pointer is on the island already.
            sound()
            ringing = Task { [weak self, waits] in
                for _ in 1..<Self.mostRings {
                    try? await Task.sleep(for: .seconds(waits.gap))
                    guard let self, !Task.isCancelled else { return }
                    self.rings += 1
                    self.sound()
                }
                self?.hush()
            }
        }
    }

    /// Somebody has come. The message stays until it has been read.
    func hush() {
        guard stage == .over, !sleeps else { return }
        hushed = true
        ringing?.cancel(); ringing = nil
        hold(false)
    }
    /// The open notch closes. It has said that the time is up, unless that was only a moment ago.
    func read() {
        guard stage == .over, !sleeps, hushed || Date.now.timeIntervalSince(overSince) > 2 else { return }
        off()
    }

    private func calm() {
        timer?.invalidate(); timer = nil
        ringing?.cancel(); ringing = nil
        bedtime?.cancel(); bedtime = nil
        hold(false)
    }

    /// Timers stand still while the Mac sleeps. A sleep that is over must not begin again in the morning, and nobody needs to hear
    /// about pasta from yesterday.
    func catchUp(_ now: Date = .now) {
        guard stage == .running, let e = ends else { return }
        let late = now.timeIntervalSince(e)
        if late < 0 { arm() } else if sleeps || late > waits.late { off() } else { finish(now) }
    }

    /// The Mac does not fall asleep by itself before the end. The screen may go dark.
    private func hold(_ on: Bool) {
        guard on != holding else { return }
        if on { holding = !Demo.active && IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleSystemSleep as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn), "Karb: timer" as CFString, &assertion) == kIOReturnSuccess } else {
            IOPMAssertionRelease(assertion)
            holding = false
        }
    }

    // MARK: Kept for the next start

    private struct Saved: Codable { var ends: Date?; var rest: Double; var total: Double; var sleeps: Bool }

    private func save() {
        guard let file else { return }
        Store.save(counting ? [Saved(ends: ends, rest: rest, total: total, sleeps: sleeps)] : [], file)
    }
    func restore() {
        guard stage == .off, let file, let s = Store.load(file, as: [Saved].self)?.first, s.total > 0 else { return }
        total = s.total; rest = s.rest; sleeps = s.sleeps; ends = s.ends
        stage = s.ends == nil ? .paused : .running
        catchUp()
    }

    /// Sample data for pictures and tests. Nothing runs.
    func demo(_ s: Stage, left: Double = 0, of total: Double = 600, sleeps: Bool = false) {
        calm()
        stage = s; ends = nil; rest = left; self.total = total; self.sleeps = sleeps
    }
}

@MainActor extension Countdown {
    /// "10 min", "1 h" or "1 h 10 min".
    static func length(_ seconds: Double) -> String {
        let m = max(1, Int((seconds / 60).rounded()))
        return m < 60 ? "\(m) min" : m % 60 == 0 ? "\(m / 60) h" : "\(m / 60) h \(m % 60) min"
    }
    var title: String { sleeps ? tr("Good night") : tr("Time's up") }
    /// Under the title, where it is not clear yet what this is about.
    var detail: String { sleeps ? tr("The Mac goes to sleep") : tr("%@ timer", Self.length(total)) }
}
