import SwiftUI

struct DashProfile: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var icon: String
    var slots: [WidgetID]
    /// When set, the profile becomes active between these hours.
    var scheduled = false
    var fromHour = 9
    var toHour = 17
}

struct KeyCombo: Codable, Equatable {
    var keyCode: UInt32
    var modifiers: UInt32 // Carbon flags
    var label: String
}

/// The colour around the island: the same as the accent, from the cover of the playing song, one of the user's own,
/// taken from whatever is held at the notch, or none.
enum FrameMode: String, Codable, CaseIterable { case off, accent, cover, saved, live }
/// How large everything on the island is.
enum TextSize: String, Codable, CaseIterable {
    case normal, large, extraLarge
    var scale: CGFloat { switch self { case .normal: 1; case .large: 1.15; case .extraLarge: 1.3 } }
    /// How far grey text moves towards white: whoever needs larger text needs more contrast too.
    var lift: Double { switch self { case .normal: 0; case .large: 0.38; case .extraLarge: 0.55 } }
    @MainActor var title: String { switch self { case .normal: tr("Normal (text)"); case .large: tr("Large"); case .extraLarge: tr("Extra large") } }
}
enum ScreenMode: String, Codable, CaseIterable { case builtin, main, all }
enum TranslateProvider: String, Codable, CaseIterable { case apple, ollama, openai }

struct PrefsData: Codable {
    // General
    var moduleOrder = ModuleID.allCases
    var disabledModules: [ModuleID] = []
    /// Adds the modules and settings that only programmers need.
    var developerMode = false
    var defaultModule: ModuleID = .dashboard
    var rememberLastModule = false
    var openOnHover = true
    var hoverDelay = 0.18
    var closeDelay = 0.35
    var haptics = true
    var hideFromCapture = false
    var showInFullscreen = true
    var hideOverVideo = true
    /// The closed island stays inside the menu bar while a window lies under it.
    var makeRoom = true
    /// Asks GitHub once a day for the newest version of Karb.
    var tellUpdates = false
    var screenMode: ScreenMode = .builtin
    var accentHex = "#FF8A4C"
    var frameMode = FrameMode.cover
    /// With the frame from the cover: buttons and everything else in the accent colour follow the cover too.
    var coverButtons = false
    /// The last colour that was read or picked for the frame; empty when there is none.
    var frameColor = ""
    /// Light the object with the screen when something covers the sensor in a lit room.
    var ambientLight = false
    /// Seconds; 0 keeps the colour until another one is shown.
    var liveKeep = 60
    var textSize = TextSize.normal
    var widthScale = 1.0
    var verticalNudge = 0.0
    var virtualNotchWidth = 190.0
    var snoozeMinutes = 30
    var language = "system"
    var hotkeys: [String: KeyCombo] = [:]
    /// Set once the shortcut for hiding the island got its default, so that clearing it lasts.
    var hideKeyOffered = false

    // Live strip
    var liveMedia = true
    var livePomodoro = true
    var liveCalendar = true
    var liveCalendarMinutes = 30
    /// Join shows on the island when a video call from the calendar is about to begin.
    var liveCalls = true
    var liveBluetooth = true
    /// Address of the headphones or speaker used last. macOS does not say what kind of device a disconnected one is.
    var lastAudioDevice = ""
    var liveNotifications = true
    var liveDownloads = true
    var hudVolume = true
    var hudBrightness = true
    var hudPower = true
    var hudLow = true
    var hudMic = false
    var hudLock = true
    var hudTrackChange = true
    var notificationGlance = 6.0

    // Dashboard
    var profiles = [
        DashProfile(name: tr("Work"), icon: "briefcase.fill", slots: [.events, .media, .launcher, .toggles]),
        DashProfile(name: tr("Home"), icon: "house.fill", slots: [.media, .weather, .tasks, .health]),
    ]
    var activeProfile: UUID?
    var launcherItems: [String] = []
    var quickActions = QuickAction.usual
    /// Minutes chosen last with the ruler of the timer.
    var timerMinutes = 8
    var shortcutItems: [String] = []
    var hideWidgetHeaders = false

    // Media
    var mediaConnected = false
    /// Shows YouTube Music from the browser. Needs permission to ask the browser, so it is off at first.
    var youtubeMusic = false
    var showLyrics = false
    var lockMusic = true
    /// The words of the song on the lock screen, which asks LRCLIB for them.
    var lockLyrics = false
    /// What the closed island shows while music plays, and when nothing else is going on.
    var musicIsland = IslandLayout.large
    var idleIsland = IslandLayout()
    var onlineCovers = true

    // Calendar, tasks, day
    var syncReminders = false
    var trashDays = 30
    var dayStart = 8
    var dayEnd = 22
    var dayShowTasks = true
    var dayShowEvents = true

    // Pomodoro
    var pomoWork = 25
    var pomoShort = 5
    var pomoLong = 15
    var pomoCycles = 4
    var pomoAutoStart = false
    var pomoSound = true

    // Screen time
    var screenTimeOn = true
    var screenTimeExcluded: [String] = []

    // Health
    var healthReminders = true
    var breakEvery = 50
    var breakGoal = 6
    var waterGoal = 8
    var mindfulGoal = 5
    var eyeBreaks = false
    var eyeEvery = 20

    // Weather
    var weatherCity = ""
    var weatherLat = 0.0
    var weatherLon = 0.0
    var weatherUseLocation = false
    var fahrenheit = false

    // Drop, snap
    var dropActions: [DropAction] = [.shelf, .airdrop, .zip, .convert, .copyTo, .trash]
    var copyFolders: [String] = []
    var moveFolders: [String] = []
    var convertFormat = "jpeg"
    var snapOn = true
    var snapLayouts: [SnapLayout] = [.leftHalf, .rightHalf, .maximize, .leftThird, .centerThird, .rightThird, .topLeft, .topRight, .bottomLeft, .bottomRight]

    // Translation
    var translateProvider: TranslateProvider = .apple
    var ollamaURL = "http://localhost:11434"
    var ollamaModel = "llama3.2"
    var openaiURL = "https://api.openai.com/v1"
    var openaiModel = "gpt-4o-mini"
    var translateFrom = "auto"
    var translateTo = "en"

    // AI sessions
    var aiSound = true

    // Code reviews
    var githubOn = true
    var gitlabOn = false
    var gitlabURL = "https://gitlab.com"
    var includeMyPRs = true
}

@MainActor final class Prefs: ObservableObject {
    static let shared = Prefs()
    private let key = "prefs.v1"
    /// Sample data and tests start from the defaults and leave nothing behind for the next run.
    private static let onDisk = !Demo.active && ProcessInfo.processInfo.environment["KARB_DATA_DIR"] == nil

    @Published var d: PrefsData { didSet { scheduleSave() } }
    private var saveTask: Task<Void, Never>?
    /// Nothing had been saved when Karb started, so this is its first run here.
    let fresh: Bool

    private init() {
        fresh = Self.onDisk && UserDefaults.standard.object(forKey: key) == nil
        d = Self.onDisk ? Self.load(key: key) : PrefsData()
    }

    private static func load(key: String) -> PrefsData {
        guard let raw = UserDefaults.standard.data(forKey: key),
              let saved = try? JSONSerialization.jsonObject(with: raw) as? [String: Any] else { return PrefsData() }
        return PrefsData.merged(saved: saved)
    }

    private func scheduleSave() {
        guard Self.onDisk else { return }
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            self?.saveNow()
        }
    }

    func saveNow() {
        guard Self.onDisk, let raw = try? JSONEncoder().encode(d) else { return }
        UserDefaults.standard.set(raw, forKey: key)
    }

    /// Everything there is to choose from, hidden or not.
    var availableModules: [ModuleID] { d.moduleOrder.filter { d.developerMode || !$0.forDevelopers } }
    var enabledModules: [ModuleID] { d.moduleOrder.filter(isOn) }
    /// Left out of the bar, but still one click away under "…".
    var hiddenModules: [ModuleID] { availableModules.filter { !isOn($0) } }
    func isOn(_ m: ModuleID) -> Bool { !d.disabledModules.contains(m) && (d.developerMode || !m.forDevelopers) }
    func setDeveloperMode(_ on: Bool) {
        d.developerMode = on
        // Turning the tools on should always show them, even ones hidden earlier.
        if on { d.disabledModules.removeAll(where: \.forDevelopers) }
        // Without the ordinary modules nothing would be left to show.
        if enabledModules.isEmpty { d.disabledModules.removeAll { $0 == .dashboard } }
    }
    /// Time in apps is counted only while something can show it.
    var countsScreenTime: Bool { d.screenTimeOn && (isOn(.screenTime) || d.profiles.contains { $0.slots.contains(.screenTime) }) }
    /// The colour the user chose.
    var chosenAccent: Color { Color(hex: d.accentHex) }
    /// The cover's colour while buttons follow it and something plays. `AmbientColorService` keeps it up to date.
    @Published var coverAccent: Color?
    /// For buttons, selected icons and highlights in the notch.
    var accent: Color { coverAccent ?? chosenAccent }

    /// Changes the layout in a way that can be undone. `what` tells the user what happened.
    func change(_ what: String, _ f: (inout PrefsData) -> Void) {
        let before = LayoutHistory.State(d)
        var next = d
        f(&next)
        d = next
        LayoutHistory.shared.record(what, before, LayoutHistory.State(next))
    }
    /// Many settings at once. Shortcuts need to be told to macOS.
    func replace(_ new: PrefsData) {
        let keys = d.hotkeys
        d = new
        if keys != new.hotkeys { HotKeys.shared.reload() }
    }
    func editSlots(_ what: String, _ f: (inout [WidgetID]) -> Void) {
        guard !d.profiles.isEmpty else { return }
        change(what) { d in f(&d.profiles[d.profiles.firstIndex { $0.id == d.activeProfile } ?? 0].slots) }
    }
    /// Moves a visible module to another visible position; hidden ones keep their places around it.
    func moveModule(_ from: Int, _ to: Int) {
        var shown = enabledModules
        guard shown.indices.contains(from), shown.indices.contains(to), from != to else { return }
        let m = shown.remove(at: from)
        shown.insert(m, at: to)
        var next = shown.makeIterator()
        let order = d.moduleOrder.map { isOn($0) ? next.next()! : $0 }
        change(tr("Moved: %@", m.title)) { $0.moduleOrder = order }
    }
    func setModule(_ m: ModuleID, on: Bool) {
        if on { change(tr("Added: %@", m.title)) { $0.disabledModules.removeAll { $0 == m } } } else if enabledModules.count > 1, isOn(m) { change(tr("Hidden: %@", m.title)) { $0.disabledModules.append(m) } }
    }

    var currentProfile: DashProfile {
        d.profiles.first { $0.id == d.activeProfile } ?? d.profiles.first
            ?? DashProfile(name: tr("Work"), icon: "briefcase.fill", slots: [.events, .media, .launcher, .toggles])
    }

    /// Switches to a scheduled profile when its hours start. Manual choices win until the next hour change.
    private var lastHour = -1
    func applySchedule(now: Date = .now) {
        let hour = Calendar.current.component(.hour, from: now)
        guard hour != lastHour else { return }
        lastHour = hour
        if let p = d.profiles.first(where: { $0.scheduled && $0.fromHour != $0.toHour && Self.contains(hour, $0.fromHour, $0.toHour) }),
           d.activeProfile != p.id {
            d.activeProfile = p.id
        }
    }

    static func contains(_ hour: Int, _ from: Int, _ to: Int) -> Bool {
        from < to ? (from..<to).contains(hour) : (hour >= from || hour < to)
    }
}

extension PrefsData {
    /// Overlays saved keys on the defaults. If the result is invalid, keys are applied one by one,
    /// so adding or changing a setting never wipes the rest.
    static func merged(saved: [String: Any]) -> PrefsData {
        guard let base = try? JSONEncoder().encode(PrefsData()),
              var dict = try? JSONSerialization.jsonObject(with: base) as? [String: Any] else { return PrefsData() }
        func decode(_ d: [String: Any]) -> PrefsData? {
            guard let raw = try? JSONSerialization.data(withJSONObject: d) else { return nil }
            return try? JSONDecoder().decode(PrefsData.self, from: raw)
        }
        var out = decode(dict.merging(saved) { $1 })
        if out == nil {
            for (k, v) in saved {
                var attempt = dict
                attempt[k] = v
                if decode(attempt) != nil { dict = attempt }
            }
            out = decode(dict)
        }
        var result = out ?? PrefsData()
        // From before the switch existed: whoever still shows these modules keeps them.
        if saved["developerMode"] == nil { result.developerMode = ModuleID.allCases.contains { $0.forDevelopers && !result.disabledModules.contains($0) } }
        // Lyrics used to have one switch for everything.
        if saved["lockLyrics"] == nil { result.lockLyrics = result.showLyrics }
        for m in ModuleID.allCases where !result.moduleOrder.contains(m) { result.moduleOrder.append(m) }
        return result
    }
}
