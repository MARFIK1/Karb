import AppKit
import Foundation
import Testing
@testable import Karb

@MainActor private func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
/// Waits as long as needed instead of a fixed time, which a busy machine can exceed.
@MainActor private func until(_ ok: () -> Bool) async -> Bool {
    for _ in 0..<250 { if ok() { return true }; await wait(0.02) }
    return false
}

@MainActor @Suite(.serialized) struct NotchBehaviour {
    init() { NotchController.pressed = { false } }

    @Test(.enabled(if: !NSScreen.screens.isEmpty)) func hoverOpensClicksSwitchAndLeavingCloses() async throws {
        _ = NSApplication.shared
        let n = NotchController(screen: NSScreen.screens[0])
        defer { n.destroy() }
        let f = n.panel.frame, notch = NSPoint(x: f.midX, y: f.maxY - 5), away = NSPoint(x: f.midX, y: f.minY - 200)
        var at = away
        n.pointer = { at }
        #expect(n.panel.ignoresMouseEvents)
        #expect(n.panel.allowsToolTipsWhenApplicationIsInactive)

        // A quick pass over the notch must not open it.
        at = notch; n.mouseMoved(at); at = away; n.mouseMoved(at); await wait(0.4)
        #expect(n.vm.mode == .closed)

        at = notch; n.mouseMoved(at)
        #expect(await until { n.vm.mode == .open })
        await wait(0.6)
        #expect(!n.panel.ignoresMouseEvents)

        // Click the third tab like a real mouse would.
        let tabs = Prefs.shared.enabledModules, i = 2
        let x = f.width / 2 + (CGFloat(i) - CGFloat(tabs.count - 1) / 2) * 35
        let y = f.height - (max(n.vm.notch.height, 34) + n.vm.module.contentHeight + 4 + NotchVM.tabBar / 2)
        for t in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let e = try #require(NSEvent.mouseEvent(with: t, location: NSPoint(x: x, y: y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: n.panel.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
            n.panel.sendEvent(e)
            await wait(0.05)
        }
        #expect(await until { n.vm.module == tabs[i] })

        n.vm.pinned = true
        at = away; n.mouseMoved(at); await wait(0.6)
        #expect(n.vm.mode == .open)
        n.vm.pinned = false
        // Karb looks at the pointer all the time while open; a real button held down only delays closing.
        #expect(await until { n.mouseMoved(at); return n.vm.mode == .closed && n.panel.ignoresMouseEvents })
    }

    @Test(.enabled(if: !NSScreen.screens.isEmpty)) func draggingRearrangesIconsAndWidgetsOnlyWhileCustomizing() async throws {
        _ = NSApplication.shared
        let saved = Prefs.shared.d
        let n = NotchController(screen: NSScreen.screens[0])
        defer { n.destroy(); Prefs.shared.d = saved }
        n.pointer = { NSPoint(x: n.panel.frame.midX, y: n.panel.frame.maxY - 60) }
        n.vm.module = .dashboard; n.vm.open(); n.panel.ignoresMouseEvents = false; await wait(0.7)
        let f = n.panel.frame, tabs = Prefs.shared.enabledModules, slots = Prefs.shared.currentProfile.slots

        func drag(_ from: NSPoint, by dx: CGFloat) async throws {
            func send(_ t: NSEvent.EventType, _ x: CGFloat) throws {
                n.panel.sendEvent(try #require(NSEvent.mouseEvent(with: t, location: NSPoint(x: from.x + x, y: from.y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: n.panel.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)))
            }
            try send(.leftMouseDown, 0); await wait(0.03)
            for i in 1...8 { try send(.leftMouseDragged, dx * CGFloat(i) / 8); await wait(0.02) }
            try send(.leftMouseUp, dx); await wait(0.2)
        }
        let top = max(n.vm.notch.height, 34), bar = f.height - (top + n.vm.module.contentHeight + 4 + NotchVM.tabBar / 2)
        let firstTab = NSPoint(x: f.width / 2 - CGFloat(tabs.count - 1) / 2 * 35, y: bar)
        let width = n.vm.size.width
        let firstWidget = NSPoint(x: (f.width - width) / 2 + 40, y: f.height - top - 24)

        try await drag(firstTab, by: 72); try await drag(firstWidget, by: width / 2)
        #expect(Prefs.shared.enabledModules == tabs)
        #expect(Prefs.shared.currentProfile.slots == slots)

        n.vm.module = .dashboard; n.vm.arranging = true; await wait(0.4)
        try await drag(firstTab, by: 72)
        #expect(await until { Prefs.shared.enabledModules.prefix(3) == [tabs[1], tabs[2], tabs[0]] })
        try await drag(firstWidget, by: width / 2)
        #expect(await until { Prefs.shared.currentProfile.slots == [slots[1], slots[2], slots[0], slots[3]] })

        // Letting go of a dragged icon must not open its module, but a plain click still does.
        n.vm.module = .dashboard; await wait(0.3)
        try await drag(firstTab, by: 36)
        #expect(await until { Prefs.shared.enabledModules.prefix(3) == [tabs[2], tabs[1], tabs[0]] })
        #expect(n.vm.module == .dashboard)
        try await drag(firstTab, by: 0)
        #expect(await until { n.vm.module == tabs[2] })
        n.vm.module = .dashboard; await wait(0.3)

        // Leaving with the mouse must not close it halfway through.
        n.pointer = { NSPoint(x: f.midX, y: f.minY - 200) }
        n.mouseMoved(n.pointer()); await wait(0.6)
        #expect(n.vm.mode == .open)
    }

    @Test(.enabled(if: !NSScreen.screens.isEmpty)) func windowDragShowsLayoutsAndHitsTheRightOne() async throws {
        let n = NotchController(screen: NSScreen.screens[0])
        defer { n.destroy() }
        n.windowDrag(NSPoint(x: n.panel.frame.midX, y: n.panel.frame.maxY - 20))
        #expect(n.vm.mode == .snap)
        #expect(await until { n.vm.snapFrames.count == Prefs.shared.d.snapLayouts.count })
        await wait(0.6)
        let r = try #require(n.vm.snapFrames[.rightHalf])
        n.windowDrag(NSPoint(x: n.panel.frame.minX + r.midX, y: n.panel.frame.maxY - r.midY))
        #expect(n.vm.snapHover == .rightHalf)
        n.windowDrag(NSPoint(x: n.panel.frame.midX, y: n.panel.frame.minY - 300))
        #expect(n.vm.mode == .closed)
    }
}

@MainActor @Test func dropActionsMoveZipAndUnzipWithoutLosingFiles() async throws {
    let fm = FileManager.default, d = fm.temporaryDirectory.appendingPathComponent("karb drop \(UUID().uuidString)"), to = d.appendingPathComponent("to")
    try fm.createDirectory(at: to, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: d) }
    let a = d.appendingPathComponent("-a b.txt"), b = d.appendingPathComponent("b.txt")
    try Data("one".utf8).write(to: a); try Data("two".utf8).write(to: b)
    try Data("existing".utf8).write(to: to.appendingPathComponent("b.txt"))

    _ = try await DropRunner.perform(DropTile(action: .zip), [a, b])
    let zip = try #require(try fm.contentsOfDirectory(at: d, includingPropertiesForKeys: nil).first { $0.pathExtension == "zip" })
    _ = try await DropRunner.perform(DropTile(action: .unzip), [zip])
    #expect(try String(contentsOf: zip.deletingPathExtension().appendingPathComponent("-a b.txt"), encoding: .utf8) == "one")

    _ = try await DropRunner.perform(DropTile(action: .moveTo, folder: to), [b])
    #expect(try String(contentsOf: to.appendingPathComponent("b.txt"), encoding: .utf8) == "existing")
    #expect(try String(contentsOf: to.appendingPathComponent("b 2.txt"), encoding: .utf8) == "two")
    #expect(!fm.fileExists(atPath: b.path) && fm.fileExists(atPath: a.path))
}

@MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["KARB_DATA_DIR"] != nil)) func tasksSurviveTrashAndReload() {
    let s = TodoStore.shared
    s.start()
    s.add("  Buy milk "); s.add("   ")
    #expect(s.active.map(\.title) == ["Buy milk"])
    s.remove(s.active[0])
    #expect(s.active.isEmpty && s.trash.count == 1)
    s.restore(s.trash[0]); s.toggle(s.active[0])
    s.items = []
    s.start()
    #expect(s.active.first?.done == true)
}

@Test func sessionScanIsQuick() {
    let t = Date.now
    _ = AISessions.scan()
    #expect(Date.now.timeIntervalSince(t) < 3)
}
