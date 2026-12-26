import AppKit
import Testing
@testable import Karb

/// Spotify plays on a phone, and the one on the Mac only tells about it. No player of this Mac is asked here, and nothing comes from the network.
extension NotchBehaviour {
    private static let old = Track(title: "Old", artist: "A", album: "One", duration: 138, id: "spotify:track:old")
    private static let new = Track(title: "New", artist: "B", album: "Two", duration: 267, id: "spotify:track:new")
    private static func answer(_ t: Track, _ state: String, _ position: Double, id: String? = nil) -> Shell.Result {
        Shell.Result(status: 0, out: [state, t.title, t.artist, t.album, "\(Int(t.duration * 1000))", "\(position)", id ?? t.id].joined(separator: "\u{1F}") + "\n", err: "")
    }

    private static func cover(_ t: Track, after: Track? = nil) -> Shell.Result {
        Shell.Result(status: 0, out: [t.id, t.title, t.artist, "https://example.com/" + (after ?? t).title.lowercased(), (after ?? t).id].joined(separator: "\u{1F}") + "\n", err: "")
    }

    /// The same ones in all tests here, because Karb remembers the cover of a song.
    private static let covers: [String: NSImage] = ["old": NSImage(size: NSSize(width: 1, height: 1)), "new": NSImage(size: NSSize(width: 2, height: 2))]

    /// Spotify as it would answer, with covers of its own.
    private func with(_ body: (MediaService, [String: NSImage]) async throws -> Void) async rethrows {
        let m = MediaService.shared, p = Prefs.shared, prefs = p.d, ways = (m.script, m.runs, m.picture, m.patience)
        p.d = PrefsData(); p.d.mediaConnected = true; p.d.onlineCovers = false; p.d.showLyrics = false
        let covers = Self.covers
        m.runs = { $0 == .spotify }
        m.picture = { covers[$0.lastPathComponent] }
        defer {
            m.handle(nil); m.hear(.spotify, state: "Stopped", track: Self.old, position: 0)
            (m.script, m.runs, m.picture, m.patience) = ways; p.d = prefs
        }
        try await body(m, covers)
    }
    private func settle(_ ms: Int = 100) async throws { try await Task.sleep(for: .milliseconds(ms)) }
    /// A busy Mac may take longer than usual.
    private func soon(_ ok: () -> Bool) async -> Bool {
        for _ in 0..<250 { if ok() { return true }; try? await Task.sleep(for: .milliseconds(20)) }
        return false
    }

    @Test func aSongFromThePhoneIsNotMixedWithTheOneBefore() async throws {
        try await with { m, covers in
            var now = Self.old, questions = 0
            m.script = { s in s.contains("artwork url") ? Self.cover(now) : Self.answer(now, "playing", 10) }
            m.hear(.spotify, state: "Playing", track: Self.old, position: 5)
            #expect(await soon { m.artwork === covers["old"] })

            // The Mac wakes up. While Karb asks, Spotify learns what the phone plays: the answer begins with one song and ends with the other.
            m.script = { s in
                if s.contains("artwork url") { return Self.cover(now) }
                questions += 1
                if questions > 1 { return Self.answer(now, "playing", 201) }
                now = Self.new
                m.hear(.spotify, state: "Playing", track: Self.new, position: 200)
                return Self.answer(Self.old, "paused", 200, id: Self.new.id)
            }
            await m.refresh()
            try await settle()
            #expect(m.track == Self.new && m.playing && m.position() > 200.9 && questions == 2)
            #expect(await soon { m.artwork === covers["new"] })

            // Even if such an answer comes first, what Spotify says next puts everything right.
            m.hear(.spotify, state: "Paused", track: Self.old, position: 100)
            m.script = { s in s.contains("artwork url") ? Self.cover(Self.new) : Self.answer(Self.old, "paused", 200, id: Self.new.id) }
            await m.refresh(); try await settle()
            m.hear(.spotify, state: "Playing", track: Self.new, position: 20); #expect(await soon { m.artwork === covers["new"] })
            try await settle(); #expect(m.track == Self.new && m.artwork === covers["new"])
        }
    }

    @Test func anOldAnswerDoesNotCoverANewerOne() async throws {
        try await with { m, _ in
            m.script = { s in s.contains("artwork url") ? Self.cover(Self.old) : Self.answer(Self.old, "playing", 10) }
            m.hear(.spotify, state: "Playing", track: Self.old, position: 5)
            // The first question takes long, and the second is answered meanwhile.
            var questions = 0
            m.script = { s in
                if s.contains("artwork url") { return Self.cover(Self.new) }
                questions += 1
                if questions == 1 { try? await Task.sleep(for: .milliseconds(150)); return Self.answer(Self.old, "paused", 100) }
                return Self.answer(Self.new, "playing", 7)
            }
            let slow = Task { await m.refresh() }
            try await settle(30)
            await m.refresh(); #expect(m.track == Self.new && m.playing)
            await slow.value; #expect(m.track == Self.new && m.playing)

            // Somebody moves the song while Karb asks where it is.
            questions = 0
            m.script = { s in
                questions += 1
                if questions == 1 { m.seek(90); return Self.answer(Self.new, "playing", 12) }
                return s.contains("set player position") ? Shell.Result(status: 0, out: "", err: "") : Self.answer(Self.new, "playing", 90)
            }
            await m.refresh(); #expect(abs(m.position() - 90) < 1)
            // Asked twice, moved, and asked once more a moment after that. The last question must not reach the next test.
            #expect(await soon { questions == 4 }); try await settle(); #expect(questions == 4 && abs(m.position() - 90) < 1.5)
        }
    }

    @Test func theCoverOfTheNextSongDoesNotStayWithThisOne() async throws {
        try await with { m, covers in
            let song = Track(title: "Third", artist: "C", album: "", duration: 100, id: "spotify:track:third")
            for wrong in [Self.cover(Self.new), Self.cover(song, after: Self.new)] {
                m.hear(.spotify, state: "Paused", track: Self.old, position: 0)
                m.script = { _ in wrong }
                m.hear(.spotify, state: "Playing", track: song, position: 0); try await settle()
                #expect(m.artwork !== covers["new"])
            }
            // The same song can have another number in the player than in its message.
            var other = Self.old; other.id = "spotify:track:sameelsewhere"; other.title = "Fourth"
            var asked = other; asked.id = "spotify:track:fourth"
            let answer = Shell.Result(status: 0, out: [asked.id, asked.title, asked.artist, "https://example.com/old", asked.id].joined(separator: "\u{1F}"), err: "")
            m.script = { _ in answer }
            m.hear(.spotify, state: "Playing", track: other, position: 0)
            #expect(await soon { m.artwork === covers["old"] })
        }
    }

    @Test func aLostMessageIsNoticed() async throws {
        try await with { m, covers in
            var questions = 0
            m.patience = 0.05
            m.script = { s in
                if s.contains("artwork url") { return Self.cover(Self.new) }
                questions += 1
                return Self.answer(Self.new, "playing", 50)
            }
            func report(_ t: Track) -> NowPlayingReport { NowPlayingReport(bundle: Player.spotify.rawValue, title: t.title, artist: t.artist, duration: t.duration, elapsed: 50, playing: false) }
            m.hear(.spotify, state: "Playing", track: Self.old, position: 5)
            m.handle(report(Self.old)); try await settle(); #expect(questions == 0)
            // Usually the message comes a moment later by itself.
            m.handle(report(Self.new)); m.hear(.spotify, state: "Playing", track: Self.new, position: 1); try await settle(); #expect(questions == 0)
            m.hear(.spotify, state: "Playing", track: Self.old, position: 5)
            m.handle(report(Self.new)); #expect(await soon { questions > 0 && m.track == Self.new && m.artwork === covers["new"] })
            try await settle(); #expect(questions == 1 && m.track == Self.new && m.playing)
            // The player insists on its own, so it is asked only once.
            m.script = { s in
                if s.contains("artwork url") { return Self.cover(Self.old) }
                questions += 1
                return Self.answer(Self.old, "playing", 5)
            }
            m.hear(.spotify, state: "Playing", track: Self.old, position: 5); questions = 0
            for e in 1...3 { var r = report(Track(title: "Else", artist: "", album: "", duration: 1, id: "")); r.elapsed = Double(e); m.handle(r); try await settle(80) }
            #expect(await soon { questions > 0 }); try await settle(); #expect(questions == 1 && m.track == Self.old)
            // Without the permission nobody may be asked.
            Prefs.shared.d.mediaConnected = false; questions = 0
            m.handle(report(Self.new)); try await settle(); #expect(questions == 0 && m.track == Self.old)
        }
    }
}
