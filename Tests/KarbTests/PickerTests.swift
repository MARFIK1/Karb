import AppKit
import SwiftUI
import Testing
@testable import Karb

extension NotchBehaviour {
    @Test func everyPointOfTheWidgetListBelongsToOneWidget() {
        let size = CGSize(width: 748, height: 130), w = size.width / 5, h = size.height / 3
        for (i, _) in WidgetPicker.all.enumerated() {
            let x = CGFloat(i % 5) * w, y = CGFloat(i / 5) * h
            for p in [CGPoint(x: x + 0.1, y: y + 0.1), CGPoint(x: x + w / 2, y: y + h / 2), CGPoint(x: x + w - 0.1, y: y + h - 0.1)] { #expect(WidgetPicker.index(at: p, in: size) == i) }
        }
        #expect(WidgetPicker.index(at: CGPoint(x: -1, y: 5), in: size) == nil)
        #expect(WidgetPicker.index(at: CGPoint(x: 5, y: 131), in: size) == nil)
    }

    @Test(.enabled(if: !NSScreen.screens.isEmpty)) func theWidgetListAddsChangesAndCancels() async throws {
        _ = NSApplication.shared
        let p = Prefs.shared, saved = p.d
        p.d = PrefsData(); StarterSet.work.apply(to: &p.d, fresh: true); LayoutHistory.shared.clear()
        let n = NotchController(screen: NSScreen.screens[0]), f = n.panel.frame, vm = n.vm
        defer { n.destroy(); p.d = saved; LayoutHistory.shared.clear() }
        n.pointer = { NSPoint(x: f.midX, y: f.maxY - 60) }
        vm.open(.dashboard); n.panel.ignoresMouseEvents = false; vm.arranging = true
        let before = p.currentProfile.slots, size = vm.size
        func click(_ x: CGFloat, _ y: CGFloat) async throws {
            try await Task.sleep(for: .milliseconds(700))
            let at = NSPoint(x: (f.width - vm.size.width) / 2 + x, y: f.height - y)
            for t in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                n.panel.sendEvent(try #require(NSEvent.mouseEvent(with: t, location: at, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: n.panel.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)))
            }
            try await Task.sleep(for: .milliseconds(100))
        }
        let top = max(vm.notch.height, 34) + 6, step = (size.width - 22) / 3

        // The plus in the top row of the Apps widget, then the second tile of the first row.
        try await click(16 + step * 2 - 10 - 11 - 12, top + 11 + 9)
        #expect(vm.picking == .widget(WidgetPick(slot: 1, adding: true)) && vm.size == size)
        try await click(16 + (size.width - 32) * 0.3, top + 20)
        #expect(vm.picking == nil && vm.arranging && p.currentProfile.slots == [before[0], before[1], .weather, before[2]])
        LayoutHistory.shared.undo()
        #expect(p.currentProfile.slots == before)

        // Another widget in its place. A slot that is gone by then changes nothing else.
        WidgetPick(slot: 2, adding: false).apply(.health)
        #expect(p.currentProfile.slots == [before[0], before[1], .health])
        WidgetPick(slot: 9, adding: false).apply(.quote)
        #expect(p.currentProfile.slots == [before[0], before[1], .health])

        // Going elsewhere puts the list away, and stepping back keeps customizing.
        vm.picking = .widget(WidgetPick(slot: 0, adding: true)); vm.stopPicking(); #expect(vm.picking == nil && vm.arranging)
        vm.picking = .widget(WidgetPick(slot: 0, adding: true)); vm.select(.media); #expect(vm.picking == nil)
        vm.picking = .widget(WidgetPick(slot: 0, adding: true)); vm.arranging = false; #expect(vm.picking == nil)
        vm.arranging = true; vm.picking = .widget(WidgetPick(slot: 0, adding: true)); vm.close(); #expect(vm.picking == nil && !vm.arranging)
    }

    @Test func everyPointOfTheAppListBelongsToTheRightAppAlsoWhenScrolled() {
        func at(_ x: CGFloat, _ y: CGFloat, _ scrolled: CGFloat = 0) -> Int? { AppPicker.index(at: CGPoint(x: x, y: y), scrolled: scrolled, width: 800, count: 20) }
        #expect(at(0, 0) == 0 && at(799, 49) == 7 && at(0, 50) == 8 && at(350, 120) == 19)
        #expect(at(450, 120) == nil && at(800, 10) == nil && at(-1, 10) == nil)
        #expect(at(0, 10, 45) == 8 && at(0, 0, -20) == nil)
    }

    @Test(.enabled(if: !NSScreen.screens.isEmpty)) func anAppIsFoundByTypingAndAddedWithReturn() async throws {
        _ = NSApplication.shared
        let p = Prefs.shared, saved = p.d, mail = "/System/Applications/Mail.app", notes = "/System/Applications/Notes.app"
        p.d = PrefsData(); StarterSet.work.apply(to: &p.d, fresh: true); p.d.launcherItems = [mail]; LayoutHistory.shared.clear()
        let n = NotchController(screen: NSScreen.screens[0]), f = n.panel.frame, vm = n.vm
        defer { n.destroy(); p.d = saved; LayoutHistory.shared.clear() }
        n.pointer = { NSPoint(x: f.midX, y: f.maxY - 60) }
        vm.open(.dashboard); n.panel.ignoresMouseEvents = false; vm.arranging = true
        let size = vm.size
        vm.pick(.app)
        n.panel.makeKey()
        try await Task.sleep(for: .milliseconds(700))
        #expect(vm.size == size && vm.search.found.contains(notes) && !vm.search.found.contains(mail))
        let field = try #require(n.panel.firstResponder as? NSTextView)
        field.insertText(" NOTES", replacementRange: field.selectedRange())
        try await Task.sleep(for: .milliseconds(200))
        #expect(vm.search.found.first == notes)
        field.insertNewline(nil)
        try await Task.sleep(for: .milliseconds(200))
        #expect(p.d.launcherItems == [mail, notes] && vm.picking == nil && vm.arranging && vm.search.text.isEmpty)
        LayoutHistory.shared.undo()
        #expect(p.d.launcherItems == [mail])

        // Names that start with the text come before those that only contain it.
        let u = "/System/Applications/Utilities/"
        vm.search.apps = [u + "Digital Color Meter.app", u + "System Information.app", "/System/Applications/TextEdit.app"]
        let (color, info, edit) = (vm.search.apps[0], vm.search.apps[1], vm.search.apps[2])
        if Launcher.name(edit) == "TextEdit", Launcher.name(info) == "System Information" {
            vm.search.text = "te"; #expect(vm.search.found == [edit, color, info])
            vm.search.text = "inf"; #expect(vm.search.found == [info])
            vm.search.text = "METER"; #expect(vm.search.found == [color])
        }

        // Something that no app is called finds nothing, and Return then changes nothing.
        vm.pick(.app); vm.search.load(); vm.search.text = "qqqzzz"
        #expect(vm.search.found.isEmpty)
        vm.stopPicking()
        #expect(vm.search.text.isEmpty)
    }
}
