import AppKit
import Combine

/// Tells about new versions of Karb, only when turned on. Once a day it asks GitHub for the number of the newest version.
/// It never downloads or installs anything.
@MainActor final class UpdateService: ObservableObject {
    static let shared = UpdateService()
    static let page = URL(string: "https://github.com/MARFIK1/Karb/releases/latest")!

    @Published private(set) var latest: String?
    @Published private(set) var checked: Date?
    @Published private(set) var busy = false
    @Published private(set) var failed = false
    @Published private(set) var skipped: String?
    let current: String
    /// Replaced in tests.
    var ask: () async throws -> String = UpdateService.newest
    var announce: (String) -> Bool = UpdateService.show
    /// Sample pictures leave nothing behind.
    private let store: UserDefaults?
    private var timer: Timer?
    private var bag: Set<AnyCancellable> = []

    init(current: String? = nil, store: UserDefaults? = Demo.active ? nil : .standard) {
        self.current = current ?? Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
        self.store = store
        latest = store?.string(forKey: "update.latest"); skipped = store?.string(forKey: "update.skipped"); checked = store?.object(forKey: "update.checked") as? Date
    }

    func start() {
        Prefs.shared.$d.map(\.tellUpdates).removeDuplicates().receive(on: RunLoop.main).sink { [weak self] on in
            guard let self else { return }
            self.timer?.invalidate(); self.timer = nil
            guard on else { self.forget(); return }
            Task { await self.look() }
            // Every hour it only checks whether a day has passed, so a Mac that was asleep or offline catches up.
            self.timer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { [weak self] _ in Task { @MainActor in await self?.look() } }
            self.timer?.tolerance = 300
        }.store(in: &bag)
    }

    /// A newer version that was not skipped.
    var available: String? { latest.flatMap { Self.newer($0, than: current) && $0 != skipped ? $0 : nil } }

    /// Asks when a day has passed, and then tells about a version once.
    func look(now: Date = .now) async {
        guard Prefs.shared.d.tellUpdates else { return }
        if checked.map({ now.timeIntervalSince($0) >= 86400 || $0 > now }) ?? true { await check(now: now) }
        if Prefs.shared.d.tellUpdates, let v = available, store?.string(forKey: "update.told") != v, announce(v) { store?.set(v, forKey: "update.told") }
    }

    func check(now: Date = .now) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            let v = try await ask()
            // Turned off in the meantime.
            guard Prefs.shared.d.tellUpdates else { return }
            latest = v; checked = now; failed = false
            store?.set(v, forKey: "update.latest"); store?.set(now, forKey: "update.checked")
        } catch { failed = true }
    }

    func checkNow() { skip(nil); Task { await check() } }
    func skip(_ v: String?) { skipped = v; store?.set(v, forKey: "update.skipped") }
    private func forget() {
        latest = nil; checked = nil; failed = false; skipped = nil
        for k in ["latest", "checked", "skipped", "told"] { store?.removeObject(forKey: "update." + k) }
    }

    nonisolated static func newer(_ a: String, than b: String) -> Bool {
        let x = a.split(separator: ".").map { Int($0) ?? 0 }, y = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(x.count, y.count) { let p = i < x.count ? x[i] : 0, q = i < y.count ? y[i] : 0; if p != q { return p > q } }
        return false
    }

    /// Only a plain number such as v0.4.0 counts.
    nonisolated static func version(in d: Data) -> String? {
        guard let tag = (try? JSONSerialization.jsonObject(with: d) as? [String: Any])?["tag_name"] as? String else { return nil }
        let v = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
        return v.count < 20 && v.range(of: #"^\d+(\.\d+){1,3}$"#, options: .regularExpression) != nil ? v : nil
    }

    private static func newest() async throws -> String {
        // No cookies, and neither the language nor the version of this Mac or of Karb.
        let c = URLSessionConfiguration.ephemeral
        c.httpAdditionalHeaders = ["User-Agent": "Karb", "Accept-Language": "en", "Accept": "application/vnd.github+json"]
        c.timeoutIntervalForRequest = 15
        let s = URLSession(configuration: c)
        defer { s.finishTasksAndInvalidate() }
        let (d, r) = try await s.data(from: URL(string: "https://api.github.com/repos/MARFIK1/Karb/releases/latest")!)
        guard (r as? HTTPURLResponse)?.statusCode == 200, let v = version(in: d) else { throw URLError(.badServerResponse) }
        return v
    }

    /// Not while the island is hidden: nobody would see it, so it waits for the next look.
    private static func show(_ v: String) -> Bool {
        guard let n = NotchManager.shared.active, !n.hidden else { return false }
        LiveCenter.shared.post(icon: "arrow.down.circle", text: v, below: tr("New version of Karb"), seconds: 5)
        return true
    }
}
