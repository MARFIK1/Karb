import AppKit
import Combine
import SwiftUI

/// Finds the way into a video call among the links of an event.
enum CallLink {
    enum Service: String, CaseIterable {
        case zoom, meet, teams, webex, whereby, facetime
        var name: String {
            switch self {
            case .zoom: "Zoom"
            case .meet: "Google Meet"
            case .teams: "Microsoft Teams"
            case .webex: "Webex"
            case .whereby: "Whereby"
            case .facetime: "FaceTime"
            }
        }
        fileprivate var hosts: [String] {
            switch self {
            case .zoom: ["zoom.us", "zoomgov.com"]
            case .meet: ["meet.google.com"]
            case .teams: ["teams.microsoft.com", "teams.live.com", "teams.cloud.microsoft"]
            case .webex: ["webex.com"]
            case .whereby: ["whereby.com"]
            case .facetime: ["facetime.apple.com"]
            }
        }
        /// Invitations also link to help pages, phone numbers and settings of the same service.
        fileprivate func leads(_ u: URL) -> Bool {
            let path = u.path.lowercased(), all = u.absoluteString.lowercased()
            switch self {
            case .zoom: return ["/j/", "/my/", "/s/", "/w/", "/wc/"].contains { path.hasPrefix($0) }
            case .teams: return all.contains("meetup-join") || path.hasPrefix("/meet/")
            case .webex: return ["/meet/", "/join/", "j.php", "/wbxmjs/"].contains { path.contains($0) }
            case .facetime: return path.hasPrefix("/join")
            case .meet, .whereby: return path.count > 1
            }
        }
    }

    static func service(_ u: URL) -> Service? {
        guard u.scheme?.lowercased() == "https", let h = u.host?.lowercased() else { return nil }
        return Service.allCases.first { s in s.hosts.contains { h == $0 || h.hasSuffix("." + $0) } && s.leads(u) }
    }

    /// Company mail and Google put their own address around links. Only what is inside counts.
    static func bare(_ u: URL) -> URL {
        guard let h = u.host?.lowercased() else { return u }
        let key: String
        if h.hasSuffix(".safelinks.protection.outlook.com") { key = "url" } else if h == "www.google.com" || h == "google.com", u.path == "/url" { key = "q" } else { return u }
        let inside = URLComponents(url: u, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == key }?.value
        return inside.flatMap { URL(string: $0) } ?? u
    }

    static func find(_ url: URL?, in texts: [String?]) -> URL? {
        if let url, service(bare(url)) != nil { return bare(url) }
        let text = texts.compactMap { $0 }.joined(separator: "\n")
        guard !text.isEmpty, let det = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return nil }
        for m in det.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            if let u = m.url.map({ bare($0) }), service(u) != nil { return u }
        }
        return nil
    }

    /// The same call for the app of the service, so that no empty page stays behind in the browser. Nil if only a browser can open it.
    static func app(_ u: URL) -> URL? {
        guard let s = service(u), var c = URLComponents(url: u, resolvingAgainstBaseURL: false) else { return nil }
        switch s {
        case .zoom:
            let parts = u.path.split(separator: "/")
            guard parts.count >= 2, parts[0] == "j", parts[1].allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
            c.scheme = "zoommtg"
            c.path = "/join"
            c.fragment = nil
            c.queryItems = [URLQueryItem(name: "action", value: "join"), URLQueryItem(name: "confno", value: String(parts[1]))] + (c.queryItems ?? [])
        case .teams: c.scheme = "msteams"
        default: return nil
        }
        return c.url
    }

    /// In the app of the service if there is one, and in the browser otherwise.
    @MainActor static func open(_ u: URL) {
        let ws = NSWorkspace.shared
        if let a = app(u), ws.urlForApplication(toOpen: a) != nil, ws.open(a) { return }
        guard let s = service(u), s == .facetime || s == .webex else { ws.open(u); return }
        let c = NSWorkspace.OpenConfiguration()
        c.requiresUniversalLinks = true
        ws.open(u, configuration: c) { _, e in if e != nil { DispatchQueue.main.async { _ = NSWorkspace.shared.open(u) } } }
    }
}

/// Which video call from the calendar is about to begin. Only one clock waits for the next moment that matters.
@MainActor final class Calls: ObservableObject {
    static let shared = Calls()

    /// All of it changes at once, so that the island never shows half of the next state.
    private struct Now: Equatable {
        var call: EventItem?, large = false, opening = false
    }
    @Published private var now = Now()
    /// From two minutes before the start until five minutes after it.
    var call: EventItem? { now.call }
    /// With its name, for a few seconds. Later only a small sign and the button stay.
    var large: Bool { now.large }
    /// Join was pressed, and the call is on its way.
    var opening: Bool { now.call != nil && now.opening }
    /// Also while the island closes over it, so that the button does not come back on the way out.
    var joined: Bool { now.opening }
    /// Something can be pressed.
    var waiting: Bool { now.call != nil && !now.opening }

    static let before = 120.0, after = 300.0
    /// Seconds: how long it stays large, and how long it says that the call opens. Shorter in tests.
    var waits = (large: 10.0, opening: 1.3)
    /// Joined, or not wanted. The same call can be in two calendars.
    private(set) var done: Set<String> = []
    private var clock: Timer?, expiry: Task<Void, Never>?
    private var bag: Set<AnyCancellable> = []

    /// The ways out of the class, replaced in tests.
    var events: () -> [EventItem] = { CalendarService.shared.events }
    var open: (URL) -> Void = { u in CallLink.open(u) }
    /// The pointer rests on the button, so nothing may move away from under it.
    var held: () -> Bool = { false }
    /// The island may lie over a window, so somebody has to look at the windows before it grows.
    var onNews: () -> Void = {}

    func start() {
        guard !Demo.active else { return }
        // They are published just before they change.
        CalendarService.shared.$events.receive(on: RunLoop.main).sink { [weak self] _ in self?.look() }.store(in: &bag)
        Prefs.shared.$d.map(\.liveCalls).removeDuplicates().receive(on: RunLoop.main).sink { [weak self] _ in self?.look() }.store(in: &bag)
        // Clocks stand still while the Mac sleeps.
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification).merge(with: NotificationCenter.default.publisher(for: .NSSystemClockDidChange))
            .receive(on: RunLoop.main).sink { [weak self] _ in self?.look() }.store(in: &bag)
    }

    static func key(_ e: EventItem) -> String { "\(e.url?.absoluteString ?? e.id) \(Int(e.start.timeIntervalSince1970))" }
    /// Nobody waits in a short call that is over.
    static func over(_ e: EventItem) -> Date { min(e.start.addingTimeInterval(after), max(e.end, e.start.addingTimeInterval(60))) }

    private func able(_ e: EventItem) -> Bool { e.url != nil && !e.allDay && !e.off && !done.contains(Self.key(e)) }
    /// The one that began last goes first: whoever is still in the one before it has joined already.
    func pick(_ date: Date) -> EventItem? {
        var best: EventItem?
        for e in events() where able(e) && e.start.addingTimeInterval(-Self.before) <= date && date < Self.over(e) {
            if best.map({ e.start > $0.start }) ?? true { best = e }
        }
        return best
    }

    private var looked = Date.distantPast
    func look(_ date: Date = .now) {
        defer { looked = date; wait(from: date) }
        guard !opening else { return }
        guard Prefs.shared.d.liveCalls, let e = pick(date) else { hide(); return }
        let same = call.map { Self.key($0) == Self.key(e) } ?? false
        // It says so once more when it begins.
        if !same || (looked < e.start && date >= e.start) { show(e) } else if call != e { now.call = e }
    }

    private func wait(from date: Date) {
        clock?.invalidate()
        clock = nil
        guard Prefs.shared.d.liveCalls else { return }
        let moments = events().filter(able).flatMap { [$0.start.addingTimeInterval(-Self.before), $0.start, Self.over($0)] }.filter { $0 > date }
        guard let next = moments.min() else { return }
        let t = Timer(timeInterval: max(0.05, next.timeIntervalSince(date) + 0.02), repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.look() } }
        // Also while a menu is open or something is dragged.
        RunLoop.main.add(t, forMode: .common)
        clock = t
    }

    private func show(_ e: EventItem) {
        withAnimation(.spring(response: 0.42, dampingFraction: 0.72)) { now = Now(call: e, large: true); onNews() }
        expiry?.cancel()
        expiry = Task { [weak self, waits] in
            try? await Task.sleep(for: .seconds(waits.large))
            while let self, !Task.isCancelled, self.held() { try? await Task.sleep(for: .milliseconds(300)) }
            if !Task.isCancelled { self?.shrink() }
        }
    }
    private func shrink() {
        expiry?.cancel()
        guard large, !opening else { return }
        withAnimation(.spring(response: 0.36, dampingFraction: 0.86)) { now.large = false }
    }
    private func hide() {
        expiry?.cancel()
        guard call != nil else { return }
        withAnimation(.spring(response: 0.36, dampingFraction: 0.86)) { now = Now() }
    }
    /// The open notch has shown all of it.
    func seen() { shrink() }

    // MARK: Buttons

    func join() {
        guard waiting, let e = call, let u = e.url else { return }
        done.insert(Self.key(e))
        expiry?.cancel()
        withAnimation(.spring(response: 0.42, dampingFraction: 0.72)) { now = Now(call: e, large: true, opening: true); onNews() }
        open(u)
        expiry = Task { [weak self, waits] in
            try? await Task.sleep(for: .seconds(waits.opening))
            guard let self, !Task.isCancelled else { return }
            withAnimation(.spring(response: 0.36, dampingFraction: 0.86)) { self.now = Now(opening: true) }
            // Another one may begin at the same time.
            self.look()
        }
    }
    /// From the calendar. Whoever joins a little early needs no reminder.
    func join(_ e: EventItem, _ date: Date = .now) {
        if let c = call, waiting, Self.key(c) == Self.key(e) { join(); return }
        guard let u = e.url else { return }
        open(u)
        guard e.start.timeIntervalSince(date) < 900 else { return }
        done.insert(Self.key(e))
        look(date)
    }
    func dismiss() {
        guard waiting, let e = call else { return }
        done.insert(Self.key(e))
        look()
    }

    // MARK: Words

    static func title(_ e: EventItem) -> String { e.title.isEmpty ? service(e) : e.title }
    static func service(_ e: EventItem) -> String { e.url.flatMap { CallLink.service($0)?.name } ?? tr("Video call") }
    static func time(_ e: EventItem, at date: Date) -> String {
        let left = e.start.timeIntervalSince(date)
        if left > 0 { return tr("In %d min", max(1, Int((left / 60).rounded(.up)))) }
        return left > -60 ? tr("Now") : tr("%d min ago", Int(-left / 60))
    }
    static func detail(_ e: EventItem, at date: Date) -> String { "\(time(e, at: date)) · \(service(e))" }

    /// Sample data for pictures and tests. Nothing runs.
    func demo(_ e: EventItem?, large: Bool = false, opening: Bool = false) {
        expiry?.cancel(); clock?.invalidate(); clock = nil; done = []; looked = .distantPast
        now = Now(call: e, large: large, opening: opening)
    }
}
