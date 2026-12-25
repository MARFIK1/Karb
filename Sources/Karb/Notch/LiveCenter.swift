import SwiftUI

/// One thing the collapsed notch can show.
struct LiveItem: Identifiable, Equatable {
    enum Kind: Equatable {
        case media, pomodoro, idle, update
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
        case .pomodoro, .event: 58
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
        if update { return LiveItem(id: "update", kind: .update) }
        let a = activities
        if a.isEmpty { return Prefs.shared.d.idleIsland.isEmpty ? nil : LiveItem(id: "idle", kind: .idle) }
        return a[rotation % a.count]
    }

    private var activities: [LiveItem] {
        let p = Prefs.shared, m = MediaService.shared, pomo = PomodoroService.shared
        var out: [LiveItem] = []
        if p.d.liveMedia, p.isOn(.media), m.playing, !p.d.musicIsland.isEmpty { out.append(LiveItem(id: "media", kind: .media)) }
        if p.d.livePomodoro, p.isOn(.pomodoro), pomo.running { out.append(LiveItem(id: "pomodoro", kind: .pomodoro)) }
        if p.d.liveCalendar, p.isOn(.calendar), let e = CalendarService.shared.next, e.start.timeIntervalSinceNow < Double(p.d.liveCalendarMinutes) * 60 {
            out.append(LiveItem(id: "event", kind: .event(e), below: e.title.isEmpty ? nil : e.title))
        }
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
