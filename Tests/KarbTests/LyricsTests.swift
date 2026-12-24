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
