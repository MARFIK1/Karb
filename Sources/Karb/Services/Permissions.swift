import AppKit
import Foundation
import SwiftUI

/// Messages between the hook process and the app: a 4-byte big-endian length, then the bytes.
enum LocalSocket {
    static let maxSize = 8_000_000
    static var path: String { Store.dir.appendingPathComponent("permission.sock").path }

    static func address(_ path: String) -> sockaddr_un? {
        var a = sockaddr_un()
        a.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8) + [0]
        guard bytes.count <= MemoryLayout.size(ofValue: a.sun_path) else { return nil }
        withUnsafeMutableBytes(of: &a.sun_path) { $0.copyBytes(from: bytes) }
        return a
    }

    static func open() -> Int32 {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        var on: Int32 = 1
        if fd >= 0 { setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size)); _ = fcntl(fd, F_SETFD, FD_CLOEXEC) }
        return fd
    }

    /// Both ends must belong to the same user.
    static func sameUser(_ fd: Int32) -> Bool {
        var u = uid_t(), g = gid_t()
        return getpeereid(fd, &u, &g) == 0 && u == getuid()
    }

    static func send(_ fd: Int32, _ d: Data) -> Bool {
        var n = UInt32(d.count).bigEndian
        let all = withUnsafeBytes(of: &n) { Data($0) } + d
        return all.withUnsafeBytes { p in
            var off = 0
            while off < p.count {
                let k = write(fd, p.baseAddress! + off, p.count - off)
                if k < 0, errno == EINTR { continue }
                guard k > 0 else { return false }
                off += k
            }
            return true
        }
    }

    static func receive(_ fd: Int32) -> Data? {
        func exactly(_ n: Int) -> Data? {
            var d = Data(count: n), off = 0
            while off < n {
                let k = d.withUnsafeMutableBytes { read(fd, $0.baseAddress! + off, n - off) }
                if k < 0, errno == EINTR { continue }
                guard k > 0 else { return nil }
                off += k
            }
            return d
        }
        guard let h = exactly(4) else { return nil }
        let n = h.reduce(0) { $0 << 8 | Int($1) }
        return (1...maxSize).contains(n) ? exactly(n) : nil
    }
}

/// `Karb --permission-hook`, started by Claude Code when it needs permission. Prints a decision only after a
/// click in Karb. In every other case it prints nothing, which leaves the question to Claude Code.
enum PermissionHook {
    static let flag = "--permission-hook"
    /// These need an answer or a review, not a yes or no.
    static let skipped: Set<String> = ["AskUserQuestion", "ExitPlanMode"]

    static func main() -> Never {
        if let out = decide(FileHandle.standardInput.readDataToEndOfFile()) { FileHandle.standardOutput.write(out) }
        exit(0)
    }

    static func decide(_ input: Data, path: String = LocalSocket.path) -> Data? {
        guard input.count <= LocalSocket.maxSize,
              let j = try? JSONSerialization.jsonObject(with: input) as? [String: Any],
              j["hook_event_name"] as? String == "PermissionRequest",
              let tool = j["tool_name"] as? String, !skipped.contains(tool), var a = LocalSocket.address(path) else { return nil }
        let fd = LocalSocket.open()
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        let ok = withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
        guard ok == 0, LocalSocket.sameUser(fd), LocalSocket.send(fd, input), let reply = LocalSocket.receive(fd),
              let r = try? JSONSerialization.jsonObject(with: reply) as? [String: String] else { return nil }
        var decision: [String: Any]
        switch r["behavior"] {
        case "allow": decision = ["behavior": "allow"]
        case "deny": decision = ["behavior": "deny", "message": r["message"] ?? ""]
        default: return nil
        }
        return try? JSONSerialization.data(withJSONObject: ["hookSpecificOutput": ["hookEventName": "PermissionRequest", "decision": decision]])
    }
}

struct PermissionAsk: Identifiable, Equatable {
    struct Field: Equatable, Identifiable { var name: String; var value: String; var id: String { name } }
    let id = UUID()
    var tool: String
    var session: String
    var cwd: String
    /// Everything the tool would receive, most important first. Nothing is left out or shortened.
    var fields: [Field]
    let arrived = Date()
    var project: String { (cwd as NSString).lastPathComponent }
    var expires: Date { arrived.addingTimeInterval(PermissionCenter.patience) }

    init?(_ data: Data) {
        guard let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let t = j["tool_name"] as? String else { return nil }
        tool = Self.reveal(t)
        session = j["session_id"] as? String ?? ""
        cwd = Self.reveal(j["cwd"] as? String ?? "")
        let first = ["command", "file_path", "notebook_path", "url", "path", "pattern", "old_string", "new_string", "content"]
        func rank(_ k: String) -> Int { first.firstIndex(of: k) ?? (k == "description" ? 99 : 50) }
        let input = j["tool_input"] as? [String: Any] ?? [:]
        fields = input.keys.sorted { (rank($0), $0) < (rank($1), $1) }.map { Field(name: Self.reveal($0), value: Self.reveal(Self.text(input[$0]!))) }
    }

    private static func text(_ v: Any) -> String {
        if let s = v as? String { return s }
        guard let d = try? JSONSerialization.data(withJSONObject: v, options: [.fragmentsAllowed, .prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) else { return "\(v)" }
        return String(decoding: d, as: UTF8.self)
    }

    /// Makes invisible and direction-changing characters visible, so a command cannot look like a different one.
    static func reveal(_ s: String) -> String {
        var out = String.UnicodeScalarView()
        for c in s.unicodeScalars {
            switch c.properties.generalCategory {
            case .control where c != "\n" && c != "\t", .format, .lineSeparator, .paragraphSeparator, .privateUse, .unassigned:
                out.append(contentsOf: "⟨U+\(String(format: "%04X", c.value))⟩".unicodeScalars)
            case .spaceSeparator where c != " ":
                out.append(contentsOf: "⟨U+\(String(format: "%04X", c.value))⟩".unicodeScalars)
            default: out.append(c)
            }
        }
        return String(out)
    }
}

/// Listens for the hook and holds the questions until the user answers, the hook goes away, or time runs out.
@MainActor final class PermissionCenter: ObservableObject {
    static let shared = PermissionCenter()
    nonisolated static let patience = 300.0
    enum Answer { case allow, deny(String), pass }

    @Published private(set) var pending: [PermissionAsk] = []
    @Published private(set) var listening = false
    private var clients: [UUID: Int32] = [:]
    private var listener: DispatchSourceRead?
    private var expiry: [UUID: Task<Void, Never>] = [:]
    private var watchers: [UUID: Task<Void, Never>] = [:]
    var onAsk: ((PermissionAsk) -> Void)?
    /// False while the notch cannot be seen; questions then go straight back to Claude Code.
    var canShow: () -> Bool = { true }

    func start(path: String = LocalSocket.path) {
        guard listener == nil, !Demo.active, var a = LocalSocket.address(path) else { return }
        var st = stat()
        if lstat(path, &st) == 0 {
            guard st.st_mode & S_IFMT == S_IFSOCK else { return }
            unlink(path)
        }
        let fd = LocalSocket.open()
        guard fd >= 0 else { return }
        let ok = withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
        guard ok == 0, chmod(path, 0o600) == 0, listen(fd, 16) == 0 else { close(fd); return }
        _ = fcntl(fd, F_SETFL, O_NONBLOCK)
        let src = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .global(qos: .userInitiated))
        src.setEventHandler { [weak self] in
            let c = accept(fd, nil, nil)
            guard c >= 0 else { return }
            var on: Int32 = 1
            setsockopt(c, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
            _ = fcntl(c, F_SETFL, fcntl(c, F_GETFL) & ~O_NONBLOCK)
            _ = fcntl(c, F_SETFD, FD_CLOEXEC)
            guard LocalSocket.sameUser(c) else { close(c); return }
            Thread.detachNewThread { [weak self] in Self.serve(c, self) }
        }
        src.setCancelHandler { close(fd); unlink(path) }
        src.resume()
        listener = src
        listening = true
    }

    func stop() {
        for p in pending { answer(p.id, .pass) }
        listener?.cancel()
        listener = nil
        listening = false
    }

    nonisolated private static func serve(_ c: Int32, _ center: PermissionCenter?) {
        guard let d = LocalSocket.receive(c), let ask = PermissionAsk(d) else { close(c); return }
        let taken = DispatchQueue.main.sync { MainActor.assumeIsolated { center?.add(ask, c, d) ?? false } }
        guard taken else { close(c); return }
        // The hook sends nothing more, so this returns once it is gone: answered elsewhere or cancelled.
        var b: UInt8 = 0
        while true { let k = read(c, &b, 1); if k > 0 || (k < 0 && errno == EINTR) { continue }; break }
        DispatchQueue.main.sync { MainActor.assumeIsolated { center?.forget(ask.id) } }
        close(c)
    }

    private func add(_ ask: PermissionAsk, _ fd: Int32, _ question: Data) -> Bool {
        guard canShow() else { return false }
        clients[ask.id] = fd
        withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { pending.append(ask) }
        expiry[ask.id] = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.patience))
            if !Task.isCancelled { self?.answer(ask.id, .pass) }
        }
        watchers[ask.id] = Task { [weak self] in
            // Off the main thread, because transcripts can be large.
            let look = Task.detached(priority: .utility) { await AnsweredElsewhere.wait(for: question) }
            let answered = await withTaskCancellationHandler { await look.value } onCancel: { look.cancel() }
            if answered, !Task.isCancelled { self?.answer(ask.id, .pass) }
        }
        onAsk?(ask)
        return true
    }

    private func forget(_ id: UUID) {
        clients[id] = nil
        expiry.removeValue(forKey: id)?.cancel()
        watchers.removeValue(forKey: id)?.cancel()
        withAnimation { pending.removeAll { $0.id == id } }
    }

    func answer(_ id: UUID, _ a: Answer) {
        guard let fd = clients[id] else { return }
        let r: [String: String] = switch a {
        case .allow: ["behavior": "allow"]
        case .deny(let why): ["behavior": "deny", "message": why.isEmpty ? "The user denied this in Karb." : "The user denied this in Karb: \(why)"]
        case .pass: ["behavior": "pass"]
        }
        if let d = try? JSONSerialization.data(withJSONObject: r) { _ = LocalSocket.send(fd, d) }
        // The serving thread owns the descriptor and closes it after this wakes it up.
        shutdown(fd, SHUT_RDWR)
        forget(id)
    }

    func loadDemo(_ json: String) { if let a = PermissionAsk(Data(json.utf8)) { pending = [a] } }
    func clearDemo() { pending = [] }
}

/// Adds or removes Karb's entry in Claude Code's settings. Called only from buttons in Settings.
struct HookInstaller {
    enum State: Equatable { case off, on, moved, unreadable }
    struct Failure: LocalizedError { let errorDescription: String? }
    var file = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/settings.json").resolvingSymlinksInPath()
    var program = Bundle.main.executableURL?.path ?? ""

    private func read() throws -> [String: Any] {
        guard FileManager.default.fileExists(atPath: file.path) else { return [:] }
        guard let j = try? JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any],
              j["hooks"] == nil || j["hooks"] is [String: Any],
              (j["hooks"] as? [String: Any])?["PermissionRequest"].map({ $0 is [[String: Any]] }) ?? true else {
            throw Failure(errorDescription: tr("Karb cannot read the Claude Code settings file, so it left it unchanged."))
        }
        return j
    }

    private static func isOurs(_ h: [String: Any]) -> Bool { h["args"] as? [String] == [PermissionHook.flag] }

    var state: State {
        guard let j = try? read() else { return .unreadable }
        let groups = (j["hooks"] as? [String: Any])?["PermissionRequest"] as? [[String: Any]] ?? []
        let ours = groups.flatMap { $0["hooks"] as? [[String: Any]] ?? [] }.filter(Self.isOurs)
        if ours.isEmpty { return .off }
        return ours.contains { $0["command"] as? String == program } ? .on : .moved
    }

    func install() throws { try change { groups in groups.append(["hooks": [["type": "command", "command": program, "args": [PermissionHook.flag], "timeout": Int(PermissionCenter.patience) + 30] as [String: Any]]]) } }
    func remove() throws { try change { _ in } }

    private func change(_ edit: (inout [[String: Any]]) -> Void) throws {
        var j = try read()
        var hooks = j["hooks"] as? [String: Any] ?? [:]
        var groups = (hooks["PermissionRequest"] as? [[String: Any]] ?? []).compactMap { g -> [String: Any]? in
            guard let list = g["hooks"] as? [[String: Any]], list.contains(where: Self.isOurs) else { return g }
            let rest = list.filter { !Self.isOurs($0) }
            var c = g
            c["hooks"] = rest
            return rest.isEmpty ? nil : c
        }
        edit(&groups)
        hooks["PermissionRequest"] = groups.isEmpty ? nil : groups
        j["hooks"] = hooks.isEmpty ? nil : hooks
        let out = try JSONSerialization.data(withJSONObject: j, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        let fm = FileManager.default
        try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let mode = try? fm.attributesOfItem(atPath: file.path)[.posixPermissions]
        if let old = try? Data(contentsOf: file) {
            let backup = file.deletingLastPathComponent().appendingPathComponent("settings.json.karb-backup")
            try old.write(to: backup, options: .atomic)
            if let mode { try fm.setAttributes([.posixPermissions: mode], ofItemAtPath: backup.path) }
        }
        try out.write(to: file, options: .atomic)
        if let mode { try fm.setAttributes([.posixPermissions: mode], ofItemAtPath: file.path) }
    }
}
