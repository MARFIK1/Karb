import AppKit
import Testing
@testable import Karb

/// None of these waits for anything while another language is on, so other tests never see it.
@MainActor @Suite struct LanguageTests {
    private static let files = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Resources")

    /// Runs with the app's own texts and puts everything back.
    private func trying(_ body: (Language, () -> [String]?) throws -> Void) rethrows {
        let l = Language.shared, saved = Prefs.shared.d, texts = l.texts, remember = l.remember
        var kept: [String]? = ["untouched"]
        l.texts = { Bundle(path: Self.files.appendingPathComponent("\($0).lproj").path) }
        l.remember = { kept = $0 }
        defer { l.choose("en"); l.texts = texts; l.remember = remember; Prefs.shared.d = saved }
        try body(l) { kept }
    }

    @Test func textsChangeAtOnceAndBack() {
        trying { l, kept in
            #expect(tr("Continue") == "Continue")
            l.choose("pl")
            #expect(tr("Continue") == "Dalej" && tr("%d of %d", 1, 4) == "1 z 4" && ModuleID.todo.title == "Zadania")
            #expect(l.code == "pl" && Prefs.shared.d.language == "pl" && kept() == ["pl"], "the choice is kept for the next start")
            #expect(appLocale.identifier == "pl" && regionLocale.language.languageCode == "pl" && regionLocale.region == Locale.current.region)
            l.choose("en")
            #expect(tr("Continue") == "Continue" && l.code == "en" && kept() == ["en"] && regionLocale == .current)
            l.choose("system")
            #expect(Prefs.shared.d.language == "system" && kept() == nil, "macOS decides again")
        }
    }

    @Test func aMacInPolishStartsInPolishAndAnyOtherInEnglish() {
        #expect(Language.best(for: ["pl-PL"]) == "pl")
        #expect(Language.best(for: ["en-US", "pl-PL"]) == "en")
        #expect(Language.best(for: ["de-DE", "pl-PL"]) == "pl", "the first one that Karb knows")
        #expect(Language.best(for: ["de-DE"]) == "en")
        #expect(Language.best(for: []) == "en")
    }

    @Test func dashboardsKarbCameWithAreRenamedButNotTheUsersOwn() {
        trying { l, _ in
            Prefs.shared.d.profiles = PrefsData().profiles + [DashProfile(name: "Uni", icon: "book", slots: [.media])]
            let ids = Prefs.shared.d.profiles.map(\.id)
            l.choose("pl")
            #expect(Prefs.shared.d.profiles.map(\.name) == ["Praca", "Dom", "Uni"])
            l.choose("en")
            #expect(Prefs.shared.d.profiles.map(\.name) == ["Work", "Home", "Uni"] && Prefs.shared.d.profiles.map(\.id) == ids)
        }
    }

    @Test func theLevelOfTheCaseIsStillLeftOut() {
        trying { l, _ in
            let d = BTDevice(id: "1", name: "AirPods", kind: "Headphones", levels: [("L", 86), ("R", 84), (BTDevice.box, 20)])
            l.choose("pl")
            #expect(d.charge == 84)
        }
    }

    @Test func appsAreCalledAsInThatLanguage() throws {
        let fm = FileManager.default, dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: dir) }
        func app(_ file: String, _ info: [String: Any], _ polish: [String: Any]) throws -> String {
            let c = dir.appendingPathComponent("\(file).app/Contents"), r = c.appendingPathComponent("Resources/pl.lproj")
            try fm.createDirectory(at: r, withIntermediateDirectories: true)
            for (d, u) in [(info, c.appendingPathComponent("Info.plist")), (polish, r.appendingPathComponent("InfoPlist.strings"))] { try PropertyListSerialization.data(fromPropertyList: d, format: .xml, options: 0).write(to: u) }
            return dir.appendingPathComponent("\(file).app").path
        }
        let plain = try app("Letters", ["CFBundleName": "Letters"], ["CFBundleName": "Listy"])
        let renamed = try app("My letters", ["CFBundleDisplayName": "Letters"], ["CFBundleDisplayName": "Listy"])
        let silent = try app("Player", ["CFBundleName": "Player"], [:])
        let mail = "/System/Applications/Mail.app", settings = "/System/Applications/System Settings.app"
        trying { l, _ in
            #expect(Language.appName(plain) == "Letters" && Launcher.name(plain) == "Letters" && Launcher.name(mail) == "Mail")
            l.choose("pl")
            #expect(Launcher.name(plain) == "Listy" && Launcher.name(silent) == "Player")
            #expect(Language.appName(renamed) == "My letters", "a name somebody gave stays")
            #expect(Launcher.name(mail) == "Poczta" && Launcher.name(settings) == "Ustawienia")
            #expect(AppSearch.match("pocz", in: [plain, mail]) == [mail] && AppSearch.match("mail", in: [plain, mail]) == [mail], "found by either name")
            l.choose("en")
            #expect(Launcher.name(plain) == "Letters" && Launcher.name(mail) == "Mail")
        }
    }
}
