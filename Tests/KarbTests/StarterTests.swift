import AppKit
import Foundation
import Testing
@testable import Karb

@Test func starterSetsTidyTheBarAndLoseNothing() {
    for s in StarterSet.allCases {
        var d = PrefsData()
        #expect(!s.isApplied(to: d, fresh: true))
        s.apply(to: &d, fresh: true)
        #expect(s.isApplied(to: d, fresh: true) && s.isApplied(to: d, fresh: false))
        #expect(d.moduleOrder.filter { !d.disabledModules.contains($0) && !$0.forDevelopers } == s.modules)
        // Every module is still there exactly once, so "…" can offer the rest.
        #expect(d.moduleOrder.count == ModuleID.allCases.count && Set(d.moduleOrder) == Set(ModuleID.allCases))
        #expect(d.profiles.first { $0.id == d.activeProfile }?.slots == s.widgets)
        #expect(d.profiles.count == 2)
    }
}

@Test func tryingSetsOnANewInstallLeavesNoTraces() {
    var d = PrefsData(), direct = PrefsData()
    StarterSet.minimal.apply(to: &d, fresh: true); StarterSet.music.apply(to: &d, fresh: true); StarterSet.work.apply(to: &d, fresh: true)
    StarterSet.work.apply(to: &direct, fresh: true)
    #expect(d.profiles.map(\.slots) == direct.profiles.map(\.slots))
    #expect(d.disabledModules == direct.disabledModules && d.moduleOrder == direct.moduleOrder && d.musicIsland == direct.musicIsland)
}

@Test func choosingASetLaterTouchesOnlyTheProfileInUse() {
    var d = PrefsData()
    d.developerMode = true; d.disabledModules = [.codeHosting]
    d.profiles = [DashProfile(name: "A", icon: "star", slots: [.note]), DashProfile(name: "B", icon: "star", slots: [.quote])]
    d.activeProfile = d.profiles[1].id
    d.accentHex = "#123456"; d.idleIsland = IslandLayout(left: [.clock])
    StarterSet.music.apply(to: &d, fresh: false)
    #expect(d.profiles.map(\.name) == ["A", "B"] && d.profiles[0].slots == [.note] && d.profiles[1].slots == StarterSet.music.widgets)
    #expect(!d.disabledModules.contains(.aiCoding) && d.disabledModules.contains(.codeHosting))
    #expect(d.accentHex == "#123456" && d.idleIsland.left == [.clock])
    d.profiles = []
    StarterSet.work.apply(to: &d, fresh: false)
    #expect(!d.profiles.isEmpty)
}

extension NotchBehaviour {
    @Test(.enabled(if: !NSScreen.screens.isEmpty)) func hiddenModulesOpenFromTheDots() async throws {
        _ = NSApplication.shared
        let p = Prefs.shared, saved = p.d
        p.d = PrefsData()
        StarterSet.minimal.apply(to: &p.d, fresh: true)
        let n = NotchController(screen: NSScreen.screens[0])
        defer { n.destroy(); p.d = saved }
        n.pointer = { NSPoint(x: n.panel.frame.midX, y: n.panel.frame.maxY - 60) }
        n.vm.open(); n.panel.ignoresMouseEvents = false
        try? await Task.sleep(for: .seconds(0.7))
        let f = n.panel.frame
        func click(_ i: Int, of count: Int) throws {
            let x = f.width / 2 + (CGFloat(i) - CGFloat(count - 1) / 2) * 35
            let y = f.height - (max(n.vm.notch.height, 34) + n.vm.module.contentHeight + 4 + NotchVM.tabBar / 2)
            for t in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                n.panel.sendEvent(try #require(NSEvent.mouseEvent(with: t, location: NSPoint(x: x, y: y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: n.panel.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)))
            }
        }
        func until(_ ok: () -> Bool) async -> Bool {
            for _ in 0..<250 { if ok() { return true }; try? await Task.sleep(for: .milliseconds(20)) }
            return false
        }
        // Three icons and the dots; then every module and the way back.
        try click(3, of: 4)
        #expect(await until { n.vm.showingAll })
        try? await Task.sleep(for: .seconds(0.6))
        let all = p.availableModules
        try click(all.count - 1, of: all.count + 1)
        #expect(await until { n.vm.module == all.last })
        // Looking at a module does not add it, and closing folds the list again.
        #expect(p.enabledModules == StarterSet.minimal.modules)
        n.vm.close()
        #expect(!n.vm.showingAll)
        n.vm.open()
        #expect(n.vm.module == .dashboard)
        // A new note from the keyboard opens Notes, although they are not in the bar.
        n.vm.open(.notes)
        #expect(n.vm.module == .notes)
        n.vm.open(.aiCoding)
        #expect(n.vm.module == .dashboard)
    }

    @Test(.enabled(if: !NSScreen.screens.isEmpty)) func welcomeAppliesTheChosenSetAndCloses() async throws {
        _ = NSApplication.shared
        let p = Prefs.shared, saved = p.d
        defer { p.d = saved }
        func open(fresh: Bool, _ done: @escaping () -> Void) -> NSWindow {
            let w = NSWindow(contentRect: NSRect(origin: .zero, size: WelcomeView.size), styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            w.contentView = FlushHostingView(rootView: WelcomeView(fresh: fresh, done: done))
            w.orderFrontRegardless()
            return w
        }
        func click(_ w: NSWindow, _ x: CGFloat, _ y: CGFloat) async throws {
            try? await Task.sleep(for: .milliseconds(400))
            try clickLikeAMouse(w, NSPoint(x: x, y: w.frame.height - y))
            try? await Task.sleep(for: .milliseconds(200))
        }
        let next = (x: WelcomeView.size.width - 60, y: WelcomeView.size.height - 38)

        p.d = PrefsData()
        StarterSet.work.apply(to: &p.d, fresh: true)
        var closed = false
        let first = open(fresh: true) { closed = true }
        #expect(first.frame.size == WelcomeView.size)
        try await click(first, 120, 270) // the first card, Music
        #expect(p.enabledModules == StarterSet.work.modules) // only a preview so far
        try await click(first, next.x, next.y)
        #expect(p.enabledModules == StarterSet.music.modules, "\(lastPressed)")
        try await click(first, next.x, next.y); #expect(!closed)
        try await click(first, next.x, next.y); #expect(closed)
        first.close()

        // Opened again from Settings: going on without a choice changes nothing, and a choice asks first.
        closed = false
        let again = open(fresh: false) { closed = true }
        try await click(again, 520, 270) // the last card, Minimal
        try await click(again, next.x, next.y)
        #expect(again.attachedSheet != nil && p.enabledModules == StarterSet.music.modules)
        again.attachedSheet.map { again.endSheet($0) }
        again.close()
        let keep = open(fresh: false) { closed = true }
        for _ in 0..<3 { try await click(keep, next.x, next.y) }
        #expect(closed && p.enabledModules == StarterSet.music.modules)
        keep.close()
    }

    @Test(.enabled(if: !NSScreen.screens.isEmpty)) func windowComesBackAfterAPermissionQuestion() async throws {
        _ = NSApplication.shared
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.orderFrontRegardless()
        defer { w.close() }
        // Nothing was asked, so nothing moves.
        await AfterAsking.run(w) {}
        try? await Task.sleep(for: .milliseconds(100))
        #expect(w.level == .normal)
        // The user answered a question: above everything for a moment, then an ordinary window again.
        await AfterAsking.run(w) { try? await Task.sleep(for: .milliseconds(600)) }
        try? await Task.sleep(for: .milliseconds(200))
        #expect(w.level == .floating)
        try? await Task.sleep(for: .seconds(1.2))
        #expect(w.level == .normal && w.isVisible)
    }
}

/// The last system button that was pressed, to explain a failure on a system that is not at hand.
@MainActor private var lastPressed = "no system button"

/// On macOS 15 and older a pressed system button waits for more events until it is let go, which never comes in a test.
/// Handing it one through the app's queue, or `performClick`, is no way out: both end the whole test process. So only
/// the action of such a button is called.
@MainActor func clickLikeAMouse(_ w: NSWindow, _ at: NSPoint) throws {
    if let b = w.contentView?.superview?.hitTest(at) as? NSControl {
        let sent = b.sendAction(b.action, to: b.target)
        lastPressed = "\(type(of: b)), action \(b.action.map(NSStringFromSelector) ?? "none"), target \(b.target.map { "\(type(of: $0))" } ?? "none"), enabled \(b.isEnabled), sent \(sent)"
        return
    }
    for t in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
        w.sendEvent(try #require(NSEvent.mouseEvent(with: t, location: at, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)))
    }
}
