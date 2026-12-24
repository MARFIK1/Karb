import AppKit
import Foundation
import Testing
@testable import Karb

/// All of these change the shared settings, so they take turns with the other tests that do.
extension NotchBehaviour {
    private func fresh(_ f: (Prefs, LayoutHistory) -> Void) {
        let p = Prefs.shared, h = LayoutHistory.shared, saved = p.d
        defer { p.d = saved; h.clear() }
        p.d = PrefsData(); h.clear()
        f(p, h)
    }

    @Test func everyLayoutChangeCanBeTakenBack() {
        fresh { p, h in
            p.d.activeProfile = p.d.profiles[1].id
            let start = LayoutHistory.State(p.d)
            p.moveModule(0, 3)
            p.setModule(.weather, on: false)
            p.editSlots("x") { $0.remove(at: 0) }
            p.editSlots("x") { $0.insert(.empty, at: 1) }
            p.change("x") { $0.musicIsland = .small }
            p.change("x") { $0.profiles.append(DashProfile(name: "C", icon: "star", slots: [.note])) }
            p.change("x") { d in StarterSet.minimal.apply(to: &d, fresh: false) }
            #expect(h.steps.count == 7 && h.notice != nil)
            for _ in 0..<7 { h.undo() }
            #expect(LayoutHistory.State(p.d) == start && h.steps.isEmpty && h.notice == nil)
            h.undo() // nothing left
            #expect(LayoutHistory.State(p.d) == start)
        }
    }

    @Test func undoLeavesEverythingElseAlone() {
        fresh { p, h in
            let id = p.d.profiles[0].id, slots = p.d.profiles[0].slots
            p.editSlots("x") { $0.removeLast() }
            // Edited after the change, and not part of the layout.
            p.d.profiles[0].name = "Studio"; p.d.profiles[0].fromHour = 6; p.d.accentHex = "#123456"; p.d.pomoWork = 42
            h.undo()
            #expect(p.d.profiles[0].slots == slots && p.d.profiles[0].name == "Studio" && p.d.profiles[0].fromHour == 6)
            #expect(p.d.accentHex == "#123456" && p.d.pomoWork == 42)
            // A deleted profile returns to its place, and is in use again if it was before.
            p.d.activeProfile = id
            p.change("x") { $0.profiles.removeAll { $0.id == id } }
            #expect(p.currentProfile.id != id)
            h.undo()
            #expect(p.d.profiles.first?.id == id && p.currentProfile.name == "Studio")
        }
    }

    @Test func historyIsShortAndSkipsNothingChanges() {
        fresh { p, h in
            p.setModule(.dashboard, on: true) // already on
            p.moveModule(2, 2)
            #expect(h.steps.isEmpty && h.notice == nil)
            for _ in 0..<30 { p.moveModule(0, 1) }
            #expect(h.steps.count == LayoutHistory.most)
            // Undoing never leaves the bar empty, even if the programming tools went away in between.
            p.d.developerMode = true; p.d.disabledModules = ModuleID.allCases.filter { !$0.forDevelopers }; h.clear()
            p.setModule(.dashboard, on: true)
            p.d.developerMode = false
            h.undo()
            #expect(p.enabledModules == [.dashboard])
        }
    }

    @Test(.enabled(if: !NSScreen.screens.isEmpty)) func undoButtonsInTheNotchWork() async throws {
        _ = NSApplication.shared
        let p = Prefs.shared, h = LayoutHistory.shared, saved = p.d
        p.d = PrefsData(); h.clear()
        let n = NotchController(screen: NSScreen.screens[0])
        defer { n.destroy(); p.d = saved; h.clear() }
        n.pointer = { NSPoint(x: n.panel.frame.midX, y: n.panel.frame.maxY - 60) }
        n.vm.module = .dashboard; n.vm.open(.dashboard); n.panel.ignoresMouseEvents = false
        try? await Task.sleep(for: .seconds(0.7))
        let f = n.panel.frame, plain = n.vm.size.height, slots = p.currentProfile.slots
        func click(_ x: CGFloat, _ fromTop: CGFloat) async throws {
            for t in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                n.panel.sendEvent(try #require(NSEvent.mouseEvent(with: t, location: NSPoint(x: x, y: f.height - fromTop), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: n.panel.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)))
            }
            try? await Task.sleep(for: .milliseconds(500))
        }
        // The arrow next to the sliders: from the right edge there are settings, pin, sliders and then the arrow.
        n.vm.arranging = true
        p.editSlots("Removed") { $0.removeLast() }
        try? await Task.sleep(for: .seconds(0.6))
        #expect(n.vm.size.height == plain + NotchVM.noticeBar)
        try await click(f.width / 2 + n.vm.size.width / 2 - 18 - 12 - 26 * 3, max(n.vm.notch.height, 34) / 2)
        // While customizing, the hint takes the place of the notice.
        #expect(p.currentProfile.slots == slots && h.notice == nil && n.vm.size.height == plain + NotchVM.noticeBar)

        // The word in the notice, without customizing.
        n.vm.arranging = false
        p.setModule(.weather, on: false)
        try? await Task.sleep(for: .seconds(0.6))
        let what = NSHostingViewWidth.of(UndoNotice(what: h.notice ?? ""))
        try await click(f.width / 2 + what / 2 - 24, n.vm.size.height - 10 - NotchVM.noticeBar / 2)
        #expect(p.isOn(.weather))
    }
}

import SwiftUI
private enum NSHostingViewWidth { @MainActor static func of<V: View>(_ v: V) -> CGFloat { NSHostingView(rootView: v).fittingSize.width } }
