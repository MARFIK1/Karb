import AppKit
import CryptoKit
import Security

/// One line of what a version brings.
struct News: Codable, Equatable { var icon: String, title: String, text: String }

/// What GitHub says about the newest version.
struct Release: Codable, Equatable {
    var version: String
    /// By language: "en" and "pl".
    var news: [String: [News]] = [:]
    var file: URL?
    var size = 0
    var sha256: String?

    /// Reads GitHub's answer. Only a plain number such as v0.4.0 counts as a version, and only a file of Karb's own releases as the file.
    init?(github d: Data, from places: [String] = ["https://github.com/MARFIK1/Karb/releases/download/"]) {
        guard let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let tag = o["tag_name"] as? String else { return nil }
        let v = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
        guard v.count < 20, v.range(of: #"^\d+(\.\d+){1,3}$"#, options: .regularExpression) != nil else { return nil }
        version = v
        news = Self.news(in: o["body"] as? String ?? "")
        if let a = (o["assets"] as? [[String: Any]])?.first(where: { $0["name"] as? String == "Karb.dmg" }),
           let s = a["browser_download_url"] as? String, places.contains(where: s.hasPrefix), let u = URL(string: s) {
            file = u
            size = a["size"] as? Int ?? 0
            if let g = a["digest"] as? String, g.range(of: "^sha256:[0-9a-f]{64}$", options: .regularExpression) != nil { sha256 = String(g.dropFirst(7)) }
        }
    }
    init(version: String) { self.version = version }

    /// The points under the headings about what is new and better. `<!-- battery.75percent -->` in a point names its symbol.
    static func news(in body: String) -> [String: [News]] {
        let headings = ["what is new": ("en", "sparkles"), "what is better": ("en", "arrow.up.circle"), "co nowego": ("pl", "sparkles"), "co lepsze": ("pl", "arrow.up.circle")]
        var out: [String: [News]] = [:], at: (String, String)?
        for raw in body.prefix(40_000).components(separatedBy: .newlines) {
            let l = raw.trimmingCharacters(in: .whitespaces)
            if l.hasPrefix("#") { at = headings[l.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces).lowercased()]; continue }
            guard let (lang, usual) = at, l.hasPrefix("- "), out[lang, default: []].count < 12 else { continue }
            var t = String(l.dropFirst(2)), icon = usual
            if let r = t.range(of: "<!--.*?-->", options: .regularExpression) {
                let name = t[r].dropFirst(4).dropLast(3).trimmingCharacters(in: .whitespaces)
                if name.range(of: "^[a-z0-9.]{1,60}$", options: .regularExpression) != nil { icon = name }
                t.removeSubrange(r)
            }
            var title = ""
            // Bold words are the title only when they stand alone, not when a sentence goes on after them.
            if let r = t.range(of: #"^\*\*[^*]+[:.]\*\*"#, options: .regularExpression) {
                title = t[r].trimmingCharacters(in: CharacterSet(charactersIn: "*:."))
                t.removeSubrange(r)
            }
            t = t.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "`", with: "").trimmingCharacters(in: .whitespaces)
            out[lang, default: []].append(News(icon: icon, title: title, text: t.prefix(1).uppercased() + t.dropFirst()))
        }
        return out
    }
}

/// Why an update did not happen.
enum UpdateProblem: Error, Equatable { case offline, wrongFile, place, needs(String), notStarted, other }

/// Replaces Karb with a newer version of itself: downloads the file from GitHub, makes sure that it is the published one and
/// signed like this Karb, and keeps the old version until the new one runs.
enum Updater {
    /// A downloaded version, ready to take the place of the old one. The folder is on the same disk as the app and only for this.
    struct Ready { let folder: URL, app: URL }
    static let old = "old.app", started = "started"

    /// Whether this copy of Karb can be replaced. Not when it runs from the disk image, from a place macOS made up for it,
    /// or where this user may not change apps.
    static func canReplace(_ app: URL) -> Bool {
        let f = FileManager.default
        return app.pathExtension == "app" && !app.path.contains("/AppTranslocation/") && f.isWritableFile(atPath: app.path) && f.isWritableFile(atPath: app.deletingLastPathComponent().path)
    }

    static func prepare(_ r: Release, replacing app: URL, id: String, signer: SecRequirement?, progress: @escaping @Sendable (Double) -> Void) async throws -> Ready {
        guard let file = r.file, let sum = r.sha256 else { throw UpdateProblem.wrongFile }
        guard canReplace(app), let folder = try? FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: app, create: true) else { throw UpdateProblem.place }
        do {
            let image = folder.appendingPathComponent("Karb.dmg")
            try await Download(limit: max(r.size, 1) + 1_000_000, to: image, progress: progress).run(file)
            guard try hash(image) == sum else { throw UpdateProblem.wrongFile }
            let new = try await unpack(image, in: folder)
            try check(new, version: r.version, id: id, signer: signer)
            try Task.checkCancellation()
            return Ready(folder: folder, app: new)
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
    }

    static func hash(_ u: URL) throws -> String {
        let h = try FileHandle(forReadingFrom: u)
        defer { try? h.close() }
        var s = SHA256()
        while let d = try h.read(upToCount: 1 << 20), !d.isEmpty { s.update(data: d) }
        return s.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private static func unpack(_ image: URL, in folder: URL) async throws -> URL {
        let disk = folder.appendingPathComponent("disk"), new = folder.appendingPathComponent("new.app")
        func open() async -> Bool { await Shell.run("/usr/bin/hdiutil", ["attach", "-readonly", "-nobrowse", "-noautoopen", "-quiet", "-mountpoint", disk.path, image.path]).ok }
        if await !open() {
            // Now and then macOS is busy with another disk image, and a moment later it works.
            try await Task.sleep(for: .seconds(1))
            guard await open() else { throw UpdateProblem.other }
        }
        let copied = await Shell.run("/usr/bin/ditto", [disk.appendingPathComponent("Karb.app").path, new.path])
        await Shell.run("/usr/bin/hdiutil", ["detach", "-force", "-quiet", disk.path])
        guard copied.ok else { throw UpdateProblem.other }
        return new
    }

    /// The signature must be whole, and made with the same key as this Karb's own when that has one.
    static func check(_ app: URL, version: String, id: String, signer: SecRequirement?) throws {
        guard let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")),
              info["CFBundleIdentifier"] as? String == id, info["CFBundleShortVersionString"] as? String == version else { throw UpdateProblem.wrongFile }
        if let need = info["LSMinimumSystemVersion"] as? String {
            let v = ProcessInfo.processInfo.operatingSystemVersion
            if UpdateService.newer(need, than: "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)") { throw UpdateProblem.needs(need) }
        }
        var code: SecStaticCode?
        let how = SecCSFlags(rawValue: kSecCSStrictValidate | kSecCSCheckAllArchitectures | kSecCSCheckNestedCode)
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code, SecStaticCodeCheckValidity(code, how, signer) == errSecSuccess else { throw UpdateProblem.wrongFile }
    }

    /// What the signature of the next version has to satisfy to count as the same app. None for an ad-hoc signature, which fits only itself.
    static func signer(of app: URL) -> SecRequirement? {
        var code: SecStaticCode?, info: CFDictionary?, r: SecRequirement?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code,
              SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let flags = (info as? [String: Any])?[kSecCodeInfoFlags as String] as? UInt32, flags & SecCodeSignatureFlags.adhoc.rawValue == 0,
              SecCodeCopyDesignatedRequirement(code, [], &r) == errSecSuccess else { return nil }
        return r
    }

    /// Two renames on one disk. When the second one fails, the first is taken back.
    static func swap(_ app: URL, with r: Ready) throws {
        let f = FileManager.default, old = r.folder.appendingPathComponent(old)
        do { try f.moveItem(at: app, to: old) } catch { throw UpdateProblem.place }
        do { try f.moveItem(at: r.app, to: app) } catch { try? f.moveItem(at: old, to: app); throw UpdateProblem.place }
    }

    /// Runs on its own after Karb has quit: opens the new version, and when that does not report back, brings the old one back.
    /// Takes the process to wait for, the app, the folder, and how many tenths of a second the new version has.
    static let restart = """
    n=0; while kill -0 "$1" 2>/dev/null && [ $n -lt 100 ]; do sleep 0.1; n=$((n+1)); done
    kill "$1" 2>/dev/null
    "$5" "$2"
    n=0; while [ ! -e "$3/started" ] && [ $n -lt "$4" ]; do sleep 0.1; n=$((n+1)); done
    if [ ! -e "$3/started" ] && [ -d "$3/old.app" ]; then
      ps -axo pid=,comm= | while read -r p c; do if [ "$c" = "$2/Contents/MacOS/Karb" ]; then kill -9 "$p"; fi; done
      mv "$2" "$3/new.app" && mv "$3/old.app" "$2"
      "$5" "$2"
    fi
    rm -rf "$3"
    """
    static func restartArguments(_ app: URL, _ r: Ready, pid: Int32 = getpid(), tenths: Int = 400, open: String = "/usr/bin/open") -> [String] {
        // Paths are passed as arguments, so spaces and quotes in them are safe.
        ["-c", restart, "sh", String(pid), app.path, r.folder.path, String(tenths), open]
    }
}

/// Downloads one file, tells how far it is, and stops when it is larger than it should be or leaves https.
private final class Download: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let limit: Int, to: URL, progress: @Sendable (Double) -> Void
    private var done: CheckedContinuation<Void, Error>?
    private var problem: Error?
    init(limit: Int, to: URL, progress: @escaping @Sendable (Double) -> Void) { self.limit = limit; self.to = to; self.progress = progress }

    func run(_ u: URL) async throws {
        let s = URLSession(configuration: UpdateService.connection(accept: "application/octet-stream"), delegate: self, delegateQueue: nil), t = s.downloadTask(with: u)
        defer { s.finishTasksAndInvalidate() }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in done = c; t.resume() }
        } onCancel: { t.cancel() }
    }
    func urlSession(_ s: URLSession, downloadTask t: URLSessionDownloadTask, didWriteData: Int64, totalBytesWritten n: Int64, totalBytesExpectedToWrite all: Int64) {
        if n > limit { problem = UpdateProblem.wrongFile; t.cancel() } else { progress(Double(n) / Double(max(all, n, 1))) }
    }
    func urlSession(_ s: URLSession, downloadTask t: URLSessionDownloadTask, didFinishDownloadingTo u: URL) {
        if let r = t.response as? HTTPURLResponse, r.statusCode != 200 { problem = UpdateProblem.offline; return }
        // The file is gone as soon as this returns.
        do { try FileManager.default.moveItem(at: u, to: to) } catch { problem = UpdateProblem.other }
    }
    func urlSession(_ s: URLSession, task: URLSessionTask, willPerformHTTPRedirection r: HTTPURLResponse, newRequest q: URLRequest) async -> URLRequest? { q.url?.scheme == "https" ? q : nil }
    func urlSession(_ s: URLSession, task: URLSessionTask, didCompleteWithError e: Error?) {
        let why = problem ?? e.map { ($0 as? URLError)?.code == .cancelled ? CancellationError() : UpdateProblem.offline as Error }
        if let why { done?.resume(throwing: why) } else { done?.resume() }
        done = nil
    }
}
