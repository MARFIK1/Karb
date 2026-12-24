import AppKit
import ServiceManagement
import SwiftUI

struct LoginToggle: View {
    @State private var login = SMAppService.mainApp.status == .enabled
    @State private var loginError: String?
    var body: some View {
        Toggle(tr("Launch at login"), isOn: Binding(get: { login }, set: { on in
            do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }; loginError = nil } catch { loginError = error.localizedDescription }
            login = SMAppService.mainApp.status == .enabled
        }))
        if let loginError { Text(loginError).font(.caption).foregroundStyle(.orange) }
    }
}

struct UpdateRows: View {
    @ObservedObject private var prefs = Prefs.shared
    @ObservedObject private var u = UpdateService.shared
    var body: some View {
        Toggle(isOn: $prefs.d.tellUpdates) {
            Text(tr("Tell me about new versions"))
            Text(tr("Asks GitHub once a day for the number of the newest version. Sends nothing about you. Karb never installs anything by itself."))
        }
        if prefs.d.tellUpdates {
            LabeledContent {
                if let v = u.available {
                    Button(tr("Skip this one")) { u.skip(v) }
                    Button(tr("Open download page")) { NSWorkspace.shared.open(UpdateService.page) }
                } else { Button(tr("Check now")) { u.checkNow() }.disabled(u.busy) }
            } label: { Text(state.0); Text(state.1) }
        }
    }
    private var state: (String, String) {
        if let v = u.available { return (tr("Karb %@ is available", v), tr("You have %@.", u.current)) }
        if u.busy { return (tr("Checking…"), tr("You have %@.", u.current)) }
        if u.failed { return (tr("Could not reach GitHub"), tr("Karb will try again later.")) }
        guard let c = u.checked, let v = u.latest else { return (tr("Not checked yet"), tr("You have %@.", u.current)) }
        if v == u.skipped, UpdateService.newer(v, than: u.current) { return (tr("You skipped %@", v), tr("Karb will tell you about the next one.")) }
        return (tr("You have the newest version, %@", u.current), c.isToday ? tr("Checked today at %@", c.clock) : tr("Checked on %@", c.day(.dateTime.day().month())))
    }
}

struct GeneralPane: View {
    @ObservedObject private var prefs = Prefs.shared
    @State private var restart = false
    var body: some View {
        Section {
            LoginToggle()
            UpdateRows()
            Picker(tr("Language"), selection: Binding(get: { prefs.d.language }, set: { l in
                prefs.d.language = l
                if l == "system" { UserDefaults.standard.removeObject(forKey: "AppleLanguages") } else { UserDefaults.standard.set([l], forKey: "AppleLanguages") }
                restart = true
            })) { Text(tr("System")).tag("system"); Text("English").tag("en"); Text("Polski").tag("pl") }
            if restart { LabeledContent(tr("Restart Karb to change the language.")) { Button(tr("Restart")) { AppDelegate.relaunch() } } }
            LabeledContent { Button(tr("Choose…")) { WelcomeWindow.show(fresh: false) } } label: {
                Text(tr("Starter sets"))
                Text(tr("Opens the welcome screen again. Karb asks before it replaces your layout."))
            }
            Toggle(isOn: Binding(get: { prefs.d.developerMode }, set: { on in withAnimation { prefs.setDeveloperMode(on) } })) {
                Text(tr("Programming tools"))
                Text(tr("Adds Claude Code sessions and code reviews from GitHub and GitLab."))
            }
        }
        Section {
            Fold(id: "general.screens", title: tr("More: full screen and other displays"), value: prefs.d.showInFullscreen ? "6" : "5") {
                Toggle(tr("Show over full-screen apps"), isOn: $prefs.d.showInFullscreen)
                if prefs.d.showInFullscreen { Toggle(tr("Hide during full-screen video"), isOn: $prefs.d.hideOverVideo) }
                Picker(tr("Show the notch on"), selection: $prefs.d.screenMode) { Text(tr("Built-in display")).tag(ScreenMode.builtin); Text(tr("Main display")).tag(ScreenMode.main); Text(tr("All displays")).tag(ScreenMode.all) }
                LabeledContent(tr("Width on screens without a notch")) { Slider(value: $prefs.d.virtualNotchWidth, in: 120...260, step: 10) }
                Toggle(tr("Hide from screenshots and recordings"), isOn: $prefs.d.hideFromCapture)
                Stepper(tr("Snooze for %d min", prefs.d.snoozeMinutes), value: $prefs.d.snoozeMinutes, in: 5...480, step: 5)
            }
        }
    }
}

struct MusicPane: View {
    @ObservedObject private var prefs = Prefs.shared
    var body: some View {
        Section(tr("Players")) {
            LabeledContent {
                if prefs.d.mediaConnected { Label(tr("Connected"), systemImage: "checkmark.circle.fill").foregroundStyle(.green) } else { Button(tr("Connect")) { MediaService.shared.connect() } }
            } label: {
                Text(tr("Spotify and Apple Music"))
                Text(tr("They show up on their own. Connect them for full control."))
            }
            Toggle(isOn: $prefs.d.youtubeMusic) {
                Text(tr("YouTube Music in the browser"))
                Text(tr("macOS will ask for permission. Karb sends YouTube the id of the song to learn its title. Does not work in Firefox."))
            }
        }
        Section {
            Toggle(tr("On the island"), isOn: $prefs.d.liveMedia)
            Toggle(tr("On the lock screen"), isOn: $prefs.d.lockMusic)
            if prefs.d.lockMusic {
                Toggle(isOn: $prefs.d.lockLyrics) {
                    Text(tr("Lyrics on the lock screen"))
                    Text(tr("Karb sends the title, artist, album and length of the song to lrclib.net to find them. Some songs have none."))
                }
            }
            Toggle(tr("Show the title when the track changes"), isOn: $prefs.d.hudTrackChange)
        } header: { Text(tr("Where it shows")) } footer: { Text(tr("Only music from these three. Videos and streams stay hidden.")) }
        Section { Fold(id: "music.covers", title: tr("More: covers"), value: "1") { Toggle(tr("Look up covers online"), isOn: $prefs.d.onlineCovers) } }
    }
}

struct ClosedPane: View {
    @ObservedObject private var prefs = Prefs.shared
    var body: some View {
        IslandPane()
        Section(tr("Short notices")) {
            Toggle(tr("Volume"), isOn: $prefs.d.hudVolume)
            Toggle(tr("Brightness"), isOn: $prefs.d.hudBrightness)
            Toggle(tr("Charger connected or disconnected"), isOn: $prefs.d.hudPower)
            Toggle(tr("Headphones and other Bluetooth devices"), isOn: $prefs.d.liveBluetooth)
            Toggle(tr("Notifications"), isOn: $prefs.d.liveNotifications)
            Toggle(tr("Upcoming event"), isOn: $prefs.d.liveCalendar)
            Toggle(tr("Pomodoro timer"), isOn: $prefs.d.livePomodoro)
        }
        Section {
            Fold(id: "closed.details", title: tr("More: details"), value: "4") {
                Stepper(tr("Keep a notification for %d s", Int(prefs.d.notificationGlance)), value: $prefs.d.notificationGlance, in: 2...30)
                Stepper(tr("Show events %d min ahead", prefs.d.liveCalendarMinutes), value: $prefs.d.liveCalendarMinutes, in: 5...180, step: 5)
                Toggle(tr("Microphone in use"), isOn: $prefs.d.hudMic)
                Toggle(tr("Mac unlocked"), isOn: $prefs.d.hudLock)
            }
        }
    }
}

struct OpenPane: View {
    @ObservedObject private var prefs = Prefs.shared
    @ObservedObject private var sc = ShortcutsService.shared
    private let icons = ["briefcase.fill", "house.fill", "book.fill", "gamecontroller.fill", "moon.fill", "star.fill", "graduationcap.fill", "paintbrush.fill"]

    var body: some View {
        Section(tr("What is inside")) {
            LabeledContent { Button(tr("Edit on the island")) { NotchManager.shared.customize() } } label: {
                Text(tr("Dashboard"))
                Text(tr("Widgets, apps and quick actions"))
            }
            Fold(id: "open.icons", title: tr("Icons at the bottom"), value: tr("%d of %d", prefs.enabledModules.count, prefs.availableModules.count)) {
                ForEach(prefs.availableModules) { m in
                    HStack {
                        Toggle(isOn: Binding(get: { prefs.isOn(m) }, set: { prefs.setModule(m, on: $0) })) { Label(m.title, systemImage: m.icon) }
                        Button { move(m, -1) } label: { Image(systemName: "chevron.up") }.buttonStyle(.borderless).accessibilityLabel(tr("Move up"))
                        Button { move(m, 1) } label: { Image(systemName: "chevron.down") }.buttonStyle(.borderless).accessibilityLabel(tr("Move down"))
                    }
                }
            }
            Picker(tr("Opens on"), selection: Binding<ModuleID?>(get: { prefs.d.rememberLastModule ? nil : prefs.isOn(prefs.d.defaultModule) ? prefs.d.defaultModule : prefs.enabledModules.first }, set: { m in
                prefs.d.rememberLastModule = m == nil
                if let m { prefs.d.defaultModule = m }
            })) {
                ForEach(prefs.enabledModules) { Text($0.title).tag(ModuleID?.some($0)) }
                Divider()
                Text(tr("The one used last")).tag(ModuleID?.none)
            }
        }
        Section(tr("Opening")) {
            Toggle(tr("Open when the pointer is over the notch"), isOn: $prefs.d.openOnHover)
            Picker(tr("Speed"), selection: Binding<OpenSpeed?>(get: { OpenSpeed.of(prefs.d) }, set: { if let s = $0 { prefs.d.hoverDelay = s.delays.open; prefs.d.closeDelay = s.delays.close } })) {
                ForEach(OpenSpeed.allCases, id: \.self) { Text($0.title).tag(OpenSpeed?.some($0)) }
                if OpenSpeed.of(prefs.d) == nil { Text(tr("Custom")).tag(OpenSpeed?.none) }
            }
            Toggle(tr("Trackpad feedback"), isOn: $prefs.d.haptics)
            Fold(id: "open.delays", title: tr("More: exact delays"), value: "2") {
                LabeledContent(tr("Delay before opening")) { Slider(value: $prefs.d.hoverDelay, in: 0...1); Text(String(format: "%.2f s", prefs.d.hoverDelay)).monospacedDigit().frame(width: 50) }
                LabeledContent(tr("Delay before closing")) { Slider(value: $prefs.d.closeDelay, in: 0.05...2); Text(String(format: "%.2f s", prefs.d.closeDelay)).monospacedDigit().frame(width: 50) }
            }
        }
        Section {
            Fold(id: "open.profiles", title: tr("More: dashboard profiles"), value: "\(prefs.d.profiles.count)") {
                ForEach($prefs.d.profiles) { $p in
                    Fold(id: "profile." + p.id.uuidString, title: p.name, icon: p.icon, value: p.id == prefs.currentProfile.id ? tr("In use") : "") {
                        TextField(tr("Name"), text: $p.name)
                        Picker(tr("Icon"), selection: $p.icon) { ForEach(icons, id: \.self) { Image(systemName: $0).tag($0) } }
                        ForEach(0..<p.slots.count, id: \.self) { i in Picker(tr("Widget %d", i + 1), selection: Binding(get: { p.slots.indices.contains(i) ? p.slots[i] : .empty }, set: { w in setWidget(p.id, i, w) })) { ForEach(WidgetID.allCases) { Label($0.title, systemImage: $0.icon).tag($0) } } }
                        Toggle(tr("Switch on automatically"), isOn: $p.scheduled)
                        if p.scheduled { Stepper(tr("From %d:00", p.fromHour), value: $p.fromHour, in: 0...23); Stepper(tr("Until %d:00", p.toHour), value: $p.toHour, in: 0...23) }
                        if prefs.d.profiles.count > 1 { Button(tr("Delete profile"), role: .destructive) { let id = p.id; let name = p.name; DispatchQueue.main.async { prefs.change(tr("Profile deleted: %@", name)) { $0.profiles.removeAll { $0.id == id } } } } }
                    }
                }
                Button(tr("Add profile")) { prefs.change(tr("Profile added")) { $0.profiles.append(DashProfile(name: tr("New profile"), icon: "star.fill", slots: [.events, .tasks, .weather, .media])) } }
            }
        }
        Section {
            Fold(id: "open.widgets", title: tr("More: widgets"), value: "\(2 + sc.all.count)") {
                Toggle(tr("Hide widget titles"), isOn: $prefs.d.hideWidgetHeaders)
                LabeledContent(tr("Folders and files in the Apps widget")) { Button(tr("Add…")) { _ = Launcher.pick() } }
                Caption(sc.all.isEmpty ? tr("No shortcuts from the Shortcuts app yet.") : tr("In the Shortcuts widget:"))
                ForEach(sc.all, id: \.self) { n in Toggle(n, isOn: Binding(get: { prefs.d.shortcutItems.contains(n) }, set: { on in if on { prefs.d.shortcutItems.append(n) } else { prefs.d.shortcutItems.removeAll { $0 == n } } })) }
            }
        }
        .onAppear { sc.load() }
    }

    private func move(_ m: ModuleID, _ d: Int) {
        // Swaps places with the neighbour in this list, which can leave modules out.
        let shown = prefs.availableModules, all = prefs.d.moduleOrder
        guard let i = shown.firstIndex(of: m), shown.indices.contains(i + d), let a = all.firstIndex(of: m), let b = all.firstIndex(of: shown[i + d]) else { return }
        withAnimation { prefs.change(tr("Moved: %@", m.title)) { $0.moduleOrder.swapAt(a, b) } }
    }
    private func setWidget(_ id: UUID, _ i: Int, _ w: WidgetID) {
        prefs.change(tr("Changed to: %@", w.title)) { d in
            guard let at = d.profiles.firstIndex(where: { $0.id == id }), d.profiles[at].slots.indices.contains(i) else { return }
            d.profiles[at].slots[i] = w
        }
    }
}

struct FilesPane: View {
    @ObservedObject private var prefs = Prefs.shared
    var body: some View {
        Section(tr("Windows")) {
            Toggle(tr("Show layouts when a window is dragged to the top"), isOn: $prefs.d.snapOn)
            if prefs.d.snapOn { AccessRow(title: tr("Permission"), text: nil, button: tr("Repair")) }
            Fold(id: "files.layouts", title: tr("Layouts"), value: tr("%d of %d", prefs.d.snapLayouts.count, SnapLayout.allCases.count)) {
                ForEach(SnapLayout.allCases) { l in
                    Toggle(l.title, isOn: Binding(get: { prefs.d.snapLayouts.contains(l) }, set: { on in if on { prefs.d.snapLayouts.append(l) } else { prefs.d.snapLayouts.removeAll { $0 == l } } }))
                }
            }
        }
        Section(tr("Files dragged to the notch")) {
            Fold(id: "files.actions", title: tr("Actions"), value: tr("%d of %d", prefs.d.dropActions.count, DropAction.allCases.count)) {
                ForEach(DropAction.allCases) { a in
                    Toggle(isOn: Binding(get: { prefs.d.dropActions.contains(a) }, set: { on in if on { prefs.d.dropActions = DropAction.allCases.filter { prefs.d.dropActions.contains($0) || $0 == a } } else { prefs.d.dropActions.removeAll { $0 == a } } })) { Label(a.title, systemImage: a.icon) }
                }
            }
            Picker(tr("Convert images to"), selection: $prefs.d.convertFormat) { Text("JPEG").tag("jpeg"); Text("PNG").tag("png"); Text("HEIC").tag("heic") }
        }
        Section {
            Fold(id: "files.folders", title: tr("More: folders"), value: "2") {
                folders(tr("Copy to"), $prefs.d.copyFolders)
                folders(tr("Move to"), $prefs.d.moveFolders)
            }
        }
    }
    @ViewBuilder private func folders(_ t: String, _ b: Binding<[String]>) -> some View {
        LabeledContent(t) {
            if b.wrappedValue.count < 5 { Button(tr("Add folder…")) { if let u = DropRunner.pickFolder(), !b.wrappedValue.contains(u.path) { b.wrappedValue.append(u.path) } } }
        }
        ForEach(b.wrappedValue, id: \.self) { p in HStack { Label((p as NSString).lastPathComponent, systemImage: "folder"); Spacer(); Button { b.wrappedValue.removeAll { $0 == p } } label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless).accessibilityLabel(tr("Delete")) } }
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

struct PermissionsPane: View {
    @ObservedObject private var c = CalendarService.shared
    @ObservedObject private var b = BluetoothService.shared
    @ObservedObject private var prefs = Prefs.shared
    var body: some View {
        Section {
            AccessRow(title: tr("Accessibility"), text: tr("Moves windows into layouts and collects notifications"))
            row(tr("Bluetooth"), tr("Connects your headphones and shows batteries"), b.allowed) { b.enable() }
            row(tr("Calendar"), tr("Shows your next events. They stay on this Mac."), c.access) { c.requestEvents() }
            row(tr("Reminders"), tr("Keeps your tasks the same here and in Reminders"), c.remindersAccess) { TodoStore.shared.enableSync() }
            row(tr("Automation"), tr("Controls Spotify and Apple Music"), prefs.d.mediaConnected && MediaService.shared.error == nil) { MediaService.shared.connect() }
        } footer: { Text(tr("Everything is optional. A feature without permission simply stays off.")) }
        Section(tr("About")) {
            LabeledContent("Karb", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev")
            Text(tr("A free, open source control center for the notch. No account, no tracking, no trial."))
            Button(tr("Show data folder")) { NSWorkspace.shared.open(Store.dir) }
        }
    }
    private func row(_ t: String, _ d: String, _ ok: Bool, _ a: @escaping () -> Void) -> some View {
        LabeledContent { if ok { PermissionWorks() } else { Button(tr("Allow…"), action: a).accessibilityLabel("\(tr("Allow…")) \(t)") } } label: { Text(t); Text(d) }
    }
}

struct PermissionWorks: View {
    var body: some View { Label(tr("Works"), systemImage: "checkmark.circle.fill").foregroundStyle(.green) }
}

/// Whether macOS lets Karb move windows, checked all the time, because the answer changes in System Settings.
struct AccessRow: View {
    let title: String, text: String?
    var button = tr("Allow…")
    @State private var ok = AX.trusted
    var body: some View {
        LabeledContent {
            if ok { PermissionWorks() } else {
                HStack { Text(tr("Needs permission")).foregroundStyle(.orange); Button(button) { AX.ask() }.accessibilityLabel("\(button) \(tr("Accessibility"))") }
            }
        } label: { Text(title); if let text { Text(text) } }
        .task { while !Task.isCancelled { ok = AX.trusted; try? await Task.sleep(for: .seconds(1)) } }
    }
}
