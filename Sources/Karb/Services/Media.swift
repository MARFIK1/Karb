import AppKit
import Combine
import SwiftUI

struct Track: Equatable {
    var title: String
    var artist: String
    var album: String
    var duration: Double
    var id: String
}

enum Player: String, CaseIterable {
    case spotify = "com.spotify.client", music = "com.apple.Music"
    var name: String { self == .spotify ? "Spotify" : "Apple Music" }
    var scriptName: String { self == .spotify ? "Spotify" : "Music" }
    var isRunning: Bool { !NSRunningApplication.runningApplications(withBundleIdentifier: rawValue).isEmpty }
}

/// Now Playing, for Spotify, Apple Music and YouTube Music only. The first two go through public interfaces: their
/// broadcast notifications for state, and AppleScript for artwork, seeking and transport. YouTube Music comes from
/// SystemNowPlaying. Whatever else plays is left out.
@MainActor final class MediaService: ObservableObject {
    static let shared = MediaService()

    @Published var player: Player?
    /// Bundle identifier of the browser when YouTube Music plays in it; `player` is nil then.
    @Published private(set) var external: String?
    @Published var track: Track?
    @Published var playing = false
    @Published var artwork: NSImage?
    @Published var tint: Color = .gray
    @Published var favorite = false
    @Published var error: String?
    private var basePosition = 0.0
    /// Published, because the words of a song wake up at moments worked out from it.
    @Published private var baseDate = Date()
    private var artworkFor = ""
    private var covers: [String: NSImage] = [:]
    var onTrackChange: (() -> Void)?
    /// Which way the last change went: 1 forwards, -1 after Previous. Only Karb's own buttons tell, so everything else counts as forwards.
    private(set) var way: CGFloat = 1
    var pressed: (way: CGFloat, at: Date)?
    func turn() { way = pressed.map { Date.now.timeIntervalSince($0.at) < 3 ? $0.way : 1 } ?? 1 }
    private var webToggle: AnyCancellable?
    var askBrowser: (NowPlayingReport, _ trusted: Bool) async -> YouTubeMusic.Answer = { r, trusted in await AfterAsking.run { await YouTubeMusic.check(r, trusted: trusted) } }
    /// The ways to the players, replaced in tests.
    var script: (String) async -> Shell.Result = { await Shell.appleScript($0) }
    var runs: (Player) -> Bool = { $0.isRunning }
    var picture: (URL) async -> NSImage? = { u in (try? await URLSession.shared.data(from: u)).flatMap { NSImage(data: $0.0) } }
    /// Counts questions and what players say by themselves. An answer is worth nothing when something newer is known already.
    private var count = 0, newest = 0
    private func news() { count += 1; newest = count }
    private var latest: NowPlayingReport?
    /// What macOS named while the player had told something else.
    private var doubted = ""
    var patience = 1.0
    /// What the browser said about the title that plays there now.
    private var judged: (id: String, ok: Bool, video: String?)?
    var loadCover: (String) async -> NSImage? = YouTubeMusic.cover
    private var asking: (id: String, task: Task<Void, Never>)?
    /// Set while macOS itself lists Spotify or Apple Music as what is playing.
    @Published private(set) var systemPlayer: Player?
    /// Players whose own notifications arrived; those are more exact than the system's report.
    private var heard: Set<Player> = []

    func start() {
        guard !Demo.active else { return }
        let c = DistributedNotificationCenter.default()
        c.addObserver(self, selector: #selector(spotifyChanged(_:)), name: .init("com.spotify.client.PlaybackStateChanged"), object: nil, suspensionBehavior: .deliverImmediately)
        c.addObserver(self, selector: #selector(musicChanged(_:)), name: .init("com.apple.Music.playerInfo"), object: nil, suspensionBehavior: .deliverImmediately)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(appQuit(_:)), name: NSWorkspace.didTerminateApplicationNotification, object: nil)
        if Prefs.shared.d.mediaConnected { Task { await refresh() } }
        SystemNowPlaying.shared.onReport = { [weak self] in self?.handle($0) }
        SystemNowPlaying.shared.start()
        webToggle = Prefs.shared.$d.map(\.youtubeMusic).removeDuplicates().dropFirst().receive(on: RunLoop.main)
            .sink { [weak self] _ in guard let self else { return }; self.judged = nil; self.error = nil; self.handle(self.latest) }
    }

    var sourceName: String { external == nil ? player?.name ?? "" : "YouTube Music" }
    var canControl: Bool { external != nil || Prefs.shared.d.mediaConnected || viaSystem }
    /// Without the automation permission, the system's own play and pause commands still reach the player.
    private var viaSystem: Bool { external != nil || (!Prefs.shared.d.mediaConnected && player != nil && systemPlayer == player) }

    /// Takes over what the system reports, unless it is an app that is already handled directly.
    func handle(_ r: NowPlayingReport?) {
        let known = r.flatMap { Player(rawValue: $0.bundle) }
        if systemPlayer != known { systemPlayer = known }
        latest = r
        let web = r.map { known == nil && !$0.title.isEmpty && Prefs.shared.d.youtubeMusic && YouTubeMusic.canAsk($0.bundle) } ?? false
        let id = r.map { "\($0.bundle)|\($0.title)|\($0.artist)" } ?? ""
        if let r, let known, known == player, !r.title.isEmpty { doubt(r, id) }
        if !web { asking?.task.cancel(); asking = nil; judged = nil } else if judged?.id != id { ask(id); return }
        guard web, judged?.ok == true, let r else {
            let hadExternal = external != nil
            if hadExternal { clear() }
            if hadExternal, r != nil, Prefs.shared.d.mediaConnected { Task { await refresh() } }
            if let r, let p = known, !r.title.isEmpty, !Prefs.shared.d.mediaConnected, player == nil || player == p {
                let same = track.map { $0.title == r.title && $0.artist == r.artist } ?? false
                if same || track == nil || !heard.contains(p) {
                    let t = same ? track! : Track(title: r.title, artist: r.artist, album: r.album, duration: r.duration, id: (p == .spotify ? KnownTracks.id(r.title, r.artist) : nil) ?? "\(r.title)|\(r.artist)")
                    apply(p, state: r.playing ? "playing" : "paused", track: t, position: r.position())
                }
            }
            return
        }
        // Something paused in a browser must not replace music that is playing.
        if player != nil, playing, !r.playing { return }
        let t = Track(title: r.title, artist: r.artist, album: r.album, duration: r.duration, id: id)
        let changed = track?.id != t.id
        if external != r.bundle || changed {
            artwork = nil
            tint = Color(hex: "#FF4E45")
            artworkFor = t.id
            if let v = judged?.video, Prefs.shared.d.onlineCovers { loadWebCover(v, t.id) }
        }
        player = nil
        external = r.bundle
        error = nil
        track = t
        playing = r.playing
        setPosition(r.position())
        if changed {
            favorite = false
            turn()
            LyricsService.shared.trackChanged(t)
            if r.playing { onTrackChange?() }
        }
    }

    /// What a player says can get lost, for example while the Mac falls asleep. When macOS names another song for longer than a moment, the player has to tell.
    private func doubt(_ r: NowPlayingReport, _ id: String) {
        if track?.title == r.title { doubted = ""; return }
        guard Prefs.shared.d.mediaConnected, doubted != id else { return }
        doubted = id
        Task {
            try? await Task.sleep(for: .seconds(patience))
            guard doubted == id else { return }
            if latest?.title == r.title, track?.title != r.title { await refresh() }
            // If the player insists on its own, the same name is no reason to ask again.
            if track?.title == r.title { doubted = "" }
        }
    }

    private func loadWebCover(_ video: String, _ track: String) {
        func show(_ i: NSImage) { artwork = i; tint = Self.averageColor(i) }
        if let known = covers[video] { show(known); return }
        Task {
            guard let i = await loadCover(video) else { return }
            if covers.count > 30 { covers.removeAll() }
            covers[video] = i
            if artworkFor == track { show(i) }
        }
    }

    /// Until the browser answers, everything stays as it was. The tab may get its new title a moment after the song starts.
    private func ask(_ id: String) {
        guard asking?.id != id, let r = latest else { return }
        asking?.task.cancel()
        let trusted = judged?.ok == true
        asking = (id, Task { [weak self] in
            for wait in [0.0, 1, 3, 6] {
                if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
                guard !Task.isCancelled, let a = await self?.askBrowser(r, trusted), !Task.isCancelled, let self else { return }
                if case let .yes(video) = a { self.judged = (id, true, video) } else { self.judged = (id, false, nil) }
                self.handle(self.latest)
                if a == .notAllowed {
                    let name = NSWorkspace.shared.urlForApplication(withBundleIdentifier: r.bundle)?.deletingPathExtension().lastPathComponent ?? r.bundle
                    self.error = tr("Karb is not allowed to control %@. Turn it on in System Settings → Privacy & Security → Automation.", name)
                }
                if a != .no { return }
            }
        })
    }

    func position(at date: Date = .now) -> Double {
        let p = playing ? basePosition + date.timeIntervalSince(baseDate) : basePosition
        return min(max(p, 0), max(track?.duration ?? 0, 0))
    }

    /// Counts the times when the song did not simply go on: another one, or another place in it. The bar slides there,
    /// and between them it only takes tiny steps, because sliding all the time would keep the screen busy.
    @Published private(set) var jumps = 0
    private func setPosition(_ p: Double) {
        if abs(position() - p) > (playing ? 1.5 : 0.01) { jumps += 1 }
        basePosition = p; baseDate = .now
    }

    @objc nonisolated private func spotifyChanged(_ n: Notification) {
        let i = n.userInfo ?? [:]
        let state = i["Player State"] as? String ?? "Stopped"
        let t = Track(title: i["Name"] as? String ?? "", artist: i["Artist"] as? String ?? "", album: i["Album"] as? String ?? "",
                      duration: ((i["Duration"] as? NSNumber)?.doubleValue ?? 0) / 1000, id: i["Track ID"] as? String ?? "")
        let pos = (i["Playback Position"] as? NSNumber)?.doubleValue ?? 0
        Task { @MainActor in KnownTracks.remember(t); self.hear(.spotify, state: state, track: t, position: pos) }
    }
    /// A player says by itself what it does.
    func hear(_ p: Player, state: String, track t: Track, position: Double) {
        heard.insert(p)
        news()
        apply(p, state: state, track: t, position: position)
    }

    @objc nonisolated private func musicChanged(_ n: Notification) {
        let i = n.userInfo ?? [:]
        let state = i["Player State"] as? String ?? "Stopped"
        let title = i["Name"] as? String ?? "", artist = i["Artist"] as? String ?? ""
        let t = Track(title: title, artist: artist, album: i["Album"] as? String ?? "",
                      duration: ((i["Total Time"] as? NSNumber)?.doubleValue ?? 0) / 1000, id: "\(title)|\(artist)")
        Task { @MainActor in
            // Apple Music does not broadcast the position, so keep ours until the script answers.
            let same = self.track?.id == t.id
            self.hear(.music, state: state, track: t, position: same ? self.position() : 0)
            if Prefs.shared.d.mediaConnected { await self.refresh() }
        }
    }

    @objc nonisolated private func appQuit(_ n: Notification) {
        let id = (n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
        Task { @MainActor in if let p = self.player, p.rawValue == id { self.clear() } }
    }

    private func clear() { player = nil; external = nil; track = nil; playing = false; artwork = nil; artworkFor = "" }

    func apply(_ p: Player, state: String, track t: Track, position: Double) {
        let isPlaying = state.lowercased() == "playing"
        // A paused player must not take over from the one that is playing.
        if external != nil || (player != nil && player != p), playing, !isPlaying { return }
        if state.lowercased() == "stopped" || t.title.isEmpty {
            if player == p { clear() }
            return
        }
        let changed = player != p || track?.title != t.title || track?.artist != t.artist
        external = nil
        player = p
        track = t
        playing = isPlaying
        setPosition(position)
        if changed {
            artwork = nil
            artworkFor = ""
            favorite = false
            turn()
            LyricsService.shared.trackChanged(t)
            if isPlaying { onTrackChange?() }
        }
        if artworkFor != t.id, !Demo.active { Task { await loadArtwork(p, t) } }
    }

    /// First call shows the macOS automation prompt, so it only runs after the user asks to connect.
    func connect() {
        Prefs.shared.d.mediaConnected = true
        artworkFor = ""
        Task { await AfterAsking.run { await refresh() } }
    }

    func refresh(again: Bool = true) async {
        guard !Demo.active, external == nil else { return }
        count += 1
        let mine = count
        let order = [player].compactMap { $0 } + Player.allCases.filter { $0 != player }
        for p in order where runs(p) {
            let question = """
            tell application id "\(p.rawValue)"
              if player state is stopped then return "stopped"
              set sep to ASCII character 31
              repeat 5 times
                set n to id of current track
                set t to current track
                set r to (player state as text) & sep & (name of t) & sep & (artist of t) & sep & (album of t) & sep & (duration of t as text) & sep & (player position as text) & sep & (n as text)
                if id of current track is n then return r
              end repeat
            end tell
            """
            // Every part is a question of its own, and the song can change between two of them.
            let r = await script(question)
            // While the player was answering, it said something by itself, or somebody moved the song.
            guard mine >= newest else { if again { await refresh(again: false) }; return }
            guard r.ok else {
                if r.err.contains("-1743") { error = tr("Karb is not allowed to control %@. Turn it on in System Settings → Privacy & Security → Automation.", p.name) }
                continue
            }
            error = nil
            let f = r.out.trimmingCharacters(in: .newlines).components(separatedBy: "\u{1F}")
            guard f.count == 7 else { continue }
            func num(_ s: String) -> Double { Double(s.replacingOccurrences(of: ",", with: ".")) ?? 0 }
            let id = p == .spotify ? f[6] : "\(f[1])|\(f[2])"
            newest = mine
            apply(p, state: f[0], track: Track(title: f[1], artist: f[2], album: f[3], duration: p == .spotify ? num(f[4]) / 1000 : num(f[4]), id: id), position: num(f[5]))
            if playing { break }
        }
    }

    private func loadArtwork(_ p: Player, _ t: Track, attempt: Int = 0) async {
        artworkFor = t.id
        if let known = covers[t.id] { artwork = known; tint = Self.averageColor(known); return }
        var image: NSImage?
        if !Prefs.shared.d.mediaConnected {
            // Asking the player itself needs the automation permission.
        } else if p == .spotify {
            let r = await script("""
            tell application id "\(p.rawValue)"
              set sep to ASCII character 31
              set n to id of current track
              return n & sep & (name of current track) & sep & (artist of current track) & sep & (artwork url of current track) & sep & (id of current track)
            end tell
            """)
            // Spotify may be at another song already, and its cover would stay with this one.
            let f = r.out.trimmingCharacters(in: .newlines).components(separatedBy: "\u{1F}")
            if f.count == 5, f[0] == f[4], f[0] == t.id || (f[1] == t.title && f[2] == t.artist), let url = URL(string: f[3]), url.scheme == "https" { image = await picture(url) }
        } else {
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("karb-artwork-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: file) }
            let r = await script("""
            tell application id "\(p.rawValue)" to set raw to raw data of artwork 1 of current track
            set f to open for access POSIX file "\(file.path)" with write permission
            write raw to f
            close access f
            """)
            if r.ok { image = NSImage(contentsOf: file) }
        }
        if image == nil, Prefs.shared.d.onlineCovers { image = await CoverLookup.image(p, t) }
        guard track?.id == t.id else { return }
        if let image { if covers.count > 30 { covers.removeAll() }; covers[t.id] = image } else {
            artworkFor = ""
            // The network may be down for a moment, for example right after waking up.
            if attempt < 3, Prefs.shared.d.onlineCovers, CoverLookup.request(p, t) != nil {
                Task { [weak self] in
                    try? await Task.sleep(for: .seconds(4))
                    if let self, self.track?.id == t.id, self.artworkFor.isEmpty { await self.loadArtwork(p, t, attempt: attempt + 1) }
                }
            }
            image = NSWorkspace.shared.urlForApplication(withBundleIdentifier: p.rawValue).map { NSWorkspace.shared.icon(forFile: $0.path) }
        }
        artwork = image
        if let image { tint = Self.averageColor(image) }
    }

    private func command(_ s: String) {
        guard let p = player ?? Player.allCases.first(where: \.isRunning) else { return }
        Prefs.shared.d.mediaConnected = true
        Task {
            let r = await script("tell application id \"\(p.rawValue)\" to \(s)")
            if !r.ok, r.err.contains("-1743") {
                error = tr("Karb is not allowed to control %@. Turn it on in System Settings → Privacy & Security → Automation.", p.name)
            }
            try? await Task.sleep(for: .milliseconds(250))
            await refresh()
        }
    }

    func playPause() { if viaSystem { SystemNowPlaying.shared.send(.toggle) } else { command("playpause") } }
    func next() { pressed = (1, .now); if viaSystem { SystemNowPlaying.shared.send(.next) } else { command("next track") } }
    func previous() { pressed = (-1, .now); if viaSystem { SystemNowPlaying.shared.send(.previous) } else { command("previous track") } }
    func seek(_ s: Double) {
        news()
        setPosition(s)
        if viaSystem { SystemNowPlaying.shared.seek(s); return }
        command("set player position to \(Int(s))")
    }
    func toggleFavorite() {
        guard player == .music else { return }
        favorite.toggle()
        command("set favorited of current track to \(favorite)")
    }
    func openPlayer() {
        guard let id = external ?? player?.rawValue, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: .init())
    }

    /// The colour a cover is remembered by: its most common vivid one, or the plain average when there is hardly any colour.
    /// Averaging everything turns a red and green cover brown.
    static func averageColor(_ image: NSImage) -> Color {
        // A small copy first: scaling straight to one pixel would skip most of the picture.
        let n = 24
        var small = [UInt8](repeating: 0, count: n * n * 4)
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil), let space = CGColorSpace(name: CGColorSpace.sRGB),
              small.withUnsafeMutableBytes({ b -> Bool in
                  guard let c = CGContext(data: b.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
                  c.interpolationQuality = .medium
                  c.draw(cg, in: CGRect(x: 0, y: 0, width: n, height: n))
                  return true
              }) else { return .gray }
        struct Sum { var r = 0.0, g = 0.0, b = 0.0, weight = 0.0 }
        var all = Sum(), hues = [Sum](repeating: Sum(), count: 12)
        for i in stride(from: 0, to: small.count, by: 4) {
            // The channels are already multiplied by alpha, so the clear corners of an app icon do not darken the result.
            let r = Double(small[i]) / 255, g = Double(small[i + 1]) / 255, b = Double(small[i + 2]) / 255, alpha = Double(small[i + 3]) / 255
            func add(_ s: inout Sum, _ w: Double) { s.r += r * w; s.g += g * w; s.b += b * w; s.weight += alpha * w }
            add(&all, 1)
            let top = max(r, g, b), spread = top - min(r, g, b)
            guard spread > 0.12 else { continue }
            let h = top == r ? (g - b) / spread : top == g ? 2 + (b - r) / spread : 4 + (r - g) / spread
            // Halves of a sixth of the circle; the first one is centred on red.
            add(&hues[Int(((h + 6.25) * 2).rounded(.down)) % 12], spread)
        }
        guard all.weight > 0 else { return .gray }
        // Neighbours count too, so that a colour on the border of two groups is not split in half.
        let best = hues.indices.max { a, b in near(a) < near(b) }!
        func near(_ i: Int) -> Double { hues[i].weight + (hues[(i + 1) % 12].weight + hues[(i + 11) % 12].weight) / 4 }
        let s = near(best) > all.weight * 0.03 && hues[best].weight > 0 ? hues[best] : all
        let c = NSColor(srgbRed: min(1, s.r / s.weight), green: min(1, s.g / s.weight), blue: min(1, s.b / s.weight), alpha: 1)
        // Lift dark covers so the tint stays visible on black.
        return Color(hue: c.hueComponent, saturation: min(c.saturationComponent * 1.3, 0.85), brightness: max(c.brightnessComponent, 0.65))
    }

    func loadDemo() {
        player = .spotify
        track = Track(title: "Midnight Harbor", artist: "The Demo Band", album: "Notch Sessions", duration: 214, id: "demo")
        basePosition = 83
        playing = false
        tint = Color(hex: "#7C6CF2")
    }
}

struct LyricLine: Identifiable, Equatable { let id: Int; let time: Double; let text: String }

/// Lyrics from LRCLIB, a free community database. Only requested while something is about to show them.
@MainActor final class LyricsService: ObservableObject {
    static let shared = LyricsService()
    @Published var lines: [LyricLine] = []
    @Published var synced = false
    @Published var loading = false
    private var loadedFor = ""
    private var task: Task<Void, Never>?

    struct Found { var lines: [LyricLine] = [], synced = false }
    /// What was found since Karb started, so that locking the Mac again does not ask again. Without lines there are none.
    private var known: [String: Found] = [:]
    /// Nil when the database did not answer and may do so later.
    var ask: (Track) async -> Found? = { await LyricsService.find($0) }
    var waits: [Double] = [0, 6, 30]

    private var wanted: Bool { Prefs.shared.d.showLyrics || LockScreenMusic.shared.wantsLyrics }

    func trackChanged(_ t: Track) {
        task?.cancel()
        lines = []
        synced = false
        loading = false
        loadedFor = ""
        load(t)
    }

    func load(_ t: Track) {
        let key = [t.title, t.artist, t.album].joined(separator: "\n")
        guard wanted, loadedFor != key, !Demo.active else { return }
        loadedFor = key
        if let f = known[key] { show(f); return }
        loading = true
        task?.cancel()
        task = Task {
            for w in waits {
                if w > 0 { try? await Task.sleep(for: .seconds(w)) }
                guard !Task.isCancelled else { return }
                guard wanted else { break }
                let f = await ask(t)
                guard !Task.isCancelled else { return }
                if let f {
                    if known.count > 50 { known = [:] }
                    known[key] = f
                    show(f)
                    return
                }
            }
            loadedFor = ""
            loading = false
        }
    }

    private func show(_ f: Found) { lines = f.lines; synced = f.synced; loading = false }

    private static func find(_ t: Track) async -> Found? {
        let c = URLSessionConfiguration.ephemeral
        c.httpAdditionalHeaders = ["User-Agent": "Karb"]
        c.timeoutIntervalForRequest = 15
        let s = URLSession(configuration: c)
        defer { s.finishTasksAndInvalidate() }
        func get(_ path: String, _ q: [(String, String)]) async -> (code: Int, json: Any?) {
            var u = URLComponents(string: "https://lrclib.net/api/" + path)!
            u.queryItems = q.map { URLQueryItem(name: $0.0, value: $0.1) }
            guard let url = u.url, let (d, r) = try? await s.data(from: url) else { return (0, nil) }
            return ((r as? HTTPURLResponse)?.statusCode ?? 0, try? JSONSerialization.jsonObject(with: d))
        }
        let exact = await get("get", [("track_name", t.title), ("artist_name", t.artist), ("album_name", t.album), ("duration", String(Int(t.duration.rounded())))])
        let own = exact.code == 200 ? exact.json as? [String: Any] : nil, first = own.flatMap { found($0) }
        guard exact.code == 200 || exact.code == 404 else { return nil }
        // The same song is often there under a shorter title or another album. Even with an exact answer the others are needed to tell whether it is right.
        let more = await get("search", [("track_name", plainTitle(t.title)), ("artist_name", t.artist)])
        guard more.code == 200 else { return first }
        var all = more.json as? [[String: Any]] ?? []
        if let b = best(all, for: t, own: own) { return b }
        // The database hands out twenty entries at most, and for a popular song the right one may not be among them.
        if !t.album.isEmpty, let more = await get("search", [("track_name", plainTitle(t.title)), ("album_name", t.album)]).json as? [[String: Any]] {
            all += more.filter { sameArtist($0["artistName"] as? String ?? "", t.artist) }
        }
        return best(all, for: t) ?? alike(all, for: t) ?? loose(all, for: t) ?? first ?? plain(all, for: t) ?? Found()
    }

    /// Whole words count, because short names like "T.I." are part of many others.
    static func sameArtist(_ a: String, _ b: String) -> Bool {
        func words(_ s: String) -> [String] {
            s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).split(separator: " ").map { $0.filter { $0.isLetter || $0.isNumber } }.filter { !$0.isEmpty }
        }
        let a = words(a), b = words(b), short = a.count < b.count ? a : b, long = a.count < b.count ? b : a
        return !short.isEmpty && (0...(long.count - short.count)).contains { Array(long[$0..<$0 + short.count]) == short }
    }

    private static func found(_ j: [String: Any]) -> Found? {
        if let s = j["syncedLyrics"] as? String, case let l = parse(s), !l.isEmpty { return Found(lines: l, synced: true) }
        guard let p = j["plainLyrics"] as? String, !p.isEmpty else { return nil }
        return Found(lines: p.components(separatedBy: "\n").enumerated().map { LyricLine(id: $0.offset, time: 0, text: $0.element) })
    }

    /// Only a recording of the same length: in another version the lines would come at the wrong time. `own` is what the database itself
    /// takes for this song. Anybody can add words there, and some are seconds late from the first line to the last. So another entry of this
    /// length is used when it is the same words moved by a steady time, and more of the others agree with it.
    static func best(_ all: [[String: Any]], for t: Track, own: [String: Any]? = nil) -> Found? {
        guard t.duration > 0 else { return nil }
        let id = own?["id"] as? Int
        let entries = (own.map { [$0] } ?? []) + near(all, t).map(\.entry).filter { id == nil || $0["id"] as? Int != id }
        let versions: [(lines: [LyricLine], off: Double)] = entries.compactMap { e in
            guard let f = found(e), f.synced else { return nil }
            return (f.lines, abs(((e["duration"] as? NSNumber)?.doubleValue ?? 0) - t.duration))
        }
        // Lengths are rounded in many places, but a whole second means another file. Among equals the order stays: the database's own answer, then the nearest.
        let close = versions.indices.filter { versions[$0].off <= 2.5 }.sorted { (versions[$0].off < 1 ? 0 : 1, $0) < (versions[$1].off < 1 ? 0 : 1, $1) }
        guard var pick = close.first else { return nil }
        func agree(_ i: Int) -> Int { versions.filter { sameTimes(versions[i].lines, $0.lines) }.count }
        for i in close.dropFirst() where moved(versions[pick].lines, versions[i].lines) && agree(i) > agree(pick) { pick = i }
        return Found(lines: versions[pick].lines, synced: true)
    }
    /// The same recording with all the times a few seconds off, and not one with a part cut out.
    static func moved(_ a: [LyricLine], _ b: [LyricLine]) -> Bool {
        let d = shifts(a, b).sorted()
        guard d.count >= 8 else { return false }
        let middle = d[d.count / 2]
        return abs(middle) > 1 && d.filter { abs($0 - middle) <= 1.5 }.count * 10 >= d.count * 8
    }
    /// Versions of a song often differ only in how long they fade out. When two of clearly different lengths have their lines at the
    /// same times, the rest of the song is the same, so the times fit a version of about that length too.
    static func alike(_ all: [[String: Any]], for t: Track) -> Found? {
        let l = timed(all, t)
        guard let own = l.first, abs(own.length - t.duration) <= 10, l.contains(where: { abs($0.length - own.length) >= 10 && sameTimes($0.lines, own.lines) }) else { return nil }
        return Found(lines: own.lines, synced: true)
    }
    /// Mostly only the ending differs, so the times of another version fit when all of its lines are sung before this one is over: in 13 of 17
    /// well-known songs they were right to the line. Otherwise something is cut out of the song, and they only tell about where it is.
    static func loose(_ all: [[String: Any]], for t: Track) -> Found? {
        let near = timed(all, t).filter { abs($0.length - t.duration) <= 45 }
        // An empty line at the end only marks where the music stops.
        if let l = near.first(where: { $0.lines.last { !$0.text.isEmpty }.map { $0.time < t.duration } ?? false }) { return Found(lines: l.lines, synced: true) }
        return near.first.map { Found(lines: $0.lines) }
    }
    /// Words with times, the most similar length first. Entries whose words go on after the end of the song were copied from another version.
    private static func timed(_ all: [[String: Any]], _ t: Track) -> [(lines: [LyricLine], length: Double)] {
        guard t.duration > 0 else { return [] }
        return near(all, t).compactMap { j in
            guard let f = found(j.entry), f.synced, let d = (j.entry["duration"] as? NSNumber)?.doubleValue, let last = f.lines.last?.time, last <= d else { return nil }
            return (f.lines, d)
        }
    }
    private static func words(_ l: [LyricLine]) -> [(time: Double, text: String)] {
        l.map { ($0.time, $0.text.lowercased().filter { $0.isLetter || $0.isNumber }) }.filter { !$0.1.isEmpty }
    }
    /// How much later every line that both have comes in the second one.
    private static func shifts(_ a: [LyricLine], _ b: [LyricLine]) -> [Double] {
        let a = words(a), b = words(b)
        var from = 0, d: [Double] = []
        for l in a {
            guard let i = b[from...].prefix(12).firstIndex(where: { $0.text == l.text }) else { continue }
            d.append(b[i].time - l.time); from = i + 1
        }
        return d
    }
    static func sameTimes(_ a: [LyricLine], _ b: [LyricLine]) -> Bool {
        let d = shifts(a, b), n = min(words(a).count, words(b).count)
        return d.count >= 8 && d.count * 2 >= n && d.filter { abs($0) <= 1 }.count * 10 >= d.count * 9
    }
    /// Words without times are the same in every version of a song.
    static func plain(_ all: [[String: Any]], for t: Track) -> Found? {
        near(all, t).lazy.compactMap { j in found(j.entry.filter { $0.key != "syncedLyrics" }) }.first
    }
    /// Entries for this song, those with the most similar length first.
    private static func near(_ all: [[String: Any]], _ t: Track) -> [(entry: [String: Any], off: Double)] {
        func plain(_ s: String) -> String { plainTitle(s).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).filter { $0.isLetter || $0.isNumber } }
        let title = plain(t.title)
        return all.filter { j in (j["trackName"] as? String).map { let n = plain($0); return n == title || n.contains(title) || (!n.isEmpty && title.contains(n)) } ?? true }
            .map { ($0, abs((($0["duration"] as? NSNumber)?.doubleValue ?? 0) - t.duration)) }.sorted { $0.off < $1.off }
    }

    /// Spotify adds things like " - Remastered 2011" and "(feat. Someone)", which the database rarely has.
    static func plainTitle(_ s: String) -> String {
        let short = s.replacingOccurrences(of: #"\s+-\s+[^-]*\b(remaster(ed)?|version|edit|mix|mono|stereo)\b.*$"#, with: "", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: #"\s*[(\[](feat\.?|ft\.?|with)\s[^)\]]*[)\]]"#, with: "", options: [.regularExpression, .caseInsensitive])
        return short.isEmpty ? s : short
    }

    static func parse(_ lrc: String) -> [LyricLine] {
        var out: [(Double, String)] = []
        for raw in lrc.components(separatedBy: "\n") {
            guard raw.hasPrefix("["), let end = raw.firstIndex(of: "]") else { continue }
            let stamp = raw[raw.index(after: raw.startIndex)..<end].split(separator: ":")
            guard stamp.count == 2, let m = Double(stamp[0]), let s = Double(stamp[1]) else { continue }
            out.append((m * 60 + s, raw[raw.index(after: end)...].trimmingCharacters(in: .whitespaces)))
        }
        return out.sorted { $0.0 < $1.0 }.enumerated().map { LyricLine(id: $0.offset, time: $0.element.0, text: $0.element.1) }
    }

    func index(at time: Double) -> Int? { synced ? Self.index(lines, time) : nil }
    /// About which line it is: by the times of another version, or evenly when nobody wrote down any.
    static func about(_ l: [LyricLine], _ time: Double, _ duration: Double) -> Int? { (l.last?.time ?? 0) > 0 ? index(l, time) : guess(l.count, time, duration) }
    /// Songs mostly start and end without words.
    static func guess(_ lines: Int, _ time: Double, _ duration: Double) -> Int? {
        lines > 0 && duration > 0 ? min(max(Int((time / duration - 0.05) / 0.9 * Double(lines)), 0), lines - 1) : nil
    }
    static func index(_ l: [LyricLine], _ time: Double) -> Int? { l.lastIndex { $0.time <= time + 0.2 } }
    /// The places in the song at which `index` or `about` goes on to each line.
    static func begins(_ l: [LyricLine], timed: Bool, _ duration: Double) -> [Double] {
        if timed || (l.last?.time ?? 0) > 0 { return l.map { $0.time - 0.2 } }
        return l.indices.map { (Double($0) / Double(l.count) * 0.9 + 0.05) * duration }
    }
}

/// Finds covers without any permission. Each request goes only to the company whose player is in use:
/// Spotify gets the track's id, Apple gets the title and artist.
enum CoverLookup {
    static func request(_ p: Player, _ t: Track) -> URL? {
        var c: URLComponents
        if p == .spotify {
            guard t.id.hasPrefix("spotify:track:") else { return nil }
            c = URLComponents(string: "https://open.spotify.com/oembed")!
            c.queryItems = [.init(name: "url", value: t.id)]
        } else {
            c = URLComponents(string: "https://itunes.apple.com/search")!
            c.queryItems = [.init(name: "term", value: "\(t.title) \(t.artist)"), .init(name: "entity", value: "song"), .init(name: "limit", value: "10"),
                            .init(name: "country", value: Locale.current.region?.identifier ?? "US")]
        }
        return c.url
    }

    static func cover(_ p: Player, _ t: Track, in d: Data) -> URL? {
        guard let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return nil }
        var s: String?
        if p == .spotify { s = j["thumbnail_url"] as? String } else {
            func norm(_ v: Any?) -> String { (v as? String ?? "").folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }
            let hits = (j["results"] as? [[String: Any]] ?? []).filter { norm($0["trackName"]) == norm(t.title) && norm($0["artistName"]) == norm(t.artist) }
            let best = hits.first { norm($0["collectionName"]) == norm(t.album) } ?? hits.first
            s = (best?["artworkUrl100"] as? String)?.replacingOccurrences(of: "100x100", with: "300x300")
        }
        guard let u = s.flatMap(URL.init), u.scheme == "https" else { return nil }
        return u
    }

    static func image(_ p: Player, _ t: Track) async -> NSImage? {
        guard let u = request(p, t), let (d, _) = try? await URLSession.shared.data(from: u), let c = cover(p, t, in: d),
              let (i, _) = try? await URLSession.shared.data(from: c) else { return nil }
        return NSImage(data: i)
    }
}

/// Spotify tells the id of a track only when it starts, pauses or resumes. Remembering the latest ones means a
/// song that was already playing when Karb started still gets its cover.
enum KnownTracks {
    private static let key = "spotifyTracks"
    static func remember(_ t: Track, in d: UserDefaults = .standard) {
        guard t.id.hasPrefix("spotify:track:") else { return }
        var l = (d.array(forKey: key) as? [[String]] ?? []).filter { $0.count == 3 && $0[0] != t.id }
        l.insert([t.id, t.title, t.artist], at: 0)
        d.set(Array(l.prefix(20)), forKey: key)
    }
    static func id(_ title: String, _ artist: String, in d: UserDefaults = .standard) -> String? {
        (d.array(forKey: key) as? [[String]] ?? []).first { $0.count == 3 && $0[1] == title && $0[2] == artist }?[0]
    }
}
