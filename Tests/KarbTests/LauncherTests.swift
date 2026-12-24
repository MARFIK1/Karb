import AppKit
import Testing
@testable import Karb

extension NotchBehaviour {
    @Test func appsCanBeChosenAndTakenBack() {
        let p = Prefs.shared, h = LayoutHistory.shared, saved = p.d
        defer { p.d = saved; h.clear() }
        p.d = PrefsData(); h.clear()
        let basics = Launcher.basics
        #expect(basics.count == Launcher.most && Set(basics).count == basics.count)
        #expect(basics.allSatisfy { FileManager.default.fileExists(atPath: $0) } && FileManager.default.fileExists(atPath: Launcher.screenshot))
        #expect(basics.allSatisfy { !Launcher.name($0).isEmpty && !Launcher.name($0).hasSuffix(".app") })

        Launcher.remove(basics[2])
        #expect(Launcher.items == basics.filter { $0 != basics[2] })
        Launcher.add([basics[2], basics[0]]) // the second one is there already
        #expect(Launcher.items.count == basics.count && Launcher.items.last == basics[2])
        h.undo(); h.undo()
        #expect(p.d.launcherItems.isEmpty && Launcher.items == basics)

        p.d.launcherItems = [basics[0]]; h.clear()
        Launcher.remove(basics[0]); Launcher.add([basics[0]])
        #expect(Launcher.items == [basics[0]] && h.steps.isEmpty)
        let all = Launcher.installed()
        #expect(all.contains("/System/Applications/Mail.app") && Set(all).count == all.count)
    }

    @Test(.enabled(if: !NSScreen.screens.isEmpty)) func clickingAnAppWhileCustomizingRemovesIt() async throws {
        _ = NSApplication.shared
        let p = Prefs.shared, h = LayoutHistory.shared, saved = p.d
        p.d = PrefsData(); h.clear()
        StarterSet.work.apply(to: &p.d, fresh: true)
        let n = NotchController(screen: NSScreen.screens[0])
        defer { n.destroy(); p.d = saved; h.clear() }
        n.pointer = { NSPoint(x: n.panel.frame.midX, y: n.panel.frame.maxY - 60) }
        n.vm.open(.dashboard); n.vm.arranging = true; n.panel.ignoresMouseEvents = false
        try? await Task.sleep(for: .seconds(0.7))
        let f = n.panel.frame, w = n.vm.size.width, step = (w - 32 + 10) / 3, all = Launcher.items
        // The first icon of the middle card, under its row of tools.
        let at = NSPoint(x: (f.width - w) / 2 + 16 + step + 11 + (step - 10 - 22 - 12) / 8, y: f.height - (max(n.vm.notch.height, 34) + 6 + 11 + 18 + 7 + 16))
        for t in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            n.panel.sendEvent(try #require(NSEvent.mouseEvent(with: t, location: at, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: n.panel.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)))
        }
        try? await Task.sleep(for: .milliseconds(400))
        #expect(Launcher.items == Array(all.dropFirst()) && p.currentProfile.slots == StarterSet.work.widgets)
    }

    @Test func appsMakeRoomInTwoRows() {
        let step = CGSize(width: 50, height: 48)
        #expect(GridDrag(from: 0, by: CGSize(width: 104, height: 3)).target(8, step) == 2)
        #expect(GridDrag(from: 0, by: CGSize(width: 0, height: 50)).target(8, step) == 4)
        #expect(GridDrag(from: 7, by: CGSize(width: -900, height: -900)).target(8, step) == 0)
        // Dropped on the free place after the last one.
        #expect(GridDrag(from: 0, by: CGSize(width: 150, height: 48)).target(6, step) == 5)
        let d = GridDrag(from: 0, by: CGSize(width: 0, height: 48))
        #expect(d.offset(4, 8, step) == CGSize(width: 150, height: -48) && d.offset(1, 8, step) == CGSize(width: -50, height: 0) && d.offset(5, 8, step) == .zero)
    }

    @Test(.enabled(if: !NSScreen.screens.isEmpty)) func draggingAnAppMovesTheAppAndTheTopRowMovesTheWidget() async throws {
        _ = NSApplication.shared
        let p = Prefs.shared, h = LayoutHistory.shared, saved = p.d
        p.d = PrefsData(); h.clear()
        StarterSet.work.apply(to: &p.d, fresh: true)
        let n = NotchController(screen: NSScreen.screens[0])
        defer { n.destroy(); p.d = saved; h.clear() }
        n.pointer = { NSPoint(x: n.panel.frame.midX, y: n.panel.frame.maxY - 60) }
        n.vm.open(.dashboard); n.vm.arranging = true; n.panel.ignoresMouseEvents = false
        try? await Task.sleep(for: .seconds(0.7))
        let f = n.panel.frame, w = n.vm.size.width, step = (w - 32 + 10) / 3, app = (step - 10 - 22 + 4) / 4, all = Launcher.items
        let left = (f.width - w) / 2 + 16 + step + 11, top = f.height - max(n.vm.notch.height, 34) - 6 - 11
        func drag(_ from: NSPoint, _ to: NSPoint) async throws {
            func send(_ t: NSEvent.EventType, _ at: NSPoint) throws {
                n.panel.sendEvent(try #require(NSEvent.mouseEvent(with: t, location: at, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: n.panel.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)))
            }
            try send(.leftMouseDown, from)
            for k in 1...8 { try send(.leftMouseDragged, NSPoint(x: from.x + (to.x - from.x) * CGFloat(k) / 8, y: from.y + (to.y - from.y) * CGFloat(k) / 8)); try? await Task.sleep(for: .milliseconds(25)) }
            try send(.leftMouseUp, to)
            try? await Task.sleep(for: .milliseconds(400))
        }
        let first = NSPoint(x: left + (app - 4) / 2, y: top - 18 - 7 - 16)
        try await drag(first, NSPoint(x: first.x + app * 2, y: first.y - 48)) // to the third place in the second row
        #expect(Launcher.items == Array(all[1...6]) + [all[0], all[7]] && p.currentProfile.slots == StarterSet.work.widgets && h.steps.count == 1)

        let row = NSPoint(x: left + 6, y: top - 9)
        try await drag(row, NSPoint(x: row.x + step, y: row.y))
        #expect(p.currentProfile.slots == [.media, .toggles, .launcher] && h.steps.count == 2)
        h.undo(); h.undo()
        #expect(Launcher.items == all && p.currentProfile.slots == StarterSet.work.widgets)
    }
}
