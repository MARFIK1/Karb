import Foundation

/// Tells YouTube Music from everything else that plays in a browser. What macOS reports looks the same for a song, a
/// film or a live stream, so the browser is asked for its music.youtube.com tabs. Of other tabs it only tells how many
/// have the title that is playing.
enum YouTubeMusic {
    enum Answer { case yes, no, notAllowed }
    struct Tabs: Equatable { var music: [(url: String, title: String)]; var others: Int
        static func == (a: Tabs, b: Tabs) -> Bool { a.others == b.others && a.music.elementsEqual(b.music) { $0 == $1 } }
    }
    struct Video { var title: String; var author: String }

    /// Browsers that can be asked, and how they call a tab's title. Firefox cannot.
    private static let browsers = ["com.apple.Safari": "name", "com.google.Chrome": "title", "com.brave.Browser": "title", "com.microsoft.edgemac": "title",
                                   "com.vivaldi.Vivaldi": "title", "com.operasoftware.Opera": "title", "company.thebrowser.Browser": "title", "org.chromium.Chromium": "title"]
    static func canAsk(_ bundle: String) -> Bool { browsers[bundle] != nil }

    /// The title comes from a web page, so it is passed as an argument and never becomes part of the script.
    static func script(_ bundle: String) -> String? {
        browsers[bundle].map { """
        on run argv
          set out to ""
          set others to 0
          with timeout of 60 seconds
            tell application id "\(bundle)"
              repeat with w in windows
                repeat with t in (tabs of w whose URL starts with "https://music.youtube.com/")
                  set out to out & (URL of t) & linefeed & (\($0) of t) & linefeed
                end repeat
                set others to others + (count of (tabs of w whose \($0) contains (item 1 of argv) and URL does not start with "https://music.youtube.com/"))
              end repeat
            end tell
          end timeout
          return (others as text) & linefeed & out
        end run
        """ }
    }

    static func parse(_ out: String) -> Tabs {
        let l = out.components(separatedBy: "\n")
        return Tabs(music: stride(from: 1, to: l.count - 1, by: 2).filter { l[$0].hasPrefix("https://") }.map { (l[$0], l[$0 + 1]) }, others: Int(l[0]) ?? 1)
    }

    static func video(_ url: String) -> String? {
        URLComponents(string: url)?.queryItems?.first { $0.name == "v" }?.value.flatMap { $0.range(of: "^[A-Za-z0-9_-]{6,20}$", options: .regularExpression) != nil ? $0 : nil }
    }

    private static func tidy(_ s: String) -> String {
        s.split(whereSeparator: \.isWhitespace).joined(separator: " ").folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    /// `trusted` means the song before this one came from YouTube Music.
    static func plays(_ title: String, _ artist: String, in tabs: Tabs, trusted: Bool, look: (String) async -> Video?) async -> Bool {
        let t = tidy(title)
        guard !t.isEmpty else { return false }
        // Some songs are named in the tab, which is then called "Song | YouTube Music".
        if tabs.music.contains(where: { tidy($0.title) == tidy("\(t) | YouTube Music") }) { return true }
        // For others the address tells which song it is. During ads the two differ.
        var unknown = false
        for tab in tabs.music {
            guard let id = video(tab.url) else { unknown = unknown || trusted; continue }
            guard let v = await look(id) else { unknown = true; continue }
            if tidy(v.title).contains(t) || (!artist.isEmpty && tidy(v.author) == tidy(artist)) { return true }
        }
        // The address says nothing while the user looks around in YouTube Music. Then the song counts unless another tab has its title.
        return unknown && tabs.others == 0
    }

    /// The first call shows the macOS automation prompt, so it only runs once the user has turned this on.
    static func check(_ r: NowPlayingReport, trusted: Bool) async -> Answer {
        guard let s = script(r.bundle) else { return .no }
        // Pages often shorten the title in their tab.
        let start = String(r.title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(20))
        let o = await Shell.run("/usr/bin/osascript", ["-e", s, "--", start])
        guard o.ok else { return o.err.contains("-1743") ? .notAllowed : .no }
        return await plays(r.title, r.artist, in: parse(o.out), trusted: trusted, look: look) ? .yes : .no
    }

    @MainActor private static var known: [String: Video] = [:]
    /// YouTube's public preview gives the title of a video without an account or a key.
    @MainActor private static func look(_ id: String) async -> Video? {
        if let v = known[id] { return v }
        var c = URLComponents(string: "https://www.youtube.com/oembed")!
        c.queryItems = [.init(name: "format", value: "json"), .init(name: "url", value: "https://www.youtube.com/watch?v=\(id)")]
        guard let u = c.url, let (d, _) = try? await URLSession.shared.data(for: URLRequest(url: u, timeoutInterval: 8)), let v = parseVideo(d) else { return nil }
        if known.count > 100 { known.removeAll() }
        known[id] = v
        return v
    }
    static func parseVideo(_ d: Data) -> Video? {
        guard let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let t = j["title"] as? String else { return nil }
        return Video(title: t, author: j["author_name"] as? String ?? "")
    }
}
