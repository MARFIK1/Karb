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
    m.askBrowser = { _, _ in .yes(nil) }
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
    // A path in place of a name keeps the file out of the user's preferences, where an empty one would stay behind.
    let name = FileManager.default.temporaryDirectory.appendingPathComponent("karb-test-\(UUID().uuidString)").path, d = try #require(UserDefaults(suiteName: name))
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
        m.askBrowser = { _, _ in .yes(nil) }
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
        m.askBrowser = { r, _ in asked.append(r.title); return r.title == "Song" ? .yes(nil) : .no }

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
        m.askBrowser = { _, _ in defer { named = true }; return named ? .yes(nil) : .no }
        m.handle(web("Late"))
        #expect(await soon { m.track?.title == "Late" })

        let n = MediaService()
        n.askBrowser = { _, _ in .notAllowed }
        n.handle(web("Song"))
        #expect(await soon { n.error != nil })
        #expect(n.track == nil)
    }
}

extension NotchBehaviour {
    @Test func youTubeMusicSongsGetTheirCover() async {
        let before = Prefs.shared.d, m = MediaService()
        defer { Prefs.shared.d = before }
        Prefs.shared.d.youtubeMusic = true
        Prefs.shared.d.onlineCovers = true
        let a = NSImage(size: NSSize(width: 1, height: 1)), b = NSImage(size: NSSize(width: 2, height: 2))
        var loaded: [String] = []
        m.askBrowser = { r, _ in .yes(r.title == "Unknown" ? nil : r.title) }
        m.loadCover = { id in
            loaded.append(id)
            if id == "Slow" { try? await Task.sleep(for: .milliseconds(200)); return b }
            return a
        }
        m.handle(web("One"))
        #expect(await soon { m.artwork === a })
        // A cover that comes late does not land on the next song, and no song keeps the previous cover.
        m.handle(web("Slow"))
        #expect(await soon { loaded.last == "Slow" })
        #expect(m.track?.title == "Slow" && m.artwork == nil)
        m.handle(web("Unknown"))
        #expect(await soon { m.track?.title == "Unknown" })
        try? await Task.sleep(for: .milliseconds(300))
        #expect(m.artwork == nil)
        // Known covers are not loaded again.
        m.handle(web("One"))
        #expect(await soon { m.artwork === a })
        #expect(loaded == ["One", "Slow"])
        // Nothing is loaded when covers are turned off.
        Prefs.shared.d.onlineCovers = false
        m.handle(web("Two"))
        #expect(await soon { m.track?.title == "Two" })
        #expect(m.artwork == nil && loaded.count == 2)
    }
}

@Test func coversAreCutToASquareWithoutBars() throws {
    // White picture with black bars, as in YouTube's 4:3 previews.
    let c = try #require(CGContext(data: nil, width: 480, height: 360, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    c.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
    c.fill(CGRect(x: 0, y: 45, width: 480, height: 270))
    let picture = try #require(c.makeImage()), i = try #require(YouTubeMusic.square(picture))
    #expect(i.size == NSSize(width: 300, height: 300))
    let r = NSBitmapImageRep(cgImage: try #require(i.cgImage(forProposedRect: nil, context: nil, hints: nil)))
    for y in [2, 150, 297] { #expect((r.colorAt(x: 150, y: y)?.redComponent ?? 0) > 0.95) }
}

@Test func youTubeMusicTabsAreRecognised() async {
    typealias Y = YouTubeMusic
    let watch = "https://music.youtube.com/watch?v=dQAsaY0pKhI&list=x", home = "https://music.youtube.com/"
    func plays(_ title: String, _ tabs: [(String, String)], by artist: String = "A", others: Int = 0, trusted: Bool = false, video: Y.Video? = Y.Video(title: "Kanye - Ghost Town (Live)", author: "Edits")) async -> Bool {
        await Y.plays(title, artist, in: Y.Tabs(music: tabs.map { (url: $0.0, title: $0.1) }, others: others), trusted: trusted) { $0 == "dQAsaY0pKhI" ? video : nil } != .no
    }
    // The tab has the title, or only its address tells the song.
    #expect(await plays("Never Gonna  Give You Up ", [(home, "Never Gonna Give You Up | YouTube Music")]))
    #expect(await plays("Ghost Town", [(watch, "YouTube Music")]))
    #expect(await plays("Other name", [(watch, "YouTube Music")], by: "Edits"))
    // Ads, streams and films, also with a YouTube Music tab open or trusted a moment ago.
    #expect(await !plays("Some ad", [(watch, "YouTube Music")], by: "Shop", trusted: true))
    #expect(await !plays("Stream", [(watch, "YouTube Music")], others: 1, trusted: true))
    #expect(await !plays("Stream", []))
    #expect(await !plays("Stream", [], trusted: true))
    #expect(await !plays("", [(home, "YouTube Music")], trusted: true))
    // Looking around while the music goes on.
    #expect(await plays("Next song", [(home, "YouTube Music")], trusted: true))
    #expect(await !plays("Next song", [(home, "YouTube Music")]))
    #expect(await !plays("Stream", [(home, "YouTube Music")], others: 1, trusted: true))
    // YouTube cannot be reached.
    #expect(await plays("Song", [(watch, "YouTube Music")], video: nil))
    #expect(await !plays("Song", [(watch, "YouTube Music")], others: 1, video: nil))

    #expect(Y.parse("2\n\(watch)\nYouTube Music\n\(home)\nSong | YouTube Music\n\n") == Y.Tabs(music: [(watch, "YouTube Music"), (home, "Song | YouTube Music")], others: 2))
    #expect(Y.parse("0\n\n").music.isEmpty && Y.parse("").others == 1)
    #expect(Y.video(watch) == "dQAsaY0pKhI" && Y.video(home) == nil && Y.video("https://music.youtube.com/watch?v=a%26b%3Dc") == nil)
    #expect(Y.script("com.brave.Browser")?.contains("title of t") == true && Y.script("com.apple.Safari")?.contains("name of t") == true && Y.script("org.mozilla.firefox") == nil)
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
