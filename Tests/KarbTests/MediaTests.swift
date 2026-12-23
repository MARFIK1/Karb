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

@MainActor @Test func browserAndSpotifyTakeTurns() {
    let m = MediaService()
    func web(_ playing: Bool, _ title: String = "Song") -> NowPlayingReport { NowPlayingReport(bundle: "com.brave.Browser", name: "Brave", title: title, album: "Album", duration: 60, elapsed: 5, playing: playing) }
    func spotify(_ state: String) { m.apply(.spotify, state: state, track: Track(title: "S", artist: "", album: "", duration: 9, id: "s"), position: 0) }

    m.handle(web(true))
    #expect(m.external == "com.brave.Browser" && m.track?.title == "Song" && m.playing && m.canControl)
    // Spotify pausing in the background changes nothing; Spotify starting takes over.
    spotify("Paused")
    #expect(m.external != nil && m.track?.title == "Song")
    spotify("Playing")
    #expect(m.external == nil && m.player == .spotify)
    // A paused tab does not interrupt it, a playing one does.
    m.handle(web(false))
    #expect(m.player == .spotify)
    m.handle(web(true, "Other"))
    #expect(m.player == nil && m.track?.title == "Other")
    // The tab is closed.
    m.handle(nil)
    #expect(m.track == nil && m.external == nil && !m.playing)
}

/// End-to-end check against a page titled "Karb test tone" that is open in a browser: KARB_LIVE=1 scripts/test.sh --filter live
@MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["KARB_LIVE"] != nil)) func liveBrowserPlayback() async throws {
    let m = MediaService(), s = SystemNowPlaying.shared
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

/// Reads the shared settings, so it takes turns with the tests that change them.
extension NotchBehaviour {
    @Test func onlyMusicReachesTheIsland() {
        let before = Prefs.shared.d
        defer { Prefs.shared.d = before }
        Prefs.shared.d.onlyMusic = true
        func web(_ title: String, _ artist: String, _ album: String, _ duration: Double = 60) -> NowPlayingReport {
            NowPlayingReport(bundle: "com.brave.Browser", name: "Brave", title: title, artist: artist, album: album, duration: duration, playing: true)
        }
        let m = MediaService()
        m.handle(web("Clip on X", "", ""))
        #expect(m.playing && !m.onIsland)
        m.handle(web("Official Video", "Channel", ""))
        #expect(!m.onIsland)
        m.handle(web("Song", "Artist", "Album")) // YouTube Music
        #expect(m.onIsland)
        m.handle(web("Clip", "Streamer", "Kick")) // Kick names itself as the album
        #expect(m.playing && !m.onIsland)
        m.handle(web("Recorded stream", "Streamer", "Some other site", 18587))
        #expect(!m.onIsland)
        m.handle(web("Clip on X", "", ""))
        Prefs.shared.d.onlyMusic = false
        #expect(m.onIsland)
        Prefs.shared.d.onlyMusic = true

        // A clip does not take the place of a song that is playing, but another song may.
        let s = MediaService()
        s.apply(.spotify, state: "Playing", track: Track(title: "T", artist: "A", album: "", duration: 100, id: "spotify:track:1"), position: 0)
        s.handle(web("Clip on X", "", ""))
        s.handle(web("Clip", "Streamer", "Kick"))
        #expect(s.player == .spotify && s.track?.title == "T" && s.onIsland)
        s.handle(web("Song", "Artist", "Album"))
        #expect(s.track?.title == "Song" && s.onIsland)
    }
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
