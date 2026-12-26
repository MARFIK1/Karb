import AppKit
import SwiftUI

/// Files that browsers and other programs are downloading. They tell macOS about it themselves, which is also how the Dock knows,
/// so Karb needs no permission, does not look into the folder and keeps no list.
@MainActor final class Downloads: NSObject, ObservableObject {
    static let shared = Downloads()

    /// What the closed island says for a few seconds.
    enum News { case began, done }
    /// Files that have arrived. The open notch offers them for a while.
    struct Done: Equatable {
        var files: [URL]
        var bytes: Int64?
        @MainActor var title: String { files.count == 1 ? files[0].lastPathComponent : tr("%d files", files.count) }
    }
    /// How far everything together is.
    struct Reading: Equatable {
        var got: Int64 = 0
        /// Nil when a server does not say how much there is.
        var total: Int64?
        var left: Double?
        /// Safari tells the name from the start, Chrome and its relatives only at the end.
        var name: String?
        var part: Double? { total.map { $0 > 0 ? min(1, Double(got) / Double($0)) : 0 } }
    }
    /// On its own, because it changes twice a second and only the ring and the numbers have to follow.
    @MainActor final class Meter: ObservableObject { @Published fileprivate(set) var now = Reading() }

    @Published private(set) var news: News?
    /// Files on their way.
    @Published private(set) var count = 0
    /// The closed island shows them. One that stands still, as when it is paused, stays only in the open notch.
    @Published private(set) var going = false
    @Published private(set) var canCancel = false
    @Published private(set) var done: Done?
    let meter = Meter()
    /// The open notch has something to say about downloads.
    var strip: Bool { count > 0 || done != nil }

    private final class Item {
        let progress: Progress
        /// Files from one click belong together and are reported together.
        let group: Int
        let began = Date.now
        var moved = Date.now
        var got: Int64 = 0, total: Int64 = 0
        var name: String?
        /// The last few seconds, which tell the speed.
        var pace: [(at: Date, got: Int64)] = []
        var isDownload = false
        var ended: Date?
        var file: URL?
        init(_ p: Progress, group: Int) { progress = p; self.group = group }
        /// A browser may stop reporting shortly before the end.
        var nearlyWhole: Bool { total <= 0 || Double(got) >= Double(total) * 0.9 }
        var whole: Bool { total > 0 && got >= total }

        func read() {
            let now = Date.now
            // macOS fetches the name and the kind only after somebody has asked for them once.
            _ = progress.userInfo
            let g = max(0, progress.completedUnitCount)
            if g != got { moved = now }
            got = g
            total = max(0, progress.totalUnitCount)
            name = progress.fileURL.flatMap(Downloads.name)
            pace.append((now, g))
            pace.removeAll { now.timeIntervalSince($0.at) > 6 }
        }
    }
    private var items: [Item] = []
    private var groups = 0
    private var token: Any?
    private var timer: Timer?
    private var newsEnds: Task<Void, Never>?, doneEnds: Task<Void, Never>?
    /// Something arrived while nobody could see the island.
    private var unseen = false
    private var announced = Date.distantPast
    private var bag: Any?, seenBag: Any?

    private let folder: URL
    private let finished: Notification.Name
    /// Seconds: both announcements, waiting for word after the end, between files that count together, and how long a file is offered. Shorter in tests.
    var waits = (began: 2.2, done: 5.0, word: 1.2, together: 1.5, offer: 300.0)
    /// The island may lie over a window, so somebody has to look at the windows before it grows.
    var onNews: () -> Void = {}
    /// Replaced in tests.
    var openFile: (URL) -> Bool = { NSWorkspace.shared.open($0) }
    var showFiles: ([URL]) -> Void = { NSWorkspace.shared.activateFileViewerSelecting($0) }
    var seen: () -> Bool = { Display.shared.seen }

    init(folder: URL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first ?? URL(fileURLWithPath: NSHomeDirectory()), finished: String = "com.apple.DownloadFileFinished") {
        self.folder = folder
        self.finished = Notification.Name(finished)
    }

    func start() {
        guard !Demo.active else { return }
        bag = Prefs.shared.$d.map(\.liveDownloads).removeDuplicates().sink { [weak self] in self?.listen($0) }
        seenBag = Display.shared.$seen.dropFirst().filter { $0 }.receive(on: RunLoop.main).sink { [weak self] _ in self?.catchUp() }
    }

    func listen(_ on: Bool) {
        let center = DistributedNotificationCenter.default()
        if on, token == nil {
            // macOS calls both blocks on the main thread.
            token = Progress.addSubscriber(forFileURL: folder) { [weak self] p in
                MainActor.assumeIsolated { self?.began(p) }
                return { [weak self] in MainActor.assumeIsolated { self?.ended(p) } }
            }
            // Karb is almost never the active app, and other apps get such messages late.
            center.addObserver(self, selector: #selector(arrived), name: finished, object: nil, suspensionBehavior: .deliverImmediately)
        } else if !on, let t = token {
            Progress.removeSubscriber(t)
            center.removeObserver(self, name: finished, object: nil)
            token = nil
            items = []; unseen = false
            forget()
            settle()
            if news != nil { show(nil) }
        }
    }

    // MARK: What the programs report

    private func began(_ p: Progress) {
        let now = Date.now
        items.removeAll { i in i.file == nil && i.ended.map { now.timeIntervalSince($0) > 60 } ?? false }
        let last = items.last { $0.ended == nil && now.timeIntervalSince($0.began) < 3 }
        if last == nil { groups += 1 }
        let i = Item(p, group: last?.group ?? groups)
        i.read()
        items.append(i)
        wind()
    }

    private func ended(_ p: Progress) {
        guard let i = items.first(where: { $0.progress === p }), i.ended == nil else { return }
        i.read()
        // Cancelled, or over before it was clear what it was. If that was a file after all, its name still comes.
        if p.isCancelled || !i.isDownload { drop(i) } else { i.ended = .now }
        settle()
    }

    /// Also comes for files that were too quick for any progress, and for ones that went to another folder.
    @objc private func arrived(_ n: Notification) {
        guard let path = n.object as? String, path.hasPrefix("/") else { return }
        let file = URL(fileURLWithPath: path), open = items.filter { $0.file == nil && $0.isDownload }
        func first(_ l: [Item]) -> Item? { l.min { $0.ended ?? .distantFuture < $1.ended ?? .distantFuture } }
        // By name, else the one that has just ended, else one that waited for the user's word, else one that is about to end.
        let i = open.first { $0.name == file.lastPathComponent }
            ?? first(open.filter { $0.ended != nil && isOn($0) })
            ?? first(open.filter { $0.ended != nil && $0.nearlyWhole })
            ?? open.first { $0.ended == nil && $0.whole }
        if let i { finish(i, file) } else { announce([file], nil) }
        settle()
    }

    // MARK: Keeping up

    /// Twice a second while something is on its way, and seldom while nobody can see the island.
    private func wind() {
        guard timer == nil, !items.isEmpty else { return }
        timer = Timer.scheduledTimer(withTimeInterval: seen() ? 0.5 : 5, repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.look() } }
    }

    private func look() {
        timer = nil
        let now = Date.now
        var new = false
        for i in items where i.ended == nil {
            i.read()
            guard !i.isDownload else { continue }
            // Copying and unpacking are reported in the same way.
            let kind = i.progress.fileOperationKind, late = now.timeIntervalSince(i.began) > 1.2
            if kind == .downloading || (kind == nil && late && Self.isPartial(i.progress.fileURL)) {
                i.isDownload = true
                if !i.progress.isOld { new = true }
            } else if kind != nil || late { drop(i) }
        }
        for i in items where i.file == nil && now.timeIntervalSince(i.ended ?? now) > waits.word {
            // Some programs say nothing at the end, but the name is known and all of it is there. With others the file may have been
            // cancelled, or the browser still asks whether to keep it.
            if let n = i.name, i.whole { finish(i, folder.appendingPathComponent(n)) } else { close(i.group) }
        }
        settle()
        if new { show(.began) }
        if items.contains(where: isOn) { wind() }
    }

    /// Counts as on its way: until the end, a moment longer while the browser gives the file its name, and as long as others from the same click are missing.
    private func isOn(_ i: Item) -> Bool { i.isDownload && (i.file != nil || i.ended.map { Date.now.timeIntervalSince($0) <= waits.word } ?? true) }

    private func finish(_ i: Item, _ file: URL) {
        i.file = file
        if i.ended == nil { i.ended = .now }
        i.got = max(i.got, i.total)
        close(i.group)
    }
    private func drop(_ i: Item) {
        items.removeAll { $0 === i }
        close(i.group)
    }
    /// Reports the files of one click when the last of them is there.
    private func close(_ g: Int) {
        let all = items.filter { $0.group == g && isOn($0) }
        guard !all.isEmpty, all.allSatisfy({ $0.file != nil }) else { return }
        items.removeAll { $0.group == g && $0.file != nil }
        announce(all.compactMap(\.file), all.map(\.got).reduce(0, +))
    }

    private func settle() {
        let on = items.filter(isOn), now = Date.now
        if on.count != count { withAnimation(.easeOut(duration: 0.2)) { count = on.count } }
        let g = on.contains { $0.ended != nil || now.timeIntervalSince($0.moved) < 30 }, c = on.contains { $0.ended == nil && $0.progress.isCancellable }
        if g != going { withAnimation(.spring(response: 0.38, dampingFraction: 0.82)) { going = g } }
        if c != canCancel { canCancel = c }
        guard !on.isEmpty else {
            // Cancelled while the island was still saying that it had started.
            if news == .began { show(nil) }
            return
        }
        var r = Reading(got: on.map(\.got).reduce(0, +))
        if on.allSatisfy({ $0.total > 0 }) {
            r.total = on.map(\.total).reduce(0, +)
            let times = on.filter { $0.ended == nil }.map { Self.left($0.pace, $0.total) }
            if !times.contains(where: { $0 == nil }) { r.left = times.compactMap { $0 }.max() }
        }
        if on.count == 1 { r.name = on[0].name }
        if r != meter.now { meter.now = r }
    }

    /// Seconds to go at the speed of the last few seconds. Nil until there is a speed.
    nonisolated static func left(_ pace: [(at: Date, got: Int64)], _ total: Int64) -> Double? {
        guard let a = pace.first, let b = pace.last else { return nil }
        let time = b.at.timeIntervalSince(a.at), bytes = Double(b.got - a.got)
        guard time >= 1.4, bytes > 0 else { return nil }
        return Double(max(0, total - b.got)) * time / bytes
    }

    // MARK: What the island says

    private func announce(_ files: [URL], _ bytes: Int64?) {
        // Files that come one right after another are counted together. A later one gets its own message, with a button to open it.
        let together = Date.now.timeIntervalSince(announced) < waits.together
        announced = .now
        if together || unseen, let d = done {
            let new = files.filter { !d.files.contains($0) }
            // Told twice about the same file.
            if !new.isEmpty {
                var sum: Int64?
                if let a = d.bytes, let b = bytes { sum = a + b }
                done = Done(files: d.files + new, bytes: sum)
            }
        } else { done = Done(files: files, bytes: bytes) }
        // Its time only starts once somebody can see it.
        guard seen() else { doneEnds?.cancel(); unseen = true; return }
        show(.done)
        offer()
    }

    /// Somebody is back: what has arrived in the meantime is news to them.
    func catchUp() {
        timer?.invalidate(); timer = nil
        if items.contains(where: isOn) { look() }
        guard unseen else { return }
        unseen = false
        show(.done)
        offer()
    }

    private func show(_ n: News?) {
        newsEnds?.cancel()
        withAnimation(n == nil ? .spring(response: 0.36, dampingFraction: 0.86) : .spring(response: 0.42, dampingFraction: 0.72)) {
            news = n
            if n != nil { onNews() }
        }
        guard let n else { return }
        let s = n == .began ? waits.began : waits.done
        newsEnds = Task { [weak self] in try? await Task.sleep(for: .seconds(s)); if !Task.isCancelled { self?.show(nil) } }
    }
    private func offer() {
        doneEnds?.cancel()
        doneEnds = Task { [weak self, waits] in try? await Task.sleep(for: .seconds(waits.offer)); if !Task.isCancelled { self?.forget() } }
    }
    private func forget() {
        doneEnds?.cancel()
        if done != nil { withAnimation(.easeOut(duration: 0.15)) { done = nil } }
    }

    // MARK: Buttons

    func open() {
        guard let f = done?.files.first else { return }
        // It may have been moved or deleted since.
        if !openFile(f) { _ = openFile(f.deletingLastPathComponent()) }
        if news == .done { show(nil) }
        forget()
    }
    func reveal() {
        guard let d = done else { return }
        showFiles(d.files)
        if news == .done { show(nil) }
        forget()
    }
    /// The program that downloads does it and also takes away the unfinished file.
    func cancel() { for i in items where i.ended == nil && i.progress.isCancellable { i.progress.cancel() } }

    // MARK: Names and numbers

    nonisolated private static let partial = ["crdownload", "download", "part", "partial", "opdownload"]
    nonisolated static func isPartial(_ u: URL?) -> Bool { u.map { partial.contains($0.pathExtension.lowercased()) } ?? false }
    /// What the file will be called. "Unconfirmed 1234.crdownload" says nothing about that, and Firefox puts letters of its own into "abc.part".
    nonisolated static func name(_ u: URL) -> String? {
        guard isPartial(u) else { return u.lastPathComponent }
        let n = u.deletingPathExtension()
        return u.pathExtension.lowercased() == "part" || n.pathExtension.isEmpty ? nil : n.lastPathComponent
    }

    /// "24 MB", or only the number when it stands before a total in the same unit.
    nonisolated static func size(_ b: Int64, of total: Int64? = nil) -> String {
        let all = Double(total ?? b)
        let unit: (name: String, size: Double) = all >= 999_500_000 ? ("GB", 1_000_000_000) : all >= 999_500 ? ("MB", 1_000_000) : ("KB", 1000)
        let whole = all / unit.size, digits = unit.name == "KB" || whole >= (unit.name == "GB" ? 100 : 9.95) ? 0 : 1
        let number = (Double(b) / unit.size).formatted(.number.precision(.fractionLength(total == nil ? 0...digits : digits...digits)).locale(regionLocale))
        return total == nil ? number + " " + unit.name : number
    }
    /// Rounded more the longer it takes, so that the number does not jump about.
    nonisolated static func time(_ s: Double) -> String {
        if s < 9.5 { return "\(max(1, Int(s.rounded()))) s" }
        if s < 57.5 { return "\(Int((s / 5).rounded()) * 5) s" }
        let m = max(1, Int((s / 60).rounded()))
        return m < 60 ? "\(m) min" : m % 60 == 0 || m >= 600 ? "\(m / 60) h" : "\(m / 60) h \(m % 60) min"
    }

    /// Sample data for pictures and tests.
    func demo(_ n: News?, count c: Int = 0, _ r: Reading = Reading(), done d: Done? = nil) {
        news = n; count = c; going = c > 0; canCancel = c > 0; meter.now = r; done = d
    }
}

@MainActor extension Downloads.Reading {
    /// "13 of 24 MB", or only what is there when the rest is unknown.
    var amount: String { total.map { tr("%@ of %@", Downloads.size(got, of: $0), Downloads.size($0)) } ?? Downloads.size(got) }
    var percent: String { part.map { "\(Int($0 * 100))%" } ?? Downloads.size(got) }
    var remaining: String? { left.map { tr("about %@ left", Downloads.time($0)) } }
}
