import AppKit
import SwiftUI
import Testing
@testable import Karb

/// A Karb marked as a download, in a folder like the ones macOS makes up for apps it does not know yet, and another folder that
/// stands in for Applications.
private struct Doorstep {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("karb move \(UUID().uuidString)")
    var app: URL { dir.appendingPathComponent("AppTranslocation/1/d/Karb.app") }
    var apps: URL { dir.appendingPathComponent("Apps") }
    var home: URL { apps.appendingPathComponent("Karb.app") }

    init(old: String? = nil) async throws {
        try await Sample.make(app, "0.5.0")
        try FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true)
        if let old { try await Sample.make(home, old) }
        for u in [app, app.appendingPathComponent("Contents/MacOS/Karb")] { Self.mark(u, "02c1") }
    }
    static func mark(_ u: URL, _ flags: String) { let v = "\(flags);69000000;Safari;"; setxattr(u.path, "com.apple.quarantine", v, v.utf8.count, 0, 0) }
    static func marked(_ u: URL) -> Bool { getxattr(u.path, "com.apple.quarantine", nil, 0, 0, 0) >= 0 }
    @MainActor func move(old: String? = nil, store: UserDefaults? = nil) -> Move {
        let m = Move(app, id: Sample.id, version: "0.5.0", old: old, target: Mover.target(for: app, id: Sample.id, folders: [apps]), store: store)
        m.quitOthers = { true }; m.pause = { _ in }
        return m
    }
    func clean() { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: apps.path); try? FileManager.default.removeItem(at: dir) }
}

@Test func onlyPlacesThatAppsPassThroughCount() async throws {
    let home = URL(fileURLWithPath: "/Users/somebody")
    #expect(Mover.isPassing(URL(fileURLWithPath: "/private/var/folders/x/T/AppTranslocation/1/d/Karb.app"), home: home))
    #expect(Mover.isPassing(home.appendingPathComponent("Downloads/Karb.app"), home: home) && Mover.isPassing(home.appendingPathComponent("Desktop/Karb.app"), home: home))
    #expect(!Mover.isPassing(home.appendingPathComponent("Applications/Karb.app"), home: home) && !Mover.isPassing(home.appendingPathComponent("Downloads/tools/Karb.app"), home: home))
    let there = try #require(FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: "/Applications"), includingPropertiesForKeys: nil).first { $0.pathExtension == "app" })
    #expect(!Mover.isPassing(there))

    // The disk image itself.
    let s = try await Sample(), disk = s.dir.appendingPathComponent("mounted")
    defer { s.clean() }
    // Now and then macOS is busy with another disk image, see Updater.
    var mounted = false
    for _ in 0..<8 where !mounted {
        mounted = await Shell.run("/usr/bin/hdiutil", ["attach", "-readonly", "-nobrowse", "-noautoopen", "-quiet", "-mountpoint", disk.path, s.image.path]).ok
        if !mounted { try await Task.sleep(for: .seconds(1)) }
    }
    try #require(mounted)
    #expect(Mover.isPassing(disk.appendingPathComponent("Karb.app")) && !Mover.isPassing(s.app))
    await Shell.run("/usr/bin/hdiutil", ["detach", "-force", "-quiet", disk.path])
}

@Test func aKarbFromTheDiskImageKnowsWhatIsInApplications() async throws {
    let d = try await Doorstep()
    defer { d.clean() }
    func start(_ v: String = "0.5.0") -> Mover.Start { Mover.start(d.app, version: v, id: Sample.id, folders: [d.dir.appendingPathComponent("none"), d.apps]) }
    #expect(start() == .offer(replacing: nil))
    try await Sample.make(d.home, "0.4.0")
    #expect(start() == .offer(replacing: "0.4.0") && start("0.4.0") == .open(d.home) && start("0.3.9") == .open(d.home))
    // Dragged there but never allowed: opening that one would only bring the warning back.
    for f in ["0381", "0281", "0083"] { Doorstep.mark(d.home, f); #expect(start("0.4.0") == .offer(replacing: nil), "\(f)") }
    // Put there in a way that still makes macOS run it from a made-up place.
    for f in ["02c1", "00c3"] { Doorstep.mark(d.home, f); #expect(start("0.4.0") == .offer(replacing: nil), "\(f)") }
    for f in ["03c1", "01c3", "0141"] { Doorstep.mark(d.home, f); #expect(start("0.4.0") == .open(d.home), "\(f)") }
    #expect(Mover.start(d.home, version: "0.5.0", id: Sample.id, folders: [d.apps]) == .stay)
    #expect(Mover.start(d.app, version: "0.5.0", id: "app.karb.other", folders: [d.apps]) == .offer(replacing: nil))
}

@Test func karbGoesWhereTheUserMayPutIt() async throws {
    let d = try await Doorstep(old: "0.4.0"), own = d.dir.appendingPathComponent("Own")
    defer { d.clean() }
    func target(_ f: [URL]) -> URL { Mover.target(for: d.app, id: Sample.id, folders: f) }
    #expect(target([d.apps, own]) == d.home)
    // The one that is there is replaced, also in the user's own folder.
    #expect(target([d.dir.appendingPathComponent("disk"), d.apps]) == d.home)
    try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: d.apps.path)
    #expect(target([d.apps, own]) == own.appendingPathComponent("Karb.app"))
    let r = try await Mover.copy(d.app, to: target([d.apps, own]), version: "0.5.0", id: Sample.id)
    #expect(try !Mover.put(r, at: target([d.apps, own])) && Sample.version(own.appendingPathComponent("Karb.app")) == "0.5.0")
    try? FileManager.default.removeItem(at: r.folder)
}

@Test func theWayLeadsThroughTheNotchIntoTheFolder() {
    let s = PassScene.place(at: 0), m = PassScene.place(at: PassScene.lift + PassScene.flight / 2), e = PassScene.place(at: PassScene.length)
    func near(_ p: CGPoint, _ x: CGFloat, _ y: CGFloat, _ by: CGFloat) -> Bool { hypot(p.x - x, p.y - y) < by }
    #expect(near(s.point, 122, 214, 1) && s.scale == 1)
    #expect(near(m.point, 280, 112, 4) && m.scale < 0.65)
    // Sunk behind the front of the folder.
    #expect(abs(e.point.x - 438) < 1 && e.point.y > 220 && e.way == 1)
    let x = stride(from: 0, through: PassScene.length, by: 0.05).map { PassScene.place(at: $0).point.x }
    #expect(zip(x, x.dropFirst()).allSatisfy { $0 <= $1 + 0.01 })
}

/// scripts/disk-window.swift makes these from the scene. When that changes, they have to be made again.
@Test func theWindowOfTheDiskImageFitsTheScene() throws {
    let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Resources/disk")
    let d = try Data(contentsOf: dir.appendingPathComponent("DS_Store"))
    func place(_ name: String) throws -> CGPoint {
        let r = try #require(d.range(of: name.data(using: .utf16BigEndian)! + Data("Ilocblob".utf8)))
        func number(_ i: Int) -> CGFloat { d[(r.upperBound + i)..<(r.upperBound + i + 4)].reduce(0) { $0 * 256 + CGFloat($1) } }
        return CGPoint(x: number(4), y: number(8))
    }
    #expect(try place("Karb.app") == PassScene.start && place("Applications") == PassScene.end)
    let r = try #require(d.range(of: Data("icvpblob".utf8))), size = d[r.upperBound..<(r.upperBound + 4)].reduce(0) { $0 * 256 + Int($1) }
    let view = try #require(PropertyListSerialization.propertyList(from: d[(r.upperBound + 4)..<(r.upperBound + 4 + size)], format: nil) as? [String: Any])
    #expect(view["iconSize"] as? CGFloat == PassScene.icon && view["backgroundType"] as? Int == 2)
    let picture = try #require(NSImage(contentsOf: dir.appendingPathComponent("karb.tiff"))).representations
    #expect(picture.map(\.pixelsWide).sorted() == [560, 1120] && picture.allSatisfy { $0.size.width == PassScene.size.width && $0.size.height >= PassScene.size.height })
}

extension NotchBehaviour {
    @MainActor @Test func oneClickTakesKarbToApplications() async throws {
        let name = "karb.tests.move", store = try #require(UserDefaults(suiteName: name)), d = try await Doorstep()
        store.removePersistentDomain(forName: name)
        defer { store.removePersistentDomain(forName: name); d.clean() }
        func wait(_ what: () -> Bool) async throws { for _ in 0..<600 where !what() { try await Task.sleep(for: .milliseconds(20)) }; try #require(what()) }

        // A new one: whole, and without the mark, so macOS does not ask again.
        var after: [String]?
        let m = d.move(store: store)
        m.leave = { after = $0 }
        #expect(m.stage == .asking && m.target == d.home)
        m.start(); #expect(m.stage == .moving)
        try await wait { after != nil }
        #expect(m.stage == .done && Sample.version(d.home) == "0.5.0" && Doorstep.marked(d.app))
        #expect(!Doorstep.marked(d.home) && !Doorstep.marked(d.home.appendingPathComponent("Contents/MacOS/Karb")))
        #expect(throws: Never.self) { try Updater.check(d.home, version: "0.5.0", id: Sample.id, signer: nil) }
        var note = try #require(store.dictionary(forKey: "update.pending"))
        #expect(note["version"] as? String == "0.5.0" && note["moved"] as? Bool == true && note["folder"] == nil && note["disk"] == nil)
        #expect(after?[4] == d.home.path && after?[6] == "0")

        // In place of an older one, which waits until the new one runs.
        try FileManager.default.removeItem(at: d.home); try await Sample.make(d.home, "0.4.0"); after = nil
        let n = d.move(old: "0.4.0", store: store)
        n.leave = { after = $0 }
        n.start(); try await wait { after != nil }
        note = try #require(store.dictionary(forKey: "update.pending"))
        let folder = URL(fileURLWithPath: try #require(note["folder"] as? String))
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(Sample.version(d.home) == "0.5.0" && Sample.version(folder.appendingPathComponent(Updater.old)) == "0.4.0" && after?[6] == "400")
    }

    @MainActor @Test func aMoveThatDoesNotWorkLeavesEverythingAsItWas() async throws {
        let d = try await Doorstep(old: "0.4.0")
        defer { d.clean() }
        func ends(_ m: Move) async throws -> Move.Stage { m.start(); for _ in 0..<600 where m.stage == .moving { try await Task.sleep(for: .milliseconds(20)) }; return m.stage }
        // The old Karb does not quit.
        let m = d.move(old: "0.4.0")
        m.quitOthers = { false }
        #expect(try await ends(m) == .failed && Sample.version(d.home) == "0.4.0")
        // Nobody may change the folder.
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: d.apps.path)
        let closed = Move(d.app, id: Sample.id, version: "0.5.0", old: nil, target: d.home, store: nil)
        closed.quitOthers = { true }; closed.pause = { _ in }
        #expect(try await ends(closed) == .failed && Sample.version(d.home) == "0.4.0")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: d.apps.path)
        // Another app that has the same name.
        let other = Move(d.app, id: "app.karb.other", version: "0.5.0", old: nil, target: d.home, store: nil)
        other.quitOthers = { true }; other.pause = { _ in }
        #expect(try await ends(other) == .failed && Sample.version(d.home) == "0.4.0")
        // It can be tried again.
        m.quitOthers = { true }
        #expect(try await ends(m) == .done && Sample.version(d.home) == "0.5.0")
    }

    @MainActor @Test func afterTheMoveTheIslandSaysThatKarbIsReady() async throws {
        let name = "karb.tests.moved", store = try #require(UserDefaults(suiteName: name)), live = LiveCenter.shared, vm = NotchVM(screen: try #require(NSScreen.screens.first), width: 1470, notch: CGSize(width: 179, height: 32))
        store.removePersistentDomain(forName: name)
        defer { store.removePersistentDomain(forName: name); live.hideUpdate(); live.demo(nil) }
        live.demo(nil); live.hideUpdate()
        store.set(["version": "0.5.0", "moved": true, "disk": "/Volumes/Karb"] as [String: Any], forKey: "update.pending")
        let u = UpdateService(current: "0.5.0", store: store)
        var gone: URL?
        u.pause = { _ in await Task.yield() }; u.putAway = { gone = $0 }
        u.arrive()
        #expect(u.stage == .moved && store.dictionary(forKey: "update.pending") == nil)
        for _ in 0..<100 where !live.update || gone == nil { try await Task.sleep(for: .milliseconds(20)) }
        #expect(live.update && live.current?.kind == .update && gone?.path == "/Volumes/Karb" && vm.size(.closed).height == 90)
        // Once only.
        let again = UpdateService(current: "0.5.0", store: store); again.arrive(); #expect(again.stage == .none)
        // Karb may then run for weeks, so neither this nor an update keeps it from telling about the next version.
        let p = Prefs.shared, was = p.d.tellUpdates, next = Release(version: "0.6.0")
        defer { p.d.tellUpdates = was }
        p.d.tellUpdates = true
        store.set(["version": "0.5.0"] as [String: Any], forKey: "update.pending")
        let done = UpdateService(current: "0.5.0", store: store)
        var told: [String] = []
        done.pause = { _ in await Task.yield() }; done.ask = { next }
        done.announce = { told.append($0); return true }
        done.arrive(); #expect(done.stage == .done)
        for _ in 0..<200 where u.stage != .none || done.stage != .none { try await Task.sleep(for: .milliseconds(20)) }
        #expect(u.stage == .none && done.stage == .none)
        await done.look(); #expect(told == ["0.6.0"])
    }

    @MainActor @Test func karbCanAlsoBeDraggedOntoTheFolder() {
        #expect(MoveView.isOver(CGSize(width: 316, height: 0)) && MoveView.isOver(CGSize(width: 260, height: 40)))
        #expect(!MoveView.isOver(.zero) && !MoveView.isOver(CGSize(width: 200, height: 0)) && !MoveView.isOver(CGSize(width: 316, height: 90)))
    }
}
