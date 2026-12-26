import AppKit
import os
import Testing
@testable import Karb

/// Reports files the way a browser does, through macOS itself, but for a folder and under a name that nothing else listens to.
@MainActor private final class Browser {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("karb-downloads-" + UUID().uuidString), word = "karb.test." + UUID().uuidString
    let d: Downloads
    var opened: [URL] = [], shown: [[URL]] = []
    private var running: [Progress] = []

    init() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        d = Downloads(folder: folder, finished: word)
        d.seen = { true }
        d.waits = (began: 0.4, done: 1, word: 0.5, together: 0.5, offer: 30)
        d.openFile = { [weak self] in self?.opened.append($0); return true }
        d.showFiles = { [weak self] in self?.shown.append($0) }
        d.listen(true)
    }
    func begin(_ name: String, _ total: Int64 = 1000, kind: Progress.FileOperationKind = .downloading) -> Progress {
        let p = Progress(parent: nil, userInfo: nil)
        p.totalUnitCount = total; p.kind = .file; p.fileURL = folder.appendingPathComponent(name); p.fileOperationKind = kind; p.isCancellable = true
        p.publish()
        running.append(p)
        return p
    }
    func end(_ p: Progress) { running.removeAll { $0 === p }; p.unpublish() }
    func tell(_ name: String) { DistributedNotificationCenter.default().postNotificationName(.init(word), object: folder.appendingPathComponent(name).path, userInfo: nil, deliverImmediately: true) }
    func stop() { running.forEach { $0.unpublish() }; d.listen(false); try? FileManager.default.removeItem(at: folder) }
}

@MainActor private func soon(_ ok: () -> Bool) async -> Bool {
    for _ in 0..<200 { if ok() { return true }; try? await Task.sleep(for: .milliseconds(20)) }
    return false
}
@MainActor private func never(_ s: Double, _ wrong: () -> Bool) async -> Bool {
    for _ in 0..<Int(s / 0.02) { if wrong() { return false }; try? await Task.sleep(for: .milliseconds(20)) }
    return true
}

@Suite(.serialized) @MainActor struct DownloadBehaviour {
    @Test func followsAFileLikeChromeReportsIt() async throws {
        let b = try Browser(), d = b.d
        defer { b.stop() }
        var looks = 0; d.onNews = { looks += 1 }
        let p = b.begin("Unconfirmed 4711.crdownload")
        #expect(await soon { d.news == .began } && d.count == 1 && d.going && d.canCancel && d.strip)
        p.completedUnitCount = 400
        #expect(await soon { d.meter.now.got == 400 } && d.meter.now.total == 1000 && d.meter.now.name == nil && d.meter.now.percent == "40%")
        #expect(await soon { d.news == nil } && d.going) // after the announcement only the ring is left
        p.completedUnitCount = 960
        #expect(await soon { d.meter.now.left != nil })
        b.end(p) // Chrome stops reporting a little before the end, and the name comes later
        try await Task.sleep(for: .milliseconds(200))
        #expect(d.count == 1 && d.done == nil)
        b.tell("Raport próbny.pdf")
        #expect(await soon { d.news == .done } && d.count == 0 && !d.going)
        #expect(d.done?.files.map(\.lastPathComponent) == ["Raport próbny.pdf"] && d.done?.bytes == 1000 && d.done?.title == "Raport próbny.pdf")
        #expect(await soon { d.news == nil } && d.strip && looks == 2) // the open notch still offers it
        d.open()
        #expect(b.opened == [b.folder.appendingPathComponent("Raport próbny.pdf")] && !d.strip)
    }

    @Test func filesFromOneClickAreOneMessage() async throws {
        let b = try Browser(), d = b.d
        defer { b.stop() }
        let l = [b.begin("Unconfirmed 1.crdownload", 100), b.begin("Unconfirmed 2.crdownload", 200), b.begin("Unconfirmed 3.crdownload", 300)]
        #expect(await soon { d.count == 3 && d.news == .began })
        l[0].completedUnitCount = 100
        #expect(await soon { d.meter.now.got == 100 } && d.meter.now.total == 600)
        b.end(l[0]); b.tell("a.jpg")
        #expect(await never(0.7) { d.news == .done || d.count != 3 }) // two are still missing
        // A busy Mac brings the word about a file later, or before the last numbers. Here it has the time to bring everything in turn.
        d.waits.word = 4
        for (p, n, got) in [(l[2], "c.jpg", Int64(400)), (l[1], "b.jpg", Int64(600))] {
            p.completedUnitCount = p.totalUnitCount
            #expect(await soon { d.meter.now.got == got })
            b.end(p); b.tell(n)
        }
        #expect(await soon { d.news == .done } && d.done?.bytes == 600 && Set(d.done?.files.map(\.lastPathComponent) ?? []) == ["a.jpg", "b.jpg", "c.jpg"])
        d.reveal()
        #expect(b.shown.first?.count == 3 && b.opened.isEmpty && !d.strip && d.news == nil)
    }

    @Test func cancellingReachesTheBrowserAndSaysNothing() async throws {
        let b = try Browser(), d = b.d
        defer { b.stop() }
        d.waits.began = 30
        let p = b.begin("Unconfirmed 5.crdownload"), told = OSAllocatedUnfairLock(initialState: false)
        p.cancellationHandler = { told.withLock { $0 = true } }
        #expect(await soon { d.canCancel && d.news == .began })
        d.cancel()
        #expect(await soon { told.withLock { $0 } })
        b.end(p)
        #expect(await soon { d.count == 0 } && !d.going && !d.strip && d.news == nil)
        // Cancelled in the browser itself: it only stops reporting.
        let q = b.begin("Unconfirmed 6.crdownload"); q.completedUnitCount = 300
        #expect(await soon { d.count == 1 })
        b.end(q)
        #expect(await soon { d.count == 0 } && d.done == nil)
        #expect(await never(0.5) { d.news == .done })
    }

    /// Safari puts the name into the name of the unfinished file, and some programs send no word at the end.
    @Test func aKnownNameNeedsNoWordAtTheEnd() async throws {
        let b = try Browser(), d = b.d
        defer { b.stop() }
        let p = b.begin("Umowa.docx.download")
        #expect(await soon { d.meter.now.name == "Umowa.docx" })
        p.completedUnitCount = 1000
        #expect(await soon { d.meter.now.got == 1000 })
        b.end(p)
        #expect(await soon { d.news == .done } && d.done?.files == [b.folder.appendingPathComponent("Umowa.docx")])
    }

    @Test func quickFilesOtherWorkAndTheSwitch() async throws {
        let b = try Browser(), d = b.d
        defer { b.stop() }
        // Long enough for a busy Mac to look while the message is still there.
        d.waits.done = 5
        let copy = b.begin("Film.mov", kind: .copying)
        #expect(await never(1.5) { d.count > 0 || d.news != nil })
        b.end(copy)
        // Too small for any progress. The next one, right after it, is counted together with it.
        b.tell("Bilet.pdf")
        #expect(await soon { d.news == .done } && d.done?.title == "Bilet.pdf" && d.done?.bytes == nil)
        b.tell("Mapa.pdf")
        #expect(await soon { d.done?.files.count == 2 })
        b.tell("Mapa.pdf")
        #expect(await never(0.2) { d.done?.files.count != 2 })
        // Later, but while the message is still there: on its own again.
        try await Task.sleep(for: .milliseconds(700)); #expect(d.news == .done)
        b.tell("Faktura.pdf")
        #expect(await soon { d.done?.title == "Faktura.pdf" })
        d.listen(false)
        #expect(!d.strip && d.news == nil)
        b.tell("Cicho.pdf"); let p = b.begin("Unconfirmed 7.crdownload")
        #expect(await never(1) { d.strip || d.news != nil })
        b.end(p)
    }

    /// Whoever comes back to the Mac still learns about a file that arrived in the meantime.
    @Test func arrivedWhileTheScreenWasDark() async throws {
        let b = try Browser(), d = b.d
        defer { b.stop() }
        var on = true; d.seen = { on }; d.waits.offer = 0.4; d.waits.together = 0
        b.tell("Wcześniej.zip")
        #expect(await soon { d.news == .done })
        on = false
        b.tell("Kopia.zip")
        #expect(await soon { d.done?.title == "Kopia.zip" })
        b.tell("Druga.zip")
        #expect(await soon { d.done?.files.count == 2 })
        #expect(await never(1.2) { d.done?.files.count != 2 } && d.news == nil) // waits as long as it takes
        on = true; d.catchUp()
        #expect(d.news == .done)
        #expect(await soon { d.done == nil })
    }
}

/// The ring moves outside Karb: a value sets off one short movement, and one too small to be seen sets off none.
@MainActor @Test func ringMovesOnlyWhenItCanBeSeen() throws {
    let v = RingArc.ArcView(frame: NSRect(x: 0, y: 0, width: 16, height: 16)), red = NSColor.red.cgColor
    let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 50, height: 50), styleMask: .borderless, backing: .buffered, defer: true)
    w.isReleasedWhenClosed = false
    w.contentView?.addSubview(v); v.layout()
    #expect(v.arc.isHidden && v.arc.path?.boundingBox.width == 16)
    v.update(0.3, 2, red, pace: 0.5)
    let first = try #require(v.arc.animation(forKey: "value"))
    #expect(!v.arc.isHidden && v.arc.strokeEnd == 0.3 && first.duration == 0.5)
    v.arc.removeAllAnimations()
    v.update(0.302, 2, red, pace: 0.5); #expect(v.arc.animation(forKey: "value") == nil && v.arc.strokeEnd == 0.3)
    v.update(1, 2, red, pace: 0); #expect(v.arc.animation(forKey: "value") == nil && v.arc.strokeEnd == 1) // Reduce motion
    v.update(0, 2, red, pace: 0.5); #expect(v.arc.isHidden)
}

@Test func downloadNamesAndNumbers() {
    func name(_ s: String) -> String? { Downloads.name(URL(fileURLWithPath: "/x/" + s)) }
    #expect(name("Unconfirmed 123456.crdownload") == nil && name("Raport.pdf.crdownload") == "Raport.pdf" && name("Raport.pdf.download") == "Raport.pdf")
    #expect(name("Xy3kQ.pdf.part") == nil && name("Raport.pdf") == "Raport.pdf" && name("Kopia 1.2.zip.download") == "Kopia 1.2.zip")
    func plain(_ s: String) -> String { s.replacingOccurrences(of: ",", with: ".") }
    #expect(plain(Downloads.size(24_000_000)) == "24 MB" && plain(Downloads.size(3_440_000_000)) == "3.4 GB" && plain(Downloads.size(850_000)) == "850 KB" && plain(Downloads.size(8_000_000)) == "8 MB")
    // In front of a total: the same unit and always as many digits, so that the text does not jump about.
    #expect(plain(Downloads.size(13_200_000, of: 24_000_000)) == "13" && plain(Downloads.size(400_000, of: 8_500_000)) == "0.4" && plain(Downloads.size(2_000_000_000, of: 3_400_000_000)) == "2.0")
    #expect([0.2, 4, 9.4, 12, 57, 58, 90, 3600, 5000, 40000].map(Downloads.time) == ["1 s", "4 s", "9 s", "10 s", "55 s", "1 min", "2 min", "1 h", "1 h 23 min", "11 h"])
    let t = Date.now
    #expect(Downloads.left([(t, 0), (t + 1, 100)], 1000) == nil) // too early to say
    #expect(Downloads.left([(t, 100), (t + 2, 100)], 1000) == nil) // paused
    #expect(Downloads.left([(t, 0), (t + 1, 100), (t + 2, 200)], 1000) == 8)
}

extension NotchBehaviour {
    @MainActor @Test(.enabled(if: !NSScreen.screens.isEmpty)) func downloadsOnTheIsland() async throws {
        let p = Prefs.shared, prefs = p.d, live = LiveCenter.shared, d = Downloads.shared, m = MediaService.shared, screen = NSScreen.screens[0], n = NotchController(screen: screen), vm = n.vm
        let half = Downloads.Reading(got: 13, total: 24), file = Downloads.Done(files: [URL(fileURLWithPath: "/x/Raport.pdf")], bytes: 24)
        defer { n.destroy(); p.d = prefs; m.playing = false; d.demo(nil); live.demo(nil) }
        n.pointer = { NSPoint(x: screen.frame.midX, y: screen.frame.minY) }
        p.d.musicIsland = .large; p.d.idleIsland = IslandLayout(); p.d.makeRoom = true; m.playing = false; live.demo(nil); d.demo(nil)
        let bar = vm.notch.height
        #expect(live.current == nil)
        d.demo(.began, count: 1, half)
        #expect(live.current?.kind == .download && vm.size(.closed).height == bar + NotchVM.largeSize.height)
        d.demo(nil, count: 1, half)
        #expect(live.current?.kind == .download && vm.size(.closed).height == bar)
        // While music plays its island stays, and the ring stands in place of the bars. Without bars they take turns.
        m.playing = true
        #expect(live.current?.kind == .media && vm.size(.closed).height == bar + IslandLayout.large.extra)
        p.d.musicIsland = IslandLayout(left: [.cover], right: [.next]); m.playing = false; #expect(live.current?.kind == .download)
        // A browser lies right below the menu bar: the start does not reach over it, and the end only with the name, like other short notices.
        let browser = [CGRect(x: 0, y: vm.housing.height + 4, width: screen.frame.width, height: 600)]
        d.demo(.began, count: 1, half); n.makeRoom { browser }
        #expect(vm.crowded && vm.size(.closed).height == bar)
        d.demo(.done, done: file); n.makeRoom { browser }
        #expect(vm.crowded && vm.size(.closed).height == bar + 24 && live.current.flatMap { vm.below($0) } == "Raport.pdf")
        n.makeRoom { [] }; n.makeRoom { [] }
        #expect(!vm.crowded && vm.size(.closed).height == bar + NotchVM.largeSize.height && live.current.flatMap { vm.below($0) } == nil)
        // The strip in the open notch adds to its height below everything else.
        d.demo(nil); vm.open(.dashboard); vm.pinned = true
        let plain = vm.size.height
        d.demo(nil, count: 1, half); #expect(vm.size.height == plain + NotchVM.noticeBar)
        d.demo(nil, done: file); #expect(vm.size.height == plain + NotchVM.noticeBar)
        d.demo(nil); #expect(vm.size.height == plain)
    }
}
