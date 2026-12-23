import AppKit
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

enum SettingsPane: String, CaseIterable, Identifiable {
    case general, island, modules, dashboard, live, drop, snap, shortcuts, focus, weather, translation, permissions, ai, code, about
    var id: String { rawValue }
    var title: String {
        switch self {
        case .general: tr("General")
        case .island: tr("Island")
        case .modules: tr("Modules")
        case .dashboard: tr("Dashboard")
        case .live: tr("Live strip")
        case .drop: tr("Drop actions")
        case .snap: tr("Window snap")
        case .shortcuts: tr("Keyboard shortcuts")
        case .focus: tr("Time and health")
        case .weather: tr("Weather")
        case .ai: "Claude Code"
        case .code: tr("Code Reviews")
        case .translation: tr("Translation")
        case .permissions: tr("Permissions")
        case .about: tr("About")
        }
    }
    var forDevelopers: Bool { self == .ai || self == .code }
    var icon: String {
        switch self {
        case .general: "gearshape"
        case .island: "capsule.inset.filled"
        case .modules: "square.stack.3d.up"
        case .dashboard: "square.grid.2x2"
        case .live: "waveform"
        case .drop: "tray.and.arrow.down"
        case .snap: "rectangle.split.2x1"
        case .shortcuts: "keyboard"
        case .focus: "timer"
        case .weather: "cloud.sun"
        case .ai: "terminal"
        case .code: "arrow.triangle.pull"
        case .translation: "character.bubble"
        case .permissions: "lock.shield"
        case .about: "info.circle"
        }
    }
}

@MainActor enum SettingsWindow {
    private static var window: NSWindow?
    private final class Selection: ObservableObject { @Published var pane: SettingsPane = .general }
    private static let selection = Selection()

    static func show(_ pane: SettingsPane? = nil) {
        if let pane { selection.pane = pane }
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 780, height: 560), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            w.title = tr("Karb Settings")
            w.isReleasedWhenClosed = false
            w.contentView = NSHostingView(rootView: Root(s: selection))
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    private struct Root: View {
        @ObservedObject var s: Selection
        var body: some View { SettingsView(pane: $s.pane) }
    }
}

struct SettingsView: View {
    @Binding var pane: SettingsPane
    @ObservedObject private var prefs = Prefs.shared
    var body: some View {
        NavigationSplitView {
            List(SettingsPane.allCases.filter { prefs.d.developerMode || !$0.forDevelopers }, selection: Binding(get: { pane }, set: { if let p = $0 { pane = p } })) { p in Label(p.title, systemImage: p.icon).tag(p) }
                .navigationSplitViewColumnWidth(200)
        } detail: {
            PaneView(pane: pane).navigationTitle(pane.title)
        }
        .frame(minWidth: 720, minHeight: 480)
    }
}

struct PaneView: View {
    let pane: SettingsPane
    @ObservedObject private var prefs = Prefs.shared

    var body: some View {
        Form {
            switch pane {
            case .general: GeneralPane()
            case .island: IslandPane()
            case .modules: ModulesPane()
            case .dashboard: DashboardPane()
            case .live: live
            case .drop: DropPane()
            case .snap: snap
            case .shortcuts: ShortcutsPane()
            case .focus: focus
            case .weather: WeatherPane()
            case .ai: AIPane()
            case .code: CodePane()
            case .translation: TranslationPane()
            case .permissions: PermissionsPane()
            case .about: AboutPane()
            }
        }.formStyle(.grouped)
    }

    @ViewBuilder private var live: some View {
        Section(tr("Activities")) {
            Toggle(tr("Music"), isOn: $prefs.d.liveMedia)
            Toggle(isOn: $prefs.d.youtubeMusic) {
                Text(tr("YouTube Music in the browser"))
                Text(tr("macOS will ask for permission. Karb sends YouTube the id of the song to learn its title. Does not work in Firefox."))
            }
            Toggle(tr("Show the title when the track changes"), isOn: $prefs.d.hudTrackChange)
            Toggle(tr("Music on the lock screen"), isOn: $prefs.d.lockMusic)
            Toggle(tr("Look up covers for Spotify and Apple Music"), isOn: $prefs.d.onlineCovers)
            Toggle(tr("Pomodoro timer"), isOn: $prefs.d.livePomodoro)
            Toggle(tr("Upcoming event"), isOn: $prefs.d.liveCalendar)
            Stepper(tr("Show events %d min ahead", prefs.d.liveCalendarMinutes), value: $prefs.d.liveCalendarMinutes, in: 5...180, step: 5)
            Toggle(tr("Notifications"), isOn: $prefs.d.liveNotifications)
            Stepper(tr("Keep a notification for %d s", Int(prefs.d.notificationGlance)), value: $prefs.d.notificationGlance, in: 2...30)
            Toggle(tr("Bluetooth connections"), isOn: $prefs.d.liveBluetooth)
        }
        Section(tr("System notices")) {
            Toggle(tr("Volume"), isOn: $prefs.d.hudVolume)
            Toggle(tr("Brightness"), isOn: $prefs.d.hudBrightness)
            Toggle(tr("Charger connected or disconnected"), isOn: $prefs.d.hudPower)
            Toggle(tr("Microphone in use"), isOn: $prefs.d.hudMic)
            Toggle(tr("Mac unlocked"), isOn: $prefs.d.hudLock)
        }
    }

    @ViewBuilder private var snap: some View {
        Section { Toggle(tr("Show layouts when a window is dragged to the top"), isOn: $prefs.d.snapOn)
            if !AX.trusted { LabeledContent(tr("Needs Accessibility access")) { Button(tr("Allow…")) { AX.prompt() } } } }
        Section(tr("Layouts")) {
            ForEach(SnapLayout.allCases) { l in
                Toggle(l.title, isOn: Binding(get: { prefs.d.snapLayouts.contains(l) }, set: { on in if on { prefs.d.snapLayouts.append(l) } else { prefs.d.snapLayouts.removeAll { $0 == l } } }))
            }
        }
    }

    @ViewBuilder private var focus: some View {
        Section(tr("Pomodoro")) {
            Stepper(tr("Focus: %d min", prefs.d.pomoWork), value: $prefs.d.pomoWork, in: 1...120)
            Stepper(tr("Short break: %d min", prefs.d.pomoShort), value: $prefs.d.pomoShort, in: 1...60)
            Stepper(tr("Long break: %d min", prefs.d.pomoLong), value: $prefs.d.pomoLong, in: 1...90)
            Stepper(tr("Long break after %d sessions", prefs.d.pomoCycles), value: $prefs.d.pomoCycles, in: 1...10)
            Toggle(tr("Start the next phase automatically"), isOn: $prefs.d.pomoAutoStart)
            Toggle(tr("Play a sound"), isOn: $prefs.d.pomoSound)
        }
        Section(tr("Day Progress")) {
            Stepper(tr("Day starts at %d:00", prefs.d.dayStart), value: $prefs.d.dayStart, in: 0...22)
            Stepper(tr("Day ends at %d:00", prefs.d.dayEnd), value: $prefs.d.dayEnd, in: 1...24)
            Toggle(tr("Show events"), isOn: $prefs.d.dayShowEvents)
            Toggle(tr("Show tasks"), isOn: $prefs.d.dayShowTasks)
        }
        Section(tr("Health")) {
            Toggle(tr("Remind me to take breaks"), isOn: $prefs.d.healthReminders)
            Stepper(tr("Every %d min of work", prefs.d.breakEvery), value: $prefs.d.breakEvery, in: 10...180, step: 5)
            Toggle(tr("Eye breaks (20-20-20, full screen)"), isOn: $prefs.d.eyeBreaks)
            Stepper(tr("Eye break every %d min", prefs.d.eyeEvery), value: $prefs.d.eyeEvery, in: 10...120, step: 5)
            Stepper(tr("Goal: %d breaks", prefs.d.breakGoal), value: $prefs.d.breakGoal, in: 1...20)
            Stepper(tr("Goal: %d glasses of water", prefs.d.waterGoal), value: $prefs.d.waterGoal, in: 1...20)
            Stepper(tr("Goal: %d mindful minutes", prefs.d.mindfulGoal), value: $prefs.d.mindfulGoal, in: 1...60)
        }
        Section(tr("Screen Time")) {
            Toggle(tr("Count time spent in apps"), isOn: $prefs.d.screenTimeOn)
            Text(tr("Usage stays in a file on this Mac.")).font(.caption).foregroundStyle(.secondary)
        }
        Section(tr("Tasks")) { Stepper(tr("Keep deleted tasks for %d days", prefs.d.trashDays), value: $prefs.d.trashDays, in: 1...365) }
    }
}

struct GeneralPane: View {
    @ObservedObject private var prefs = Prefs.shared
    @State private var login = SMAppService.mainApp.status == .enabled
    @State private var loginError: String?
    @State private var restart = false
    var body: some View {
        Section {
            Toggle(tr("Launch at login"), isOn: Binding(get: { login }, set: { on in
                do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }; loginError = nil } catch { loginError = error.localizedDescription }
                login = SMAppService.mainApp.status == .enabled
            }))
            if let loginError { Text(loginError).font(.caption).foregroundStyle(.orange) }
            Picker(tr("Language"), selection: Binding(get: { prefs.d.language }, set: { l in
                prefs.d.language = l
                if l == "system" { UserDefaults.standard.removeObject(forKey: "AppleLanguages") } else { UserDefaults.standard.set([l], forKey: "AppleLanguages") }
                restart = true
            })) { Text(tr("System")).tag("system"); Text("English").tag("en"); Text("Polski").tag("pl") }
            if restart { LabeledContent(tr("Restart Karb to change the language.")) { Button(tr("Restart")) { AppDelegate.relaunch() } } }
        }
        Section {
            Toggle(isOn: Binding(get: { prefs.d.developerMode }, set: { on in withAnimation { prefs.setDeveloperMode(on) } })) {
                Text(tr("Programming tools"))
                Text(tr("Adds Claude Code sessions and code reviews from GitHub and GitLab."))
            }
        }
        Section(tr("Opening")) {
            Toggle(tr("Open when the pointer is over the notch"), isOn: $prefs.d.openOnHover)
            LabeledContent(tr("Delay before opening")) { Slider(value: $prefs.d.hoverDelay, in: 0...1); Text(String(format: "%.2f s", prefs.d.hoverDelay)).monospacedDigit().frame(width: 50) }
            LabeledContent(tr("Delay before closing")) { Slider(value: $prefs.d.closeDelay, in: 0.05...2); Text(String(format: "%.2f s", prefs.d.closeDelay)).monospacedDigit().frame(width: 50) }
            Picker(tr("First module"), selection: $prefs.d.defaultModule) { ForEach(prefs.enabledModules) { Text($0.title).tag($0) } }
            Toggle(tr("Reopen the last used module"), isOn: $prefs.d.rememberLastModule)
            Toggle(tr("Trackpad feedback"), isOn: $prefs.d.haptics)
        }
        Section(tr("Appearance")) {
            ColorPicker(tr("Accent color"), selection: Binding(get: { prefs.accent }, set: { prefs.d.accentHex = $0.hexString }), supportsOpacity: false)
            LabeledContent(tr("Width")) { Slider(value: $prefs.d.widthScale, in: 0.95...1.3) }
            LabeledContent(tr("Move down")) { Slider(value: $prefs.d.verticalNudge, in: -5...10, step: 1); Text("\(Int(prefs.d.verticalNudge)) pt").monospacedDigit().frame(width: 40) }
        }
        AmbientSection()
        Section(tr("Screens")) {
            Picker(tr("Show the notch on"), selection: $prefs.d.screenMode) { Text(tr("Built-in display")).tag(ScreenMode.builtin); Text(tr("Main display")).tag(ScreenMode.main); Text(tr("All displays")).tag(ScreenMode.all) }
            LabeledContent(tr("Width on screens without a notch")) { Slider(value: $prefs.d.virtualNotchWidth, in: 120...260, step: 10) }
            Toggle(tr("Show over full-screen apps"), isOn: $prefs.d.showInFullscreen)
            if prefs.d.showInFullscreen { Toggle(tr("Hide during full-screen video"), isOn: $prefs.d.hideOverVideo) }
            Toggle(tr("Hide from screenshots and recordings"), isOn: $prefs.d.hideFromCapture)
            Stepper(tr("Snooze for %d min", prefs.d.snoozeMinutes), value: $prefs.d.snoozeMinutes, in: 5...480, step: 5)
        }
    }
}

struct ModulesPane: View {
    @ObservedObject private var prefs = Prefs.shared
    var body: some View {
        Section { ForEach(prefs.availableModules) { m in
            HStack {
                Toggle(isOn: Binding(get: { prefs.isOn(m) }, set: { prefs.setModule(m, on: $0) })) { Label(m.title, systemImage: m.icon) }
                Button { move(m, -1) } label: { Image(systemName: "chevron.up") }.buttonStyle(.borderless).accessibilityLabel(tr("Move up"))
                Button { move(m, 1) } label: { Image(systemName: "chevron.down") }.buttonStyle(.borderless).accessibilityLabel(tr("Move down"))
            }
        } } footer: { Text(tr("The order here is the order of icons in the notch.")) }
    }
    private func move(_ m: ModuleID, _ d: Int) {
        // Swaps places with the neighbour in this list, which can leave modules out.
        let shown = prefs.availableModules, all = prefs.d.moduleOrder
        guard let i = shown.firstIndex(of: m), shown.indices.contains(i + d), let a = all.firstIndex(of: m), let b = all.firstIndex(of: shown[i + d]) else { return }
        withAnimation { prefs.d.moduleOrder.swapAt(a, b) }
    }
}

struct DashboardPane: View {
    @ObservedObject private var prefs = Prefs.shared
    @ObservedObject private var sc = ShortcutsService.shared
    private let icons = ["briefcase.fill", "house.fill", "book.fill", "gamecontroller.fill", "moon.fill", "star.fill", "graduationcap.fill", "paintbrush.fill"]
    var body: some View {
        ForEach($prefs.d.profiles) { $p in
            Section(p.name) {
                TextField(tr("Name"), text: $p.name)
                Picker(tr("Icon"), selection: $p.icon) { ForEach(icons, id: \.self) { Image(systemName: $0).tag($0) } }
                ForEach(0..<p.slots.count, id: \.self) { i in Picker(tr("Widget %d", i + 1), selection: $p.slots[i]) { ForEach(WidgetID.allCases) { Label($0.title, systemImage: $0.icon).tag($0) } } }
                Toggle(tr("Switch on automatically"), isOn: $p.scheduled)
                if p.scheduled { Stepper(tr("From %d:00", p.fromHour), value: $p.fromHour, in: 0...23); Stepper(tr("Until %d:00", p.toHour), value: $p.toHour, in: 0...23) }
                if prefs.d.profiles.count > 1 { Button(tr("Delete profile"), role: .destructive) { let id = p.id; DispatchQueue.main.async { prefs.d.profiles.removeAll { $0.id == id } } } }
            }
        }
        Section {
            Button(tr("Add profile")) { prefs.d.profiles.append(DashProfile(name: tr("New profile"), icon: "star.fill", slots: [.events, .tasks, .weather, .media])) }
            Toggle(tr("Hide widget titles"), isOn: $prefs.d.hideWidgetHeaders)
        }
        Section(tr("Launcher")) {
            ForEach(prefs.d.launcherItems, id: \.self) { p in HStack { Image(nsImage: NSWorkspace.shared.icon(forFile: p)).resizable().frame(width: 18, height: 18); Text(FileManager.default.displayName(atPath: p)); Spacer(); Button { prefs.d.launcherItems.removeAll { $0 == p } } label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless).accessibilityLabel(tr("Delete")) } }
            Button(tr("Add apps, folders or files…")) {
                let o = NSOpenPanel()
                o.allowsMultipleSelection = true; o.canChooseDirectories = true; o.canChooseFiles = true; o.directoryURL = URL(fileURLWithPath: "/Applications")
                if o.runModal() == .OK { for u in o.urls where !prefs.d.launcherItems.contains(u.path) { prefs.d.launcherItems.append(u.path) } }
            }
        }
        Section(tr("Shortcuts")) { ForEach(sc.all, id: \.self) { n in Toggle(n, isOn: Binding(get: { prefs.d.shortcutItems.contains(n) }, set: { on in if on { prefs.d.shortcutItems.append(n) } else { prefs.d.shortcutItems.removeAll { $0 == n } } })) } }
            .onAppear { sc.load() }
    }
}

struct DropPane: View {
    @ObservedObject private var prefs = Prefs.shared
    var body: some View {
        Section(tr("Actions shown when you drag files onto the notch")) { ForEach(DropAction.allCases) { a in
            Toggle(isOn: Binding(get: { prefs.d.dropActions.contains(a) }, set: { on in if on { prefs.d.dropActions = DropAction.allCases.filter { prefs.d.dropActions.contains($0) || $0 == a } } else { prefs.d.dropActions.removeAll { $0 == a } } })) { Label(a.title, systemImage: a.icon) }
        } }
        Section { Picker(tr("Convert images to"), selection: $prefs.d.convertFormat) { Text("JPEG").tag("jpeg"); Text("PNG").tag("png"); Text("HEIC").tag("heic") } }
        folders(tr("Copy to"), $prefs.d.copyFolders)
        folders(tr("Move to"), $prefs.d.moveFolders)
    }
    private func folders(_ t: String, _ b: Binding<[String]>) -> some View {
        Section(t) {
            ForEach(b.wrappedValue, id: \.self) { p in HStack { Label((p as NSString).lastPathComponent, systemImage: "folder"); Spacer(); Button { b.wrappedValue.removeAll { $0 == p } } label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless).accessibilityLabel(tr("Delete")) } }
            if b.wrappedValue.count < 5 { Button(tr("Add folder…")) { if let u = DropRunner.pickFolder(), !b.wrappedValue.contains(u.path) { b.wrappedValue.append(u.path) } } }
        }
    }
}

struct ShortcutsPane: View {
    @ObservedObject private var prefs = Prefs.shared
    @State private var recording: HotKeyAction?
    @State private var monitor: Any?
    var body: some View {
        Section { ForEach(HotKeyAction.allCases) { a in
            LabeledContent(a.title) { HStack {
                Button(recording == a ? tr("Press keys…") : prefs.d.hotkeys[a.rawValue]?.label ?? tr("Record")) { recording == a ? stop() : start(a) }
                if prefs.d.hotkeys[a.rawValue] != nil { Button { prefs.d.hotkeys[a.rawValue] = nil; HotKeys.shared.reload() } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.borderless).accessibilityLabel(tr("Clear")) }
            } }
        } } footer: { Text(tr("Use at least one of ⌘, ⌃ or ⌥. Shortcuts work in every app.")) }.onDisappear { stop() }
    }
    private func start(_ a: HotKeyAction) {
        stop()
        recording = a
        HotKeys.shared.suspend()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            if e.keyCode == 53 { stop(); return nil }
            if let c = HotKeys.combo(from: e) {
                for (k, v) in prefs.d.hotkeys where v.keyCode == c.keyCode && v.modifiers == c.modifiers { prefs.d.hotkeys[k] = nil }
                prefs.d.hotkeys[a.rawValue] = c
                stop()
            }
            return nil
        }
    }
    private func stop() { if let monitor { NSEvent.removeMonitor(monitor) }; monitor = nil; if recording != nil { recording = nil; HotKeys.shared.reload() } }
}

struct WeatherPane: View {
    @ObservedObject private var prefs = Prefs.shared
    @State private var q = ""
    @State private var found: [Place] = []
    var body: some View {
        Section {
            LabeledContent(tr("City"), value: prefs.d.weatherCity.isEmpty ? "–" : prefs.d.weatherCity)
            HStack { TextField(tr("Type a city"), text: $q).onSubmit(search); Button(tr("Search"), action: search) }
            ForEach(found) { p in Button("\(p.name), \(p.detail)") { WeatherService.shared.choose(p); found = []; q = "" }.buttonStyle(.link) }
            Button(tr("Use my location")) { WeatherService.shared.useLocation() }
            Picker(tr("Units"), selection: Binding(get: { prefs.d.fahrenheit }, set: { prefs.d.fahrenheit = $0; Task { await WeatherService.shared.refresh() } })) { Text("°C").tag(false); Text("°F").tag(true) }
        } footer: { Text(tr("Forecasts come from Open-Meteo. Only the approximate coordinates are sent.")) }
    }
    private func search() { Task { found = await WeatherService.search(q) } }
}

struct TokenField: View {
    let title: String, account: String
    var changed: () -> Void = {}
    @State private var value = ""
    @State private var saved = false
    var body: some View {
        LabeledContent(title) { HStack {
            SecureField("", text: $value, prompt: Text(saved ? tr("Saved in Keychain") : tr("Paste a token"))).labelsHidden().frame(width: 200)
            Button(tr("Save")) { Keychain.set(value, account); value = ""; saved = Keychain.get(account) != nil; changed() }.disabled(value.isEmpty)
            if saved { Button(tr("Remove")) { Keychain.set("", account); saved = false; changed() } }
        } }.onAppear { if !Demo.active { saved = Keychain.get(account) != nil } }
    }
}

struct CodePane: View {
    @ObservedObject private var prefs = Prefs.shared
    private func changed() { CodeHosting.shared.updateTokens(); Task { await CodeHosting.shared.refresh() } }
    var body: some View {
        Section("GitHub") { Toggle(tr("Show GitHub pull requests"), isOn: $prefs.d.githubOn); TokenField(title: tr("Token"), account: "github", changed: changed) }
        Section("GitLab") { Toggle(tr("Show GitLab merge requests"), isOn: $prefs.d.gitlabOn); TextField(tr("Address"), text: $prefs.d.gitlabURL); TokenField(title: tr("Token"), account: "gitlab", changed: changed) }
        Section { Toggle(tr("Include the ones I opened"), isOn: $prefs.d.includeMyPRs) } footer: { Text(tr("A read-only token is enough. Tokens are kept in the macOS Keychain.")) }
    }
}

struct TranslationPane: View {
    @ObservedObject private var prefs = Prefs.shared
    var body: some View {
        Section {
            Picker(tr("Translate with"), selection: $prefs.d.translateProvider) { Text(tr("Apple (on this Mac, free)")).tag(TranslateProvider.apple); Text(tr("Ollama (on this Mac, free)")).tag(TranslateProvider.ollama); Text(tr("OpenAI or compatible")).tag(TranslateProvider.openai) }
            if prefs.d.translateProvider == .ollama { TextField(tr("Address"), text: $prefs.d.ollamaURL); TextField(tr("Model"), text: $prefs.d.ollamaModel) }
            if prefs.d.translateProvider == .openai { TextField(tr("Address"), text: $prefs.d.openaiURL); TextField(tr("Model"), text: $prefs.d.openaiModel); TokenField(title: tr("API key"), account: "openai") }
        }
    }
}

struct PermissionsPane: View {
    @ObservedObject private var c = CalendarService.shared
    @ObservedObject private var b = BluetoothService.shared
    @ObservedObject private var prefs = Prefs.shared
    @State private var ax = AX.trusted
    var body: some View {
        Section {
            row(tr("Accessibility"), tr("Moves windows into layouts and collects notifications"), ax) { AX.prompt() }
            row(tr("Calendar"), tr("Shows your next events. They stay on this Mac."), c.access) { c.requestEvents() }
            row(tr("Reminders"), tr("Keeps your tasks the same here and in Reminders"), c.remindersAccess) { TodoStore.shared.enableSync() }
            row(tr("Bluetooth"), tr("Shows connected devices and their batteries"), b.allowed) { b.enable() }
            row(tr("Automation"), tr("Controls Spotify and Apple Music"), prefs.d.mediaConnected && MediaService.shared.error == nil) { MediaService.shared.connect() }
        } footer: { Text(tr("Everything is optional. A feature without permission simply stays off.")) }
        .task { while !Task.isCancelled { ax = AX.trusted; try? await Task.sleep(for: .seconds(1)) } }
    }
    private func row(_ t: String, _ d: String, _ ok: Bool, _ a: @escaping () -> Void) -> some View {
        LabeledContent { if ok { Label(tr("Allowed"), systemImage: "checkmark.circle.fill").foregroundStyle(.green) } else { Button(tr("Allow…"), action: a) } } label: { Text(t); Text(d) }
    }
}

struct AboutPane: View {
    var body: some View {
        Section {
            LabeledContent("Karb", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev")
            Text(tr("A free, open source control center for the notch. No account, no tracking, no trial."))
            Button(tr("Show data folder")) { NSWorkspace.shared.open(Store.dir) }
        }
    }
}

struct AmbientSection: View {
    @ObservedObject private var prefs = Prefs.shared
    @ObservedObject private var ambient = AmbientColorService.shared
    var body: some View {
        Section {
            Picker(tr("Color around the notch"), selection: $prefs.d.frameMode) {
                Text(tr("From things held at it")).tag(FrameMode.live)
                Text(tr("Last saved color")).tag(FrameMode.saved)
                Text(tr("None, all black")).tag(FrameMode.off)
            }
            if ambient.available == false { Text(tr("This Mac has no color sensor that Karb can read.")).font(.caption).foregroundStyle(.orange) }
            if prefs.d.frameMode == .live {
                Picker(tr("Keep the color"), selection: $prefs.d.liveKeep) {
                    Text(tr("10 seconds")).tag(10)
                    Text(tr("1 minute")).tag(60)
                    Text(tr("10 minutes")).tag(600)
                    Text(tr("Until the next one")).tag(0)
                }
                Toggle(tr("Light things up with the screen when needed"), isOn: $prefs.d.ambientLight)
            }
            if prefs.d.frameMode != .off {
                LabeledContent(tr("Read a color with the sensor")) { Button(tr("Scan a color")) { ColorScan.shared.start() }.disabled(ambient.available == false) }
            }
            if prefs.d.frameMode == .saved {
                ColorPicker(tr("Saved color"), selection: Binding(get: { prefs.d.frameColor.isEmpty ? .black : Color(hex: prefs.d.frameColor) }, set: { ambient.pick($0) }), supportsOpacity: false)
            }
        } footer: {
            Text(tr("Hold a phone or anything colorful at the camera for a second. Karb reads the True Tone light sensor, not the camera. When it is dark, scan instead: the screen lights the object for up to 10 seconds."))
        }
    }
}
