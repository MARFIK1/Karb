import SwiftUI

/// Remembers the latest changes to the layout, so each can be taken back. Kept only while Karb runs.
@MainActor final class LayoutHistory: ObservableObject {
    static let shared = LayoutHistory()
    static let most = 20

    /// The part of the settings that counts as the layout.
    struct State: Equatable {
        var order: [ModuleID], disabled: [ModuleID], first: ModuleID
        var profiles: [DashProfile], active: UUID?
        var music: IslandLayout, idle: IslandLayout
        var apps: [String], actions: [QuickAction]

        init(_ d: PrefsData) {
            order = d.moduleOrder; disabled = d.disabledModules; first = d.defaultModule
            profiles = d.profiles; active = d.activeProfile
            music = d.musicIsland; idle = d.idleIsland
            apps = d.launcherItems; actions = d.quickActions
        }
    }
    struct Step {
        let what: String, before: State, after: State
        /// For a section of the settings that went back to its defaults.
        var reset: (pane: SettingsPane, back: (inout PrefsData) -> Void)?
    }

    @Published private(set) var steps: [Step] = []
    /// What has just changed, shown in the open notch for a few seconds.
    @Published private(set) var notice: String?
    private var hiding: Task<Void, Never>?

    func record(_ what: String, _ before: State, _ after: State) {
        guard before != after else { return }
        add(Step(what: what, before: before, after: after))
    }
    func recordReset(_ what: String, _ pane: SettingsPane, _ back: @escaping (inout PrefsData) -> Void) {
        let now = State(Prefs.shared.d)
        add(Step(what: what, before: now, after: now, reset: (pane, back)))
    }
    private func add(_ s: Step) {
        let what = s.what
        steps.append(s)
        if steps.count > Self.most { steps.removeFirst() }
        notice = what
        AccessibilityNotification.Announcement(what).post()
        hiding?.cancel()
        hiding = Task { [weak self] in
            try? await Task.sleep(for: .seconds(6))
            if !Task.isCancelled { self?.notice = nil }
        }
    }

    func undo() {
        guard let s = steps.popLast() else { return }
        hiding?.cancel()
        notice = nil
        var d = Prefs.shared.d
        Self.revert(s, in: &d)
        withAnimation(.spring(response: 0.32, dampingFraction: 0.85)) { Prefs.shared.replace(d) }
    }

    func clear() { hiding?.cancel(); steps = []; notice = nil }

    /// Puts back only what this step changed. Names and hours edited since then stay as they are.
    static func revert(_ s: Step, in d: inout PrefsData) {
        if let r = s.reset { r.back(&d); return }
        let b = s.before, a = s.after
        if b.order != a.order { d.moduleOrder = b.order }
        if b.disabled != a.disabled { d.disabledModules = b.disabled }
        if b.first != a.first { d.defaultModule = b.first }
        if b.music != a.music { d.musicIsland = b.music }
        if b.idle != a.idle { d.idleIsland = b.idle }
        if b.apps != a.apps { d.launcherItems = b.apps }
        if b.actions != a.actions { d.quickActions = b.actions }
        for (i, p) in b.profiles.enumerated() {
            if let q = a.profiles.first(where: { $0.id == p.id }) {
                guard q.slots != p.slots, let at = d.profiles.firstIndex(where: { $0.id == p.id }) else { continue }
                d.profiles[at].slots = p.slots
                // The user should see it come back, even if another profile took over in the meantime.
                if p.id == b.active { d.activeProfile = p.id }
            } else if !d.profiles.contains(where: { $0.id == p.id }) {
                d.profiles.insert(p, at: min(i, d.profiles.count))
            }
        }
        for q in a.profiles where !b.profiles.contains(where: { $0.id == q.id }) && d.profiles.count > 1 { d.profiles.removeAll { $0.id == q.id } }
        // The programming tools may have been turned off since, and something always has to be left in the bar.
        if !d.moduleOrder.contains(where: { !d.disabledModules.contains($0) && (d.developerMode || !$0.forDevelopers) }) { d.disabledModules.removeAll { $0 == .dashboard } }
    }
}

/// Says what has just changed and offers to take it back.
struct UndoNotice: View {
    let what: String
    var undo: () -> Void = { LayoutHistory.shared.undo() }
    @ObservedObject private var prefs = Prefs.shared
    var body: some View {
        HStack(spacing: 9) {
            Text(what).foregroundStyle(.soft(0.85)).lineLimit(1)
            Button(action: undo) { Text(tr("Undo")).foregroundStyle(prefs.accent).contentShape(Rectangle()) }.buttonStyle(.notch)
        }
        .font(.system(size: 11, weight: .semibold))
        .padding(.horizontal, 12).frame(height: 22)
        .background(.white.opacity(0.12), in: Capsule())
    }
}

/// The same in the title bar of the settings window.
struct UndoButton: View {
    @ObservedObject private var history = LayoutHistory.shared
    var body: some View {
        HStack {
            Spacer(minLength: 0)
            if let s = history.steps.last { Button { history.undo() } label: { Label(tr("Undo"), systemImage: "arrow.uturn.backward") }.help(s.what) }
        }
        .padding(.trailing, 10)
        .frame(width: 140, height: 28)
    }
}
