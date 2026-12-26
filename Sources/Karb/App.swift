import AppKit
import Combine
import SwiftUI

/// Sample data for screenshots; in this mode nothing is read from or written to the user's data.
@MainActor enum Demo {
    nonisolated static let active = CommandLine.arguments.contains("--demo") || CommandLine.arguments.contains("--snapshot")
    static func load() {
        MediaService.shared.loadDemo(); CalendarService.shared.loadDemo(); TodoStore.shared.loadDemo(); NotesStore.shared.loadDemo()
        ScreenTimeService.shared.loadDemo(); HealthService.shared.loadDemo(); SystemMonitor.shared.loadDemo(); BluetoothService.shared.loadDemo()
        WeatherService.shared.loadDemo(); CodeHosting.shared.loadDemo(); NotificationsService.shared.loadDemo(); AISessions.shared.loadDemo(); ShelfStore.shared.loadDemo()
    }
}

@main enum Main {
    @MainActor static func main() {
        if CommandLine.arguments.dropFirst().first == PermissionHook.flag { PermissionHook.main() }
        // Icons have no labels, so their names should come quickly; macOS waits 1.5 s. In milliseconds.
        UserDefaults.standard.register(defaults: ["NSInitialToolTipDelay": 250])
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var item: NSStatusItem?
    private var scheduleTimer: Timer?
    private var language: AnyCancellable?
    /// Not while Karb only asks whether to move to Applications. Then there is nothing to save or to set.
    private var begun = false

    func applicationDidFinishLaunching(_ n: Notification) {
        installEditMenu()
        // Everything inside the windows draws itself again. Menus and titles belong to macOS and have to be told.
        language = Language.shared.$code.dropFirst().receive(on: RunLoop.main).sink { [weak self] _ in
            MainActor.assumeIsolated { self?.installEditMenu(); WelcomeWindow.retitle(); ModuleWindow.retitle(); ScreenTimeService.shared.relabel() }
        }
        if let i = CommandLine.arguments.firstIndex(of: "--snapshot"), CommandLine.arguments.count > i + 1 {
            Demo.load()
            Task { await Snapshot.run(to: URL(fileURLWithPath: CommandLine.arguments[i + 1])); NSApp.terminate(nil) }
            return
        }
        if Demo.active { begin(); return }
        let app = Bundle.main.bundleURL, id = Bundle.main.bundleIdentifier ?? "-", version = UpdateService.shared.current, others = Mover.others()
        func offer(_ old: String?) {
            MoveWindow.show(Move(app, id: id, version: version, old: old)) { [weak self] in
                // From a disk image macOS picks another place each time, so the answer holds only where Karb can stay.
                if Updater.canReplace(app) { UserDefaults.standard.set(app.path, forKey: "move.no") }
                if Mover.others().isEmpty { self?.begin() } else { NSApp.terminate(nil) }
            }
        }
        switch Mover.start(app, version: version, id: id) {
        case .offer(let old) where UserDefaults.standard.string(forKey: "move.no") != app.path: offer(old)
        case .open(let there):
            let c = NSWorkspace.OpenConfiguration()
            // Both count as the same app, so macOS would otherwise only bring this one, which already runs, to the front.
            c.createsNewApplicationInstance = !others.contains { $0.bundleURL?.path == there.path }
            NSWorkspace.shared.openApplication(at: there, configuration: c) { a, _ in
                let opened = a != nil
                DispatchQueue.main.async { if opened { NSApp.terminate(nil) } else { offer(nil) } }
            }
        default:
            // A second copy would draw a second notch on top of the first. One that runs from the disk image makes room for this one.
            if others.isEmpty { begin() } else if Mover.isPassing(app) || others.contains(where: { !($0.bundleURL.map { Mover.isPassing($0) } ?? false) }) { NSApp.terminate(nil) } else {
                Task { if await Mover.quit(others) { begin() } else { NSApp.terminate(nil) } }
            }
        }
    }

    private func begin() {
        begun = true
        if Demo.active { Demo.load() } else {
            // Set before anything starts, so closing the welcome window at once also leaves a tidy bar.
            if Prefs.shared.fresh { StarterSet.work.apply(to: &Prefs.shared.d, fresh: true) }
            Launcher.start()
            startServices()
        }
        let s = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        s.button?.image = NSImage(systemSymbolName: "rectangle.topthird.inset.filled", accessibilityDescription: "Karb")
        let m = NSMenu()
        m.delegate = self
        s.menu = m
        item = s
        NotchManager.shared.start()
        if !Demo.active { UpdateService.shared.arrive() }
        guard Prefs.shared.fresh else { return }
        // Right after the move the island has a word to say first.
        Task { if UpdateService.shared.stage == .moved { try? await Task.sleep(for: .seconds(3)) }; WelcomeWindow.show(fresh: true) }
    }

    /// Opening Karb again while it runs would otherwise seem to do nothing.
    func applicationShouldHandleReopen(_ a: NSApplication, hasVisibleWindows: Bool) -> Bool { if !MoveWindow.raise(), !WelcomeWindow.raise() { settings() }; return false }

    private func startServices() {
        CalendarService.shared.start(); TodoStore.shared.start(); NotesStore.shared.start(); ShelfStore.shared.start()
        MediaService.shared.start(); ScreenTimeService.shared.start(); HealthService.shared.start(); HUDService.shared.start()
        UpdateService.shared.start(); WeatherService.shared.start(); BluetoothService.shared.start(); CodeHosting.shared.start(); NotificationsService.shared.start(); Downloads.shared.start(); Countdown.shared.start(); Calls.shared.start(); LiveCenter.shared.start()

        MediaService.shared.onTrackChange = {
            guard Prefs.shared.d.hudTrackChange, !Prefs.shared.d.musicIsland.all.contains(.title), Prefs.shared.d.liveMedia, let t = MediaService.shared.track else { return }
            LiveCenter.shared.post(icon: "music.note", text: "", below: "\(t.title) – \(t.artist)", seconds: 3)
        }
        PomodoroService.shared.onFinish = { p in LiveCenter.shared.post(icon: p.icon, text: "✓", below: p == .work ? tr("Focus finished. Time for a break.") : tr("Break finished. Back to work."), seconds: 8) }
        HealthService.shared.onReminder = { LiveCenter.shared.post(icon: "figure.walk", text: "", below: tr("Time for a short break"), seconds: 10) }

        HotKeys.shared.handler = { a in
            let m = NotchManager.shared
            switch a {
            case .toggle: m.toggle()
            case .hide: m.toggleHidden()
            case .snooze: m.snooze()
            case .next: m.active?.vm.open(m.active?.vm.module); m.active?.vm.pinned = true; m.active?.vm.step(1)
            case .previous: m.active?.vm.open(m.active?.vm.module); m.active?.vm.pinned = true; m.active?.vm.step(-1)
            case .quickNote: NotesStore.shared.create(); m.show(.notes, focus: true)
            case .playPause: MediaService.shared.playPause()
            case .pomodoro: PomodoroService.shared.toggle()
            case .scanColor: ColorScan.shared.start()
            }
        }
        let permissions = PermissionCenter.shared
        permissions.canShow = { NotchManager.shared.snoozedUntil == nil && !NotchManager.shared.hidden && !NotchManager.shared.notches.isEmpty && Prefs.shared.isOn(.aiCoding) }
        permissions.onAsk = { _ in if Prefs.shared.d.aiSound { NSSound(named: "Ping")?.play() } }
        permissions.start()
        LockScreenMusic.shared.start()
        AmbientColorService.shared.follow()
        HotKeys.offerHideKey(&Prefs.shared.d)
        HotKeys.shared.reload()
        Prefs.shared.applySchedule()
        scheduleTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { _ in Task { @MainActor in Prefs.shared.applySchedule() } }
    }

    func menuNeedsUpdate(_ m: NSMenu) {
        m.removeAllItems()
        func add(_ t: String, _ s: Selector, _ k: String = "") { let i = NSMenuItem(title: t, action: s, keyEquivalent: k); i.target = self; m.addItem(i) }
        add(tr("Open the notch"), #selector(openNotch))
        if NotchManager.shared.snoozedUntil == nil { add(NotchManager.shared.hidden ? tr("Show the island") : tr("Hide the island"), #selector(hideIsland)) }
        if let u = NotchManager.shared.snoozedUntil { add(tr("Wake up (snoozed until %@)", u.clock), #selector(snooze)) } else { add(tr("Snooze for %d min", Prefs.shared.d.snoozeMinutes), #selector(snooze)) }
        m.addItem(.separator())
        add(tr("Settings…"), #selector(settings), ",")
        add(tr("Quit Karb"), #selector(quit), "q")
    }
    @objc private func openNotch() { NotchManager.shared.wake(); NotchManager.shared.toggle() }
    @objc private func hideIsland() { NotchManager.shared.toggleHidden() }
    @objc private func snooze() { NotchManager.shared.snooze() }
    @objc private func settings() { if begun { SettingsWindow.show() } }
    @objc private func quit() { NSApp.terminate(nil) }
    /// Takes back typing in a text field, and otherwise the last change to the layout.
    @objc private func undoAny() {
        if NSApp.keyWindow?.firstResponder is NSText { NSApp.sendAction(Selector(("undo:")), to: nil, from: nil) } else if SettingsWindow.isKey { LayoutHistory.shared.undo() }
    }

    /// Accessory apps usually show no menu bar, but ⌘C, ⌘V and friends still need these items to exist.
    private func installEditMenu() {
        let main = NSMenu(), first = NSMenuItem(), app = NSMenu(), holder = NSMenuItem(), edit = NSMenu(title: tr("Edit"))
        // The menu bar shows these while the welcome window is open.
        app.addItem(withTitle: tr("Settings…"), action: #selector(settings), keyEquivalent: ",").target = self
        app.addItem(withTitle: tr("Quit Karb"), action: #selector(quit), keyEquivalent: "").target = self
        first.submenu = app
        main.addItem(first)
        edit.addItem(withTitle: tr("Undo"), action: #selector(undoAny), keyEquivalent: "z").target = self
        edit.addItem(withTitle: tr("Redo"), action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(withTitle: tr("Cut"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: tr("Copy"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: tr("Paste"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: tr("Select All"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        edit.addItem(withTitle: tr("Close"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        holder.submenu = edit
        main.addItem(holder)
        NSApp.mainMenu = main
    }

    func applicationWillTerminate(_ n: Notification) {
        guard !Demo.active, begun else { return }
        Prefs.shared.saveNow(); NotesStore.shared.saveNow(); ScreenTimeService.shared.flush(); SystemNowPlaying.shared.stop(); PermissionCenter.shared.stop(); if ColorScan.shared.active { ColorScan.shared.stop() }
    }
}

/// Any module in its own resizable window.
@MainActor enum ModuleWindow {
    private static var windows: [ModuleID: NSWindow] = [:]
    static func retitle() { for (m, w) in windows { w.title = m.title } }
    static func toggle(_ m: ModuleID) {
        if let w = windows[m], w.isVisible { w.close(); return }
        let w = windows[m] ?? {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 780, height: 460), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
            w.title = m.title
            w.titlebarAppearsTransparent = true
            w.appearance = NSAppearance(named: .darkAqua)
            w.backgroundColor = NSColor(white: 0.08, alpha: 1)
            w.isReleasedWhenClosed = false
            w.contentView = NSHostingView(rootView: Localized { ModuleView(module: m) }.padding(.horizontal, 18).padding(.vertical, 12).frame(minWidth: 640, maxWidth: .infinity, minHeight: 280, maxHeight: .infinity).environment(\.colorScheme, .dark))
            w.center()
            w.setFrameAutosaveName("module.\(m.rawValue)")
            w.finishWhenClosed { windows[m]?.setFrameAutosaveName(""); windows[m] = nil }
            windows[m] = w
            return w
        }()
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
    }
}

/// Renders every state with sample data to PNG files: `Karb --snapshot <folder> [--only live|module|move|welcome|settings] [--screen 1470x179x32] [--text large|extraLarge]`.
/// The groups are independent, so they can run as parallel processes.
@MainActor enum Snapshot {
    /// The version that will follow this one.
    private static var next: String { let n = UpdateService.shared.current.split(separator: ".").map { Int($0) ?? 0 }; return "\(n.first ?? 0).\((n.dropFirst().first ?? 0) + 1).0" }
    private static func call(_ seconds: Double, _ title: String = "Weekly catch-up", _ link: String = "https://meet.google.com/abc-defg-hij") -> EventItem {
        let at = Date.now.addingTimeInterval(seconds)
        return EventItem(id: title, title: title, start: at, end: at.addingTimeInterval(1800), allDay: false, color: .blue, calendar: "Demo", location: "", notes: "", url: URL(string: link))
    }
    private static let ask = #"{"hook_event_name":"PermissionRequest","tool_name":"Bash","session_id":"a","cwd":"/demo/karb","tool_input":{"command":"git push origin shelf-animations","description":"Push the branch","timeout":60000}}"#
    static func run(to dir: URL) async {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        guard let screen = NSScreen.screens.first else { return }
        let args = CommandLine.arguments, only = args.firstIndex(of: "--only").flatMap { args.indices.contains($0 + 1) ? args[$0 + 1] : nil }
        func want(_ g: String) -> Bool { only == nil || only == g }
        // `--screen 1470x179x32` draws for another Mac: screen width, camera housing width and height.
        let fake = args.firstIndex(of: "--screen").map { i in args.dropFirst(i + 1).first?.split(separator: "x").compactMap { Double($0) } ?? [] } ?? []
        let vm = fake.count == 3 ? NotchVM(screen: screen, width: CGFloat(fake[0]), notch: CGSize(width: fake[1], height: fake[2])) : NotchVM(screen: screen)
        if let t = args.firstIndex(of: "--text").flatMap({ args.indices.contains($0 + 1) ? TextSize(rawValue: args[$0 + 1]) : nil }) { Prefs.shared.d.textSize = t }
        let k = Prefs.shared.d.textSize.scale
        func shot(_ name: String, height: CGFloat, then: @escaping () -> Void = {}) async { await save(NotchRootView(vm: vm).frame(width: 900 * k, height: height * k).background(LinearGradient(colors: [Color(hex: "#3B4A7A"), Color(hex: "#C98B6B")], startPoint: .top, endPoint: .bottom)), CGSize(width: 900 * k, height: height * k), dir.appendingPathComponent(name + ".png"), then) }
        let lc = LiveCenter.shared
        if want("live") {
        // The sample events have fixed hours, and one of them must not come into the pictures when it is near.
        Prefs.shared.d.liveCalendar = false
        for (n, i) in [("live-idle", nil), ("live-media", LiveItem(id: "media", kind: .media)), ("live-pomodoro", LiveItem(id: "p", kind: .pomodoro)),
                       ("live-volume", LiveItem(id: "level", kind: .level(icon: "speaker.wave.2.fill", value: 0.6))),
                       ("live-notice", LiveItem(id: "n", kind: .notice(icon: "airpodspro", image: nil, text: "84%"), below: "AirPods Pro"))] as [(String, LiveItem?)] {
            lc.demo(i); await shot(n, height: 100)
        }
        lc.demo(nil)
        let u = UpdateService.shared
        for (n, s) in [("new", .none), ("working", .working(0.64)), ("ready", .restarting), ("done", .done), ("moved", .moved)] as [(String, UpdateService.Stage)] {
            u.demo(s, Release(version: next)); lc.demo(LiveItem(id: "update", kind: .update)); await shot("update-\(n)", height: 130)
            if n == "working" || n == "moved" { vm.crowded = true; await shot(n == "moved" ? "moved-crowded" : "update-crowded", height: 100); vm.crowded = false }
        }
        u.demo(.none); lc.demo(nil)
        let dl = Downloads.shared, half = Downloads.Reading(got: 13_000_000, total: 24_000_000, left: 4), report = Downloads.Done(files: [URL(fileURLWithPath: "/demo/Report 2027 final version for the printer.pdf")], bytes: 24_000_000)
        dl.demo(.began, count: 1, half); await shot("download-began", height: 130)
        dl.demo(.began, count: 3, half); await shot("download-three", height: 130)
        dl.demo(.done, done: report); await shot("download-done", height: 130); vm.crowded = true; await shot("download-done-crowded", height: 100); vm.crowded = false
        dl.demo(nil, count: 1, half); await shot("download-small", height: 100)
        dl.demo(nil, count: 1, Downloads.Reading(got: 128_000_000)); await shot("download-unknown", height: 100)
        dl.demo(nil, count: 1, half); lc.demo(LiveItem(id: "media", kind: .media)); await shot("download-music", height: 100); lc.demo(nil); dl.demo(nil)
        let power = Power.shared, buds = BTDevice(id: "1", name: "AirPods Pro", kind: "Headphones", levels: [("L", 86), ("R", 84), (BTDevice.box, 60)], audio: true)
        let cans = BTDevice(id: "2", name: "WH-1000XM5", kind: "Headset", levels: [("", 84)], audio: true)
        let states: [(String, Battery, Power.News)] = [
            ("charging", Battery(percent: 62, onAC: true, charging: true, toFull: 82), .charger), ("plugged", Battery(percent: 62, onAC: true, charging: true), .charger),
            ("paused", Battery(percent: 80, onAC: true, charging: false), .charger), ("weak-charger", Battery(percent: 34, onAC: true, charging: false), .charger),
            ("unplugged", Battery(percent: 80, onAC: false, charging: false), .unplugged), ("unplugged-time", Battery(percent: 55, onAC: false, charging: false, toEmpty: 381), .unplugged),
            ("buds-gone", Battery(percent: 62, onAC: false, charging: false), .gear(buds, .gone)),
            ("full", Battery(percent: 100, onAC: true, charging: false, full: true), .charger),
            ("low", Battery(percent: 20, onAC: false, charging: false, toEmpty: 52), .low), ("very-low", Battery(percent: 10, onAC: false, charging: false, toEmpty: 24), .low),
            ("buds", Battery(percent: 62, onAC: false, charging: false), .gear(buds, .connected)), ("headphones", Battery(percent: 62, onAC: false, charging: false), .gear(cans, .connected)),
            ("mouse", Battery(percent: 62, onAC: false, charging: false), .gear(BTDevice(id: "3", name: "MX Mouse", kind: "Mouse", levels: [("", 12)]), .weak)),
            ("speaker", Battery(percent: 62, onAC: false, charging: false), .gear(BTDevice(id: "4", name: "Kitchen Speaker", kind: "Speaker", levels: [], audio: true), .connected))]
        for (n, b, news) in states {
            power.demo(b, news); await shot("power-\(n)", height: 130)
            if ["charging", "unplugged", "low", "buds", "buds-gone"].contains(n) { vm.crowded = true; await shot("power-\(n)-crowded", height: 100); vm.crowded = false }
        }
        power.demo(Battery(percent: 9, onAC: false, charging: false)); await shot("power-sign", height: 100); power.demo(nil)
        let calls = Calls.shared, m = MediaService.shared, was = m.playing
        m.playing = false
        calls.demo(Self.call(115), large: true); await shot("call-soon", height: 130)
        calls.demo(Self.call(-1), large: true); await shot("call-now", height: 130)
        calls.demo(Self.call(-190, "Quarterly planning with the whole team and guests", "https://teams.microsoft.com/l/meetup-join/x"), large: true); await shot("call-long", height: 130)
        calls.demo(Self.call(115), large: true, opening: true); await shot("call-opening", height: 130)
        vm.crowded = true; await shot("call-opening-crowded", height: 100); vm.crowded = false
        calls.demo(Self.call(75)); await shot("call-small", height: 100)
        m.playing = true; await shot("call-music", height: 100); vm.crowded = true; await shot("call-music-crowded", height: 100); vm.crowded = false
        calls.demo(nil); m.playing = was
        let time = Countdown.shared
        time.demo(.running, left: 383); await shot("timer-small", height: 100)
        time.demo(.running, left: 4192, of: 5400, sleeps: true); await shot("timer-long", height: 100)
        time.demo(.paused, left: 83); await shot("timer-paused", height: 100)
        time.demo(.running, left: 383); lc.demo(LiveItem(id: "media", kind: .media)); await shot("timer-music", height: 100)
        vm.crowded = true; await shot("timer-music-crowded", height: 100); vm.crowded = false; lc.demo(nil)
        time.demo(.over); await shot("timer-over", height: 130); vm.crowded = true; await shot("timer-over-crowded", height: 100); vm.crowded = false
        time.demo(.over, sleeps: true); await shot("timer-night", height: 130); time.demo(.off)
        lc.demo(LiveItem(id: "media", kind: .media)); vm.crowded = true; await shot("island-crowded", height: 100); vm.crowded = false; lc.demo(nil)
        for (n, l) in [("slim", IslandLayout.slim), ("small", .small), ("mixed", IslandLayout(left: [.previous, .playPause, .next], right: [.cover, .bars], below: [.title, .progress, .clock, .battery, .weather]))] {
            Prefs.shared.d.musicIsland = l; lc.demo(LiveItem(id: "media", kind: .media)); await shot("island-\(n)", height: 110)
        }
        Prefs.shared.d.musicIsland = .large
        Prefs.shared.d.idleIsland = IslandLayout(left: [.clock], right: [.weather]); lc.demo(nil); await shot("island-idle", height: 100); Prefs.shared.d.idleIsland = IslandLayout()
        PermissionCenter.shared.loadDemo(Self.ask); await shot("live-permission", height: 80); PermissionCenter.shared.clearDemo()
        await save(LockMusicCard().padding(8).background(LinearGradient(colors: [Color(hex: "#3B4A7A"), Color(hex: "#C98B6B")], startPoint: .top, endPoint: .bottom)), CGSize(width: 396, height: 226), dir.appendingPathComponent("lock-music.png"))
        let ly = LyricsService.shared
        ly.lines = ["The boats are sleeping by the pier", "A quiet lamp is burning near", "I count the windows on the shore", "And I hear the tide come in once more, slowly, one more time", "Midnight harbor, hold the light", "Keep it steady through the night"].enumerated().map { LyricLine(id: $0.offset, time: 71 + Double($0.offset) * 5, text: $0.element) }
        ly.synced = true; Prefs.shared.d.lockLyrics = true
        await save(LockMusicCard().padding(8).background(LinearGradient(colors: [Color(hex: "#3B4A7A"), Color(hex: "#C98B6B")], startPoint: .top, endPoint: .bottom)), CGSize(width: 396, height: 386), dir.appendingPathComponent("lock-lyrics.png"))
        ly.lines = []; ly.synced = false; Prefs.shared.d.lockLyrics = false
        let burgundy = LinearColor(r: 1, g: 0.12, b: 0.32)
        AmbientColorService.shared.show(burgundy)
        await save(ScanLight(), CGSize(width: 1000, height: 520), dir.appendingPathComponent("color-scan.png"))
        for mode in [FrameMode.live, .saved] {
            Prefs.shared.d.frameMode = mode
            await shot("color-idle-\(mode.rawValue)", height: 100)
            lc.demo(LiveItem(id: "media", kind: .media)); await shot("color-media-\(mode.rawValue)", height: 100)
            Prefs.shared.d.musicIsland = .small; await shot("color-small-\(mode.rawValue)", height: 100); Prefs.shared.d.musicIsland = .large; lc.demo(nil)
        }
        vm.mode = .open; vm.module = .media; await shot("color-open", height: vm.size.height + 30); vm.mode = .closed
        AmbientColorService.shared.clear()
        vm.mode = .drop; await shot("drop", height: 200)
        vm.mode = .snap; vm.snapHover = .leftHalf; await shot("snap", height: 230)
        Prefs.shared.d.liveCalendar = true
        }
        if want("module") {
        vm.mode = .open
        for m in ModuleID.allCases { Prefs.shared.d.developerMode = m.forDevelopers; vm.module = m; await shot("module-\(m.rawValue)", height: vm.size.height + 30) }
        Prefs.shared.d.developerMode = true; PermissionCenter.shared.loadDemo(Self.ask); vm.module = .aiCoding; await shot("module-permission", height: vm.size.height + 30); PermissionCenter.shared.clearDemo()
        Prefs.shared.d.developerMode = false; vm.module = .dashboard
        vm.module = .todo; TodoStore.shared.items[1].title = "Call the landlord about the broken heating in the bedroom and ask when somebody can come to repair it, preferably before the weekend, because the radiator is cold"
        await shot("tasks-long", height: vm.size.height + 30, then: { TaskEdit.latest?.whole = TodoStore.shared.items[1].id; TaskEdit.latest?.dating = TodoStore.shared.items[0].id })
        await shot("tasks-edit", height: vm.size.height + 30, then: { TaskEdit.latest?.edit(TodoStore.shared.items[0]); if let t = TodoStore.shared.active.last { TaskEdit.latest?.delete(t) } })
        vm.module = .dashboard; Prefs.shared.d.profiles[0].slots = [.media, .launcher, .toggles]
        QuickToggles.shared.stayAwake(); vm.ask(.awake); await shot("awake-ask", height: vm.size.height + 30)
        QuickToggles.shared.stayAwake(6840); vm.ask(.timer); await shot("timer-ask", height: vm.size.height + 30); vm.ask(.minutes); await shot("timer-minutes", height: vm.size.height + 30); QuickToggles.shared.stopAwake(); vm.ask(nil)
        let time = Countdown.shared
        time.demo(.running, left: 383); await shot("timer-strip", height: vm.size.height + 30)
        time.demo(.paused, left: 383, sleeps: true); await shot("timer-strip-paused", height: vm.size.height + 30)
        time.demo(.over); await shot("timer-strip-over", height: vm.size.height + 30)
        time.demo(.over, sleeps: true); await shot("timer-strip-night", height: vm.size.height + 30); time.demo(.off)
        let calls = Calls.shared
        calls.demo(Self.call(115)); await shot("call-strip", height: vm.size.height + 30)
        calls.demo(Self.call(-190, "Quarterly planning with the whole team and guests", "https://teams.microsoft.com/l/meetup-join/x")); await shot("call-strip-long", height: vm.size.height + 30)
        time.demo(.running, left: 383); await shot("call-strip-timer", height: vm.size.height + 30); time.demo(.off); calls.demo(nil)
        Prefs.shared.d.profiles[0].slots = PrefsData().profiles[0].slots
        let dl = Downloads.shared, half = Downloads.Reading(got: 13_000_000, total: 24_000_000, left: 4), report = URL(fileURLWithPath: "/demo/Report 2027 final version for the printer.pdf")
        dl.demo(nil, count: 1, half); await shot("download-strip", height: vm.size.height + 30)
        dl.demo(nil, done: Downloads.Done(files: [report], bytes: 24_000_000)); await shot("download-strip-done", height: vm.size.height + 30)
        dl.demo(nil, count: 2, half, done: Downloads.Done(files: [report], bytes: 24_000_000)); await shot("download-strip-both", height: vm.size.height + 30)
        dl.demo(nil, done: Downloads.Done(files: [report, report, report], bytes: 61_000_000)); await shot("download-strip-three", height: vm.size.height + 30); dl.demo(nil)
        time.demo(.running, left: 383); dl.demo(nil, count: 1, half, done: Downloads.Done(files: [report], bytes: 24_000_000)); await shot("timer-strip-download", height: vm.size.height + 30); dl.demo(nil); time.demo(.off)
        // Lower modules inside the height that a taller one left behind.
        vm.module = .screenTime; vm.keepSize()
        for m in ModuleID.allCases where m.contentHeight < vm.contentHeight { vm.module = m; await shot("tall-\(m.rawValue)", height: vm.size.height + 30) }
        vm.releaseSize(); vm.module = .dashboard
        vm.arranging = true; await shot("dashboard-arranging", height: vm.size.height + 30); vm.arranging = false
        vm.arranging = true; Prefs.shared.editSlots(tr("Removed: %@", WidgetID.toggles.title)) { $0.removeLast() }; await shot("dashboard-undo", height: vm.size.height + 30); LayoutHistory.shared.undo(); vm.arranging = false
        Prefs.shared.setModule(.weather, on: false); await shot("bar-undo", height: vm.size.height + 30); LayoutHistory.shared.undo()
        Prefs.shared.d.profiles[0].slots = StarterSet.work.widgets; await shot("everyday", height: vm.size.height + 30)
        vm.arranging = true; Launcher.remove("/System/Applications/Photos.app"); LayoutHistory.shared.clear(); await shot("everyday-arranging", height: vm.size.height + 30)
        vm.picking = .widget(WidgetPick(slot: 1, adding: true)); await shot("widgets-add", height: vm.size.height + 30); vm.picking = .widget(WidgetPick(slot: 2, adding: false)); await shot("widgets-change", height: vm.size.height + 30)
        vm.picking = .app; await shot("apps-add", height: vm.size.height + 30); vm.search.text = "te"; await shot("apps-search", height: vm.size.height + 30); Prefs.shared.d.launcherItems = []
        QuickAction.remove(.airdrop); QuickAction.remove(.mute); LayoutHistory.shared.clear(); vm.picking = nil; await shot("actions-arranging", height: vm.size.height + 30)
        vm.picking = .action; await shot("actions-add", height: vm.size.height + 30); QuickAction.add(.bluetooth); LayoutHistory.shared.clear(); vm.arranging = false
        // Buttons and the frame in the colour of the cover, which only follow a song that plays.
        let m = MediaService.shared; Prefs.shared.d.coverButtons = true; m.playing = true; m.tint = Color(hex: "#4C8FD6"); AmbientColorService.shared.apply(.cover)
        await shot("cover-buttons", height: vm.size.height + 30)
        Prefs.shared.d.coverButtons = false; m.playing = false; m.tint = Color(hex: "#7C6CF2"); AmbientColorService.shared.apply(.cover); Prefs.shared.d.quickActions = QuickAction.usual
        Prefs.shared.d.profiles[0].slots = [.weather, .tasks, .pomodoro, .system]; await shot("dashboard-2", height: 260)
        Prefs.shared.d.profiles[0].slots = [.health, .dayProgress, .screenTime, .quote]; await shot("dashboard-3", height: 260)
        }
        if want("move") {
            // The picture behind the icons in the window of the disk image. It goes on further down, where other versions of macOS have a lower title bar.
            await save(PassScene(bare: true), CGSize(width: PassScene.size.width, height: 400), dir.appendingPathComponent("disk-window.png"))
            for (n, t, k) in [("start", 0, 0), ("up", 0.5, 0), ("pass", PassScene.lift + PassScene.flight / 2, 0), ("down", 0.98, 0), ("folder", 1.08, 0), ("end", PassScene.length, 1)] as [(String, Double, Double)] {
                await save(PassScene(time: t, tick: k), PassScene.size, dir.appendingPathComponent("move-\(n).png"))
            }
            for (n, s, old) in [("new", .asking, nil), ("old", .asking, "0.4.0"), ("done", .done, nil), ("failed", .failed, nil)] as [(String, Move.Stage, String?)] {
                let m = Move(Bundle.main.bundleURL, id: "app.karb.Karb", version: UpdateService.shared.current, old: old)
                await save(MoveView(move: m).background(Color(nsColor: .windowBackgroundColor)), MoveView.size, dir.appendingPathComponent("move-window-\(n).png")) { m.demo(s) }
            }
        }
        if want("welcome") {
        func welcome(_ name: String, _ v: WelcomeView) async { await save(v.background(Color(nsColor: .windowBackgroundColor)), WelcomeView.size, dir.appendingPathComponent("welcome-\(name).png")) }
        for s in StarterSet.allCases { await welcome("1-\(s.rawValue)", WelcomeView(fresh: true, choice: s)); await welcome("2-\(s.rawValue)", WelcomeView(fresh: true, choice: s, page: .connections)) }
        await welcome("1-again", WelcomeView(fresh: false)); await welcome("2-again", WelcomeView(fresh: false, page: .connections)); await welcome("3", WelcomeView(fresh: true, page: .ready)); await welcome("apps", WelcomeView(fresh: true, page: .apps))
        let before = Prefs.shared.d
        for s in StarterSet.allCases { s.apply(to: &Prefs.shared.d, fresh: true); vm.mode = .open; vm.module = .dashboard; await shot("start-\(s.rawValue)", height: vm.size.height + 30) }
        StarterSet.work.apply(to: &Prefs.shared.d, fresh: true)
        vm.showingAll = true; vm.module = .system; await shot("start-more", height: vm.size.height + 30); vm.showingAll = false
        vm.module = .screenTime; await shot("start-asleep", height: vm.size.height + 30)
        Prefs.shared.d = before; vm.mode = .closed
        }
        if want("settings") {
            let before = Prefs.shared.d
            Prefs.shared.d.profiles[0].slots = StarterSet.work.widgets
            for m in FrameMode.allCases {
                Prefs.shared.d.frameMode = m; Prefs.shared.d.accentHex = "#4C9BFF"; Prefs.shared.d.frameColor = "#C77DFF"
                await save(PaneView(pane: .appearance).frame(width: 580, height: 700).background(Color(nsColor: .windowBackgroundColor)), CGSize(width: 580, height: 700), dir.appendingPathComponent("frame-\(m.rawValue).png"))
            }
            Prefs.shared.d.frameMode = .cover; Prefs.shared.d.coverButtons = true
            await save(PaneView(pane: .appearance).frame(width: 580, height: 700).background(Color(nsColor: .windowBackgroundColor)), CGSize(width: 580, height: 700), dir.appendingPathComponent("frame-cover-buttons.png"))
            Prefs.shared.d = before
        }
        if want("settings") {
            let state = SettingsState.shared, folds = ["general.screens", "appearance.size", "music.covers", "closed.layout", "closed.details", "open.icons", "open.delays", "open.profiles", "open.widgets", "files.layouts", "files.actions", "files.folders"]
                + Prefs.shared.d.profiles.prefix(1).map { "profile." + $0.id.uuidString } + SettingsTool.allCases.map(\.fold)
            Prefs.shared.d.developerMode = true
            // As it opens, and with everything unfolded.
            for p in SettingsPane.allCases {
                for (open, h) in [(false, 620.0), (true, 1500.0)] {
                    state.open = open ? Set(folds) : []
                    await save(PaneView(pane: p).frame(width: 580, height: h).background(Color(nsColor: .windowBackgroundColor)), CGSize(width: 580, height: h), dir.appendingPathComponent("settings-\(p.rawValue)\(open ? "-open" : "").png"))
                }
            }
            state.open = []; Prefs.shared.d.developerMode = false
            Prefs.shared.d.tellUpdates = true
            let sum = "sha256:" + String(repeating: "0", count: 64), text = "## What is new\n- **Update with one click:** Karb downloads the new version and restarts by itself. <!-- arrow.down.circle -->\n- **Longer on battery:** Karb rests when nothing is playing. <!-- battery.75percent -->\n## Co nowego\n- **Aktualizacja jednym kliknięciem:** Karb pobiera nową wersję i sam uruchamia się ponownie. <!-- arrow.down.circle -->\n- **Dłużej na baterii:** Karb odpoczywa, gdy nic nie gra. <!-- battery.75percent -->"
            func offer(_ v: String) -> Release? {
                let file: [String: Any] = ["name": "Karb.dmg", "browser_download_url": "https://github.com/MARFIK1/Karb/releases/download/v\(v)/Karb.dmg", "size": 6_000_000, "digest": sum]
                return (try? JSONSerialization.data(withJSONObject: ["tag_name": "v" + v, "body": text, "assets": [file]] as [String: Any])).flatMap { Release(github: $0) }
            }
            let u = UpdateService.shared
            for (name, new, stage, open) in [("newest", "0.0.1", .none, false), ("available", next, .none, false), ("news", next, .none, true), ("working", next, .working(0.64), false), ("restarting", next, .restarting, false),
                                             ("failed", next, .failed(.offline), false), ("place", next, .failed(.place), false), ("done", u.current, .done, true)] as [(String, String, UpdateService.Stage, Bool)] {
                u.ask = { if let r = offer(new) { r } else { throw URLError(.unknown) } }; await u.check(); u.demo(stage)
                state.open = open ? [UpdateRows.fold] : []
                await save(PaneView(pane: .general).frame(width: 580, height: 460).background(Color(nsColor: .windowBackgroundColor)), CGSize(width: 580, height: 460), dir.appendingPathComponent("settings-update-\(name).png"))
            }
            u.demoUnchecked(); state.open = []; Prefs.shared.d.tellUpdates = false
            await save(PaneView(pane: .general).frame(width: 580, height: 460).background(Color(nsColor: .windowBackgroundColor)), CGSize(width: 580, height: 460), dir.appendingPathComponent("settings-update-off.png"))
            Prefs.shared.d.tellUpdates = false
            Prefs.shared.d.coverButtons = true
            await save(PaneView(pane: .appearance).frame(width: 580, height: 620).background(Color(nsColor: .windowBackgroundColor)), CGSize(width: 580, height: 620), dir.appendingPathComponent("settings-cover-buttons.png"))
            Prefs.shared.d.coverButtons = false
            Prefs.shared.d.hudPower = false; SettingsReset.run(.closed)
            await save(PaneView(pane: .closed).frame(width: 580, height: 620).background(Color(nsColor: .windowBackgroundColor)), CGSize(width: 580, height: 620), dir.appendingPathComponent("settings-restored.png"))
            LayoutHistory.shared.clear()
        }
    }

    private static func save<V: View>(_ v: V, _ size: CGSize, _ url: URL, _ then: () -> Void = {}) async {
        let w = NSWindow(contentRect: CGRect(origin: CGPoint(x: -20000, y: -20000), size: size), styleMask: .borderless, backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        let h = FlushHostingView(rootView: v)
        w.contentView = h
        w.orderFrontRegardless()
        try? await Task.sleep(for: .milliseconds(150))
        then()
        try? await Task.sleep(for: .milliseconds(450))
        h.layoutSubtreeIfNeeded()
        if let rep = h.bitmapImageRepForCachingDisplay(in: h.bounds) { h.cacheDisplay(in: h.bounds, to: rep); try? rep.representation(using: .png, properties: [:])?.write(to: url) }
        w.close()
    }
}
