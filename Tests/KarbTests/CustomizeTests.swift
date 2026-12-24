import AppKit
import Testing
@testable import Karb

extension NotchBehaviour {
    @Test(.enabled(if: !NSScreen.screens.isEmpty)) func customizingEndsWithOneClickElsewhereAndMenusFreezeTheNotch() async throws {
        _ = NSApplication.shared
        let p = Prefs.shared, saved = p.d
        p.d = PrefsData(); LayoutHistory.shared.clear()
        let n = NotchController(screen: NSScreen.screens[0])
        defer { n.destroy(); p.d = saved; NotchController.menuOpen = false }
        let f = n.panel.frame, inside = NSPoint(x: f.midX, y: f.maxY - 60), away = NSPoint(x: f.midX, y: f.minY - 200)
        var at = inside
        n.pointer = { at }
        func watch(_ s: Double) async { for _ in 0..<Int(s / 0.1) { n.mouseMoved(at); try? await Task.sleep(for: .milliseconds(100)) } }

        // Moving away keeps it open, a click there closes it.
        n.vm.open(.dashboard); n.vm.arranging = true
        await watch(0.3); at = away; await watch(1)
        #expect(n.vm.mode == .open && n.vm.arranging)
        n.clickedOutside(inside)
        #expect(n.vm.mode == .open && n.vm.arranging)
        n.clickedOutside(away)
        #expect(n.vm.mode == .closed && !n.vm.arranging)

        // Pinned, it only stops customizing.
        n.vm.open(.dashboard); n.vm.arranging = true; n.vm.pinned = true
        n.clickedOutside(away)
        #expect(n.vm.mode == .open && !n.vm.arranging)

        // Esc goes back one step at a time and keeps the pin until it closes the notch.
        n.vm.arranging = true; n.vm.pick(.app)
        n.escape(); #expect(n.vm.picking == nil && n.vm.arranging && n.vm.pinned)
        n.escape(); #expect(n.vm.mode == .open && !n.vm.arranging && n.vm.pinned)
        n.escape(); #expect(n.vm.mode == .closed && !n.vm.pinned)
        n.vm.open(.dashboard)

        // With a menu open nothing about the notch changes; without one it closes as usual.
        at = inside; await watch(0.3)
        #expect(n.vm.hovering)
        NotchController.menuOpen = true
        at = away; await watch(1)
        #expect(n.vm.hovering && n.vm.mode == .open)
        NotchController.menuOpen = false
        await watch(1)
        #expect(!n.vm.hovering && n.vm.mode == .closed)
    }
}
