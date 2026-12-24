import AppKit
import SwiftUI
import Testing
@testable import Karb

@MainActor private func soon(_ ok: () -> Bool) async -> Bool {
    for _ in 0..<150 { if ok() { return true }; try? await Task.sleep(for: .milliseconds(20)) }
    return false
}

extension NotchBehaviour {
    @Test func tasksAreEditedDatedDeletedAndBroughtBack() throws {
        let s = TodoStore.shared, saved = s.items, e = TaskEdit()
        defer { s.items = saved }
        s.items = [TodoItem(title: "One"), TodoItem(title: "Two")]
        let one = s.items[0], two = s.items[1]
        func title(_ t: TodoItem) -> String? { s.items.first { $0.id == t.id }?.title }

        e.edit(one); #expect(e.draft == "One")
        e.draft = "  First "; e.save(); #expect(title(one) == "First" && e.editing == nil)
        e.edit(one); e.draft = "   "; e.save(); #expect(title(one) == "First")
        e.edit(one); e.draft = "No"; e.cancel(); e.save(); #expect(title(one) == "First")
        // Going to another task, or away, keeps what was typed.
        e.edit(s.items[0]); e.draft = "Kept"; e.edit(two); #expect(title(one) == "Kept" && e.editing == two.id && e.draft == "Two")
        e.draft = "Also kept"; e.disappear(); #expect(title(two) == "Also kept" && e.editing == nil)

        e.delete(s.items[0])
        #expect(s.active.count == 1 && s.trash.count == 1 && e.deleted?.id == one.id)
        e.undo(); #expect(s.active.count == 2 && s.trash.isEmpty && e.deleted == nil)
        // Emptying the trash meanwhile leaves nothing to bring back, and nothing breaks.
        e.delete(s.items[0]); s.emptyTrash(); e.undo(); #expect(s.items.count == 1)
        // A task deleted while it was edited is not written to.
        e.edit(s.items[0]); e.draft = "Gone"; e.delete(s.items[0]); #expect(title(two) == "Also kept" && e.editing == nil)
    }

    @Test func datesOfTasksAreNeverInThePast() throws {
        let c = Calendar.current
        for h in [0, 9, 17, 18, 21, 23] {
            let now = try #require(c.date(bySettingHour: h, minute: 30, second: 0, of: .now))
            let today = try #require(TaskEdit.When.today.date(now)), tomorrow = try #require(TaskEdit.When.tomorrow.date(now)), week = try #require(TaskEdit.When.week.date(now))
            #expect(today > now && c.isDate(today, inSameDayAs: now) && c.component(.hour, from: today) == (h < 18 ? 18 : 23))
            #expect(c.dateComponents([.day], from: c.startOfDay(for: now), to: c.startOfDay(for: tomorrow)).day == 1 && c.component(.hour, from: tomorrow) == 9)
            #expect(c.dateComponents([.day], from: c.startOfDay(for: now), to: c.startOfDay(for: week)).day == 7)
            #expect(TaskEdit.When.today.isDay(of: today, now) && !TaskEdit.When.never.isDay(of: today, now) && TaskEdit.When.never.isDay(of: nil, now) && !TaskEdit.When.week.isDay(of: nil, now))
        }
    }

    @Test func stayingAwakeAndTheSleepTimerEndInTime() async {
        let q = QuickToggles()
        var slept = 0
        q.sleepNow = { slept += 1 }
        defer { q.stopAwake(); q.sleep(nil) }
        q.stayAwake(); #expect(q.awake && q.awakeUntil == nil)
        q.stayAwake(0.2); #expect(q.awake && q.awakeUntil != nil)
        #expect(await soon { !q.awake && q.awakeUntil == nil })
        q.stayAwake(0.2); q.stayAwake() // without a limit after all
        try? await Task.sleep(for: .milliseconds(400))
        #expect(q.awake && slept == 0)
        q.stopAwake(); #expect(!q.awake)

        q.sleep(0.2); #expect(q.sleepAt != nil)
        #expect(await soon { slept == 1 && q.sleepAt == nil })
        q.sleep(0.2); q.sleep(nil)
        try? await Task.sleep(for: .milliseconds(400))
        #expect(slept == 1)

        // The Mac slept past both times: neither may surprise the user after it wakes.
        q.stayAwake(3600); q.sleep(1800); q.woke(.now.addingTimeInterval(7200))
        #expect(!q.awake && q.sleepAt == nil && slept == 1)
        q.stayAwake(3600); q.sleep(1800); q.woke()
        #expect(q.awake && q.sleepAt != nil)
    }

    @Test func timeLeftIsShort() {
        let t = Date.now
        func left(_ s: Double) -> String { QuickToggles.left(until: t.addingTimeInterval(s), t) }
        #expect(left(3600) == "1 h" && left(6840) == "1:54 h" && left(900) == "15 min" && left(61) == "2 min" && left(5) == "1 min" && left(-5) == "1 min" && left(7199) == "2 h")
    }

    /// Real clicks: the pencil makes the notch ready for typing, and the bin asks about taking it back.
    @Test(.enabled(if: !NSScreen.screens.isEmpty)) func taskButtonsAndTheTimeQuestionWorkInTheNotch() async throws {
        _ = NSApplication.shared
        let s = TodoStore.shared, saved = s.items, p = Prefs.shared, prefs = p.d
        p.d = PrefsData(); LayoutHistory.shared.clear()
        StarterSet.work.apply(to: &p.d, fresh: true); LayoutHistory.shared.clear()
        s.items = [TodoItem(title: "One")]
        let n = NotchController(screen: NSScreen.screens[0]), f = n.panel.frame, vm = n.vm
        defer { n.destroy(); s.items = saved; p.d = prefs; LayoutHistory.shared.clear(); QuickToggles.shared.stopAwake() }
        n.pointer = { NSPoint(x: f.midX, y: f.maxY - 60) }
        vm.open(.todo); n.panel.ignoresMouseEvents = false
        try await Task.sleep(for: .milliseconds(700))
        func click(_ x: CGFloat, _ fromTop: CGFloat) async throws {
            for t in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                n.panel.sendEvent(try #require(NSEvent.mouseEvent(with: t, location: NSPoint(x: x, y: f.height - fromTop), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: n.panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)))
            }
            try await Task.sleep(for: .milliseconds(400))
        }
        let right = f.width / 2 + vm.size.width / 2 - 16 - 6, row = max(vm.notch.height, 34) + 6 + 28 + 8 + 12, e = try #require(TaskEdit.latest)
        try await click(right - 11 - 48, row)
        #expect(e.editing == s.items[0].id)
        #expect(await soon { n.panel.firstResponder is NSTextView })
        let field = try #require(n.panel.firstResponder as? NSTextView)
        field.insertText("Changed", replacementRange: NSRange(location: 0, length: field.string.utf16.count))
        n.escape() // only the editing ends
        try await Task.sleep(for: .milliseconds(200))
        #expect(e.editing == nil && vm.mode == .open && s.items[0].title == "One")
        try await click(right - 11, row)
        #expect(s.active.isEmpty && e.deleted?.title == "One")
        e.undo(); #expect(s.active.count == 1)

        // The question makes room for itself, goes away with Esc and does not turn anything off.
        vm.select(.dashboard); vm.releaseSize()
        let plain = vm.size.height
        QuickToggles.shared.stayAwake(); vm.ask(.awake)
        #expect(vm.size.height == plain + NotchVM.noticeBar)
        n.escape(); #expect(vm.asking == nil && vm.mode == .open && QuickToggles.shared.awake)
        vm.ask(.sleep, seconds: 0.2)
        #expect(await soon { vm.asking == nil } && QuickToggles.shared.sleepAt == nil)
        vm.ask(.sleep); vm.close(); #expect(vm.asking == nil)
    }
}
