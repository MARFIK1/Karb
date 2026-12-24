import AppKit
import Testing
@testable import Karb

extension NotchBehaviour {
    @Test func appsUsedOnMostDaysComeFromTheDock() {
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        /// Used on `lately` of the last days and on `before` days about three weeks ago.
        func app(_ n: String, _ lately: Int, _ before: Int = 0, opened: Int = 1, id: String? = nil) -> DockApps.App {
            .init(path: "/Applications/\(n).app", id: id ?? "test.\(n)", days: (0..<lately).map { now.addingTimeInterval(-Double($0) * 86400 - 60) } + (0..<before).map { now.addingTimeInterval(-Double($0 + 20) * 86400) }, uses: opened)
        }
        func names(_ a: [String]) -> [String] { a.map { (($0 as NSString).lastPathComponent as NSString).deletingPathExtension } }
        let basics = Launcher.basics, safari = "com.apple.Safari"
        // A player that is always on is opened rarely, and an app from last month was once opened very often.
        let dock = [app("Settings", 8, 8, opened: 426), app("Safari", 2, id: safari), app("Browser", 1, opened: 2), app("Chat", 5), app("Music", 4, opened: 5), app("Code", 2, opened: 18), app("Bot", 5, 5), app("Work", 3), app("Mail", 1, 2, opened: 60), app("Text", 0, 2, opened: 900)]
        #expect(names(DockApps.most(of: dock, or: basics, browser: "test.Browser", now: now)) == ["Finder", "Settings", "Browser", "Chat", "Music", "Code", "Bot", "Work"])
        #expect(names(DockApps.most(of: dock, or: basics, browser: safari, now: now)) == ["Finder", "Settings", "Safari", "Chat", "Music", "Code", "Bot", "Work"])
        // A few apps: what somebody put there counts too, and the basic ones fill the rest.
        let few = [app("New", 0, opened: 0), app("Old", 0, opened: 2), .init(path: "/System/Applications/Maps.app", id: "com.apple.Maps"), .init(path: "/System/Applications/Notes.app", id: "com.apple.Notes", days: [now], uses: 4)]
        let got = DockApps.most(of: few, or: basics, browser: nil, now: now)
        #expect(names(got).prefix(4) == ["Finder", "New", "Old", "Notes"] && got.count == Launcher.most && Set(got).count == got.count && !names(got).contains("Maps"))
        // Nothing twice, no Finder from the Dock, no Launchpad. A new Mac gets the basic apps.
        #expect(names(DockApps.most(of: [app("A", 1), app("A", 1), .init(path: DockApps.finder, id: "com.apple.finder", uses: 9), .init(path: "/x/Apps.app", id: "com.apple.apps.launcher", uses: 9)], or: [], browser: nil, now: now)) == ["Finder", "A"])
        #expect(DockApps.most(of: [], or: basics, browser: nil, now: now) == basics)
    }

    @Test func eightAppsCanBeChosenAtTheStart() {
        let p = Prefs.shared, h = LayoutHistory.shared, saved = p.d
        defer { p.d = saved; h.clear() }
        p.d = PrefsData(); h.clear()
        let c = AppChoice(), first = c.on, maps = "/System/Applications/Maps.app"
        #expect(first == Launcher.basics && c.all.prefix(8) == first[...] && Set(c.all).count == c.all.count && c.all.contains(maps) && c.all.last?.contains("/Utilities/") == true)
        c.toggle(maps); #expect(c.on == first && c.note != nil) // the ninth
        c.toggle(first[7]); c.toggle(maps); #expect(c.on == Array(first.prefix(7)) + [maps] && c.note == nil && c.all.prefix(8) == first[...])
        c.query = "map"; #expect(c.found.first == maps)
        #expect(p.d.launcherItems.isEmpty)
        #expect(c.save(fresh: true) && Launcher.items == c.on && h.steps.isEmpty)
        // Later it is a change like any other, and nothing is changed by an empty choice.
        c.toggle(maps); #expect(c.save(fresh: false) && Launcher.items == Array(first.prefix(7)) && h.steps.count == 1)
        #expect(c.save(fresh: false) && h.steps.count == 1)
        for a in c.on { c.toggle(a) }
        #expect(!c.save(fresh: false) && c.note != nil && Launcher.items == Array(first.prefix(7)))
    }

    @Test func appsAreChosenOnceAndOnRequest() {
        let p = Prefs.shared, h = LayoutHistory.shared, saved = p.d, read = DockApps.read
        defer { p.d = saved; h.clear(); DockApps.read = read }
        let mail = "/System/Applications/Mail.app", maps = "/System/Applications/Maps.app"
        p.d = PrefsData(); h.clear()
        DockApps.read = { [.init(path: maps, id: "com.apple.Maps", days: [.now], uses: 3)] }
        Launcher.start()
        #expect(Launcher.items.prefix(2) == [DockApps.finder, maps] && Launcher.items.count == Launcher.most && h.steps.isEmpty)
        // The person's own list stays until they ask, and asking can be taken back.
        p.d.launcherItems = [mail]; Launcher.start()
        #expect(Launcher.items == [mail])
        #expect(Launcher.fill() && Launcher.items[1] == maps && h.steps.count == 1)
        #expect(!Launcher.fill() && h.steps.count == 1)
        h.undo(); #expect(Launcher.items == [mail])
    }

    @Test func theDockCanBeRead() {
        // The Mac that runs the tests may have an empty Dock, but whatever is there has to exist.
        #expect(DockApps.read().allSatisfy { FileManager.default.fileExists(atPath: $0.path) && !$0.id.isEmpty && !$0.path.contains("/Cryptexes/") })
    }
}
