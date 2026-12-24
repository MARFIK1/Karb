import AppKit
import Testing
@testable import Karb

extension NotchBehaviour {
    /// Screen Time is taller than Health. Its smaller neighbour must not pull the bar from under the pointer.
    @Test(.enabled(if: !NSScreen.screens.isEmpty)) func goingToALowerModuleKeepsTheNotchOpen() async throws {
        _ = NSApplication.shared
        let p = Prefs.shared, saved = p.d
        p.d = PrefsData(); LayoutHistory.shared.clear()
        let n = NotchController(screen: NSScreen.screens[0])
        defer { n.destroy(); p.d = saved; LayoutHistory.shared.clear() }
        let f = n.panel.frame, tabs = p.enabledModules
        func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
        func tab(_ m: ModuleID) -> NSPoint {
            NSPoint(x: f.width / 2 + (CGFloat(tabs.firstIndex(of: m)!) - CGFloat(tabs.count - 1) / 2) * 35, y: f.height - (max(n.vm.notch.height, 34) + n.vm.contentHeight + 4 + NotchVM.tabBar / 2))
        }
        var at = NSPoint.zero
        n.pointer = { at }
        // Karb looks at the pointer all the time while the notch is open.
        func watch(_ s: Double) async { for _ in 0..<Int(s / 0.1) { n.mouseMoved(at); await wait(0.1) } }

        n.vm.open(.screenTime)
        let x = tab(.health)
        at = NSPoint(x: f.minX + x.x, y: f.minY + x.y)
        await watch(0.7)
        let tall = n.vm.size.height
        for t in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            n.panel.sendEvent(try #require(NSEvent.mouseEvent(with: t, location: x, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: n.panel.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)))
        }
        await watch(1.2)
        #expect(n.vm.module == .health && n.vm.mode == .open && n.vm.size.height == tall)
        // The next icon is still where the pointer is.
        #expect(tab(.health) == x)

        // Taking a change back removes the notice under the pointer, which must not close the notch either.
        p.setModule(.weather, on: false)
        await watch(0.5)
        at.y = f.maxY - n.vm.size.height + 10
        LayoutHistory.shared.undo()
        await watch(1)
        #expect(n.vm.mode == .open)

        // Pinned and left alone it takes its natural size again.
        n.vm.pinned = true
        at = NSPoint(x: f.midX, y: f.minY - 200)
        await watch(0.4)
        #expect(n.vm.mode == .open && n.vm.contentHeight == ModuleID.health.contentHeight && n.vm.noticeHeight == 0)
        // Leaving still closes it, and it opens small the next time.
        n.vm.pinned = false
        await watch(1)
        #expect(n.vm.mode == .closed)
        n.vm.open(.health)
        #expect(n.vm.contentHeight == ModuleID.health.contentHeight)
    }
}
