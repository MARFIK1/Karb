import AppKit

/// The apps a person uses most, out of those in their Dock. Nothing here needs permission or leaves the Mac.
@MainActor enum DockApps {
    struct App: Equatable {
        var path: String, id: String
        /// The days on which it was used, and how many times it was opened. macOS notes this itself, for Spotlight.
        /// Days say more: a music player that is always on is opened rarely, and years of old openings mean little.
        var days: [Date] = [], uses = 0
    }

    /// Where the apps come from. Tests put their own here.
    static var read: () -> [App] = { Demo.active ? [] : inDock() }
    static let finder = "/System/Library/CoreServices/Finder.app"
    /// Karb itself and the list of all apps.
    private static let left: Set<String> = [Bundle.main.bundleIdentifier ?? "app.karb.Karb", "com.apple.finder", "com.apple.launchpad.launcher", "com.apple.apps.launcher"]

    static func most() -> [String] { most(of: read(), or: Launcher.basics, browser: browser) }
    static var browser: String? { URL(string: "https://example.com").flatMap { NSWorkspace.shared.urlForApplication(toOpen: $0) }.flatMap { Bundle(url: $0)?.bundleIdentifier } }

    /// The browser and what was used on most days lately first, then what the person put in the Dock.
    static func ranked(_ apps: [App], browser: String?, now: Date = .now) -> [App] {
        func rank(_ a: App) -> [Int] {
            func used(_ n: Double) -> Int { a.days.count { now.timeIntervalSince($0) < n * 86400 } }
            return [a.id == browser ? 3 : a.uses > 0 || !a.days.isEmpty ? 2 : a.id.hasPrefix("com.apple.") ? 0 : 1, used(14), used(30), a.uses]
        }
        var seen = left
        // Safari comes with every Mac and stands in every new Dock. With another browser in use it says little.
        if let browser, browser != safari { seen.insert(safari) }
        return apps.filter { seen.insert($0.id).inserted }.map { ($0, rank($0)) }.filter { $0.1[0] > 0 }.enumerated()
            .sorted { a, b in a.element.1 == b.element.1 ? a.offset < b.offset : b.element.1.lexicographicallyPrecedes(a.element.1) }.map(\.element.0)
    }
    private static let safari = "com.apple.Safari"

    /// They stand in the order of the Dock, where the hand already knows them. The basic apps fill what is left.
    static func most(of apps: [App], or basics: [String], browser: String?, limit: Int = Launcher.most, now: Date = .now) -> [String] {
        let known = ranked(apps, browser: browser, now: now), chosen = Set(known.prefix(limit - 1).map(\.id))
        var seen = Set<String>()
        let best = apps.filter { chosen.contains($0.id) && seen.insert($0.id).inserted }.map(\.path)
        let all = [finder] + best
        return Array((all + basics.filter { b in !all.contains(b) && !known.contains { $0.id == Bundle(path: b)?.bundleIdentifier } }).prefix(limit))
    }

    private static func inDock() -> [App] {
        let dock = "com.apple.dock" as CFString
        CFPreferencesAppSynchronize(dock)
        let tiles = CFPreferencesCopyAppValue("persistent-apps" as CFString, dock) as? [[String: Any]] ?? []
        return tiles.compactMap { t in
            guard let file = (t["tile-data"] as? [String: Any])?["file-data"] as? [String: Any], let s = file["_CFURLString"] as? String,
                  let url = s.hasPrefix("file:") ? URL(string: s) : URL(fileURLWithPath: s), url.pathExtension == "app",
                  let id = Bundle(url: url)?.bundleIdentifier else { return nil }
            let info = MDItemCreateWithURL(nil, url as CFURL)
            func value(_ k: String) -> Any? { info.flatMap { MDItemCopyAttribute($0, k as CFString) } }
            return App(path: usual(url.path), id: id, days: value("kMDItemUsedDates") as? [Date] ?? (value(kMDItemLastUsedDate as String) as? Date).map { [$0] } ?? [], uses: value("kMDItemUseCount") as? Int ?? 0)
        }
    }
    /// Safari lives deep in the system. Everything else in Karb knows it by its place in Applications.
    static func usual(_ path: String) -> String {
        let short = "/Applications/" + (path as NSString).lastPathComponent
        return path.contains("/Cryptexes/") && FileManager.default.fileExists(atPath: short) ? short : path
    }
}
