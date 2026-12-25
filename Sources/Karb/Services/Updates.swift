import AppKit
import Combine

/// Finds new versions of Karb: after a click on Check now, and once a day when that is turned on. Asks GitHub for the number of
/// the newest version. Installs one only after a click on Update.
@MainActor final class UpdateService: ObservableObject {
    static let shared = UpdateService()
    static let page = URL(string: "https://github.com/MARFIK1/Karb/releases/latest")!

    enum Stage: Equatable {
        case none
        /// Downloading and checking, from 0 to 1.
        case working(Double)
        /// The new version is in place and Karb is about to restart.
        case restarting
        /// This is the new version, right after the restart.
        case done
        /// This Karb has just come to Applications.
        case moved
        case failed(UpdateProblem)
    }

    @Published private(set) var release: Release?
    @Published private(set) var checked: Date?
    @Published private(set) var busy = false
    @Published private(set) var failed = false
    @Published private(set) var skipped: String?
    @Published private(set) var stage: Stage = .none
    /// macOS no longer counts a permission that Karb had before.
    @Published private(set) var lostAccess = false
    let current: String
    /// Replaced in tests.
    var ask: () async throws -> Release = UpdateService.newest
    var announce: (String) -> Bool = UpdateService.show
    var app = Bundle.main.bundleURL
    var relaunch: ([String]) -> Void = UpdateService.quit
    var pause: (Double) async -> Void = { try? await Task.sleep(for: .seconds($0)) }
    var putAway: (URL) async -> Void = Mover.putAway
    /// Sample pictures leave nothing behind.
    private let store: UserDefaults?
    private var timer: Timer?
    private var bag: Set<AnyCancellable> = []
    private var job: Task<Void, Never>?

    init(current: String? = nil, store: UserDefaults? = Demo.active ? nil : .standard) {
        self.current = current ?? Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
        self.store = store
        release = store?.data(forKey: "update.release").flatMap { try? JSONDecoder().decode(Release.self, from: $0) }
        skipped = store?.string(forKey: "update.skipped")
        checked = release == nil ? nil : store?.object(forKey: "update.checked") as? Date
    }

    func start() {
        Prefs.shared.$d.map(\.tellUpdates).removeDuplicates().receive(on: RunLoop.main).sink { [weak self] on in
            guard let self else { return }
            self.timer?.invalidate(); self.timer = nil
            guard on else { return }
            Task { await self.look() }
            // Every hour it only checks whether a day has passed, so a Mac that was asleep or offline catches up.
            self.timer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { [weak self] _ in Task { @MainActor in await self?.look() } }
            self.timer?.tolerance = 300
        }.store(in: &bag)
    }

    var latest: String? { release?.version }
    /// A newer version that was not skipped.
    var available: String? { latest.flatMap { Self.newer($0, than: current) && $0 != skipped ? $0 : nil } }
    /// Whether one click can install it. Otherwise there is the download page.
    var installable: Bool { release?.file != nil && release?.sha256 != nil && Updater.canReplace(app) }
    /// About the version on offer, or about this one when it is the newest.
    var news: [News] {
        guard let r = release, r.version == available || r.version == current else { return [] }
        return r.news[appLocale.language.languageCode?.identifier ?? "en"] ?? r.news["en"] ?? []
    }

    /// Asks when a day has passed, and then tells about a version once.
    func look(now: Date = .now) async {
        guard Prefs.shared.d.tellUpdates else { return }
        if checked.map({ now.timeIntervalSince($0) >= 86400 || $0 > now }) ?? true { await check(now: now) }
        if Prefs.shared.d.tellUpdates, stage == .none, let v = available, store?.string(forKey: "update.told") != v, announce(v) { store?.set(v, forKey: "update.told") }
    }

    /// `asked` by the user, it does not matter whether the daily look is on.
    func check(now: Date = .now, asked: Bool = false) async {
        guard !busy, job == nil else { return }
        busy = true
        defer { busy = false }
        do {
            let r = try await ask()
            // Turned off in the meantime.
            guard asked || Prefs.shared.d.tellUpdates else { return }
            release = r; checked = now; failed = false
            store?.set(try? JSONEncoder().encode(r), forKey: "update.release"); store?.set(now, forKey: "update.checked"); store?.removeObject(forKey: "update.latest")
        } catch { failed = true }
    }

    func checkNow() { skip(nil); stage = .none; Task { await check(asked: true) } }
    func skip(_ v: String?) { skipped = v; stage = .none; store?.set(v, forKey: "update.skipped") }

    // MARK: Installing

    func update() {
        guard job == nil, let r = release, available != nil else { return }
        let app = app, id = Bundle(url: app)?.bundleIdentifier ?? "-", far = Far()
        stage = .working(0)
        LiveCenter.shared.showUpdate()
        job = Task {
            do {
                let work = Task.detached { try await Updater.prepare(r, replacing: app, id: id, signer: Updater.signer(of: app)) { far.set(min($0, 0.99)) } }
                // On a fast connection the ring still takes a moment to go round, so that it can be seen what happens.
                let ready = try await withTaskCancellationHandler {
                    async let least: Void = follow(far)
                    let ready = try await work.value
                    far.set(1)
                    await least
                    return ready
                } onCancel: { work.cancel(); far.set(1) }
                if Task.isCancelled { try? FileManager.default.removeItem(at: ready.folder); return }
                do { try Updater.swap(app, with: ready) } catch { try? FileManager.default.removeItem(at: ready.folder); throw error }
                store?.set(["version": r.version, "folder": ready.folder.path, "settings": SettingsWindow.isOpen] as [String: Any], forKey: "update.pending")
                if AX.trusted { store?.set(true, forKey: "access.had") }
                store?.synchronize()
                stage = .restarting
                await pause(1)
                LiveCenter.shared.hideUpdate()
                await pause(0.45)
                relaunch(Updater.restartArguments(app, ready))
            } catch {
                guard !Task.isCancelled else { return }
                job = nil
                fail(error as? UpdateProblem ?? .other)
            }
        }
    }

    /// Moves the ring along with the download, once round in a second and a half at the quickest.
    private func follow(_ far: Far) async {
        let t = ContinuousClock.now
        var shown = 0.0
        while shown < 1, !Task.isCancelled {
            await pause(0.06)
            let p = min(far.value, Double(t.duration(to: .now) / .milliseconds(1)) / 1500)
            if p > shown, !Task.isCancelled { shown = p; stage = .working(p) }
        }
    }

    /// Only while the file is on its way. Once it is in place, Karb restarts.
    func cancel() {
        guard case .working = stage else { return }
        job?.cancel(); job = nil
        stage = .none
        LiveCenter.shared.hideUpdate()
    }

    private func fail(_ p: UpdateProblem) {
        stage = .failed(p)
        LiveCenter.shared.hideUpdate()
        if !SettingsWindow.isOpen { LiveCenter.shared.post(icon: "exclamationmark.triangle", text: "", below: tr("The update did not work"), seconds: 5) }
    }

    /// Right after the start: tells how an update ended, and lets the helper know that this version runs.
    func arrive() {
        if AX.trusted { store?.set(true, forKey: "access.had") } else if store?.bool(forKey: "access.had") == true, Prefs.shared.d.snapOn { lostAccess = true }
        guard let p = store?.dictionary(forKey: "update.pending"), let v = p["version"] as? String else { return }
        store?.removeObject(forKey: "update.pending")
        if p["settings"] as? Bool == true { SettingsWindow.show(.general) }
        guard v == current else { stage = .failed(.notStarted); return }
        let moved = p["moved"] as? Bool == true
        stage = moved ? .moved : .done
        let folder = (p["folder"] as? String).map { URL(fileURLWithPath: $0) }
        if let d = p["disk"] as? String { Task { await putAway(URL(fileURLWithPath: d)) } }
        Task {
            await pause(1.5)
            // Only a folder that an update made.
            guard let folder, FileManager.default.fileExists(atPath: folder.appendingPathComponent(Updater.old).path) else { return }
            FileManager.default.createFile(atPath: folder.appendingPathComponent(Updater.started).path, contents: nil)
            // The helper takes it away. When it was stopped, this does.
            await pause(60)
            try? FileManager.default.removeItem(at: folder)
        }
        Task {
            if moved {
                // The window has just gone into the notch, so the island answers at once.
                await pause(0.1)
                LiveCenter.shared.showUpdate(3.4)
                await pause(0.5)
                await LiveCenter.shared.runLight()
            } else {
                await pause(0.5)
                await LiveCenter.shared.runLight()
                LiveCenter.shared.showUpdate(4)
            }
            // Later that is no longer news, and Karb may run for weeks in which it has to tell about the next version.
            await pause(moved ? 5 : 600)
            if stage == .moved || stage == .done { stage = .none }
        }
    }

    private static func quit(_ args: [String]) {
        Prefs.shared.saveNow()
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = args
        try? p.run()
        NSApp.terminate(nil)
    }

    /// For the sample pictures.
    func demo(_ s: Stage, _ r: Release? = nil) { stage = s; if let r { release = r } }
    func demoUnchecked() { stage = .none; release = nil; checked = nil }

    // MARK: GitHub

    nonisolated static func newer(_ a: String, than b: String) -> Bool {
        let x = a.split(separator: ".").map { Int($0) ?? 0 }, y = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(x.count, y.count) { let p = i < x.count ? x[i] : 0, q = i < y.count ? y[i] : 0; if p != q { return p > q } }
        return false
    }

    /// No cookies, and neither the language nor the version of this Mac or of Karb.
    nonisolated static func connection(accept: String) -> URLSessionConfiguration {
        let c = URLSessionConfiguration.ephemeral
        c.httpAdditionalHeaders = ["User-Agent": "Karb", "Accept-Language": "en", "Accept": accept]
        c.timeoutIntervalForRequest = 20
        return c
    }

    /// Builds for trying an update out name another place in Info.plist, which the signature covers. Published ones never do.
    private static let feed = (Bundle.main.object(forInfoDictionaryKey: "KarbFeed") as? String).flatMap(URL.init)

    private static func newest() async throws -> Release {
        let s = URLSession(configuration: connection(accept: "application/vnd.github+json"))
        defer { s.finishTasksAndInvalidate() }
        let (d, r) = try await s.data(from: feed ?? URL(string: "https://api.github.com/repos/MARFIK1/Karb/releases/latest")!)
        guard feed != nil || (r as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        guard let v = feed.map({ Release(github: d, from: [$0.deletingLastPathComponent().absoluteString]) }) ?? Release(github: d) else { throw URLError(.cannotParseResponse) }
        return v
    }

    /// Not while the island is hidden: nobody would see it, so it waits for the next look.
    private static func show(_ v: String) -> Bool {
        guard let n = NotchManager.shared.active, !n.hidden else { return false }
        LiveCenter.shared.showUpdate(6)
        return true
    }
}

/// How far a download is, set and read from different threads.
private final class Far: @unchecked Sendable {
    private let lock = NSLock()
    private var v = 0.0
    var value: Double { lock.withLock { v } }
    /// Checking the file takes the last bit of the ring.
    func set(_ p: Double) { lock.withLock { v = max(v, p >= 1 ? p : p * 0.95) } }
}
