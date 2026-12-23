import Foundation

/// Notices that a question was answered in Claude Code itself. Claude Code leaves the hook running then, so
/// without this Karb would keep asking for minutes. The session's transcript tells: the tool started, or it has
/// a result (a refusal is one too). Read-only, and it never decides anything: when in doubt the question stays.
struct AnsweredElsewhere {
    private let tool: String
    private let input: Data
    private let file: URL
    private let asked: Date
    private var offset: UInt64?
    private var rest = Data()
    /// Calls just like the one in question, and those among them that went on.
    private var same: Set<String> = []
    private var moved: [String: Date] = [:]
    /// The question comes a moment after the call was written down.
    private static let tail: UInt64 = 4_000_000

    init?(_ question: Data, asked: Date = .now) {
        guard let j = try? JSONSerialization.jsonObject(with: question) as? [String: Any],
              let t = j["tool_name"] as? String, let i = j["tool_input"].flatMap(Self.canonical),
              let p = j["transcript_path"] as? String, p.hasSuffix(".jsonl") else { return nil }
        tool = t; input = i; self.asked = asked
        let main = URL(fileURLWithPath: p)
        // Subagents keep their own transcript.
        let own = (j["agent_id"] as? String).map { main.deletingPathExtension().appendingPathComponent("subagents/agent-\($0).jsonl") }
        file = own.flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil } ?? main
    }

    /// Returns true once answered, false when cancelled.
    static func wait(for question: Data) async -> Bool {
        guard var w = AnsweredElsewhere(question) else { return false }
        while true {
            try? await Task.sleep(for: .seconds(1))
            if Task.isCancelled { return false }
            if w.check() { return true }
        }
    }

    /// Reads what was added since the last time.
    mutating func check() -> Bool {
        guard let h = try? FileHandle(forReadingFrom: file) else { return false }
        defer { try? h.close() }
        let end = (try? h.seekToEnd()) ?? 0
        let from = offset ?? (end > Self.tail ? end - Self.tail : 0)
        if end > from, (try? h.seek(toOffset: from)) != nil, let new = try? h.read(upToCount: Int(end - from)) {
            offset = from + UInt64(new.count)
            rest.append(new)
            if let last = rest.lastIndex(of: 10) {
                for l in rest[..<last].split(separator: 10) { read(l) }
                rest = Data(rest[rest.index(after: last)...])
            }
        }
        // With several identical calls it is unclear which one the question is about, so all must have gone on.
        return same.contains { (moved[$0] ?? .distantPast) > asked.addingTimeInterval(-2) } && same.allSatisfy { moved[$0] != nil }
    }

    private static let marks = ["\"tool_use\"", "\"tool_result\"", "\"call-started\""].map { Data($0.utf8) }
    private mutating func read(_ line: Data) {
        guard Self.marks.contains(where: { line.range(of: $0) != nil }), let o = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { return }
        let time = (o["timestamp"] as? String).flatMap { try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse($0) }
        func note(_ id: String, _ name: Any?, _ i: Any?) { if name as? String == tool, i.flatMap(Self.canonical) == input { same.insert(id) } }
        if o["type"] as? String == "call-started", let id = o["toolUseId"] as? String, let time {
            note(id, o["name"], o["input"])
            moved[id] = max(moved[id] ?? time, time)
        }
        for b in (o["message"] as? [String: Any])?["content"] as? [[String: Any]] ?? [] {
            if b["type"] as? String == "tool_use", let id = b["id"] as? String { note(id, b["name"], b["input"]) }
            if b["type"] as? String == "tool_result", let id = b["tool_use_id"] as? String, let time { moved[id] = max(moved[id] ?? time, time) }
        }
    }

    private static func canonical(_ v: Any) -> Data? { try? JSONSerialization.data(withJSONObject: v, options: [.sortedKeys, .fragmentsAllowed]) }
}
