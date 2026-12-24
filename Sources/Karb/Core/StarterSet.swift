import Foundation

/// A ready-made start: which modules sit in the bar, what the dashboard shows and how large the island is.
/// Everything else stays as it was, and every module left out waits under "…".
enum StarterSet: String, CaseIterable, Identifiable {
    case music, work, minimal

    var id: String { rawValue }

    var title: String {
        switch self {
        case .music: tr("Music")
        case .work: tr("Work and study")
        case .minimal: tr("Minimal")
        }
    }
    var text: String {
        switch self {
        case .music: tr("Cover, title and controls. Weather and files at hand.")
        case .work: tr("Calendar, tasks, notes and a focus timer.")
        case .minimal: tr("A small island and only three modules.")
        }
    }
    var icon: String {
        switch self {
        case .music: "music.note"
        case .work: "briefcase"
        case .minimal: "minus"
        }
    }

    var modules: [ModuleID] {
        switch self {
        case .music: [.dashboard, .media, .weather, .shelf]
        case .work: [.dashboard, .media, .calendar, .todo, .notes, .pomodoro, .weather, .shelf]
        case .minimal: [.dashboard, .media, .weather]
        }
    }
    var widgets: [WidgetID] {
        switch self {
        // What people reach for most, wide enough for names under the icons. Calendar, tasks and the rest are in the bar.
        case .music, .work: [.media, .launcher, .toggles]
        case .minimal: [.media, .weather]
        }
    }
    var island: IslandLayout { self == .minimal ? .small : .large }

    /// On a fresh install the dashboard profiles start over too, so that trying one set after another leaves nothing behind.
    /// Otherwise only the profile in use changes, and the programming modules stay as they are.
    func apply(to d: inout PrefsData, fresh: Bool) {
        let kept = d.disabledModules.filter(\.forDevelopers)
        d.moduleOrder = modules + ModuleID.allCases.filter { !modules.contains($0) }
        d.disabledModules = ModuleID.allCases.filter { !modules.contains($0) && !$0.forDevelopers } + kept
        d.defaultModule = .dashboard
        d.musicIsland = island
        if fresh || d.profiles.isEmpty {
            d.profiles = PrefsData().profiles
            d.activeProfile = d.profiles[self == .work ? 0 : 1].id
        }
        d.profiles[d.profiles.firstIndex { $0.id == d.activeProfile } ?? 0].slots = widgets
    }

    func isApplied(to d: PrefsData, fresh: Bool) -> Bool {
        func slots(_ d: PrefsData) -> [WidgetID]? { (d.profiles.first { $0.id == d.activeProfile } ?? d.profiles.first)?.slots }
        var n = d
        apply(to: &n, fresh: fresh)
        return n.moduleOrder == d.moduleOrder && Set(n.disabledModules) == Set(d.disabledModules) && n.defaultModule == d.defaultModule && n.musicIsland == d.musicIsland && slots(n) == slots(d)
    }
}
