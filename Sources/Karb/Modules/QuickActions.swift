import SwiftUI

/// The buttons in the dashboard's Quick actions widget.
enum QuickAction: String, Codable, CaseIterable, Identifiable {
    case headphones, airdrop, screenshot, downloads, darkMode, stayAwake, mute
    /// Until 0.5 this place could only put the Mac to sleep. The old name keeps it where people have put it.
    case timer = "sleepTimer"
    case bluetooth

    static let most = 8
    /// Everything but the Bluetooth switch: turning Bluetooth off by accident would also cut off a mouse.
    static let usual: [QuickAction] = [.headphones, .airdrop, .screenshot, .downloads, .darkMode, .stayAwake, .mute, .timer]
    var id: String { rawValue }

    var title: String {
        switch self {
        case .headphones: tr("Headphones")
        case .airdrop: "AirDrop"
        case .screenshot: tr("Screenshot")
        case .downloads: tr("Downloads")
        case .darkMode: tr("Dark mode")
        case .stayAwake: tr("Stay awake")
        case .mute: tr("Mute")
        case .timer: tr("Timer")
        case .bluetooth: tr("Bluetooth")
        }
    }
    var help: String {
        switch self {
        case .headphones: tr("Connect the headphones used last")
        case .airdrop: tr("Open AirDrop")
        case .screenshot: tr("Take a screenshot")
        case .downloads: tr("Open the Downloads folder")
        case .darkMode: tr("Dark or light mode")
        case .stayAwake: tr("Keep awake")
        case .mute: tr("Mute sound")
        case .timer: tr("Set a timer")
        case .bluetooth: tr("Turn Bluetooth on or off")
        }
    }
    var icon: String {
        switch self {
        case .headphones: "headphones"
        case .airdrop: "dot.radiowaves.left.and.right"
        case .screenshot: "camera.viewfinder"
        case .downloads: "arrow.down.circle"
        case .darkMode: "circle.lefthalf.filled"
        case .stayAwake: "cup.and.saucer.fill"
        case .mute: "speaker.wave.2.fill"
        case .timer: "stopwatch.fill"
        case .bluetooth: Glyph.bluetooth
        }
    }

    @MainActor static var shown: [QuickAction] { Array(Prefs.shared.d.quickActions.prefix(most)) }
    @MainActor static var left: [QuickAction] { allCases.filter { !Prefs.shared.d.quickActions.contains($0) } }

    @MainActor static func add(_ a: QuickAction) {
        guard left.contains(a), shown.count < most else { return }
        Prefs.shared.change(tr("Added: %@", a.title)) { $0.quickActions.append(a) }
    }
    @MainActor static func remove(_ a: QuickAction) {
        guard shown.count > 1, shown.contains(a) else { return }
        Prefs.shared.change(tr("Removed: %@", a.title)) { $0.quickActions.removeAll { $0 == a } }
    }
    @MainActor static func move(_ from: Int, _ to: Int) {
        guard from != to, shown.indices.contains(from), shown.indices.contains(to) else { return }
        Prefs.shared.change(tr("Moved: %@", shown[from].title)) { $0.quickActions.insert($0.quickActions.remove(at: from), at: to) }
    }
}

/// A symbol by name. The Bluetooth sign is not among the system's symbols and comes from AppKit.
struct Glyph: View {
    static let bluetooth = "bluetooth"
    let name: String
    var size: CGFloat = 13
    var body: some View {
        if name == Self.bluetooth { Image(nsImage: NSImage(named: NSImage.bluetoothTemplateName) ?? NSImage()).renderingMode(.template).resizable().scaledToFit().frame(height: size + 4) } else {
            Image(systemName: name).font(.system(size: size, weight: .medium))
        }
    }
}

struct TogglesWidget: View {
    var editing = false
    @ObservedObject private var q = QuickToggles.shared
    @ObservedObject private var bt = BluetoothService.shared
    @ObservedObject private var prefs = Prefs.shared
    @ObservedObject private var time = Countdown.shared
    @EnvironmentObject private var vm: NotchVM

    var body: some View {
        EditableGrid(items: QuickAction.shown, most: min(QuickAction.most, QuickAction.allCases.count), editing: editing, named: (43, 5), plain: (36, 7), gap: 6, minus: -19, name: \.title,
                     face: { a, named in ToggleFace(icon: a?.icon ?? "plus", title: named ? a?.title ?? tr("Add") : nil, on: false) },
                     working: { a, named in control(a, named) },
                     remove: QuickAction.remove, move: QuickAction.move, add: (tr("Add an action"), { vm.pick(.action) }))
            .onAppear { q.refresh() }
            .onReceive(DistributedNotificationCenter.default().publisher(for: .init("AppleInterfaceThemeChangedNotification")).receive(on: RunLoop.main)) { _ in q.refresh() }
    }

    @ViewBuilder private func control(_ a: QuickAction, _ named: Bool) -> some View {
        switch a {
        case .headphones: headphones(named)
        case .airdrop: button(a, false, named) { NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app/Contents/Applications/AirDrop.app")) }
        // The open notch would be in the way of the picture.
        case .screenshot: button(a, false, named) { vm.close(); NSWorkspace.shared.open(URL(fileURLWithPath: Launcher.screenshot)) }
        case .downloads: button(a, false, named) { if let u = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first { NSWorkspace.shared.open(u) } }
        case .darkMode: button(a, q.dark, named) { q.toggleDark() }
        case .stayAwake:
            timed(a, q.awake, q.awakeUntil, named, q.awakeUntil.map { tr("Awake until %@", $0.clock) }) {
                if q.awake { q.stopAwake(); vm.ask(nil) } else { q.stayAwake(); vm.ask(.awake) }
            }
        case .mute: button(a, icon: q.muted ? "speaker.slash.fill" : nil, q.muted, named) { q.toggleMute() }
        case .bluetooth: button(a, bt.allowed && bt.on, named) { Task { await bt.setPower(!(bt.allowed && bt.on)) } }
        case .timer:
            TimelineView(Seconds(ends: time.ends, on: named)) { t in
                let left = mmss(time.left(at: max(t.date, .now))), on = time.stage != .off, asks = vm.asking == .timer || vm.asking == .minutes
                Button { vm.ask(asks ? nil : .timer, seconds: TimerChoice.patience) } label: { ToggleFace(icon: a.icon, title: named ? (time.counting ? left : a.title) : nil, on: on || asks) }
                    .buttonStyle(.notch).help(a.help).accessibilityLabel(a.help).accessibilityValue(time.counting ? left : "").accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }

    /// Says what is going on, because connecting takes a few seconds and can fail.
    private func headphones(_ named: Bool) -> some View {
        let d = bt.headphones, busy = d.map { bt.busy.contains($0.id) } ?? false, failed = d != nil && bt.failed == d?.id, on = d?.connected == true
        let title = busy ? tr("Connecting…") : failed ? tr("Not found") : on ? d?.charge.map { "\($0)%" } ?? tr("Connected") : QuickAction.headphones.title
        let help = d.map { busy ? tr("Connecting %@…", $0.name) : failed ? tr("%@ did not answer. Check that it is on and nearby.", $0.name) : on ? tr("Disconnect %@", $0.name) : tr("Connect %@", $0.name) } ?? QuickAction.headphones.help
        return Button { Task { await bt.toggleHeadphones() } } label: { ToggleFace(icon: d?.icon ?? "headphones", title: named ? title : nil, on: on, busy: busy) }
            .buttonStyle(.notch).help(help).accessibilityLabel(help).accessibilityAddTraits(on ? .isSelected : [])
    }

    /// Shows how much time is left, when there is a limit.
    private func timed(_ a: QuickAction, _ on: Bool, _ until: Date?, _ named: Bool, _ help: String?, _ run: @escaping () -> Void) -> some View {
        TimelineView(.periodic(from: .now, by: 5)) { t in
            Button(action: run) { ToggleFace(icon: a.icon, title: named ? until.map { QuickToggles.left(until: $0, t.date) } ?? a.title : nil, on: on) }
                .buttonStyle(.notch).help(help ?? a.help).accessibilityLabel(help ?? a.help).accessibilityAddTraits(on ? .isSelected : [])
        }
    }

    private func button(_ a: QuickAction, icon: String? = nil, _ on: Bool, _ named: Bool, _ run: @escaping () -> Void) -> some View {
        Button(action: run) { ToggleFace(icon: icon ?? a.icon, title: named ? a.title : nil, on: on) }.buttonStyle(.notch).help(a.help).accessibilityLabel(a.help).accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Asks for how long, at the bottom of the notch.
enum TimeQuestion {
    case awake, timer
    /// Any number of minutes for the timer, on a ruler.
    case minutes
}

struct AwakeChoice: View {
    static let minutes = [15, 30, 60, 120]
    @ObservedObject var vm: NotchVM
    var body: some View {
        HStack(spacing: 6) {
            Text(tr("Stay awake for")).dim(11)
            ForEach(Self.minutes, id: \.self) { m in
                PillButton(title: m < 60 ? "\(m) min" : "\(m / 60) h") { QuickToggles.shared.stayAwake(Double(m) * 60); vm.ask(nil) }
            }
            // It is on already, so this only closes the question.
            PillButton(title: tr("No limit"), prominent: true) { vm.ask(nil) }
        }.fixedSize()
    }
}

struct ToggleFace: View {
    let icon: String, title: String?, on: Bool
    var busy = false
    @ObservedObject private var prefs = Prefs.shared
    var body: some View {
        VStack(spacing: 1) {
            Glyph(name: icon).symbolEffect(.pulse, isActive: busy).foregroundStyle(on ? .black : .white)
                .frame(maxWidth: .infinity).frame(height: title == nil ? 36 : 30).background(on ? prefs.accent : .white.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
            if let title { WidgetLabel(text: title) }
        }.contentShape(Rectangle())
    }
}

/// The actions that are not in the widget yet, in place of the dashboard.
struct ActionPicker: View {
    @EnvironmentObject private var vm: NotchVM
    var body: some View {
        PickGrid(items: QuickAction.left, columns: 4, rows: 2, icon: \.icon, title: \.title, used: { _ in false }) { a in
            withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { QuickAction.add(a); vm.picking = nil }
        }
    }
}
