import AppKit
import Testing
@testable import Karb

@MainActor @Test(.enabled(if: !NSScreen.screens.isEmpty)) func largerTextFitsEveryMac() {
    let p = Prefs.shared, saved = p.d
    defer { p.d = saved }
    // 13-inch Air and Pro, 14, 15 and 16 inches, and a screen without a camera housing.
    for (w, housing) in [(1470.0, CGSize(width: 179, height: 32)), (1440, CGSize(width: 190, height: 24)), (1512, CGSize(width: 185, height: 32)), (1710, CGSize(width: 185, height: 32)), (1728, CGSize(width: 185, height: 32)), (1280, CGSize(width: 190, height: 24))] {
        for t in TextSize.allCases {
            p.d.textSize = t
            let vm = NotchVM(screen: NSScreen.screens[0], width: w, notch: housing)
            #expect(abs(vm.notch.width * vm.scale - housing.width) < 0.01 && abs(vm.notch.height * vm.scale - housing.height) < 0.01)
            for m in [NotchVM.Mode.closed, .open, .drop, .snap] {
                vm.mode = m
                #expect(vm.realSize.width <= w - 40 && vm.realSize.width >= housing.width && vm.realSize.height >= housing.height - 0.01, "\(w) \(t) \(m)")
            }
            vm.mode = .open
            for m in ModuleID.allCases { vm.module = m; #expect(vm.realSize.height <= NotchVM.panelSize.height * vm.scale) }
            for l in [IslandLayout.large, .slim, .small] { #expect(l.size(notch: vm.notch, screen: vm.screenWidth).width * vm.scale <= max(w * IslandFit.share, housing.width + 2 * IslandLayout.coverSide * vm.scale) + 1) }
        }
    }
}

@MainActor @Test func greyTextGetsLighterWithSize() {
    let p = Prefs.shared, saved = p.d
    defer { p.d = saved }
    let seen = TextSize.allCases.map { t in p.d.textSize = t; return Double(NSColor(.soft(0.55)).alphaComponent) }
    #expect(abs(seen[0] - 0.55) < 0.01 && seen[1] > 0.7 && seen[2] > seen[1] && seen[2] < 0.9)
}

extension NotchBehaviour {
    /// The same clicks as with normal text, at the places where the enlarged buttons are.
    @MainActor @Test(.enabled(if: !NSScreen.screens.isEmpty)) func enlargedIslandTakesClicksWhereItIsDrawn() async throws {
        let p = Prefs.shared, prefs = p.d, s = TodoStore.shared, saved = s.items
        StarterSet.work.apply(to: &p.d, fresh: true); LayoutHistory.shared.clear()
        p.d.textSize = .extraLarge
        s.items = [TodoItem(title: "One")]
        let screen = NSScreen.screens[0], n = NotchController(screen: screen), f = n.panel.frame, vm = n.vm, k = vm.scale
        defer { n.destroy(); s.items = saved; p.d = prefs; LayoutHistory.shared.clear() }
        #expect(k == 1.3 && f.maxY == screen.frame.maxY && abs(n.panel.backingScaleFactor - screen.backingScaleFactor * k) < 0.01)
        n.pointer = { NSPoint(x: f.midX, y: f.maxY - 60) }
        vm.open(.todo)
        try await Task.sleep(for: .milliseconds(700))
        // The mouse counts for the whole enlarged shape and not beyond it.
        let real = vm.realSize
        n.mouseMoved(NSPoint(x: f.midX - real.width / 2 + 5, y: f.maxY - real.height + 5)); #expect(vm.hovering && !n.panel.ignoresMouseEvents)
        n.mouseMoved(NSPoint(x: f.midX - real.width / 2 - 5, y: f.maxY - 60)); #expect(!vm.hovering && n.panel.ignoresMouseEvents)
        n.mouseMoved(NSPoint(x: f.midX, y: f.maxY - 60))
        let e = try #require(TaskEdit.latest)
        func click(_ x: CGFloat, _ fromTop: CGFloat) async throws {
            for t in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                n.panel.sendEvent(try #require(NSEvent.mouseEvent(with: t, location: NSPoint(x: f.width / 2 + x * k, y: f.height - fromTop * k), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: n.panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)))
            }
            try await Task.sleep(for: .milliseconds(400))
        }
        let right = vm.size.width / 2 - 16 - 6, row = max(vm.notch.height, 34) + 6 + 28 + 8 + 12
        try await click(right - 11 - 48, row)
        #expect(e.editing == s.items[0].id)
        let field = try #require(n.panel.firstResponder as? NSTextView)
        field.insertText("Typed", replacementRange: NSRange(location: 0, length: field.string.utf16.count))
        n.escape()
        try await Task.sleep(for: .milliseconds(200))
        try await click(right - 11, row)
        #expect(s.active.isEmpty && e.deleted?.title == "One")
        // Dragging is measured in the same coordinates as the island.
        let edge = min(NotchVM.panelSize.width, screen.frame.width / k) / 2 + vm.size.width / 2
        #expect(vm.reaches(CGPoint(x: edge - 5, y: 50)) && !vm.reaches(CGPoint(x: edge + 60, y: 50)))
    }
}
