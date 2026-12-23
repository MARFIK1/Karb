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
    private var ambient: AnyCancellable?

    func applicationDidFinishLaunching(_ n: Notification) {
        installEditMenu()
        if let i = CommandLine.arguments.firstIndex(of: "--snapshot"), CommandLine.arguments.count > i + 1 {
            Demo.load()
            Task { await Snapshot.run(to: URL(fileURLWithPath: CommandLine.arguments[i + 1])); NSApp.terminate(nil) }
            return
        }
        if Demo.active { Demo.load() } else {
            // A second copy would draw a second notch on top of the first.
            let others = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "-").filter { $0 != .current }
            if !others.isEmpty { NSApp.terminate(nil); return }
            startServices()
        }
        let s = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        s.button?.image = NSImage(systemSymbolName: "rectangle.topthird.inset.filled", accessibilityDescription: "Karb")
        let m = NSMenu()
        m.delegate = self
        s.menu = m
        item = s
        NotchManager.shared.start()
    }

    /// Opening Karb again while it runs would otherwise seem to do nothing.
    func applicationShouldHandleReopen(_ a: NSApplication, hasVisibleWindows: Bool) -> Bool { SettingsWindow.show(); return false }

    private func startServices() {
        CalendarService.shared.start(); TodoStore.shared.start(); NotesStore.shared.start(); ShelfStore.shared.start()
        MediaService.shared.start(); ScreenTimeService.shared.start(); HealthService.shared.start(); HUDService.shared.start()
        WeatherService.shared.start(); BluetoothService.shared.start(); CodeHosting.shared.start(); NotificationsService.shared.start(); LiveCenter.shared.start()

        MediaService.shared.onTrackChange = {
            guard Prefs.shared.d.hudTrackChange, !Prefs.shared.d.musicIsland.all.contains(.title), Prefs.shared.d.liveMedia, MediaService.shared.onIsland, let t = MediaService.shared.track else { return }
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
        ambient = Prefs.shared.$d.map(\.frameMode).removeDuplicates().receive(on: RunLoop.main).sink { AmbientColorService.shared.apply($0) }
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
    @objc private func settings() { SettingsWindow.show() }
    @objc private func quit() { NSApp.terminate(nil) }

    /// Accessory apps show no menu bar, but ⌘C, ⌘V and friends still need these items to exist.
    private func installEditMenu() {
        let main = NSMenu(), holder = NSMenuItem(), edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        edit.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        holder.submenu = edit
        main.addItem(holder)
        NSApp.mainMenu = main
    }

    func applicationWillTerminate(_ n: Notification) {
        guard !Demo.active else { return }
        Prefs.shared.saveNow(); NotesStore.shared.saveNow(); ScreenTimeService.shared.flush(); SystemNowPlaying.shared.stop(); PermissionCenter.shared.stop(); if ColorScan.shared.active { ColorScan.shared.stop() }
    }

    static func relaunch() {
        Prefs.shared.saveNow()
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        // The path is passed as an argument, so spaces and quotes in it are safe.
        p.arguments = ["-c", "sleep 0.7; /usr/bin/open \"$1\"", "sh", Bundle.main.bundlePath]
        try? p.run()
        NSApp.terminate(nil)
    }
}

/// Any module in its own resizable window.
@MainActor enum ModuleWindow {
    private static var windows: [ModuleID: NSWindow] = [:]
    static func toggle(_ m: ModuleID) {
        if let w = windows[m], w.isVisible { w.close(); return }
        let w = windows[m] ?? {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 780, height: 460), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
            w.title = m.title
            w.titlebarAppearsTransparent = true
            w.appearance = NSAppearance(named: .darkAqua)
            w.backgroundColor = NSColor(white: 0.08, alpha: 1)
            w.isReleasedWhenClosed = false
            w.contentView = NSHostingView(rootView: ModuleView(module: m).padding(.horizontal, 18).padding(.vertical, 12).frame(minWidth: 640, maxWidth: .infinity, minHeight: 280, maxHeight: .infinity).environment(\.colorScheme, .dark))
            w.center()
            w.setFrameAutosaveName("module.\(m.rawValue)")
            windows[m] = w
            return w
        }()
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
    }
}

/// Renders every state with sample data to PNG files: `Karb --snapshot <folder> [--only live|module|settings] [--screen 1470x179x32]`.
/// The groups are independent, so they can run as parallel processes.
@MainActor enum Snapshot {
    private static let ask = #"{"hook_event_name":"PermissionRequest","tool_name":"Bash","session_id":"a","cwd":"/demo/karb","tool_input":{"command":"git push origin shelf-animations","description":"Push the branch","timeout":60000}}"#
    static func run(to dir: URL) async {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        guard let screen = NSScreen.screens.first else { return }
        let args = CommandLine.arguments, only = args.firstIndex(of: "--only").flatMap { args.indices.contains($0 + 1) ? args[$0 + 1] : nil }
        func want(_ g: String) -> Bool { only == nil || only == g }
        // `--screen 1470x179x32` draws for another Mac: screen width, camera housing width and height.
        let fake = args.firstIndex(of: "--screen").map { i in args.dropFirst(i + 1).first?.split(separator: "x").compactMap { Double($0) } ?? [] } ?? []
        let vm = fake.count == 3 ? NotchVM(screen: screen, width: CGFloat(fake[0]), notch: CGSize(width: fake[1], height: fake[2])) : NotchVM(screen: screen)
        func shot(_ name: String, height: CGFloat) async { await save(NotchRootView(vm: vm).frame(width: 900, height: height).background(LinearGradient(colors: [Color(hex: "#3B4A7A"), Color(hex: "#C98B6B")], startPoint: .top, endPoint: .bottom)), CGSize(width: 900, height: height), dir.appendingPathComponent(name + ".png")) }
        let lc = LiveCenter.shared
        if want("live") {
        for (n, i) in [("live-idle", nil), ("live-media", LiveItem(id: "media", kind: .media)), ("live-pomodoro", LiveItem(id: "p", kind: .pomodoro)),
                       ("live-volume", LiveItem(id: "level", kind: .level(icon: "speaker.wave.2.fill", value: 0.6))),
                       ("live-notice", LiveItem(id: "n", kind: .notice(icon: "airpodspro", image: nil, text: "84%"), below: "AirPods Pro"))] as [(String, LiveItem?)] {
            lc.demo(i); await shot(n, height: 100)
        }
        lc.demo(nil)
        for (n, l) in [("slim", IslandLayout.slim), ("small", .small), ("mixed", IslandLayout(left: [.previous, .playPause, .next], right: [.cover, .bars], below: [.title, .progress, .clock, .battery, .weather]))] {
            Prefs.shared.d.musicIsland = l; lc.demo(LiveItem(id: "media", kind: .media)); await shot("island-\(n)", height: 110)
        }
        Prefs.shared.d.musicIsland = .large
        Prefs.shared.d.idleIsland = IslandLayout(left: [.clock], right: [.weather]); lc.demo(nil); await shot("island-idle", height: 100); Prefs.shared.d.idleIsland = IslandLayout()
        PermissionCenter.shared.loadDemo(Self.ask); await shot("live-permission", height: 80); PermissionCenter.shared.clearDemo()
        await save(LockMusicCard().padding(8).background(LinearGradient(colors: [Color(hex: "#3B4A7A"), Color(hex: "#C98B6B")], startPoint: .top, endPoint: .bottom)), CGSize(width: 396, height: 226), dir.appendingPathComponent("lock-music.png"))
        let burgundy = LinearColor(r: 1, g: 0.12, b: 0.32)
        AmbientColorService.shared.show(burgundy)
        await save(ScanLight(), CGSize(width: 1000, height: 520), dir.appendingPathComponent("color-scan.png"))
        for mode in [FrameMode.live, .saved] {
            Prefs.shared.d.frameMode = mode
            await shot("color-idle-\(mode.rawValue)", height: 100)
            lc.demo(LiveItem(id: "media", kind: .media)); await shot("color-media-\(mode.rawValue)", height: 100); lc.demo(nil)
        }
        vm.mode = .open; vm.module = .media; await shot("color-open", height: vm.size.height + 30); vm.mode = .closed
        AmbientColorService.shared.clear()
        vm.mode = .drop; await shot("drop", height: 200)
        vm.mode = .snap; vm.snapHover = .leftHalf; await shot("snap", height: 230)
        }
        if want("module") {
        vm.mode = .open
        for m in ModuleID.allCases { Prefs.shared.d.developerMode = m.forDevelopers; vm.module = m; await shot("module-\(m.rawValue)", height: vm.size.height + 30) }
        Prefs.shared.d.developerMode = true; PermissionCenter.shared.loadDemo(Self.ask); vm.module = .aiCoding; await shot("module-permission", height: vm.size.height + 30); PermissionCenter.shared.clearDemo()
        Prefs.shared.d.developerMode = false; vm.module = .dashboard
        vm.arranging = true; await shot("dashboard-arranging", height: vm.size.height + 30); vm.arranging = false
        Prefs.shared.d.profiles[0].slots = [.weather, .tasks, .pomodoro, .system]; await shot("dashboard-2", height: 260)
        Prefs.shared.d.profiles[0].slots = [.health, .dayProgress, .screenTime, .quote]; await shot("dashboard-3", height: 260)
        }
        if want("settings") { for p in SettingsPane.allCases { await save(PaneView(pane: p).frame(width: 580, height: 620).background(Color(nsColor: .windowBackgroundColor)), CGSize(width: 580, height: 620), dir.appendingPathComponent("settings-\(p.rawValue).png")) } }
    }

    private static func save<V: View>(_ v: V, _ size: CGSize, _ url: URL) async {
        let w = NSWindow(contentRect: CGRect(origin: CGPoint(x: -20000, y: -20000), size: size), styleMask: .borderless, backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        let h = FlushHostingView(rootView: v)
        w.contentView = h
        w.orderFrontRegardless()
        try? await Task.sleep(for: .milliseconds(450))
        h.layoutSubtreeIfNeeded()
        if let rep = h.bitmapImageRepForCachingDisplay(in: h.bounds) { h.cacheDisplay(in: h.bounds, to: rep); try? rep.representation(using: .png, properties: [:])?.write(to: url) }
        w.close()
    }
}
