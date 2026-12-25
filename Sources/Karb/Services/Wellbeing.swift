import AppKit
import SwiftUI

@MainActor final class PomodoroService: ObservableObject {
    static let shared = PomodoroService()
    enum Phase { case work, short, long
        var title: String { switch self { case .work: tr("Focus"); case .short: tr("Short break"); case .long: tr("Long break") } }
        var icon: String { self == .work ? "brain.head.profile" : "cup.and.saucer.fill" }
    }
    @Published var phase: Phase = .work
    @Published var running = false
    @Published var completed = 0
    @Published private var endsAt: Date?
    @Published private var pausedLeft: Double?
    private var timer: Timer?
    var onFinish: ((Phase) -> Void)?

    var total: Double {
        let d = Prefs.shared.d
        return Double(phase == .work ? d.pomoWork : phase == .short ? d.pomoShort : d.pomoLong) * 60
    }
    func left(at date: Date = .now) -> Double {
        if running, let endsAt { return max(0, endsAt.timeIntervalSince(date)) }
        return pausedLeft ?? total
    }
    var started: Bool { running || pausedLeft != nil }

    func toggle() {
        if running { pausedLeft = left(); running = false; timer?.invalidate() } else {
            endsAt = .now.addingTimeInterval(left())
            pausedLeft = nil
            running = true
            arm()
        }
    }

    private func arm() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: max(0.05, left()), repeats: false) { [weak self] _ in Task { @MainActor in self?.finish() } }
    }

    private func finish() {
        guard running else { return }
        // Timers can fire early after a clock change.
        if left() > 0.5 { arm(); return }
        let done = phase
        advance()
        if Prefs.shared.d.pomoSound { NSSound(named: "Glass")?.play() }
        onFinish?(done)
        if Prefs.shared.d.pomoAutoStart { toggle() }
    }

    private func advance() {
        running = false
        pausedLeft = nil
        timer?.invalidate()
        if phase == .work {
            completed += 1
            phase = completed % max(1, Prefs.shared.d.pomoCycles) == 0 ? .long : .short
        } else { phase = .work }
    }

    func skip() { advance() }
    func reset() { running = false; pausedLeft = nil; timer?.invalidate() }
    func add(minutes: Double) {
        if running { endsAt = endsAt?.addingTimeInterval(minutes * 60); arm() } else { pausedLeft = left() + minutes * 60 }
    }
}

struct UsageDay: Codable { var apps: [String: Double] = [:]; var switches = 0; var hours: [Double] = Array(repeating: 0, count: 24) }
struct AppUsage: Identifiable { var id: String; var name: String; var seconds: Double; var category: String }

/// Counts time spent in the frontmost app. Everything stays in a local file.
@MainActor final class ScreenTimeService: ObservableObject {
    static let shared = ScreenTimeService()
    @Published var today = UsageDay()
    @Published private(set) var apps: [AppUsage] = []
    private var day = Date.now.dayKey
    /// The lock screen, password prompts and system messages. They are not apps anyone chose to use.
    static let system: Set<String> = ["com.apple.loginwindow", "com.apple.SecurityAgent", "com.apple.UserNotificationCenter"]
    /// The app being counted; nothing while a system window is in front.
    private(set) var current: String?
    private var lastApp: String?
    private var last = Date.now
    private var timer: Timer?
    private var locked = false
    private var info: [String: (String, String)] = [:]
    private var ticks = 0

    var total: Double { apps.reduce(0) { $0 + $1.seconds } }
    var categories: [(name: String, seconds: Double)] {
        Dictionary(grouping: apps, by: \.category).map { ($0.key, $0.value.reduce(0) { $0 + $1.seconds }) }.sorted { $0.1 > $1.1 }
    }

    func start() {
        guard !Demo.active else { return }
        today = Store.load("usage-\(day).json") ?? UsageDay()
        lastApp = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        current = lastApp.flatMap { Self.system.contains($0) ? nil : $0 }
        rebuild()
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            let id = (n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
            Task { @MainActor in self?.activated(id) }
        }
        let c = DistributedNotificationCenter.default()
        c.addObserver(forName: .init("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in Task { @MainActor in self?.count(); self?.locked = true } }
        c.addObserver(forName: .init("com.apple.screenIsUnlocked"), object: nil, queue: .main) { [weak self] _ in Task { @MainActor in self?.locked = false; self?.last = .now } }
        timer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in Task { @MainActor in self?.tick() } }
        timer?.tolerance = 1.5
    }

    func activated(_ id: String?) {
        count()
        if let id, Self.system.contains(id) { current = nil; return }
        // Coming back from a password prompt to the same app is not a switch.
        if id != lastApp, Prefs.shared.countsScreenTime { today.switches += 1 }
        lastApp = id
        current = id
    }

    private func tick() {
        count()
        ticks += 1
        if ticks % 3 == 0 { rebuild(); flush() }
    }

    func flush() { Store.save(today, "usage-\(day).json") }

    static var idleSeconds: Double { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!) }

    private func count() {
        let now = Date.now
        let dt = now.timeIntervalSince(last)
        last = now
        if now.dayKey != day { flush(); day = now.dayKey; today = UsageDay() }
        // Long gaps mean the Mac slept.
        guard Prefs.shared.countsScreenTime, !locked, dt > 0, dt < 60, Self.idleSeconds < 120,
              let id = current, !Prefs.shared.d.screenTimeExcluded.contains(id) else { return }
        today.apps[id, default: 0] += dt
        today.hours[Calendar.current.component(.hour, from: now)] += dt
    }

    private func rebuild() {
        apps = today.apps.map { id, s in let i = lookup(id); return AppUsage(id: id, name: i.0, seconds: s, category: i.1) }
            .sorted { $0.seconds > $1.seconds }
    }

    /// The names of the apps and categories are kept in the language they were made in.
    func relabel() { guard !Demo.active else { return }; info = [:]; rebuild() }

    private func lookup(_ id: String) -> (String, String) {
        if let c = info[id] { return c }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return (id, tr("Other")) }
        let name = Language.appName(url.path)
        let raw = Bundle(url: url)?.object(forInfoDictionaryKey: "LSApplicationCategoryType") as? String ?? ""
        let r = (name, Self.category(raw, id))
        info[id] = r
        return r
    }

    private static func category(_ raw: String, _ id: String) -> String {
        let l = id.lowercased()
        if ["safari", "chrome", "firefox", "brave", "browser", "edgemac", "opera"].contains(where: l.contains) { return tr("Web") }
        let r = raw.replacingOccurrences(of: "public.app-category.", with: "")
        if r.contains("game") { return tr("Games") }
        switch r {
        case "developer-tools": return tr("Development")
        case "productivity", "business", "finance", "education", "reference": return tr("Work")
        case "social-networking": return tr("Social")
        case "music", "video", "entertainment", "news", "sports": return tr("Entertainment")
        case "graphics-design", "photography": return tr("Creative")
        case "utilities": return tr("Utilities")
        default: return tr("Other")
        }
    }

    func loadDemo() {
        today.switches = 143
        today.hours = (0..<24).map { (8..<18).contains($0) ? Double(900 + ($0 * 733) % 2400) : 0 }
        apps = [("Xcode", 8040, tr("Development")), ("Safari", 4980, tr("Web")), ("Slack", 2700, tr("Social")), ("Figma", 2280, tr("Creative")), ("Music", 900, tr("Entertainment"))]
            .map { AppUsage(id: $0.0, name: $0.0, seconds: $0.1, category: $0.2) }
    }
}

struct HealthDay: Codable, Equatable { var breaks = 0; var water = 0; var mindful = 0.0 }

@MainActor final class HealthService: ObservableObject {
    static let shared = HealthService()
    enum Session: Equatable { case movement, breathing, stretch }
    @Published var days: [String: HealthDay] = [:]
    @Published var activeSinceBreak = 0.0
    @Published var session: Session?
    @Published var sessionStart = Date()
    private var eyeActive = 0.0
    private var reminded = false
    private var timer: Timer?
    var onReminder: (() -> Void)?

    var today: HealthDay { get { days[Date.now.dayKey] ?? HealthDay() } set { days[Date.now.dayKey] = newValue; Store.save(days, "health.json") } }

    func start() {
        guard !Demo.active else { return }
        days = Store.load("health.json") ?? [:]
        timer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in Task { @MainActor in self?.tick(15) } }
        timer?.tolerance = 2
    }

    private func tick(_ dt: Double) {
        guard Prefs.shared.isOn(.health) else { return }
        let idle = ScreenTimeService.idleSeconds
        // Five minutes away from the keyboard already is a break.
        if idle > 300 {
            if activeSinceBreak > 600 { today.breaks += 1 }
            activeSinceBreak = 0; eyeActive = 0; reminded = false
            return
        }
        guard idle < 60 else { return }
        activeSinceBreak += dt
        eyeActive += dt
        let d = Prefs.shared.d
        // An open microphone means a call, so reminders wait.
        guard !AudioDevices.micInUse else { return }
        if d.healthReminders, !reminded, activeSinceBreak >= Double(d.breakEvery) * 60 { reminded = true; onReminder?() }
        if d.eyeBreaks, eyeActive >= Double(d.eyeEvery) * 60 { eyeActive = 0; EyeBreak.show() }
    }

    func begin(_ s: Session) { session = s; sessionStart = .now }

    func end() {
        guard let s = session else { return }
        let minutes = Date.now.timeIntervalSince(sessionStart) / 60
        session = nil
        guard minutes > 0.4 else { return }
        if s == .breathing { today.mindful += minutes } else { today.breaks += 1; activeSinceBreak = 0; reminded = false }
    }

    var streak: Int {
        var n = 0, d = Date.now
        let p = Prefs.shared.d
        func met(_ x: HealthDay?) -> Bool { x.map { $0.breaks >= p.breakGoal && $0.water >= p.waterGoal } ?? false }
        if met(days[d.dayKey]) { n += 1 }
        while true {
            d = Calendar.current.date(byAdding: .day, value: -1, to: d)!
            guard met(days[d.dayKey]) else { return n }
            n += 1
        }
    }

    func loadDemo() {
        activeSinceBreak = 32 * 60
        for i in 0..<7 {
            let d = Calendar.current.date(byAdding: .day, value: -i, to: .now)!
            days[d.dayKey] = i == 0 ? HealthDay(breaks: 4, water: 5, mindful: 3) : HealthDay(breaks: 4 + i % 4, water: 6 + i % 3, mindful: Double(2 + i % 4))
        }
    }
}

/// Full-screen 20-20-20 prompt.
@MainActor enum EyeBreak {
    private static var windows: [NSWindow] = []

    static func show() {
        guard windows.isEmpty else { return }
        for s in NSScreen.screens {
            let w = NSPanel(contentRect: s.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            w.level = .screenSaver
            w.isOpaque = false
            w.backgroundColor = .clear
            w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            w.isReleasedWhenClosed = false
            w.contentView = NSHostingView(rootView: EyeBreakView(end: .now.addingTimeInterval(20)))
            w.setFrame(s.frame, display: true)
            w.orderFrontRegardless()
            windows.append(w)
        }
        Task { try? await Task.sleep(for: .seconds(20.5)); close() }
    }

    static func close() { windows.forEach { $0.finish() }; windows = [] }
}

struct EyeBreakView: View {
    let end: Date
    var body: some View {
        ZStack {
            Color.black.opacity(0.85)
            TimelineView(.periodic(from: .now, by: 0.25)) { t in
                VStack(spacing: 24) {
                    Image(systemName: "eye").font(.system(size: 44)).foregroundStyle(.white.opacity(0.8))
                    Text(tr("Look at something 6 metres away")).font(.system(size: 28, weight: .semibold)).foregroundStyle(.white)
                    Text("\(max(0, Int(end.timeIntervalSince(t.date).rounded(.up))))").font(.system(size: 64, weight: .light, design: .rounded)).monospacedDigit().foregroundStyle(.white)
                    PillButton(title: tr("Skip")) { EyeBreak.close() }
                }
            }
        }.ignoresSafeArea()
    }
}
