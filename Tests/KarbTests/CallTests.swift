import AppKit
import SwiftUI
import Testing
@testable import Karb

private let meet = "https://meet.google.com/abc-defg-hij"
private func event(_ start: Date, _ title: String = "Call", link: String? = meet, minutes: Double = 30, allDay: Bool = false, off: Bool = false) -> EventItem {
    EventItem(id: title + "\(start)", title: title, start: start, end: start.addingTimeInterval(minutes * 60), allDay: allDay, color: .blue, calendar: "Test", location: "", notes: "", url: link.flatMap { URL(string: $0) }, off: off)
}

@Test func theWayIntoACallIsFound() {
    func found(_ texts: String..., url: String? = nil) -> String? { CallLink.find(url.flatMap { URL(string: $0) }, in: texts)?.absoluteString }
    #expect(found("Room 4", "Bring the numbers. https://example.com/plan") == nil)
    #expect(found("", "Join with Google Meet: https://meet.google.com/abc-defg-hij\nOr dial: +1 555 0100\nhttps://support.google.com/a/users/answer/9282720") == meet)
    // Help pages, phone numbers and settings of the same service lead nowhere.
    #expect(found("", "New to Zoom? https://zoom.us/pricing\nhttps://us02web.zoom.us/u/kd1\nJoin: https://us02web.zoom.us/j/8123456789?pwd=aBc.1") == "https://us02web.zoom.us/j/8123456789?pwd=aBc.1")
    #expect(found("", "https://teams.microsoft.com/meetingOptions/?x=1 https://teams.microsoft.com/l/meetup-join/19%3ameeting_x%40thread.v2/0?context=%7b%7d")?.hasPrefix("https://teams.microsoft.com/l/meetup-join/") == true)
    #expect(found("https://teams.live.com/meet/9312345?p=x") != nil && found("https://acme.webex.com/acme/j.php?MTID=m1") != nil && found("https://acme.webex.com/meet/ada") != nil)
    #expect(found("https://whereby.com/our-room") != nil && found("https://facetime.apple.com/join#v=1&p=x&k=y") == "https://facetime.apple.com/join#v=1&p=x&k=y")
    #expect(found("https://meet.google.com") == nil && found("https://www.webex.com") == nil)
    // The address of the event itself goes first.
    #expect(found("https://whereby.com/other", url: meet) == meet && found("https://whereby.com/room", url: "https://example.com/event/1") == "https://whereby.com/room")
    // Company mail and Google wrap links into their own.
    #expect(found("", "https://eur01.safelinks.protection.outlook.com/?url=https%3A%2F%2Fus02web.zoom.us%2Fj%2F812%3Fpwd%3Dx&data=05") == "https://us02web.zoom.us/j/812?pwd=x")
    #expect(found("", "https://www.google.com/url?q=https%3A%2F%2Fmeet.google.com%2Fabc-defg-hij&sa=D") == meet)
    // Nobody gets in with a name that only looks alike, nor without encryption.
    for bad in ["https://meet.google.com.example.com/abc", "https://notzoom.us/j/1", "http://zoom.us/j/1", "https://example.com/?u=https://zoom.us/j/1", "https://www.google.com/url?q=https%3A%2F%2Fexample.com%2Fj%2F1"] { #expect(found(bad) == nil, "\(bad)") }
}

@Test func aCallOpensInTheAppOfItsService() {
    func app(_ s: String) -> String? { CallLink.app(URL(string: s)!)?.absoluteString }
    #expect(app("https://us02web.zoom.us/j/8123456789?pwd=aBc.1#success") == "zoommtg://us02web.zoom.us/join?action=join&confno=8123456789&pwd=aBc.1")
    #expect(app("https://zoom.us/j/8123456789") == "zoommtg://zoom.us/join?action=join&confno=8123456789")
    // A personal name has no number, so the browser has to find it.
    #expect(app("https://zoom.us/my/ada") == nil && app("https://zoom.us/j/12ab") == nil)
    #expect(app("https://teams.microsoft.com/l/meetup-join/19%3ameeting_x%40thread.v2/0?context=%7b%7d") == "msteams://teams.microsoft.com/l/meetup-join/19%3ameeting_x%40thread.v2/0?context=%7b%7d")
    #expect(app(meet) == nil && app("https://example.com/j/1") == nil)
}

/// The calendar of this Mac is never read here, and nothing is opened.
extension NotchBehaviour {
    private func with(_ list: [EventItem], _ body: (Calls, @escaping () -> [URL]) async throws -> Void) async rethrows {
        let c = Calls.shared, p = Prefs.shared, prefs = p.d, m = MediaService.shared, old = (m.track, m.playing), ways = (c.events, c.open, c.held, c.waits)
        p.d = PrefsData(); m.track = nil; m.playing = false
        Countdown.shared.off(); Power.shared.hide(); LiveCenter.shared.demo(nil)
        var opened: [URL] = []
        c.demo(nil); c.events = { list }; c.open = { opened.append($0) }; c.held = { false }
        defer { c.demo(nil); (c.events, c.open, c.held, c.waits) = ways; (m.track, m.playing) = old; p.d = prefs; LiveCenter.shared.demo(nil) }
        try await body(c) { opened }
    }

    @Test func joinComesTwoMinutesBeforeACallAndStaysFiveAfterItsStart() async {
        let t = Date.now.addingTimeInterval(3600), e = event(t, "Weekly")
        await with([e, event(t, "Declined", off: true), event(t, "Lunch", link: nil), event(t, "Holiday", allDay: true)]) { c, _ in
            let live = LiveCenter.shared
            c.look(t.addingTimeInterval(-121)); #expect(c.call == nil && live.current == nil)
            c.look(t.addingTimeInterval(-120)); #expect(c.call == e && c.large && live.current?.kind == .call)
            c.seen(); c.look(t.addingTimeInterval(-60)); #expect(c.call == e && !c.large && live.current?.kind == .call)
            // It says so once more when it begins, and only then.
            c.look(t); #expect(c.large)
            c.seen(); c.look(t.addingTimeInterval(200)); #expect(c.call == e && !c.large)
            c.look(t.addingTimeInterval(299)); #expect(c.waiting)
            c.look(t.addingTimeInterval(300)); #expect(c.call == nil && live.current == nil)
            // The Mac woke up in the middle of it.
            c.demo(nil); c.look(t.addingTimeInterval(180)); #expect(c.call == e && c.large)
            Prefs.shared.d.liveCalls = false; c.look(t.addingTimeInterval(181)); #expect(c.call == nil)
        }
        let words: [(Double, String)] = [(-119, "In 2 min"), (-61, "In 2 min"), (-60, "In 1 min"), (-1, "In 1 min"), (0, "Now"), (59, "Now"), (60, "1 min ago"), (299, "4 min ago")]
        for (at, word) in words { #expect(Calls.time(e, at: t.addingTimeInterval(at)) == word) }
        #expect(Calls.detail(e, at: t) == "Now · Google Meet" && Calls.title(event(t, "")) == "Google Meet")
        // Nobody waits in a short call that is over.
        #expect(Calls.over(event(t, minutes: 2)) == t.addingTimeInterval(120) && Calls.over(event(t, minutes: 0)) == t.addingTimeInterval(60))
    }

    @Test func whatIsJoinedOrNotWantedDoesNotComeBack() async throws {
        let t = Date.now.addingTimeInterval(100), first = event(t, "First"), copy = event(t, "Copy in another calendar"), second = event(t, "Second", link: "https://zoom.us/j/1"), later = event(t.addingTimeInterval(240), "Later")
        try await with([first, copy, second, later]) { c, opened in
            c.waits = (10, 0.05)
            c.look(); #expect(c.call == first)
            c.join(); #expect(c.opening && c.large && !c.waiting && opened() == [URL(string: meet)!])
            // A second click does nothing.
            c.join(); c.dismiss(); #expect(opened().count == 1 && c.opening)
            for _ in 0..<100 where c.opening { try await Task.sleep(for: .milliseconds(20)) }
            // The one at the same time is next, and the same call from another calendar is not.
            #expect(c.call == second && c.waiting)
            c.dismiss(); #expect(c.call == nil && opened().count == 1)
            // Nothing says that the call starts in two minutes either.
            let list = [first, copy, second]; #expect(list.allSatisfy { c.done.contains(Calls.key($0)) })
            c.look(t.addingTimeInterval(130)); #expect(c.call == later)
            // From the calendar a little early: no reminder. Much earlier it was only a look.
            c.demo(nil); c.join(later, later.start.addingTimeInterval(-600)); #expect(c.done.count == 1 && opened().count == 2)
            c.demo(nil); c.join(later, later.start.addingTimeInterval(-7200)); #expect(c.done.isEmpty && opened().count == 3)
        }
    }

    @Test func itBecomesSmallByItselfButNotUnderThePointer() async throws {
        try await with([event(.now.addingTimeInterval(110))]) { c, _ in
            var on = true
            c.waits = (0.1, 0.05); c.held = { on }
            c.look(); #expect(c.large)
            try await Task.sleep(for: .milliseconds(600)); #expect(c.large)
            on = false
            for _ in 0..<100 where c.large { try await Task.sleep(for: .milliseconds(20)) }
            #expect(!c.large && c.waiting)
        }
    }

    @Test func theClockWakesUpWhenItMatters() async throws {
        try await with([event(.now.addingTimeInterval(Calls.before + 0.3))]) { c, _ in
            c.look(); #expect(c.call == nil)
            for _ in 0..<100 where c.call == nil { try await Task.sleep(for: .milliseconds(20)) }
            #expect(c.large)
        }
        let start = Date.now
        func seen(_ first: Double, _ n: Int) -> [Double] {
            let all: [Date] = Array(CallClock(start: start).entries(from: start.addingTimeInterval(first), mode: .normal).prefix(n))
            return all.map { (d: Date) -> Double in (d.timeIntervalSince(start) * 10).rounded() / 10 }
        }
        #expect(seen(-2.5, 5) == [-2.5, -2, -1, 0, 60] && seen(75, 3) == [75, 120, 180])
        #expect(Array(CallClock(start: start, on: false).entries(from: start, mode: .normal).prefix(3)).count == 1)
    }

    @Test func theButtonStandsWhereTheMusicBarsAre() async {
        await with([event(.now.addingTimeInterval(110))]) { c, _ in
            let live = LiveCenter.shared, m = MediaService.shared, p = Prefs.shared, vm = NotchVM(screen: NSScreen.screens[0])
            m.track = Track(title: "Song", artist: "Band", album: "", duration: 200, id: "x"); m.playing = true
            c.look(); #expect(live.current?.kind == .call && vm.size.height == vm.notch.height + NotchVM.largeSize.height)
            c.seen(); #expect(live.current?.kind == .media && live.joinsMusic && vm.barsWidth == JoinButton.width(small: true))
            // A timer gives way, but only in the closed island.
            Countdown.shared.start(600); #expect(vm.barsWidth == JoinButton.width(small: true) && vm.noticeHeight > 0); Countdown.shared.off()
            // Somebody took the bars away, so the button gets a place of its own.
            p.d.musicIsland = IslandLayout(left: [.cover], right: [.title]); #expect(live.current?.kind == .call && !live.joinsMusic && vm.barsWidth == nil)
            c.dismiss(); #expect(live.current?.kind == .media && !live.joinsMusic)
        }
        // On a small screen something else goes first.
        let layout = IslandLayout(left: [.cover], right: [.previous, .playPause, .bars])
        func kept(_ screen: CGFloat, _ bars: CGFloat?) -> [IslandItem] { IslandFit(layout, notch: CGSize(width: 180, height: 32), screen: screen, bars: bars).items[.right]?.map { $0.item } ?? [] }
        #expect(kept(1000, 60) == [.previous, .bars] && kept(700, 60) == [.bars] && kept(1440, 60) == layout.right && kept(700, nil) == [.previous, .playPause])
    }

    /// On the real island: the pointer on the button does not open the notch, but beside it does.
    @Test(.enabled(if: !NSScreen.screens.isEmpty)) func theIslandWaitsUnderTheButton() async throws {
        _ = NSApplication.shared
        try await with([event(.now.addingTimeInterval(110), "Weekly")]) { c, opened in
            Prefs.shared.d.hoverDelay = 0.05
            c.waits = (10, 0.3)
            let n = NotchController(screen: NSScreen.screens[0]), vm = n.vm, f = n.panel.frame
            var p = NSPoint(x: f.midX, y: f.minY)
            n.pointer = { p }
            n.panel.orderFrontRegardless()
            defer { n.destroy() }
            @MainActor func at(_ r: CGRect) -> NSPoint { NSPoint(x: f.minX + r.midX * vm.scale, y: f.maxY - r.midY * vm.scale) }
            @MainActor func rest(_ ms: Int = 300) async throws { n.mouseMoved(p); try await Task.sleep(for: .milliseconds(ms)); n.mouseMoved(p) }
            c.look()
            try await Task.sleep(for: .milliseconds(700))
            let large = try #require(vm.joins["large"])
            #expect(large.minY > vm.notch.height && vm.joins.count == 1)
            p = at(large); try await rest(); #expect(vm.mode == .closed && vm.hovering && n.onJoin(p) && !n.panel.ignoresMouseEvents)
            p.x = f.midX; try await rest(); #expect(vm.mode == .open && !n.onJoin(p) && c.waiting)
            // Closed again, it has been seen and is small.
            p = NSPoint(x: f.midX, y: f.minY); vm.close()
            try await Task.sleep(for: .milliseconds(700))
            let side = try #require(vm.joins["side"])
            #expect(!c.large && vm.joins.count == 1 && side.maxY < vm.notch.height + 4)
            p = at(side); try await rest(); #expect(vm.mode == .closed && vm.hovering)
            // After a click the notch does not open under the pointer until that has been elsewhere.
            c.join(); #expect(opened().count == 1); try await rest(200); #expect(vm.mode == .closed && c.opening)
            Prefs.shared.d.idleIsland = IslandLayout(left: [.clock], right: [.date, .battery])
            for _ in 0..<100 where c.opening { try await Task.sleep(for: .milliseconds(20)) }
            try await rest(); #expect(vm.mode == .closed)
            p = NSPoint(x: f.midX, y: f.minY); n.mouseMoved(p)
            p = NSPoint(x: f.midX, y: f.maxY - 4); try await rest(); #expect(vm.mode == .open)
            vm.close()
        }
    }
}
