import AppKit
import SwiftUI
import Testing
@testable import Karb

extension NotchBehaviour {
    /// Going from the end of one section to another must not open the second one at its end.
    @Test(.enabled(if: !NSScreen.screens.isEmpty)) func everySettingsSectionOpensAtTheTop() async throws {
        _ = NSApplication.shared
        SettingsState.shared.open = Set(SettingsTool.allCases.map(\.fold))
        defer { SettingsState.shared.open = [] }
        let host = NSHostingView(rootView: PaneView(pane: .tools))
        let w = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: 560, height: 420), styleMask: [.titled], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false; w.contentView = host; w.orderFrontRegardless()
        defer { w.close() }
        func scroll(_ v: NSView) -> NSScrollView? { (v as? NSScrollView) ?? v.subviews.lazy.compactMap(scroll).first }
        func settle() async { try? await Task.sleep(for: .milliseconds(500)) }
        await settle()
        let first = try #require(scroll(host)), top = first.contentView.bounds.minY
        let end = try #require(first.documentView).frame.height - first.contentView.bounds.height
        #expect(end > 100)
        first.contentView.scroll(to: NSPoint(x: 0, y: end)); first.reflectScrolledClipView(first.contentView)
        await settle()
        #expect(first.contentView.bounds.minY > top + 100)
        host.rootView = PaneView(pane: .closed)
        await settle()
        #expect(try #require(scroll(host)).contentView.bounds.minY == top)
    }

    /// Everything that a section can put back really goes back, and one step returns it all.
    @Test func restoringDefaultsTouchesOneSectionAndCanBeTakenBack() throws {
        let p = Prefs.shared, h = LayoutHistory.shared, saved = p.d
        defer { p.d = saved; h.clear() }
        p.d = SettingsReset.fresh; h.clear()
        for pane in SettingsPane.allCases { #expect(SettingsReset.isDefault(pane, p.d), "\(pane)") }
        SettingsReset.run(.music)
        #expect(h.steps.isEmpty) // nothing to restore

        p.d.youtubeMusic = true; p.d.lockMusic = false; p.d.pomoWork = 50; p.d.weatherCity = "Kraków"; p.d.copyFolders = ["/tmp"]; p.d.profiles[0].slots = [.quote]
        #expect(SettingsReset.changed(.music, p.d) == 2 && !SettingsReset.isDefault(.tools, p.d) && SettingsReset.isDefault(.files, p.d) && SettingsReset.isDefault(.open, p.d))
        SettingsReset.run(.music)
        #expect(!p.d.youtubeMusic && p.d.lockMusic && p.d.pomoWork == 50 && h.steps.last?.reset?.pane == .music)
        // Something changed in the meantime stays when the restoring is taken back.
        p.d.pomoShort = 9
        h.undo()
        #expect(p.d.youtubeMusic && !p.d.lockMusic && p.d.pomoShort == 9 && h.steps.isEmpty)
        SettingsReset.run(.tools)
        #expect(p.d.pomoWork == 25 && p.d.pomoShort == 5 && p.d.weatherCity == "Kraków" && p.d.copyFolders == ["/tmp"] && p.d.profiles[0].slots == [.quote])
    }

    @Test func restoringTheClosedIslandAndUndoingLayoutChangesWorkTogether() {
        let p = Prefs.shared, h = LayoutHistory.shared, saved = p.d
        defer { p.d = saved; h.clear() }
        p.d = SettingsReset.fresh; h.clear()
        p.change("Island") { $0.musicIsland = .small }
        SettingsReset.run(.closed)
        #expect(p.d.musicIsland == .large && h.steps.count == 2)
        h.undo(); #expect(p.d.musicIsland == .small)
        h.undo(); #expect(p.d.musicIsland == .large && h.steps.isEmpty)
    }

    @Test func speedsAreNamedAndOwnDelaysStay() {
        var d = PrefsData()
        #expect(OpenSpeed.of(d) == .normal)
        for s in OpenSpeed.allCases { d.hoverDelay = s.delays.open; d.closeDelay = s.delays.close; #expect(OpenSpeed.of(d) == s) }
        // A slider that was put back by hand counts as the default, a real choice does not.
        d.hoverDelay = 0.18; d.closeDelay = 0.352
        #expect(OpenSpeed.of(d) == .normal && SettingsReset.isDefault(.open, d))
        d.closeDelay = 1.2
        #expect(OpenSpeed.of(d) == nil && !SettingsReset.isDefault(.open, d))
    }

    @Test(.enabled(if: !NSScreen.screens.isEmpty)) func editingFromTheSettingsOpensTheDashboard() {
        _ = NSApplication.shared
        let m = NotchManager.shared
        m.rebuild()
        defer { m.notches.forEach { $0.destroy() } }
        m.customize()
        let vm = m.active?.vm
        #expect(vm?.mode == .open && vm?.module == .dashboard && vm?.arranging == true && vm?.pinned == false)
        vm?.close()
        #expect(vm?.arranging == false)
    }
}

/// A setting that a section shows but cannot put back would be easy to forget. The ones left out on purpose are named here.
@MainActor @Test func everySettingIsEitherRestoredOrKeptOnPurpose() throws {
    let kept: Set = ["moduleOrder", "disabledModules", "developerMode", "language", "frameColor", "hideKeyOffered", "lastAudioDevice", "profiles", "activeProfile", "launcherItems", "quickActions", "timerMinutes", "shortcutItems",
                     "mediaConnected", "showLyrics", "syncReminders", "screenTimeExcluded", "weatherCity", "weatherLat", "weatherLon", "weatherUseLocation", "copyFolders", "moveFolders",
                     "ollamaURL", "ollamaModel", "openaiURL", "openaiModel", "translateFrom", "translateTo", "gitlabURL"]
    var d = PrefsData(); d.developerMode = true
    let all = Set(Mirror(reflecting: d).children.compactMap(\.label)), restored = SettingsPane.allCases.flatMap { SettingsReset.items($0, d) }.count
    #expect(kept.isSubset(of: all), "\(kept.subtracting(all))")
    #expect(all.count - kept.count == restored)
}
