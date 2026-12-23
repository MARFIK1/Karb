import AppKit
import Testing
@testable import Karb

@MainActor @Test func onlyVideoFromTheFullscreenAppCounts() {
    let paths: [pid_t: String] = [1: "/Applications/Brave Browser.app/Contents/MacOS/Brave Browser", 2: "/Applications/Brave Browser.app/Contents/Frameworks/Helper.app/Contents/MacOS/Helper",
                                  3: "/Applications/Safari.app/Contents/MacOS/Safari", 4: "/System/Library/Frameworks/WebKit.framework/Versions/A/XPCServices/com.apple.WebKit.GPU.xpc/Contents/MacOS/com.apple.WebKit.GPU", 5: "/usr/bin/caffeinate"]
    func awake(_ app: pid_t, _ h: Fullscreen.Holder...) -> Bool { Fullscreen.keepsDisplayAwake([app], h) { paths[$0] ?? "" } }
    let display = "PreventUserIdleDisplaySleep"
    #expect(awake(1, .init(pid: 1, type: "NoDisplaySleepAssertion")))
    #expect(awake(1, .init(pid: 2, type: display)))
    #expect(awake(3, .init(pid: 4, type: display)))
    #expect(awake(3, .init(pid: 9, behalf: 3, type: display)))
    // Music only keeps the Mac awake, not its display.
    #expect(!awake(1, .init(pid: 1, type: "PreventUserIdleSystemSleep")))
    // Something else keeps the display on.
    #expect(!awake(1, .init(pid: 5, type: display)))
    #expect(!awake(1, .init(pid: 4, type: display)))
}

@MainActor @Test func hideShortcutHasADefaultThatStaysCleared() {
    var d = PrefsData()
    HotKeys.offerHideKey(&d)
    #expect(d.hotkeys["hide"]?.label == "⌃⌥H")
    d.hotkeys["hide"] = nil
    HotKeys.offerHideKey(&d)
    #expect(d.hotkeys["hide"] == nil)
}

extension NotchBehaviour {
    @Test(.enabled(if: !NSScreen.screens.isEmpty)) func islandHidesForVideoAndOnRequest() async {
        _ = NSApplication.shared
        let m = NotchManager.shared
        var now: Fullscreen.State?
        Fullscreen.probe = { _ in now }
        defer { Fullscreen.probe = Fullscreen.state }
        m.rebuild()
        defer { now = nil; m.checkFullscreen(); m.notches.forEach { $0.destroy() } }
        let n = m.notches[0]
        #expect(!n.hidden)

        // A full-screen app without video, such as an editor with music playing: stays.
        now = .init(key: "a", video: false); m.checkFullscreen()
        #expect(!n.hidden)
        now?.video = true; m.checkFullscreen()
        #expect(n.hidden && n.panel.ignoresMouseEvents)
        for _ in 0..<250 where n.panel.isVisible { try? await Task.sleep(for: .milliseconds(20)) }
        #expect(!n.panel.isVisible)
        // Pausing the film does not bring it back, the shortcut does, and it stays.
        now?.video = false; m.checkFullscreen()
        #expect(n.hidden)
        m.toggleHidden(); now?.video = true; m.checkFullscreen()
        #expect(!n.hidden && n.panel.isVisible)
        m.toggleHidden()
        #expect(n.hidden)
        m.toggleHidden()
        now = nil; m.checkFullscreen()
        now = .init(key: "b", video: true); m.checkFullscreen()
        #expect(n.hidden)
        now = nil; m.checkFullscreen()
        #expect(!n.hidden)

        // Hidden by hand on the desktop: also through a rebuild, until asked back.
        m.toggleHidden(); m.rebuild()
        #expect(m.hidden && m.notches[0].hidden)
        m.toggleHidden()
        #expect(!m.hidden && !m.notches[0].hidden)
    }
}
