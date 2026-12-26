import SwiftUI

/// One thing the collapsed notch can show.
struct LiveItem: Identifiable, Equatable {
    enum Kind: Equatable {
        case media, pomodoro, idle, update, download
        /// Something about a battery, see PowerIsland, and the small sign that stays while this Mac's is nearly empty.
        case power, low
        /// A video call is about to begin, see CallIsland.
        case call
        /// Longer than an hour at the start, so the numbers need more room.
        case timer(long: Bool)
        /// The time is up.
        case bell
        case permission(Int)
        case event(EventItem)
        case notice(icon: String, image: NSImage?, text: String)
        case level(icon: String, value: Double)
    }
    var id: String
    var kind: Kind
    var below: String?

    /// The user's own arrangement, for the kinds that have one.
    @MainActor var layout: IslandLayout? {
        switch kind { case .media: Prefs.shared.d.musicIsland; case .idle: Prefs.shared.d.idleIsland; default: nil }
    }

    var wing: CGFloat {
        switch kind {
        case .media, .idle, .permission, .update: 38
        case .download: 52
        case .timer(let long): long ? 62 : 50
        case .bell, .power, .low: 50
        case .pomodoro, .event: 58
        case .call: max(56, JoinButton.width(small: true) + 14)
        case .notice: 54
        case .level: 84
        }
    }
}

/// Decides what the collapsed strip shows: a short notice wins over the rotating activities.
@MainActor final class LiveCenter: ObservableObject {
    static let shared = LiveCenter()
    @Published private(set) var notice: LiveItem?
    /// Something about a new version of Karb, see UpdateIsland.
    @Published private(set) var update = false
    /// A light runs around the island.
    @Published private(set) var light = false
    private var updateExpiry: Task<Void, Never>?
    @Published private var rotation = 0
    private var expiry: Task<Void, Never>?
    private var timer: Timer?

    func start() {
        guard !Demo.active else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 7, repeats: true) { [weak self] _ in Task { @MainActor in if let self, self.activities.count > 1 { self.rotation += 1 } } }
        timer?.tolerance = 1
    }

    var current: LiveItem? {
        if Prefs.shared.isOn(.aiCoding), let p = PermissionCenter.shared.pending.first {
            return LiveItem(id: "permission", kind: .permission(PermissionCenter.shared.pending.count), below: tr("%@: Claude asks about %@", p.project, p.tool))
        }
        if let notice { return notice }
        let time = Countdown.shared
        if time.stage == .over { return LiveItem(id: "bell", kind: .bell, below: time.title) }
        let power = Power.shared
        if power.news == .low { return LiveItem(id: "power", kind: .power) }
        let calls = Calls.shared
        if calls.call != nil, calls.large || calls.opening { return LiveItem(id: "call", kind: .call) }
        if update { return LiveItem(id: "update", kind: .update) }
        if power.news != nil { return LiveItem(id: "power", kind: .power) }
        let d = Downloads.shared
        if let n = d.news { return LiveItem(id: "download", kind: .download, below: n == .done ? d.done?.title : nil) }
        // The button must not come and go with the other activities.
        if calls.waiting { return joinsMusic ? LiveItem(id: "media", kind: .media) : LiveItem(id: "call", kind: .call) }
        let a = activities
        if a.isEmpty, power.sign { return LiveItem(id: "low", kind: .low) }
        if a.isEmpty { return Prefs.shared.d.idleIsland.isEmpty ? nil : LiveItem(id: "idle", kind: .idle) }
        return a[rotation % a.count]
    }

    private var music: Bool { Prefs.shared.d.liveMedia && Prefs.shared.isOn(.media) && MediaService.shared.playing && !Prefs.shared.d.musicIsland.isEmpty }
    /// While music plays, the button to join a call stands where its bars are.
    var joinsMusic: Bool { Calls.shared.waiting && music && Prefs.shared.d.musicIsland.hasBars }

    private var activities: [LiveItem] {
        let p = Prefs.shared, pomo = PomodoroService.shared
        var out: [LiveItem] = []
        if music { out.append(LiveItem(id: "media", kind: .media)) }
        if p.d.livePomodoro, p.isOn(.pomodoro), pomo.running { out.append(LiveItem(id: "pomodoro", kind: .pomodoro)) }
        if p.d.liveCalendar, p.isOn(.calendar), let e = CalendarService.shared.events.first(where: { !$0.allDay && $0.start > .now && !Calls.shared.done.contains(Calls.key($0)) }), e.start.timeIntervalSinceNow < Double(p.d.liveCalendarMinutes) * 60 {
            out.append(LiveItem(id: "event", kind: .event(e), below: e.title.isEmpty ? nil : e.title))
        }
        // While music plays, the time or the ring of a download stands where its bars are.
        let time = Countdown.shared, bars = out.first?.kind == .media && p.d.musicIsland.hasBars
        if time.counting, !bars { out.append(LiveItem(id: "timer", kind: .timer(long: time.isLong))) }
        if Downloads.shared.going, !bars || time.counting { out.append(LiveItem(id: "download", kind: .download)) }
        return out
    }

    func post(icon: String, image: NSImage? = nil, text: String, below: String? = nil, seconds: Double) {
        show(LiveItem(id: "notice-\(icon)-\(below ?? "")", kind: .notice(icon: icon, image: image, text: text), below: below), seconds)
    }
    func postLevel(icon: String, value: Double) { show(LiveItem(id: "level", kind: .level(icon: icon, value: value)), 1.6) }

    private func show(_ i: LiveItem, _ seconds: Double) {
        withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { notice = i }
        expiry?.cancel()
        expiry = Task {
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { notice = nil }
        }
    }
    func demo(_ i: LiveItem?) { notice = i }

    /// Stays until hideUpdate() when no time is given.
    func showUpdate(_ seconds: Double? = nil) {
        updateExpiry?.cancel()
        withAnimation(.spring(response: 0.42, dampingFraction: 0.72)) { update = true }
        guard let seconds else { return }
        updateExpiry = Task {
            try? await Task.sleep(for: .seconds(seconds))
            if !Task.isCancelled { hideUpdate() }
        }
    }
    func hideUpdate() {
        updateExpiry?.cancel()
        withAnimation(.spring(response: 0.36, dampingFraction: 0.86)) { update = false }
    }
    /// Returns when the light has gone round. With Reduce motion there is none.
    func runLight() async {
        guard !Motion.shared.reduced else { return }
        withAnimation(.easeOut(duration: 0.15)) { light = true }
        try? await Task.sleep(for: .seconds(IslandLight.duration))
        withAnimation(.easeOut(duration: 0.2)) { light = false }
    }
}
