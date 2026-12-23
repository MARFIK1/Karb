import Foundation
import Testing
@testable import Karb

private func question(_ tool: String = "Bash", _ command: String = "ls") -> Data {
    try! JSONSerialization.data(withJSONObject: ["hook_event_name": "PermissionRequest", "tool_name": tool, "session_id": "s", "cwd": "/x/proj", "tool_input": ["command": command, "run_in_background": true, "description": "d"]])
}
private func tempFile(_ n: String) throws -> URL {
    let d = URL(fileURLWithPath: "/tmp/karb-\(UUID().uuidString.prefix(8))")
    try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
    return d.appendingPathComponent(n)
}
private func behavior(_ d: Data?) -> String? {
    let j = d.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
    let h = j?["hookSpecificOutput"] as? [String: Any]
    return h?["hookEventName"] as? String == "PermissionRequest" ? (h?["decision"] as? [String: Any])?["behavior"] as? String : nil
}
/// The hook waits for an answer by blocking its thread. In a test that must be a thread of its own: Swift's shared pool
/// has only as many threads as the machine has cores, and a few waiting hooks would stop every other task.
private func asked(_ d: Data, _ path: String) -> Task<Data?, Never> {
    Task { await withCheckedContinuation { c in Thread.detachNewThread { c.resume(returning: PermissionHook.decide(d, path: path)) } } }
}
@MainActor private func until(_ ok: () -> Bool) async -> Bool {
    for _ in 0..<500 { if ok() { return true }; try? await Task.sleep(for: .milliseconds(20)) }
    return false
}

@MainActor @Test func answersReachTheRightQuestion() async throws {
    let f = try tempFile("s"), c = PermissionCenter()
    defer { try? FileManager.default.removeItem(at: f.deletingLastPathComponent()) }
    c.start(path: f.path)
    defer { c.stop() }
    let mode = try FileManager.default.attributesOfItem(atPath: f.path)[.posixPermissions] as? Int
    #expect(mode == 0o600)

    let one = asked(question("Bash", "one"), f.path)
    try #require(await until { c.pending.count == 1 })
    let two = asked(question("Bash", "two"), f.path)
    try #require(await until { c.pending.count == 2 })
    #expect(c.pending[0].fields.map(\.name) == ["command", "run_in_background", "description"])
    let second = c.pending[1].id
    c.answer(second, .deny("too risky"))
    let denied = await two.value
    #expect(behavior(denied) == "deny" && String(decoding: denied!, as: UTF8.self).contains("too risky"))
    #expect(c.pending.map { $0.fields[0].value } == ["one"])
    c.answer(second, .allow) // a late click on something already answered
    c.answer(c.pending[0].id, .allow)
    #expect(await behavior(one.value) == "allow")
    #expect(c.pending.isEmpty)

    let back = asked(question(), f.path)
    try #require(await until { c.pending.count == 1 })
    c.answer(c.pending[0].id, .pass)
    #expect(await back.value == nil)

    // Quitting with an open question hands it back.
    let open = asked(question(), f.path)
    try #require(await until { c.pending.count == 1 })
    c.stop()
    #expect(await open.value == nil)
    #expect(PermissionHook.decide(question(), path: f.path) == nil)
}

@MainActor @Test func nothingIsDecidedWithoutAClick() async throws {
    let f = try tempFile("s"), c = PermissionCenter()
    defer { try? FileManager.default.removeItem(at: f.deletingLastPathComponent()) }
    #expect(PermissionHook.decide(question(), path: f.path) == nil) // Karb is not running
    c.canShow = { false }
    c.start(path: f.path)
    defer { c.stop() }
    #expect(await asked(question(), f.path).value == nil)
    for d in [question("AskUserQuestion"), question("ExitPlanMode"), Data("junk".utf8), Data()] {
        #expect(await asked(d, f.path).value == nil)
    }
    #expect(c.pending.isEmpty)
}

@Test func hiddenCharactersAreShown() {
    #expect(PermissionAsk.reveal("rm\u{202E}x\u{200B}\u{1B}[2K\r\u{A0}ok\n\tż") == "rm⟨U+202E⟩x⟨U+200B⟩⟨U+001B⟩[2K⟨U+000D⟩⟨U+00A0⟩ok\n\tż")
    let long = String(repeating: "a", count: 50_000) + "; end"
    #expect(PermissionAsk(question("Bash", long))?.fields[0].value == long)
}

@Test func installerKeepsOtherSettings() throws {
    let f = try tempFile("settings.json"), fm = FileManager.default
    defer { try? fm.removeItem(at: f.deletingLastPathComponent()) }
    let i = HookInstaller(file: f, program: "/A B/Karb")
    let original = #"{"model":"x","hooks":{"Stop":[{"hooks":[{"type":"command","command":"a"}]}],"PermissionRequest":[{"matcher":"Bash","hooks":[{"type":"command","command":"mine"}]}]}}"#
    try Data(original.utf8).write(to: f)
    try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: f.path)
    let before = try JSONSerialization.jsonObject(with: Data(contentsOf: f)) as! NSDictionary
    #expect(i.state == .off)
    try i.install(); try i.install()
    #expect(i.state == .on)
    #expect(HookInstaller(file: f, program: "/Other/Karb").state == .moved)
    let text = try String(contentsOf: f, encoding: .utf8)
    #expect(text.components(separatedBy: PermissionHook.flag).count == 2 && text.contains("mine"))
    #expect(try fm.attributesOfItem(atPath: f.path)[.posixPermissions] as? Int == 0o600)
    try i.remove()
    #expect(try JSONSerialization.jsonObject(with: Data(contentsOf: f)) as! NSDictionary == before)

    try Data("{ // comment\n}".utf8).write(to: f)
    #expect(i.state == .unreadable)
    #expect(throws: (any Error).self) { try i.install() }
    #expect(try String(contentsOf: f, encoding: .utf8) == "{ // comment\n}")
    try fm.removeItem(at: f)
    try i.install()
    #expect(i.state == .on)
}

/// Runs the built app as the hook, the way Claude Code does. Needs scripts/build.sh first.
private let builtApp = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("build/Karb.app/Contents/MacOS/Karb")
@MainActor @Test(.enabled(if: FileManager.default.isExecutableFile(atPath: builtApp.path))) func builtAppWorksAsAHook() async throws {
    let f = try tempFile("permission.sock"), c = PermissionCenter()
    defer { try? FileManager.default.removeItem(at: f.deletingLastPathComponent()) }
    c.start(path: f.path)
    defer { c.stop() }
    func launch() throws -> (Process, Pipe) {
        let p = Process(), i = Pipe(), o = Pipe()
        p.executableURL = builtApp
        p.arguments = [PermissionHook.flag]
        p.environment = ["KARB_DATA_DIR": f.deletingLastPathComponent().path]
        p.standardInput = i; p.standardOutput = o
        try p.run()
        i.fileHandleForWriting.write(question()); try i.fileHandleForWriting.close()
        return (p, o)
    }
    for (answer, expected) in [(PermissionCenter.Answer.allow, "allow"), (.deny(""), "deny"), (.pass, nil)] as [(PermissionCenter.Answer, String?)] {
        let (p, o) = try launch()
        try #require(await until { c.pending.count == 1 })
        c.answer(c.pending[0].id, answer)
        #expect(await until { !p.isRunning })
        #expect(behavior(o.fileHandleForReading.readDataToEndOfFile()) == expected && p.terminationStatus == 0)
    }
    // Claude Code stops the hook, for example because the question was answered there.
    let (p, _) = try launch()
    try #require(await until { c.pending.count == 1 })
    p.terminate()
    #expect(await until { c.pending.isEmpty })
}

private let day = "2026-01-02T10:00:"
private func stamp(_ s: Int) -> String { "\(day)\(String(format: "%02d", s)).000Z" }
private func use(_ id: String, _ cmd: String, _ s: Int) -> String { #"{"type":"assistant","timestamp":"\#(stamp(s))","message":{"content":[{"type":"tool_use","id":"\#(id)","name":"Bash","input":{"command":"\#(cmd)","timeout":5}}]}}"# + "\n" }
private func result(_ id: String, _ s: Int) -> String { #"{"type":"user","timestamp":"\#(stamp(s))","message":{"content":[{"type":"tool_result","tool_use_id":"\#(id)","content":"x"}]}}"# + "\n" }
private func started(_ id: String, _ s: Int) -> String { #"{"type":"call-started","timestamp":"\#(stamp(s))","toolUseId":"\#(id)","name":"Bash","input":{"timeout":5,"command":"ls"}}"# + "\n" }

@Test func answersGivenInClaudeCodeAreNoticed() throws {
    let f = try tempFile("session.jsonl")
    defer { try? FileManager.default.removeItem(at: f.deletingLastPathComponent()) }
    let q = try JSONSerialization.data(withJSONObject: ["tool_name": "Bash", "tool_input": ["command": "ls", "timeout": 5] as [String: Any], "transcript_path": f.path])
    let asked = try Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(stamp(30))
    func add(_ s: String) throws { let h = try FileHandle(forWritingTo: f); try h.seekToEnd(); try h.write(contentsOf: Data(s.utf8)); try h.close() }
    func fresh(_ s: String) throws -> AnsweredElsewhere { try Data(s.utf8).write(to: f); return try #require(AnsweredElsewhere(q, asked: asked)) }

    // The same command from earlier, and other commands, say nothing about this question.
    var found: Bool, w = try fresh(use("old", "ls", 1) + result("old", 2))
    found = w.check(); #expect(!found)
    try add(use("other", "pwd", 29) + use("now", "ls", 30)); found = w.check(); #expect(!found)
    try add(result("other", 31)); found = w.check(); #expect(!found)
    // A line that is only half written waits for its other half.
    let r = result("now", 40)
    try add(String(r.prefix(60))); found = w.check(); #expect(!found)
    try add(String(r.dropFirst(60))); found = w.check(); #expect(found)

    // An allowed command that is still running counts too.
    w = try fresh(use("now", "ls", 30)); found = w.check(); #expect(!found)
    try add(started("now", 35)); found = w.check(); #expect(found)

    // Two identical calls: the question stays until both went on.
    w = try fresh(use("a", "ls", 30) + use("b", "ls", 30) + result("a", 33)); found = w.check(); #expect(!found)
    try add(result("b", 34)); found = w.check(); #expect(found)

    #expect(AnsweredElsewhere(question()) == nil) // no transcript
}

@MainActor @Test func answeringInClaudeCodeClosesTheQuestion() async throws {
    let f = try tempFile("s"), t = f.deletingLastPathComponent().appendingPathComponent("t.jsonl"), c = PermissionCenter()
    defer { try? FileManager.default.removeItem(at: f.deletingLastPathComponent()) }
    func line(_ s: String) -> Data { Data(s.replacingOccurrences(of: #""timestamp":"[^"]*""#, with: "\"timestamp\":\"\(Date.now.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true)))\"", options: .regularExpression).utf8) }
    try line(use("now", "ls", 0)).write(to: t)
    c.start(path: f.path)
    defer { c.stop() }
    let q = try JSONSerialization.data(withJSONObject: ["hook_event_name": "PermissionRequest", "tool_name": "Bash", "tool_input": ["command": "ls", "timeout": 5] as [String: Any], "transcript_path": t.path])
    let ask = asked(q, f.path)
    try #require(await until { c.pending.count == 1 })
    try? await Task.sleep(for: .seconds(1.3))
    #expect(c.pending.count == 1)
    try (Data(contentsOf: t) + line(result("now", 0))).write(to: t)
    #expect(await until { c.pending.isEmpty })
    #expect(await ask.value == nil) // nothing was decided
}
