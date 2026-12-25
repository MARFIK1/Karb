import AppKit

/// Karb belongs in the Applications folder, because only there can it replace itself with a newer version. Opened from its disk image,
/// or from where downloads land, it offers to go there by itself, see MoveWindow.
enum Mover {
    /// What a Karb that has just been opened does.
    enum Start: Equatable {
        case stay
        /// Ask, and say which version would go away.
        case offer(replacing: String?)
        /// The same version or a newer one is already in Applications.
        case open(URL)
    }

    static var folders: [URL] { [URL(fileURLWithPath: "/Applications"), FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications")] }

    static func start(_ app: URL, version: String, id: String, folders: [URL] = folders) -> Start {
        guard isPassing(app) else { return .stay }
        guard let i = installed(app.lastPathComponent, id: id, in: folders), !isHeld(i.url) else { return .offer(replacing: nil) }
        return UpdateService.newer(version, than: i.version) ? .offer(replacing: i.version) : .open(i.url)
    }

    /// Not a place to stay: the disk image, a place that macOS made up for an app it does not know yet, or where downloads land.
    static func isPassing(_ app: URL, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> Bool {
        let folder = app.deletingLastPathComponent().path
        if folder.contains("/AppTranslocation/") || ["Downloads", "Desktop"].contains(where: { home.appendingPathComponent($0).path == folder }) { return true }
        return (try? app.resourceValues(forKeys: [.volumeIsReadOnlyKey]))?.volumeIsReadOnly == true
    }

    static func installed(_ name: String, id: String, in folders: [URL]) -> (url: URL, version: String)? {
        for f in folders {
            let a = f.appendingPathComponent(name), info = NSDictionary(contentsOf: a.appendingPathComponent("Contents/Info.plist"))
            if info?["CFBundleIdentifier"] as? String == id, let v = info?["CFBundleShortVersionString"] as? String { return (a, v) }
        }
        return nil
    }

    private static let mark = "com.apple.quarantine"
    /// Whether macOS would stop this app, or run it from a made-up place, because of the mark that a download leaves.
    static func isHeld(_ app: URL) -> Bool {
        let n = getxattr(app.path, mark, nil, 0, 0, 0)
        guard n > 3 else { return false }
        var d = [UInt8](repeating: 0, count: n)
        guard getxattr(app.path, mark, &d, n, 0, 0) == n, let flags = UInt32(String(decoding: d.prefix(4), as: UTF8.self), radix: 16) else { return true }
        // 0x40: the user allowed it. 0x80: run it from elsewhere, unless 0x100 says that the user put it there.
        return flags & 0x40 == 0 || flags & 0x180 == 0x80
    }

    /// Takes the place of the Karb that is there. Without one it is the common folder, or the user's own when only an administrator may change that.
    static func target(for app: URL, id: String, folders: [URL] = folders) -> URL {
        let name = app.lastPathComponent
        if let i = installed(name, id: id, in: folders), Updater.canReplace(i.url) { return i.url }
        return (folders.first { FileManager.default.isWritableFile(atPath: $0.path) } ?? folders[folders.count - 1]).appendingPathComponent(name)
    }

    /// A whole copy, ready beside its future place, and without the mark of a download: this Karb already runs, so the user has allowed it.
    static func copy(_ app: URL, to target: URL, version: String, id: String) async throws -> Updater.Ready {
        let f = FileManager.default, place = target.deletingLastPathComponent()
        // The user's own folder may not exist yet. Another app under Karb's name stays as it is.
        try? f.createDirectory(at: place, withIntermediateDirectories: true)
        guard f.isWritableFile(atPath: place.path), !f.fileExists(atPath: target.path) || installed(target.lastPathComponent, id: id, in: [place]) != nil,
              let folder = try? f.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: place, create: true) else { throw UpdateProblem.place }
        let new = folder.appendingPathComponent("new.app")
        do {
            guard await Shell.run("/usr/bin/ditto", [app.path, new.path]).ok else { throw UpdateProblem.other }
            for u in [new] + (f.enumerator(at: new, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []) { removexattr(u.path, mark, XATTR_NOFOLLOW) }
            guard !isHeld(new) else { throw UpdateProblem.other }
            try Updater.check(new, version: version, id: id, signer: Updater.signer(of: app))
            return Updater.Ready(folder: folder, app: new)
        } catch {
            try? f.removeItem(at: folder)
            throw error
        }
    }

    /// Returns whether an older version went away. It waits in the folder until the new one runs.
    static func put(_ r: Updater.Ready, at target: URL) throws -> Bool {
        if FileManager.default.fileExists(atPath: target.path) { try Updater.swap(target, with: r); return true }
        do { try FileManager.default.moveItem(at: r.app, to: target) } catch { throw UpdateProblem.place }
        return false
    }

    /// Where the app really lies when macOS runs it from a made-up place.
    static func origin(of app: URL) -> URL {
        typealias Original = @convention(c) (CFURL, UnsafeMutableRawPointer?) -> Unmanaged<CFURL>?
        guard app.path.contains("/AppTranslocation/"), let lib = dlopen("/System/Library/Frameworks/Security.framework/Security", RTLD_LAZY), let f = dlsym(lib, "SecTranslocateCreateOriginalPathForURL"),
              let u = unsafeBitCast(f, to: Original.self)(app as CFURL, nil) else { return app }
        return u.takeRetainedValue() as URL
    }

    /// The disk image that the app lies on, if it does. Nobody needs it any more once Karb is in Applications.
    static func disk(of app: URL) -> URL? {
        let parts = origin(of: app).pathComponents
        guard parts.count > 3, parts[1] == "Volumes" else { return nil }
        let disk = URL(fileURLWithPath: "/Volumes/\(parts[2])")
        let v = try? disk.resourceValues(forKeys: [.volumeIsReadOnlyKey, .volumeIsRootFileSystemKey])
        return v?.volumeIsReadOnly == true && v?.volumeIsRootFileSystem == false ? disk : nil
    }

    /// macOS may still hold the disk for a moment after the Karb on it has quit. Without a question when it stays in use.
    static func putAway(_ disk: URL) async {
        for wait in [0.6, 2, 5, 10] {
            try? await Task.sleep(for: .seconds(wait))
            let gone = await withCheckedContinuation { c in
                FileManager.default.unmountVolume(at: disk, options: [.allPartitionsAndEjectDisk, .withoutUI]) { c.resume(returning: $0 == nil) }
            }
            if gone { return }
        }
    }

    @MainActor static func others(_ id: String = Bundle.main.bundleIdentifier ?? "-") -> [NSRunningApplication] {
        NSRunningApplication.runningApplications(withBundleIdentifier: id).filter { $0 != .current }
    }
    /// Asks them to quit, and ends one that does not answer.
    @MainActor static func quit(_ apps: [NSRunningApplication]) async -> Bool {
        for a in apps { a.terminate() }
        for i in 0..<80 {
            if apps.allSatisfy(\.isTerminated) { return true }
            if i == 50 { for a in apps { a.forceTerminate() } }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return false
    }
}

/// One move to Applications, from the question until the Karb there opens.
@MainActor final class Move: ObservableObject {
    enum Stage: Equatable { case asking, moving, done, failed }
    @Published private(set) var stage: Stage = .asking
    let app: URL, target: URL, id: String, version: String
    /// The version that goes away.
    let old: String?
    /// Replaced in tests.
    var quitOthers: () async -> Bool = { await Mover.quit(Mover.others()) }
    var pause: (Double) async -> Void = { try? await Task.sleep(for: .seconds($0)) }
    /// Called at the end with what the shell has to do once this Karb has quit.
    var leave: ([String]) -> Void = { _ in }
    private let store: UserDefaults?

    init(_ app: URL, id: String, version: String, old: String?, target: URL? = nil, store: UserDefaults? = Demo.active ? nil : .standard) {
        self.app = app; self.id = id; self.version = version; self.old = old; self.store = store
        self.target = target ?? Mover.target(for: app, id: id)
    }

    /// `seconds` is how long the way over the pass takes. The copy itself is ready sooner.
    func start(_ seconds: Double = PassScene.length) {
        guard stage == .asking || stage == .failed else { return }
        stage = .moving
        let t = ContinuousClock.now
        Task {
            do {
                let after = try await work()
                await pause(max(0, seconds - Double(t.duration(to: .now) / .milliseconds(1)) / 1000))
                stage = .done
                await pause(1.4)
                leave(after)
            } catch { stage = .failed }
        }
    }

    private func work() async throws -> [String] {
        let app = app, target = target, version = version, id = id
        let ready = try await Task.detached { try await Mover.copy(app, to: target, version: version, id: id) }.value
        do {
            // The old one keeps running until the new one is ready to take its place.
            guard await quitOthers() else { throw UpdateProblem.other }
            let replaced = try Mover.put(ready, at: target)
            var note: [String: Any] = ["version": version, "moved": true]
            if replaced { note["folder"] = ready.folder.path }
            if let d = Mover.disk(of: app) { note["disk"] = d.path }
            store?.set(note, forKey: "update.pending")
            store?.synchronize()
            // Only when an old version went away is there something to bring back.
            return Updater.restartArguments(target, ready, tenths: replaced ? 400 : 0)
        } catch {
            try? FileManager.default.removeItem(at: ready.folder)
            throw error
        }
    }

    /// For the sample pictures.
    func demo(_ s: Stage) { stage = s }
}
