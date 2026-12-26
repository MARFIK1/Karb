import SwiftUI

/// Follows the battery of this Mac. macOS says when something about it changes, so nothing here looks at it all the time.
@MainActor final class Power: ObservableObject {
    static let shared = Power()

    enum News: Equatable {
        case charger, unplugged, low
        /// Headphones or something else with Bluetooth.
        case gear(BTDevice, Gear)
    }
    enum Gear { case connected, weak, gone }
    /// All of it changes at once, so that a notice on its way out never shows the numbers of the next one.
    private struct Now {
        var battery: Battery?, news: News?, settled = false
    }
    @Published private var now = Now()
    var battery: Battery? { now.battery }
    /// Shown large on the island for a few seconds.
    var news: News? { now.news }
    /// The charger has been there long enough to tell whether it fills the battery.
    var settled: Bool { now.settled }

    /// How much is left at each warning. After the second one a small sign stays, and the last one is for whoever does not see it.
    static let levels = [20, 10, 5]
    /// What has just been taken away needs no reading.
    static func seconds(_ n: News) -> Double {
        if case .gear(_, .gone) = n { return 3.5 }
        return n == .unplugged ? 3.5 : 5
    }
    /// The ways out of the class, replaced in tests.
    var read: () -> Battery? = { Battery.read() }
    var patience = 3.0
    /// The lowest warning so far, until there is a charger again.
    private var warned: Int?
    private var expiry: Task<Void, Never>?, settling: Task<Void, Never>?

    /// What was already low before Karb started is no news, only the small sign shows then.
    func start() {
        now.battery = read()
        warned = battery.flatMap { $0.onAC ? nil : Self.level($0.percent) }
    }

    static func level(_ percent: Int) -> Int? { levels.last { percent <= $0 } }

    /// Red numbers beside the camera until the charger is there. Anything else on the island goes before them.
    var sign: Bool {
        guard Prefs.shared.d.hudLow, let b = battery else { return false }
        return !b.onAC && b.percent <= Self.levels[1]
    }

    func changed() {
        guard let b = read() else { return }
        guard let old = battery else { now.battery = b; return }
        let p = Prefs.shared.d
        if b.onAC {
            warned = nil
            if old.onAC { update(b) } else if p.hudPower { show(.charger, b); settle() } else if news == .low { hide(b) } else { update(b) }
            return
        }
        if p.hudLow, let l = Self.level(b.percent), l < warned ?? 100 {
            // Whoever sees the small sign knows already.
            let known = l == Self.levels[2] && LiveCenter.shared.current?.kind == .low
            warned = l
            if !known { show(.low, b); return }
        } else if old.onAC, p.hudPower {
            show(.unplugged, b); return
        }
        if old.onAC, news == .charger { hide(b) } else { update(b) }
    }

    private func update(_ b: Battery) {
        guard b != battery else { return }
        if news == nil { now.battery = b } else { withAnimation(.easeOut(duration: 0.25)) { now.battery = b } }
    }
    private func settle() {
        settling?.cancel()
        settling = Task { [weak self] in
            guard let self else { return }
            try? await Task.sleep(for: .seconds(self.patience))
            guard !Task.isCancelled, self.news == .charger else { return }
            let b = self.read() ?? self.battery
            withAnimation(.easeOut(duration: 0.25)) { self.now = Now(battery: b, news: .charger, settled: true) }
        }
    }

    func show(_ n: News, _ b: Battery? = nil) {
        expiry?.cancel()
        withAnimation(.spring(response: 0.42, dampingFraction: 0.72)) { now = Now(battery: b ?? battery, news: n) }
        expiry = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.seconds(n)))
            if !Task.isCancelled { self?.hide() }
        }
    }
    func hide(_ b: Battery? = nil) {
        expiry?.cancel()
        guard news != nil else { return }
        withAnimation(.spring(response: 0.36, dampingFraction: 0.86)) { now = Now(battery: b ?? battery, news: nil, settled: settled) }
    }
    func demo(_ b: Battery?, _ n: News? = nil, settled: Bool = true) { now = Now(battery: b, news: n, settled: settled) }

    // MARK: Words

    /// macOS needs a minute to work out the time, so there is something to say without it too.
    static func words(_ n: News, _ b: Battery?, settled: Bool) -> (title: String, detail: String) {
        switch n {
        case .charger:
            guard let b else { return (tr("Charger connected"), "") }
            if b.full { return (tr("Fully charged"), "\(b.percent)%") }
            if b.charging { return (tr("Charging · %d%%", b.percent), b.toFull.map { tr("Full in about %@", time($0)) } ?? tr("Charger connected")) }
            // Right after it is plugged in, nobody knows yet.
            guard settled else { return (tr("Charger connected"), "\(b.percent)%") }
            return b.starved ? (tr("Not charging · %d%%", b.percent), tr("The charger may be too weak")) : (tr("Paused at %d%%", b.percent), tr("macOS is protecting the battery"))
        case .unplugged:
            guard let b else { return (tr("Charger disconnected"), "") }
            return (tr("On battery · %d%%", b.percent), b.toEmpty.map { tr("Enough for about %@", time($0)) } ?? tr("Charger disconnected"))
        case .low:
            guard let b else { return (tr("Low battery"), "") }
            let title = tr("%d%% battery left", b.percent)
            if b.percent > levels[1] { return (title, b.toEmpty.map { tr("Enough for about %@", time($0)) } ?? tr("Low battery")) }
            return (title, b.toEmpty.map { "\(tr("Plug in the charger")) · \(tr("about %@ left", time($0)))" } ?? tr("Plug in the charger"))
        case .gear(let d, let g):
            if g == .gone { return (d.name, tr("Disconnected")) }
            let state = g == .weak ? tr("Low battery") : tr("Connected")
            return (d.name, d.levels.count == 1 ? "\(state) · \(d.levels[0].1)%" : state)
        }
    }

    /// Nobody needs a guess to the minute.
    static func time(_ minutes: Int) -> String {
        let m = minutes < 15 ? max(1, minutes) : (minutes + 2) / 5 * 5
        if m < 60 { return "\(m) min" }
        return m % 60 == 0 ? "\(m / 60) h" : "\(m / 60) h \(m % 60) min"
    }
}
