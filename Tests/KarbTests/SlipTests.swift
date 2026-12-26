import AppKit
import SwiftUI
import Testing
@testable import Karb

/// The pointer slips off the open notch easily, and that must not cost anybody what they had begun.
extension NotchBehaviour {
    @Test(.enabled(if: !NSScreen.screens.isEmpty)) func aSlipKeepsThePlaceForAWhile() {
        let p = Prefs.shared, saved = p.d
        p.d = PrefsData()
        defer { p.d = saved; Unfinished.shared.closes(slipped: false, .distantPast); Unfinished.shared.opens() }
        let vm = NotchVM(screen: NSScreen.screens[0], width: 1512, notch: CGSize(width: 185, height: 32)), t = Date.now
        vm.open(); #expect(vm.module == .dashboard)
        vm.select(.calendar); vm.showingAll = true
        vm.slip(now: t); #expect(vm.mode == .closed && !vm.showingAll)
        vm.open(now: t.addingTimeInterval(5)); #expect(vm.module == .calendar && vm.showingAll)
        // Too long ago, or closed on purpose: from the start.
        vm.slip(now: t); vm.open(now: t.addingTimeInterval(31)); #expect(vm.module == .dashboard && !vm.showingAll)
        vm.select(.calendar); vm.close(); vm.open(); #expect(vm.module == .dashboard)
        // Asked for by name.
        vm.select(.calendar); vm.slip(now: t); vm.open(.notes, now: t); #expect(vm.module == .notes)
        vm.close(); vm.open(); #expect(vm.module == .dashboard)

        // The question about the timer, half answered.
        vm.ask(.timer, seconds: 30); vm.timing.sleeps = true; vm.ask(.minutes, seconds: 30); vm.timing.minutes = 23
        vm.slip(now: t); #expect(vm.asking == nil)
        vm.open(now: t.addingTimeInterval(5))
        #expect(vm.asking == .minutes && vm.timing.minutes == 23 && vm.timing.sleeps && vm.noticeHeight == NotchVM.noticeBar)
        // Taken back and asked again, nothing is left of it. A Mac that goes to sleep must have been told so this time.
        vm.ask(nil); vm.ask(.timer); #expect(!vm.timing.sleeps && vm.timing.minutes == p.d.timerMinutes)
        vm.ask(nil); vm.close()
    }

    @Test func textStaysLongerThanThePlace() {
        let u = Unfinished(), t = Date.now
        func fill() { u["day", .place] = 1; u["task", .text] = "Milk" }
        fill(); u.closes(slipped: true, t); u.opens(t.addingTimeInterval(29))
        #expect(u["day", .place] as? Int == 1 && u["task", .text] as? String == "Milk")
        u.closes(slipped: true, t); u.opens(t.addingTimeInterval(31))
        #expect(u["day", .place] == nil && u["task", .text] as? String == "Milk")
        fill(); u.closes(slipped: false, t); #expect(u["day", .place] == nil && u["task", .text] as? String == "Milk") // Esc
        u.opens(t.addingTimeInterval(601)); #expect(u["task", .text] == nil)
    }

    /// With the pointer itself: a half typed task and the place in a long list are still there.
    @Test(.enabled(if: !NSScreen.screens.isEmpty)) func thePointerSlipsOffAndComesBack() async throws {
        _ = NSApplication.shared
        let s = TodoStore.shared, saved = s.items, p = Prefs.shared, prefs = p.d
        p.d = PrefsData(); p.d.hoverDelay = 0.05; p.d.closeDelay = 0.05
        s.items = (0..<40).map { TodoItem(title: "Task \($0)") }
        let n = NotchController(screen: NSScreen.screens[0]), f = n.panel.frame, vm = n.vm
        var at = NSPoint(x: f.midX, y: f.maxY - 5)
        n.pointer = { at }
        defer { n.destroy(); s.items = saved; p.d = prefs; Unfinished.shared.closes(slipped: false, .distantPast); Unfinished.shared.opens() }
        func go(_ to: NSPoint, until mode: NotchVM.Mode) async throws {
            at = to
            for _ in 0..<150 where vm.mode != mode { n.mouseMoved(at); try await Task.sleep(for: .milliseconds(20)) }
            #expect(vm.mode == mode)
            try await Task.sleep(for: .milliseconds(mode == .open ? 1000 : 400))
        }
        func all<T: NSView>(_ v: NSView?, _ kind: T.Type) -> [T] { guard let v else { return [] }; return (v as? T).map { [$0] } ?? v.subviews.flatMap { all($0, kind) } }
        let on = NSPoint(x: f.midX, y: f.maxY - 5), off = NSPoint(x: f.midX, y: f.minY - 200)
        try await go(on, until: .open)
        vm.select(.todo)
        try await Task.sleep(for: .milliseconds(500))
        let field = try #require(all(n.panel.contentView, NSTextField.self).first { $0.isEditable })
        n.panel.makeFirstResponder(field)
        try #require(field.currentEditor() as? NSTextView).insertText("Buy mi", replacementRange: NSRange(location: 0, length: 0))
        let list = try #require(all(n.panel.contentView, NSScrollView.self).first { ($0.documentView?.frame.height ?? 0) > $0.contentView.bounds.height + 300 })
        list.contentView.scroll(to: NSPoint(x: 0, y: 260)); list.reflectScrolledClipView(list.contentView)
        try await Task.sleep(for: .milliseconds(100))
        n.panel.makeFirstResponder(nil)
        try await go(off, until: .closed)
        try await go(on, until: .open)
        #expect(vm.module == .todo)
        #expect(all(n.panel.contentView, NSTextField.self).contains { $0.stringValue == "Buy mi" })
        let again = try #require(all(n.panel.contentView, NSScrollView.self).first { ($0.documentView?.frame.height ?? 0) > $0.contentView.bounds.height + 300 })
        #expect(again !== list && abs(again.contentView.bounds.minY - 260) < 1)

        // Closed with Esc, the notch begins at its start, but the words are not lost.
        n.escape(); #expect(vm.mode == .closed)
        try await go(off, until: .closed)
        try await go(on, until: .open)
        #expect(vm.module == .dashboard)
        vm.select(.todo)
        try await Task.sleep(for: .milliseconds(500))
        #expect(all(n.panel.contentView, NSTextField.self).contains { $0.stringValue == "Buy mi" })
        #expect(s.items.count == 40)
    }
}
