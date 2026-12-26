import Foundation
import Testing
@testable import Karb

private func song(_ title: String, _ length: Double = 200) -> Track { Track(title: title, artist: "A", album: "B", duration: length, id: title) }

@MainActor @Test func titlesAreShortenedOnlyByWhatTheDatabaseLacks() {
    for (full, short) in [("Song - Remastered 2011", "Song"), ("Song - 2004 Remaster", "Song"), ("Song - Radio Edit", "Song"), ("Song (feat. Someone)", "Song"), ("Song [with Someone]", "Song"),
                          ("Song - Part Two", "Song - Part Two"), ("Without You (Forever)", "Without You (Forever)"), ("(with You)", "(with You)"), ("Anti-Hero", "Anti-Hero")] {
        #expect(LyricsService.plainTitle(full) == short)
    }
}

@MainActor @Test func onlyLyricsOfTheSameLengthAreUsed() {
    func entry(_ d: Double, _ text: String?) -> [String: Any] { ["duration": d, "syncedLyrics": text.map { "[00:01.00] " + $0 } ?? NSNull(), "plainLyrics": "x"] }
    let all = [entry(230, "live"), entry(202, "near"), entry(200, nil), entry(201, "nearest")]
    #expect(LyricsService.best(all, for: song("S"))?.lines.map(\.text) == ["nearest"])
    #expect(LyricsService.best(all, for: song("S", 215)) == nil)
    #expect(LyricsService.best(all, for: song("S", 0)) == nil)
}

@MainActor @Test func wordsWithoutTimesAreBetterThanNone() {
    func entry(_ title: String, _ d: Double, _ text: String) -> [String: Any] { ["trackName": title, "duration": d, "syncedLyrics": NSNull(), "plainLyrics": text] }
    let all = [entry("Another one", 200, "wrong"), entry("Sóng (Live)", 258, "live"), entry("SONG", 193, "right\n\nsecond")]
    let f = LyricsService.plain(all, for: song("Song (feat. Someone)", 195))
    #expect(f?.lines.map(\.text) == ["right", "", "second"] && f?.synced == false)
    #expect(LyricsService.best(all, for: song("Song", 193)) == nil && LyricsService.plain([], for: song("Song")) == nil)
    // They move from the first line to the last along with the song.
    #expect([0, 10, 100, 189, 200, 300].map { LyricsService.guess(20, $0, 200) } == [0, 0, 10, 19, 19, 19])
    #expect(LyricsService.guess(20, 5, 0) == nil && LyricsService.guess(0, 5, 200) == nil)
}

@Test func earlierLyricsSwitchCountsForTheLockScreen() {
    #expect(PrefsData.merged(saved: ["showLyrics": true]).lockLyrics)
    #expect(!PrefsData.merged(saved: ["showLyrics": true, "lockLyrics": false]).lockLyrics)
    #expect(!PrefsData.merged(saved: [:]).lockLyrics)
}

/// This changes the shared settings, so it takes turns with the other tests that do.
extension NotchBehaviour {
    @Test func lyricsAreAskedForOnlyWhenShownAndOnlyOnce() async {
        let before = Prefs.shared.d, l = LyricsService()
        defer { Prefs.shared.d = before }
        func soon(_ ok: () -> Bool) async -> Bool { for _ in 0..<150 { if ok() { return true }; try? await Task.sleep(for: .milliseconds(20)) }; return ok() }
        var asked: [String] = [], silent = 1
        l.waits = [0, 0.02]
        l.ask = { t in
            asked.append(t.title)
            if t.title == "Busy", silent > 0 { silent -= 1; return nil }
            return t.title == "None" ? .init() : .init(lines: [LyricLine(id: 0, time: 1, text: t.title)], synced: true)
        }
        // The Mac is not locked and the notch does not show them.
        Prefs.shared.d.showLyrics = false; Prefs.shared.d.lockLyrics = true
        l.trackChanged(song("One"))
        try? await Task.sleep(for: .milliseconds(60))
        #expect(asked.isEmpty && !l.loading && !LockScreenMusic.shared.wantsLyrics)

        Prefs.shared.d.showLyrics = true
        l.trackChanged(song("One"))
        #expect(await soon { l.lines.first?.text == "One" && l.synced && !l.loading })
        l.trackChanged(song("None"))
        #expect(l.lines.isEmpty && !l.synced)
        #expect(await soon { !l.loading } && l.lines.isEmpty)
        // No answer, so it asks again. What is known already needs no question.
        l.trackChanged(song("Busy"))
        #expect(await soon { l.lines.first?.text == "Busy" })
        l.trackChanged(song("One")); #expect(l.lines.first?.text == "One")
        l.trackChanged(song("None")); #expect(!l.loading)
        #expect(asked == ["One", "None", "Busy", "Busy"])
        // A late answer for a song that is over is dropped.
        l.trackChanged(song("Two")); l.trackChanged(song("Three"))
        #expect(await soon { l.lines.first?.text == "Three" })
        try? await Task.sleep(for: .milliseconds(60))
        #expect(l.lines.first?.text == "Three")
    }
}

/// "Dead and Gone" plays for 4:28 on Spotify, while the database had times only for 4:32 and 5:00, so the words slid along by guesswork.
@MainActor @Test func timesOfAnotherVersionAreUsedWhenOnlyTheEndDiffers() throws {
    func entry(_ length: Double, _ artist: String = "Band", gap: Double = 0, after: Double = 1000, lines: Int = 40) -> [String: Any] {
        ["trackName": "Song", "artistName": artist, "duration": length, "syncedLyrics": (0..<lines).map { i in
            let s = Double(i) * 6 + 10 + (Double(i) * 6 + 10 > after ? gap : 0)
            return String(format: "[%02d:%05.2f] Words of line %d", Int(s) / 60, s.truncatingRemainder(dividingBy: 60), i)
        }.joined(separator: "\n")]
    }
    let t = Track(title: "Song", artist: "Band", album: "Album", duration: 268, id: "1")
    let f = try #require(LyricsService.alike([entry(300), entry(272)], for: t))
    #expect(f.synced && f.lines.count == 40 && LyricsService.index(f.lines, 100) == 15)
    // One version alone proves nothing, nor do two of the same length, nor two that have a part cut out in the middle.
    #expect(LyricsService.alike([entry(272)], for: t) == nil && LyricsService.alike([entry(272), entry(273)], for: t) == nil)
    #expect(LyricsService.alike([entry(300, gap: 28, after: 100), entry(272)], for: t) == nil)
    // Too different from both.
    #expect(LyricsService.alike([entry(300), entry(272)], for: Track(title: "Song", artist: "Band", album: "", duration: 200, id: "1")) == nil)
    // Then the closest times count, if every line is sung before the song is over. Words that go on after the end belong to another version.
    let l = try #require(LyricsService.loose([entry(250, lines: 60), entry(290)], for: t))
    #expect(l.synced && l.lines.count == 40 && LyricsService.index(l.lines, 100) == 15)
    // An empty line that marks the end of the longer version does not count.
    var closed = entry(290)
    closed["syncedLyrics"] = (closed["syncedLyrics"] as? String ?? "") + "\n[04:45.00] "
    #expect(LyricsService.loose([closed], for: t)?.synced == true)
    // Something is cut out of this one, so the words only move along and no line is pointed at.
    let short = Track(title: "Song", artist: "Band", album: "Album", duration: 230, id: "1")
    let cut = try #require(LyricsService.loose([entry(272)], for: short))
    #expect(!cut.synced && cut.lines.count == 40 && LyricsService.about(cut.lines, 100, 230) == 15)
    #expect(LyricsService.loose([entry(400)], for: t) == nil)
    let plain = (0..<40).map { LyricLine(id: $0, time: 0, text: "x") }
    #expect(LyricsService.about(plain, 100, 268) == LyricsService.guess(40, 100, 268))
    #expect(LyricsService.sameArtist("T.I. featuring Justin Timberlake", "T.I.") && LyricsService.sameArtist("T.I.", "T.I., Justin Timberlake"))
    #expect(!LyricsService.sameArtist("Justin Timberlake", "T.I.") && !LyricsService.sameArtist("Tina", "T.I.") && !LyricsService.sameArtist("", "T.I."))
}

/// The database's own answer for "Same Damn Time" was almost four seconds late from the first line to the last, unlike all the other entries.
@MainActor @Test func wordsThatAreLateGiveWayToThoseTheOthersAgreeOn() throws {
    func entry(_ id: Int, _ length: Double, late: Double = 0, cut: Double = 0) -> [String: Any] {
        ["id": id, "trackName": "Song", "artistName": "Band", "duration": length, "syncedLyrics": (0..<40).map { i in
            // Whoever wrote the late ones was not exact either.
            let s = Double(i) * 6 + 10 + (late == 0 ? 0 : late + Double(i % 3) * 0.4) - (i >= 15 ? cut : 0)
            return String(format: "[%02d:%05.2f] Words of line %d", Int(s) / 60, s.truncatingRemainder(dividingBy: 60), i)
        }.joined(separator: "\n")]
    }
    func first(_ all: [[String: Any]], _ own: [String: Any]?) -> Double? { LyricsService.best(all, for: song("Song", 267.1), own: own)?.lines.first?.time }
    let late = entry(1, 267, late: 3.8), right = entry(2, 267.1)
    #expect(first([late, right, entry(3, 288)], late) == 10)
    // Also when an entry of another length is the only one that agrees, and whatever comes first.
    #expect(first([entry(3, 288), entry(4, 273), right, late], nil) == 10)
    // One word against another: the database's own answer stays, and so does one that most agree with.
    #expect(try #require(first([late, right], late)) > 13)
    #expect(first([late, right, entry(3, 288)], right) == 10)
    // Nothing is learned from the same entry coming twice, or from a version with another length only.
    #expect(try #require(first([late, late, right], late)) > 13)
    #expect(try #require(first([late, entry(3, 288), entry(4, 273)], late)) > 13)
    // A shorter version of a song is not late, it has a part cut out. Then the others know nothing about it.
    let short = entry(5, 267, cut: 30), full = try #require(LyricsService.best([short, right, entry(3, 288)], for: song("Song", 267.1), own: short))
    #expect(full.lines[20].time == 100)
    // A whole second in length means another file.
    #expect(first([entry(6, 265.5, late: 3.8), right], entry(6, 265.5, late: 3.8)) == 10)
}

@MainActor @Test func theLineBeingSungStandsOut() {
    for paused in [false, true] {
        let now = LyricsView.light(5, now: 5, paused: paused)
        #expect(now >= 0.85 && [0, 4, 6, 20].allSatisfy { now >= LyricsView.light($0, now: 5, paused: paused) * 2.2 }, "bright enough to find at a glance")
    }
    #expect(LyricsView.light(6, now: 5, paused: false) > LyricsView.light(4, now: 5, paused: false), "what comes next is easier to read than what is over")
    #expect(LyricsView.light(0, now: nil, paused: false) == LyricsView.light(9, now: nil, paused: false), "nothing is pointed at before the first line")
    #expect(LyricsView.light(0, now: nil, paused: false, timed: false) == 0.8, "words without times are all easy to read")
}
