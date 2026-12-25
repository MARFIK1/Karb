import os
import SwiftUI

/// The language Karb shows, and its texts. Read from every thread, changed only by `Language`.
private let spoken = OSAllocatedUnfairLock(uncheckedState: (code: Language.start, texts: Bundle.main))

/// Localized string lookup. Keys are the English text; translations live in Resources/<lang>.lproj.
func tr(_ key: String) -> String { spoken.withLockUnchecked { $0.texts }.localizedString(forKey: key, value: nil, table: nil) }
func tr(_ key: String, _ args: CVarArg...) -> String { String(format: tr(key), arguments: args) }

/// Locale that matches the app's chosen language, not necessarily the system one.
var appLocale: Locale { Locale(identifier: spoken.withLockUnchecked { $0.code }) }
/// The same language with the region of this Mac, for dates that follow the user's own habits.
var regionLocale: Locale {
    let code = spoken.withLockUnchecked { $0.code }
    // macOS picks the language of its own locale once, when Karb starts.
    guard code != Language.start else { return .current }
    var c = Locale.Components(locale: .current)
    c.languageComponents.languageCode = .init(code)
    c.languageComponents.script = nil
    return Locale(components: c)
}

/// Changes the language while Karb runs. macOS itself only does so at the next start, so the choice is kept for it too.
@MainActor final class Language: ObservableObject {
    static let shared = Language()
    /// Each one is named in its own language, so that it can be found by somebody who understands no other.
    static let all = [(code: "en", name: "English"), (code: "pl", name: "Polski")]
    nonisolated static let start = Bundle.main.preferredLocalizations.first ?? "en"

    @Published private(set) var code = Language.start
    /// Where macOS looks when Karb starts next time.
    var remember: ([String]?) -> Void = {
        guard !Demo.active else { return }
        if let l = $0 { UserDefaults.standard.set(l, forKey: "AppleLanguages") } else { UserDefaults.standard.removeObject(forKey: "AppleLanguages") }
    }
    /// Both are replaced in tests, which run without the app's own files.
    var texts: (String) -> Bundle? = { Bundle.main.path(forResource: $0, ofType: "lproj").flatMap(Bundle.init(path:)) }

    /// "system" follows the languages of this Mac.
    func choose(_ l: String) {
        Prefs.shared.d.language = l
        remember(l == "system" ? nil : [l])
        show(l == "system" ? Self.best(for: Self.ofThisMac) : l)
    }

    /// What macOS calls an app. It only knows the language Karb was started in; after a change the app's own files tell the rest.
    static func appName(_ path: String) -> String {
        var n = FileManager.default.displayName(atPath: path)
        if n.hasSuffix(".app") { n.removeLast(4) }
        guard shared.code != start else { return n }
        let c = URL(fileURLWithPath: path).resolvingSymlinksInPath().appendingPathComponent("Contents"), r = c.appendingPathComponent("Resources")
        func read(_ u: URL) -> [String: Any]? { NSDictionary(contentsOf: u) as? [String: Any] }
        let info = read(c.appendingPathComponent("Info.plist")), table = read(r.appendingPathComponent("InfoPlist.loctable"))
        func name(_ l: String) -> String? {
            let t = table?[l] as? [String: Any] ?? read(r.appendingPathComponent("\(l).lproj/InfoPlist.strings"))
            return (t?["CFBundleDisplayName"] ?? info?["CFBundleDisplayName"] ?? t?["CFBundleName"]) as? String ?? (l == "en" ? ((path as NSString).lastPathComponent as NSString).deletingPathExtension : nil)
        }
        // An app may be called differently in Finder than in its own files, as when somebody renamed it.
        return name(start) ?? n == n ? name(shared.code) ?? n : n
    }

    static func best(for wanted: [String]) -> String { Bundle.preferredLocalizations(from: all.map(\.code), forPreferences: wanted).first ?? "en" }
    /// Karb's own setting would hide them in the usual place.
    private static var ofThisMac: [String] {
        CFPreferencesCopyValue("AppleLanguages" as CFString, kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? [String] ?? []
    }

    private func show(_ new: String) {
        guard new != code, let t = texts(new) else { return }
        func names() -> [String] { [tr("Work"), tr("Home")] }
        let before = names()
        spoken.withLockUnchecked { $0 = (new, t) }
        // The dashboards Karb came with are kept by name. Ones the user named stay as they are.
        let after = names(), p = Prefs.shared
        for i in p.d.profiles.indices { if let n = before.firstIndex(of: p.d.profiles[i].name) { p.d.profiles[i].name = after[n] } }
        code = new
    }
}

/// Texts are looked up while a view is drawn, so another language needs it drawn from scratch.
struct Localized<Content: View>: View {
    @ViewBuilder let content: () -> Content
    @ObservedObject private var language = Language.shared
    var body: some View { content().id(language.code).environment(\.locale, regionLocale) }
}
