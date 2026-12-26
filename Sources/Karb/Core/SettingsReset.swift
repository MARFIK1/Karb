import SwiftUI

/// Puts one section of the settings back to how it is in a new install. What the user made or gave stays: permissions,
/// language, widgets and icons, the city, folders, addresses and keys.
@MainActor enum SettingsReset {
    /// One setting: whether it still has its default, how to get that back, and how to return to a given state.
    struct Item {
        let isDefault: (PrefsData) -> Bool
        let copy: (_ from: PrefsData, _ to: inout PrefsData) -> Void
    }
    static let fresh: PrefsData = { var d = PrefsData(); HotKeys.offerHideKey(&d); return d }()

    private static func item<T: Equatable>(_ k: WritableKeyPath<PrefsData, T>, same: @escaping (T, T) -> Bool = { $0 == $1 }) -> Item {
        Item(isDefault: { same($0[keyPath: k], fresh[keyPath: k]) }, copy: { $1[keyPath: k] = $0[keyPath: k] })
    }
    /// A slider rarely stops at exactly the value it started from.
    private static func near(_ k: WritableKeyPath<PrefsData, Double>) -> Item { item(k) { abs($0 - $1) < 0.01 } }

    static func items(_ p: SettingsPane, _ d: PrefsData) -> [Item] {
        switch p {
        case .general: [item(\.tellUpdates), item(\.hideOverVideo), item(\.showInFullscreen), item(\.screenMode), item(\.hideFromCapture), item(\.virtualNotchWidth), item(\.snoozeMinutes)]
        case .appearance: [item(\.accentHex), item(\.frameMode), item(\.coverButtons), item(\.ambientLight), item(\.liveKeep), item(\.textSize), near(\.widthScale), item(\.verticalNudge)]
        case .music: [item(\.youtubeMusic), item(\.liveMedia), item(\.lockMusic), item(\.lockLyrics), item(\.hudTrackChange), item(\.onlineCovers)]
        case .closed: [item(\.musicIsland), item(\.idleIsland), item(\.makeRoom), item(\.hudVolume), item(\.hudBrightness), item(\.hudPower), item(\.hudLow), item(\.liveBluetooth), item(\.liveDownloads), item(\.liveNotifications), item(\.liveCalendar), item(\.liveCalls), item(\.livePomodoro),
                       item(\.notificationGlance), item(\.liveCalendarMinutes), item(\.hudMic), item(\.hudLock)]
        case .open: [item(\.defaultModule), item(\.rememberLastModule), item(\.openOnHover), near(\.hoverDelay), near(\.closeDelay), item(\.haptics), item(\.hideWidgetHeaders)]
        case .files: [item(\.snapOn), item(\.snapLayouts) { Set($0) == Set($1) }, item(\.dropActions), item(\.convertFormat)]
        case .tools: [item(\.fahrenheit), item(\.pomoWork), item(\.pomoShort), item(\.pomoLong), item(\.pomoCycles), item(\.pomoAutoStart), item(\.pomoSound),
                      item(\.healthReminders), item(\.breakEvery), item(\.breakGoal), item(\.waterGoal), item(\.mindfulGoal), item(\.eyeBreaks), item(\.eyeEvery),
                      item(\.dayStart), item(\.dayEnd), item(\.dayShowEvents), item(\.dayShowTasks), item(\.screenTimeOn), item(\.trashDays), item(\.translateProvider)]
            + (d.developerMode ? [item(\.aiSound), item(\.githubOn), item(\.gitlabOn), item(\.includeMyPRs)] : [])
        case .shortcuts: [item(\.hotkeys)]
        case .permissions: []
        }
    }

    static func changed(_ p: SettingsPane, _ d: PrefsData) -> Int { items(p, d).count { !$0.isDefault(d) } }
    static func isDefault(_ p: SettingsPane, _ d: PrefsData) -> Bool { changed(p, d) == 0 }

    /// Changes only what differs, and returns the way back.
    static func apply(_ p: SettingsPane, to d: inout PrefsData) -> ((inout PrefsData) -> Void)? {
        let before = d, changed = items(p, d).filter { !$0.isDefault(before) }
        guard !changed.isEmpty else { return nil }
        for i in changed { i.copy(fresh, &d) }
        return { d in for i in changed { i.copy(before, &d) } }
    }

    static func run(_ p: SettingsPane) {
        var d = Prefs.shared.d
        guard let back = apply(p, to: &d) else { return }
        LayoutHistory.shared.recordReset(tr("%@: defaults restored", p.title), p, back)
        Prefs.shared.replace(d)
    }
}

/// How soon the island opens and closes.
enum OpenSpeed: CaseIterable {
    case normal, fast, slow
    var delays: (open: Double, close: Double) {
        switch self {
        case .normal: (PrefsData().hoverDelay, PrefsData().closeDelay)
        case .fast: (0.05, 0.2)
        case .slow: (0.45, 0.8)
        }
    }
    var title: String {
        switch self {
        case .normal: tr("Normal")
        case .fast: tr("Fast")
        case .slow: tr("Slow")
        }
    }
    /// Nil for delays the user set by hand.
    static func of(_ d: PrefsData) -> OpenSpeed? { allCases.first { abs($0.delays.open - d.hoverDelay) < 0.01 && abs($0.delays.close - d.closeDelay) < 0.01 } }
}
