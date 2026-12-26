import Foundation
import AppKit
import Security
import SwiftUI
import Testing
@testable import Karb

@Test func versionsAreComparedByNumber() {
    #expect(UpdateService.newer("0.10", than: "0.9.3") && UpdateService.newer("1.0", than: "0.9") && UpdateService.newer("0.3.1", than: "0.3"))
    #expect(!UpdateService.newer("0.3.0", than: "0.3") && !UpdateService.newer("0.2.9", than: "0.3"))
    func v(_ s: String) -> String? { Release(github: Data(s.utf8))?.version }
    #expect(v(#"{"tag_name":"v0.4.0"}"#) == "0.4.0" && v(#"{"tag_name":"0.4"}"#) == "0.4")
    #expect(v(#"{"tag_name":"v0.4 <b>now</b>"}"#) == nil && v(#"{"message":"Not Found"}"#) == nil && v("no") == nil)
}

/// Rows in Settings are lined up by their words. The ring inside the button must not pull it down.
@MainActor @Test func theUpdateButtonStandsLevelWithItsWords() {
    func height(_ v: some View) -> CGFloat { NSHostingView(rootView: HStack(alignment: .firstTextBaseline) { Text(verbatim: "Karb"); v }).fittingSize.height }
    let button = height(UpdateButton(value: nil) {}), working = height(UpdateButton(value: 0.4) {})
    #expect(button <= 25, "\(button)")
    #expect(working <= 25, "\(working)")
}

extension NotchBehaviour {
    @MainActor @Test func updatesAreAskedForOnlyWhenTurnedOn() async throws {
        let p = Prefs.shared, was = p.d.tellUpdates, name = "karb.tests.updates", store = try #require(UserDefaults(suiteName: name))
        store.removePersistentDomain(forName: name)
        defer { p.d.tellUpdates = was; store.removePersistentDomain(forName: name) }
        let u = UpdateService(current: "0.3.0", store: store), day = 86400.0, t = Date.now
        var asked = 0, told: [String] = [], newest = "0.3.0", seen = true
        u.ask = { asked += 1; return Release(version: newest) }
        u.announce = { if seen { told.append($0) }; return seen }
        #expect(!PrefsData().tellUpdates)
        p.d.tellUpdates = false
        await u.look(now: t); #expect(asked == 0)
        // A click on Check now asks even so, and the answer stays without the daily look.
        await u.check(now: t - day); #expect(asked == 1 && u.checked == nil)
        await u.check(now: t - day, asked: true); #expect(asked == 2 && u.checked == t - day && u.latest == "0.3.0" && told.isEmpty)
        asked = 0
        // Once a day.
        p.d.tellUpdates = true
        await u.look(now: t); await u.look(now: t + 3600); #expect(asked == 1 && u.available == nil && told.isEmpty)
        // A new version waits until the island can be seen, and is told about once.
        newest = "0.4.0"; seen = false
        await u.look(now: t + day); #expect(asked == 2 && u.available == "0.4.0" && told.isEmpty)
        seen = true
        await u.look(now: t + day + 3600); await u.look(now: t + 2 * day); #expect(asked == 3 && told == ["0.4.0"])
        // Skipped, it is quiet until the next one. That is remembered after a restart.
        u.skip("0.4.0"); #expect(u.available == nil)
        #expect(UpdateService(current: "0.3.0", store: store).skipped == "0.4.0")
        newest = "0.5.0"
        await u.look(now: t + 3 * day); #expect(u.available == "0.5.0" && told == ["0.4.0", "0.5.0"])
        // Without a connection nothing is lost, and the next look tries again.
        u.ask = { asked += 1; throw URLError(.notConnectedToInternet) }
        let before = asked
        await u.look(now: t + 4 * day); await u.look(now: t + 4 * day + 3600); #expect(u.failed && asked == before + 2 && u.available == "0.5.0")
        // The version already installed is not offered.
        #expect(UpdateService(current: "0.5.0", store: store).available == nil)
    }
}

@Test func onlyKarbsOwnFileIsTaken() throws {
    func file(_ url: String, _ digest: String = "sha256:" + String(repeating: "a", count: 64), name: String = "Karb.dmg") -> Release? {
        Release(github: Data(#"{"tag_name":"v0.5.0","assets":[{"name":"\#(name)","size":7,"digest":"\#(digest)","browser_download_url":"\#(url)"}]}"#.utf8))
    }
    let good = "https://github.com/MARFIK1/Karb/releases/download/v0.5.0/Karb.dmg", r = try #require(file(good))
    #expect(r.file?.absoluteString == good && r.size == 7 && r.sha256 == String(repeating: "a", count: 64))
    #expect(file("https://example.com/Karb.dmg")?.file == nil && file("http://github.com/MARFIK1/Karb/releases/download/v0.5.0/Karb.dmg")?.file == nil)
    #expect(file(good, name: "Other.dmg")?.file == nil && file(good, "md5:abc")?.sha256 == nil)
    #expect(try JSONDecoder().decode(Release.self, from: JSONEncoder().encode(r)) == r)
}

@Test func newsAreReadInBothLanguages() {
    let n = Release.news(in: """
    Karb is nicer now.

    ## What is new

    - **Update with one click:** Karb does `it` by itself. <!-- arrow.down.circle -->
    - **Changing songs** is **smooth**: it slides.

    ## What is better
    - **More songs have lyrics.** karb looks twice.

    ## Good to know when you update
    - Not this.

    ## Co nowego
    - **Aktualizacja jednym kliknięciem:** Karb robi to sam.
    """)
    #expect(n["en"] == [News(icon: "arrow.down.circle", title: "Update with one click", text: "Karb does it by itself."),
                        News(icon: "sparkles", title: "", text: "Changing songs is smooth: it slides."),
                        News(icon: "arrow.up.circle", title: "More songs have lyrics", text: "Karb looks twice.")])
    #expect(n["pl"] == [News(icon: "sparkles", title: "Aktualizacja jednym kliknięciem", text: "Karb robi to sam.")])
}

/// Karb shows these points in Settings, so a version needs them in both languages before it goes out.
@Test func theNotesOfThisVersionCanBeShownInBothLanguages() throws {
    let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let version = try #require(NSDictionary(contentsOf: repo.appendingPathComponent("Resources/Info.plist"))?["CFBundleShortVersionString"] as? String)
    let n = Release.news(in: try String(contentsOf: repo.appendingPathComponent("release-notes/v\(version).md"), encoding: .utf8))
    let en = try #require(n["en"]), pl = try #require(n["pl"])
    #expect(en.count == pl.count && en.map(\.icon) == pl.map(\.icon), "the same points in the same order")
    for p in en + pl { #expect(!p.title.isEmpty && !p.text.isEmpty && NSImage(systemSymbolName: p.icon, accessibilityDescription: nil) != nil, "\(p)") }
}

/// A tiny app under Karb's name in a folder of its own, and a disk image with a newer one.
struct Sample {
    let dir: URL, app: URL, image: URL
    static let id = "app.karb.tests.update"

    init() async throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("karb update \(UUID().uuidString)")
        app = dir.appendingPathComponent("Apps/Karb.app"); image = dir.appendingPathComponent("feed/Karb.dmg")
        try await Self.make(app, "0.4.0")
        try await Self.make(dir.appendingPathComponent("disk/Karb.app"), "0.5.0")
        try FileManager.default.createDirectory(at: image.deletingLastPathComponent(), withIntermediateDirectories: true)
        // Now and then macOS is busy with another disk image, and a second later it works.
        var r = Shell.Result(status: 1, out: "", err: "")
        for _ in 0..<4 where !r.ok {
            r = await Shell.run("/usr/bin/hdiutil", ["create", "-quiet", "-ov", "-volname", "Karb test", "-srcfolder", dir.appendingPathComponent("disk").path, "-format", "UDZO", image.path])
            if !r.ok { try await Task.sleep(for: .seconds(1)) }
        }
        try #require(r.ok, "\(r.err)")
    }
    static func make(_ a: URL, _ version: String, needs: String = "14.0") async throws {
        let bin = a.appendingPathComponent("Contents/MacOS")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: URL(fileURLWithPath: "/usr/bin/true"), to: bin.appendingPathComponent("Karb"))
        let info = ["CFBundleIdentifier": id, "CFBundleShortVersionString": version, "CFBundleExecutable": "Karb", "CFBundlePackageType": "APPL", "LSMinimumSystemVersion": needs]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: a.appendingPathComponent("Contents/Info.plist"))
        let signed = await Shell.run("/usr/bin/codesign", ["--force", "--sign", "-", a.path])
        try #require(signed.ok, "\(signed.err)")
    }
    func release(sha: String? = nil) throws -> Release {
        var r = Release(version: "0.5.0")
        r.file = image; r.size = try Data(contentsOf: image).count; r.sha256 = try sha ?? Updater.hash(image)
        return r
    }
    static func version(_ a: URL) -> String? { NSDictionary(contentsOf: a.appendingPathComponent("Contents/Info.plist"))?["CFBundleShortVersionString"] as? String }
    func clean() { try? FileManager.default.removeItem(at: dir) }
}

@Test func anUpdateTakesThePlaceOfTheOldVersion() async throws {
    let s = try await Sample()
    defer { s.clean() }
    func prepare(_ r: Release, signer: SecRequirement? = nil, id: String = Sample.id) async throws -> Updater.Ready { try await Updater.prepare(r, replacing: s.app, id: id, signer: signer) { _ in } }
    // A file that is not the published one, another app, another version, or another signature is not taken.
    await #expect(throws: UpdateProblem.wrongFile) { try await prepare(s.release(sha: String(repeating: "0", count: 64))) }
    await #expect(throws: UpdateProblem.wrongFile) { try await prepare(s.release(), id: "app.karb.Karb") }
    var other = try s.release(); other.version = "0.6.0"
    await #expect(throws: UpdateProblem.wrongFile) { try await prepare(other) }
    var r0: SecRequirement?
    SecRequirementCreateWithString("identifier \"\(Sample.id)\" and certificate leaf = H\"a72143bcd68e8fcfd0a86f5241a789aa7cb063b5\"" as CFString, [], &r0)
    let strict = try #require(r0), same = try s.release()
    await #expect(throws: UpdateProblem.wrongFile) { try await prepare(same, signer: strict) }
    var gone = try s.release(); gone.file = s.dir.appendingPathComponent("nothing.dmg")
    await #expect(throws: UpdateProblem.offline) { try await prepare(gone) }
    #expect(Sample.version(s.app) == "0.4.0" && Updater.signer(of: s.app) == nil)

    let r = try await prepare(s.release())
    #expect(Sample.version(s.app) == "0.4.0" && Sample.version(r.app) == "0.5.0")
    try Updater.swap(s.app, with: r)
    #expect(Sample.version(s.app) == "0.5.0" && Sample.version(r.folder.appendingPathComponent(Updater.old)) == "0.4.0")
    try? FileManager.default.removeItem(at: r.folder)
}

@Test func aVersionForANewerSystemOrADamagedOneIsNotTaken() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString), a = dir.appendingPathComponent("a.app"), b = dir.appendingPathComponent("b.app")
    defer { try? FileManager.default.removeItem(at: dir) }
    try await Sample.make(a, "0.5.0", needs: "99.0"); try await Sample.make(b, "0.5.0")
    #expect(throws: UpdateProblem.needs("99.0")) { try Updater.check(a, version: "0.5.0", id: Sample.id, signer: nil) }
    #expect(throws: Never.self) { try Updater.check(b, version: "0.5.0", id: Sample.id, signer: nil) }
    let h = try FileHandle(forWritingTo: b.appendingPathComponent("Contents/MacOS/Karb"))
    try h.seek(toOffset: 600); try h.write(contentsOf: Data([1, 2, 3, 4])); try h.close()
    #expect(throws: UpdateProblem.wrongFile) { try Updater.check(b, version: "0.5.0", id: Sample.id, signer: nil) }
}

@Test func onlyAnAppInItsPlaceCanBeReplaced() throws {
    let f = FileManager.default, dir = f.temporaryDirectory.appendingPathComponent(UUID().uuidString), app = dir.appendingPathComponent("Karb.app")
    try f.createDirectory(at: app, withIntermediateDirectories: true)
    defer { try? f.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.path); try? f.removeItem(at: dir) }
    #expect(Updater.canReplace(app) && !Updater.canReplace(dir))
    #expect(!Updater.canReplace(URL(fileURLWithPath: "/private/var/folders/x/AppTranslocation/1/d/Karb.app")) && !Updater.canReplace(URL(fileURLWithPath: "/System/Applications/Notes.app")))
    try f.setAttributes([.posixPermissions: 0o555], ofItemAtPath: dir.path)
    #expect(!Updater.canReplace(app))
}

/// Stands in for /usr/bin/open: writes down which version is opened, and reports back like a started Karb when `works`.
@Test(arguments: [true, false]) func theOldVersionComesBackWhenTheNewOneDoesNotStart(works: Bool) async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("karb 'restart' \(UUID().uuidString)"), app = dir.appendingPathComponent("Karb.app"), folder = dir.appendingPathComponent("folder"), log = dir.appendingPathComponent("log")
    defer { try? FileManager.default.removeItem(at: dir) }
    try await Sample.make(app, "0.5.0"); try await Sample.make(folder.appendingPathComponent(Updater.old), "0.4.0")
    let open = dir.appendingPathComponent("open")
    try "#!/bin/sh\n/usr/bin/plutil -extract CFBundleShortVersionString raw \"$1/Contents/Info.plist\" >> '\(log.path.replacingOccurrences(of: "'", with: "'\\''"))'\n\(works ? "touch '\(folder.path.replacingOccurrences(of: "'", with: "'\\''"))/started'" : "")\n".write(to: open, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: open.path)
    // A process that has just ended, like the Karb that quit.
    let gone = Process(); gone.executableURL = URL(fileURLWithPath: "/usr/bin/true"); try gone.run(); gone.waitUntilExit()
    let r = await Shell.run("/bin/sh", Updater.restartArguments(app, .init(folder: folder, app: app), pid: gone.processIdentifier, tenths: 5, open: open.path))
    #expect(r.ok, "\(r.err)")
    #expect(Sample.version(app) == (works ? "0.5.0" : "0.4.0") && !FileManager.default.fileExists(atPath: folder.path))
    #expect(try String(contentsOf: log, encoding: .utf8) == (works ? "0.5.0\n" : "0.5.0\n0.4.0\n"))
}

extension NotchBehaviour {
    @MainActor @Test func oneClickUpdatesAndTheNewVersionSaysSo() async throws {
        let p = Prefs.shared, was = p.d.tellUpdates, name = "karb.tests.install", store = try #require(UserDefaults(suiteName: name)), s = try await Sample(), live = LiveCenter.shared
        store.removePersistentDomain(forName: name)
        defer { p.d.tellUpdates = was; store.removePersistentDomain(forName: name); live.hideUpdate(); live.demo(nil); s.clean() }
        p.d.tellUpdates = true
        let u = UpdateService(current: "0.4.0", store: store), r = try s.release()
        var restarted: [String]?
        u.app = s.app; u.ask = { r }; u.announce = { _ in true }; u.relaunch = { restarted = $0 }
        func wait(_ what: () -> Bool) async throws { for _ in 0..<600 where !what() { try await Task.sleep(for: .milliseconds(20)) }; try #require(what()) }
        await u.check(); #expect(u.available == "0.5.0" && u.installable)
        // Stopped on the way, nothing has changed and it can be started again.
        u.update(); #expect(live.update && live.current?.kind == .update)
        try await wait { if case .working(let v) = u.stage { v > 0.2 } else { false } }
        u.cancel(); #expect(u.stage == .none && !live.update)
        try await Task.sleep(for: .milliseconds(400)); #expect(u.stage == .none && Sample.version(s.app) == "0.4.0" && restarted == nil)
        // Without a connection the old version stays.
        var broken = r; broken.file = s.dir.appendingPathComponent("nothing"); u.demo(.none, broken)
        u.update(); try await wait { u.stage == .failed(.offline) }; #expect(!live.update && Sample.version(s.app) == "0.4.0")
        u.demo(.failed(.offline), r)
        u.update(); try await wait { restarted != nil }
        #expect(u.stage == .restarting && Sample.version(s.app) == "0.5.0" && !live.update)
        let folder = URL(fileURLWithPath: try #require(restarted)[5])
        defer { try? FileManager.default.removeItem(at: folder) }
        // The new version reports back, and the old one would say that it is back.
        let pending = try #require(store.dictionary(forKey: "update.pending")), new = UpdateService(current: "0.5.0", store: store)
        new.pause = { try? await Task.sleep(for: .seconds($0 > 10 ? 30 : 0.02)) }
        new.arrive(); #expect(new.stage == .done && new.available == nil && store.dictionary(forKey: "update.pending") == nil)
        try await wait { FileManager.default.fileExists(atPath: folder.appendingPathComponent(Updater.started).path) }
        try await wait { live.update }
        store.set(pending, forKey: "update.pending")
        let old = UpdateService(current: "0.4.0", store: store); old.arrive(); #expect(old.stage == .failed(.notStarted))
        let calm = UpdateService(current: "0.4.0", store: store); calm.arrive(); #expect(calm.stage == .none)
    }

    @MainActor @Test func theUpdateHasRoomOnTheIslandAndLeavesItToOthers() async throws {
        let live = LiveCenter.shared, vm = NotchVM(screen: try #require(NSScreen.screens.first), width: 1470, notch: CGSize(width: 179, height: 32))
        defer { live.hideUpdate(); live.demo(nil) }
        live.demo(nil); live.showUpdate()
        #expect(vm.size(.closed) == CGSize(width: 300, height: 90) && vm.reachBelow != nil)
        // Over a window's tabs only the ring beside the camera stays.
        vm.crowded = true; #expect(vm.size(.closed) == CGSize(width: 255, height: 32) && vm.reachBelow != nil); vm.crowded = false
        live.demo(LiveItem(id: "level", kind: .level(icon: "speaker", value: 0.5))); #expect(live.current?.id == "level")
        live.demo(nil); #expect(live.current?.kind == .update)
        live.hideUpdate(); #expect(live.current?.kind != .update)
    }
}
