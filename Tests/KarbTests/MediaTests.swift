import AppKit
import Foundation
import Testing
@testable import Karb

@Test func systemReportIsParsed() throws {
    let r = try #require(SystemNowPlaying.parse(Data(#"{"bundle":"com.brave.Browser","name":"Brave","title":"A \"quoted\" title","duration":100,"elapsed":10,"stamp":1000,"rate":2,"playing":true}"#.utf8)))
    #expect(r.title == "A \"quoted\" title")
    #expect(r.position(at: Date(timeIntervalSince1970: 1005)) == 20)
    #expect(r.position(at: Date(timeIntervalSince1970: 9000)) == 100)
    #expect(SystemNowPlaying.parse(Data(#"{"bundle":""}"#.utf8)) == nil)
    #expect(SystemNowPlaying.parse(Data("half a li".utf8)) == nil)
}

/// End-to-end check against a page titled "Karb test tone" that is open in a browser: KARB_LIVE=1 scripts/test.sh --filter live
@MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["KARB_LIVE"] != nil)) func liveBrowserPlayback() async throws {
    let m = MediaService(), s = SystemNowPlaying.shared, before = Prefs.shared.d
    defer { Prefs.shared.d = before }
    Prefs.shared.d.youtubeMusic = true
    m.askBrowser = { _, _ in .yes }
    s.onReport = { m.handle($0) }
    s.start()
    defer { s.stop() }
    func until(_ ok: () -> Bool) async -> Bool {
        for _ in 0..<60 { if ok() { return true }; try? await Task.sleep(for: .milliseconds(100)) }
        return false
    }
    try #require(await until { m.track?.title == "Karb test tone" })
    #expect(m.track?.artist == "Test Page" && m.artwork != nil && (m.track?.duration ?? 0) > 100)
    let was = m.playing
    m.playPause()
    #expect(await until { m.playing != was })
    if !m.playing { m.playPause(); #expect(await until { m.playing }) }
    m.seek(90)
    try await Task.sleep(for: .seconds(2))
    #expect(abs(m.position() - 92) < 3)
    m.playPause()
    #expect(await until { !m.playing })
}

@Test func spotifyIdsSurviveARestart() throws {
    let name = "karb-test-\(UUID().uuidString)", d = try #require(UserDefaults(suiteName: name))
    defer { d.removePersistentDomain(forName: name) }
    for i in 0..<30 { KnownTracks.remember(Track(title: "T\(i)", artist: "A", album: "", duration: 1, id: "spotify:track:\(i)"), in: d) }
    KnownTracks.remember(Track(title: "Local", artist: "A", album: "", duration: 1, id: "spotify:local:x"), in: d)
    #expect(KnownTracks.id("T29", "A", in: d) == "spotify:track:29")
    #expect(KnownTracks.id("T29", "B", in: d) == nil && KnownTracks.id("T1", "A", in: d) == nil && KnownTracks.id("Local", "A", in: d) == nil)
}

@MainActor @Test func barsMoveOnlyWhileMusicPlays() {
    let v = MusicBars.BarsView(frame: NSRect(x: 0, y: 0, width: 22, height: 16))
    v.layout()
    #expect(!v.moving)
    v.update(NSColor.red.cgColor, true)
    #expect(v.moving)
    // Taken out of its window and put back, as when the notch switches views.
    let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 50, height: 50), styleMask: .borderless, backing: .buffered, defer: true)
    w.isReleasedWhenClosed = false
    w.contentView?.addSubview(v); v.removeFromSuperview(); w.contentView?.addSubview(v)
    #expect(v.moving)
    v.update(NSColor.red.cgColor, false)
    #expect(!v.moving)
}

/// These change the shared settings, so they take turns with the other tests that do.
extension NotchBehaviour {
    private func web(_ title: String, _ playing: Bool = true, album: String = "", app: String = "com.brave.Browser") -> NowPlayingReport {
        NowPlayingReport(bundle: app, title: title, artist: "A", album: album, duration: 60, elapsed: 5, playing: playing)
    }
    private func soon(_ ok: () -> Bool) async -> Bool {
        for _ in 0..<150 { if ok() { return true }; try? await Task.sleep(for: .milliseconds(20)) }
        return false
    }

    @Test func browserAndSpotifyTakeTurns() async {
        let before = Prefs.shared.d, m = MediaService()
        defer { Prefs.shared.d = before }
        Prefs.shared.d.youtubeMusic = true
        m.askBrowser = { _, _ in .yes }
        func spotify(_ state: String) { m.apply(.spotify, state: state, track: Track(title: "S", artist: "", album: "", duration: 9, id: "s"), position: 0) }

        m.handle(web("Song"))
        #expect(await soon { m.track?.title == "Song" })
        #expect(m.external == "com.brave.Browser" && m.playing && m.canControl && m.sourceName == "YouTube Music")
        // Spotify pausing in the background changes nothing; Spotify starting takes over.
        spotify("Paused")
        #expect(m.external != nil && m.track?.title == "Song")
        spotify("Playing")
        #expect(m.external == nil && m.player == .spotify)
        // A paused tab does not interrupt it, a playing one does.
        m.handle(web("Song", false))
        #expect(m.player == .spotify)
        m.handle(web("Other"))
        #expect(await soon { m.track?.title == "Other" })
        #expect(m.player == nil)
        // The tab is closed.
        m.handle(nil)
        #expect(m.track == nil && m.external == nil && !m.playing)
    }

    @Test func onlyTheThreeMusicServicesGetIn() async {
        let before = Prefs.shared.d, m = MediaService()
        defer { Prefs.shared.d = before }
        var asked: [String] = []
        m.askBrowser = { _, title in asked.append(title); return title == "Song" ? .yes : .no }

        // Off at first: browsers are not even asked.
        Prefs.shared.d.youtubeMusic = false
        m.handle(web("Song"))
        #expect(m.track == nil && asked.isEmpty)

        Prefs.shared.d.youtubeMusic = true
        // Other apps never get in, whatever they are for.
        for app in ["org.videolan.vlc", "com.apple.podcasts", "com.tidal.desktop", "org.mozilla.firefox"] { m.handle(web("Song", album: "Album", app: app)) }
        #expect(m.track == nil && asked.isEmpty)
        m.handle(web("Song"))
        #expect(await soon { m.track?.title == "Song" })
        // A stream from Kick, which names itself as the album, ends what was shown.
        m.handle(web("Stream", album: "Kick"))
        #expect(await soon { m.track == nil })
        #expect(asked == ["Song", "Stream"])

        // It does not take the place of Spotify either.
        m.apply(.spotify, state: "Playing", track: Track(title: "T", artist: "A", album: "", duration: 100, id: "spotify:track:1"), position: 0)
        m.handle(web("Clip"))
        #expect(await soon { asked.last == "Clip" })
        #expect(m.player == .spotify && m.track?.title == "T" && m.playing)

        // The tab may be named a moment later than the song starts.
        var named = false
        m.askBrowser = { _, _ in defer { named = true }; return named ? .yes : .no }
        m.handle(web("Late"))
        #expect(await soon { m.track?.title == "Late" })

        let n = MediaService()
        n.askBrowser = { _, _ in .notAllowed }
        n.handle(web("Song"))
        #expect(await soon { n.error != nil })
        #expect(n.track == nil)
    }
}

@Test func youTubeMusicTabsAreRecognised() {
    let tabs = "YouTube Music\nNever Gonna Give You Up | YouTube Music\n\n"
    #expect(YouTubeMusic.plays("Never Gonna  Give You Up ", tabs: tabs))
    #expect(!YouTubeMusic.plays("Some ad", tabs: tabs) && !YouTubeMusic.plays("Give You Up", tabs: tabs) && !YouTubeMusic.plays("", tabs: tabs))
    #expect(YouTubeMusic.script("com.brave.Browser")?.contains("title of t") == true && YouTubeMusic.script("com.apple.Safari")?.contains("name of t") == true)
    #expect(YouTubeMusic.script("org.mozilla.firefox") == nil)
}

extension NotchBehaviour {
    @Test func screenTimeCountsOnlyWhereItShows() {
        let before = Prefs.shared.d
        defer { Prefs.shared.d = before }
        Prefs.shared.d = PrefsData()
        #expect(Prefs.shared.countsScreenTime)
        Prefs.shared.setModule(.screenTime, on: false)
        #expect(!Prefs.shared.countsScreenTime)
        Prefs.shared.d.profiles[0].slots[0] = .screenTime
        #expect(Prefs.shared.countsScreenTime)
        Prefs.shared.d.screenTimeOn = false
        #expect(!Prefs.shared.countsScreenTime)
    }
}
