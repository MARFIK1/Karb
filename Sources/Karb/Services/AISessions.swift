import AppKit
import SwiftUI

struct AIMessage: Identifiable, Equatable { let id: Int; let fromUser: Bool; let text: String }
struct AISession: Identifiable, Equatable {
    enum Status { case working, waiting, idle
        var text: String { switch self { case .working: tr("Working"); case .waiting: tr("Your turn"); case .idle: tr("Idle") } }
        var color: Color { switch self { case .working: .orange; case .waiting: .green; case .idle: .gray } }
    }
    var id: String
    var title: String
    var cwd: String
    var branch: String
    var modified: Date
    var status: Status
    var messages: [AIMessage]
    var project: String { (cwd as NSString).lastPathComponent }
}

/// Reads the transcripts Claude Code keeps in ~/.claude/projects. Read-only; nothing leaves the Mac.
@MainActor final class AISessions: ObservableObject {
    static let shared = AISessions()
    @Published var sessions: [AISession] = []
    private var timer: Timer?
    private var viewers = 0

    func retain() {
        viewers += 1
        guard viewers == 1, !Demo.active else { return }
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in Task { @MainActor in self?.refresh() } }
    }
    func release() { viewers = max(0, viewers - 1); if viewers == 0 { timer?.invalidate(); timer = nil } }

    private func refresh() {
        Task {
            let s = await Task.detached(priority: .utility) { Self.scan() }.value
            if s != sessions { sessions = s }
        }
    }

    nonisolated static func scan() -> [AISession] {
        let fm = FileManager.default
        let root = fm.homeDirectoryForCurrentUser.appendingPathComponent(".claude/projects")
        guard let dirs = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else { return [] }
        var files: [(URL, Date)] = []
        for d in dirs {
            for f in (try? fm.contentsOfDirectory(at: d, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [] where f.pathExtension == "jsonl" {
                let m = (try? f.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
                if m > .now.addingTimeInterval(-3 * 86400) { files.append((f, m)) }
            }
        }
        return files.sorted { $0.1 > $1.1 }.prefix(12).compactMap { read($0.0, $0.1) }
    }

    nonisolated private static func read(_ url: URL, _ modified: Date) -> AISession? {
        guard let h = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? h.close() }
        let size = (try? h.seekToEnd()) ?? 0, window: UInt64 = 400_000
        try? h.seek(toOffset: size > window ? size - window : 0)
        guard let data = try? h.readToEnd() else { return nil }
        var msgs: [AIMessage] = [], cwd = "", branch = "", title = "", stop: String?, lastRole = ""
        for line in data.split(separator: 10) {
            guard let o = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { continue }
            if o["isSidechain"] as? Bool == true { continue }
            let type = o["type"] as? String ?? ""
            if type == "custom-title", let t = o["customTitle"] as? String { title = t }
            if type == "ai-title", title.isEmpty, let t = o["aiTitle"] as? String { title = t }
            guard type == "user" || type == "assistant", let m = o["message"] as? [String: Any] else { continue }
            cwd = o["cwd"] as? String ?? cwd
            branch = o["gitBranch"] as? String ?? branch
            lastRole = type
            stop = m["stop_reason"] as? String
            var text = m["content"] as? String ?? ""
            if let parts = m["content"] as? [[String: Any]] {
                text = parts.compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }
                    .filter { !$0.hasPrefix("<system-reminder>") }.joined(separator: "\n")
            }
            text = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty, !text.hasPrefix("<") { msgs.append(AIMessage(id: msgs.count, fromUser: type == "user", text: String(text.prefix(1500)))) }
        }
        guard !lastRole.isEmpty else { return nil }
        let age = Date.now.timeIntervalSince(modified)
        let finished = lastRole == "assistant" && stop == "end_turn"
        let status: AISession.Status = finished ? (age < 3600 ? .waiting : .idle) : (age < 300 ? .working : .idle)
        if title.isEmpty { title = msgs.first { $0.fromUser }?.text.components(separatedBy: "\n").first ?? (cwd as NSString).lastPathComponent }
        return AISession(id: url.deletingPathExtension().lastPathComponent, title: title, cwd: cwd, branch: branch, modified: modified, status: status, messages: Array(msgs.suffix(30)))
    }

    func loadDemo() {
        sessions = [
            AISession(id: "a", title: "Add shelf animations", cwd: "/demo/karb", branch: "shelf", modified: .now, status: .working, messages: [
                AIMessage(id: 0, fromUser: true, text: "Make the shelf items bounce in."), AIMessage(id: 1, fromUser: false, text: "I'll add a spring transition to each item and stagger them slightly.")]),
            AISession(id: "b", title: "Fix the login test", cwd: "/demo/website", branch: "main", modified: .now.addingTimeInterval(-600), status: .waiting, messages: []),
            AISession(id: "c", title: "Update dependencies", cwd: "/demo/api", branch: "deps", modified: .now.addingTimeInterval(-9000), status: .idle, messages: []),
        ]
    }
}
