import Foundation

/// Tells YouTube Music from everything else that plays in a browser. What macOS reports looks the same for a song, a
/// film or a live stream, so the browser is asked for the titles of its music.youtube.com tabs, and of no others.
enum YouTubeMusic {
    enum Answer { case yes, no, notAllowed }

    /// Browsers that can be asked, and how they call a tab's title. Firefox cannot.
    private static let browsers = ["com.apple.Safari": "name", "com.google.Chrome": "title", "com.brave.Browser": "title", "com.microsoft.edgemac": "title",
                                   "com.vivaldi.Vivaldi": "title", "com.operasoftware.Opera": "title", "company.thebrowser.Browser": "title", "org.chromium.Chromium": "title"]
    static func canAsk(_ bundle: String) -> Bool { browsers[bundle] != nil }

    static func script(_ bundle: String) -> String? {
        browsers[bundle].map { """
        set out to ""
        with timeout of 60 seconds
          tell application id "\(bundle)"
            repeat with w in windows
              repeat with t in (tabs of w whose URL starts with "https://music.youtube.com/")
                set out to out & (\($0) of t) & linefeed
              end repeat
            end repeat
          end tell
        end timeout
        return out
        """ }
    }

    /// A tab that plays is called "Song | YouTube Music". During ads the song is missing.
    static func plays(_ title: String, tabs: String) -> Bool {
        // Tab titles never have two spaces in a row.
        func tidy(_ s: String) -> String { s.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
        let t = tidy(title)
        return !t.isEmpty && tabs.components(separatedBy: .newlines).contains { tidy($0) == "\(t) | YouTube Music" }
    }

    /// The first call shows the macOS automation prompt, so it only runs once the user has turned this on.
    static func check(_ bundle: String, _ title: String) async -> Answer {
        guard let s = script(bundle) else { return .no }
        let r = await Shell.appleScript(s)
        return r.ok ? (plays(title, tabs: r.out) ? .yes : .no) : r.err.contains("-1743") ? .notAllowed : .no
    }
}
