import AppKit
import ServiceManagement
import SwiftUI

/// Greets a new user in a few short steps. Settings can open it again later.
@MainActor enum WelcomeWindow {
    private static var window: NSWindow?
    private static var closing: NSObjectProtocol?

    static func show(fresh: Bool) {
        window?.close()
        let w = NSWindow(contentRect: NSRect(origin: .zero, size: WelcomeView.size), styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        w.title = tr("Welcome to Karb")
        w.titleVisibility = .hidden
        w.titlebarAppearsTransparent = true
        w.isMovableByWindowBackground = true
        w.isReleasedWhenClosed = false
        // The preview hangs from the very top, so the title bar must not push it down.
        w.contentView = FlushHostingView(rootView: WelcomeView(fresh: fresh) { close() })
        w.center()
        window = w
        // Karb normally has no Dock icon. A new user needs one here, to find this window again behind others.
        NSApp.setActivationPolicy(.regular)
        closing = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: .main) { _ in
            MainActor.assumeIsolated {
                closing.map(NotificationCenter.default.removeObserver); closing = nil
                window?.emptySoon()
                window = nil
                NSApp.setActivationPolicy(.accessory)
            }
        }
        front(w)
    }

    /// Brings an open welcome window to the front; false when there is none.
    static func raise() -> Bool {
        guard let window, window.isVisible else { return false }
        front(window)
        return true
    }
    static func retitle() { window?.title = tr("Welcome to Karb") }
    private static func front(_ w: NSWindow) { NSApp.activate(ignoringOtherApps: true); w.makeKeyAndOrderFront(nil) }
    private static func close() { window?.close() }
}

struct WelcomeView: View {
    static let size = CGSize(width: 620, height: 520)

    /// A new install changes at once. Otherwise nothing is replaced without asking.
    let fresh: Bool
    var done: () -> Void = {}
    @ObservedObject private var prefs = Prefs.shared
    @ObservedObject private var language = Language.shared
    @State var choice: StarterSet?
    @State var page: Page
    @StateObject private var apps = AppChoice()
    @State private var asking = false

    enum Page { case sets, apps, connections, ready }
    /// The apps are asked about only when the chosen set shows them.
    private var pages: [Page] {
        let d = preview, slots = (d.profiles.first { $0.id == d.activeProfile } ?? d.profiles.first)?.slots ?? []
        return slots.contains(.launcher) ? [.sets, .apps, .connections, .ready] : [.sets, .connections, .ready]
    }

    init(fresh: Bool, choice: StarterSet? = nil, page: Page = .sets, done: @escaping () -> Void = {}) {
        self.fresh = fresh
        self.done = done
        _choice = State(initialValue: choice ?? (fresh ? .work : nil))
        _page = State(initialValue: page)
    }

    private var preview: PrefsData {
        var d = prefs.d
        choice?.apply(to: &d, fresh: fresh)
        return d
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            NotchPreview(d: preview, apps: apps.on).id(language.code).padding(.horizontal, 50) // leaves room for the close button
            VStack(alignment: .leading, spacing: 14) {
                switch page {
                case .sets: sets
                case .apps: AppChooser(choice: apps)
                case .connections: connections
                case .ready: ready
                }
            }
            .id(language.code).environment(\.locale, regionLocale)
            .padding(.top, 26)
            Spacer(minLength: 12)
            HStack {
                Text(tr("%d of %d", (pages.firstIndex(of: page) ?? 0) + 1, pages.count)).foregroundStyle(.secondary).monospacedDigit()
                Spacer()
                if page == .apps { Text(apps.note ?? tr("%d of %d chosen", apps.on.count, Launcher.most)).font(.callout).foregroundStyle(apps.note == nil ? .secondary : .primary); Spacer() }
                if page != .sets { Button(tr("Back")) { go(-1) } }
                // While searching, Return chooses the first app found instead.
                Button(page != .ready ? tr("Continue") : tr("Start using Karb"), action: next).keyboardShortcut(page == .apps && !apps.query.isEmpty ? nil : .defaultAction)
            }
            .controlSize(.large)
        }
        .padding(.horizontal, 30).padding(.bottom, 24)
        .frame(width: Self.size.width, height: Self.size.height)
        .confirmationDialog(tr("Replace your current layout?"), isPresented: $asking) {
            Button(tr("Replace")) { if let choice { prefs.change(tr("Layout replaced with: %@", choice.title)) { choice.apply(to: &$0, fresh: false) } }; go(1) }
            Button(tr("Cancel"), role: .cancel) {}
        } message: {
            Text(tr("This changes the icons in the bar, the widgets in “%@” and the island for music. Your notes, tasks and files stay, and you can undo it in Settings.", prefs.currentProfile.name))
        }
    }

    private func next() {
        switch page {
        case .sets:
            if let choice, !choice.isApplied(to: prefs.d, fresh: fresh) {
                if !fresh { asking = true; return }
                apply()
            }
            go(1)
        case .apps: if apps.save(fresh: fresh) { go(1) }
        case .connections: go(1)
        case .ready: done()
        }
    }
    private func go(_ by: Int) {
        let all = pages, i = (all.firstIndex(of: page) ?? 0) + by
        if all.indices.contains(i) { page = all[i] }
    }
    private func apply() { choice?.apply(to: &prefs.d, fresh: fresh) }

    private func heading(_ t: String, _ s: String) -> some View { WelcomeHeading(title: t, text: s) }

    // MARK: Steps

    @ViewBuilder private var sets: some View {
        HStack(alignment: .top) {
            heading(tr("Welcome to Karb"), fresh ? tr("Pick a start. You can change everything later.") : tr("Pick a set, or continue to keep your layout."))
            Spacer(minLength: 16)
            Picker(tr("Language"), selection: Binding(get: { language.code }, set: { language.choose($0) })) { ForEach(Language.all, id: \.code) { Text($0.name).tag($0.code) } }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
        }
        HStack(alignment: .top, spacing: 10) { ForEach(StarterSet.allCases) { card($0) } }.fixedSize(horizontal: false, vertical: true)
    }

    private func card(_ s: StarterSet) -> some View {
        let on = choice == s
        return Button { withAnimation(.easeOut(duration: 0.2)) { choice = on && !fresh ? nil : s } } label: {
            VStack(alignment: .leading, spacing: 4) {
                Image(systemName: s.icon).font(.system(size: 17, weight: .medium)).foregroundStyle(on ? prefs.chosenAccent : .secondary).frame(height: 24)
                Text(s.title).fontWeight(.medium)
                Text(s.text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .multilineTextAlignment(.leading)
            .padding(14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(on ? prefs.chosenAccent : .primary.opacity(0.1), lineWidth: on ? 2 : 1) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    @ViewBuilder private var connections: some View {
        heading(tr("Connect what you use"), tr("All of it is optional. macOS asks before Karb gets access."))
        WelcomeConnections(set: choice)
    }

    @ViewBuilder private var ready: some View {
        heading(tr("Ready"), tr("Good to know:"))
        VStack(spacing: 0) {
            WelcomeRow(icon: "cursorarrow", title: tr("Move the pointer over the notch"), text: tr("It opens, and closes when you leave.")) {}
            Divider()
            WelcomeRow(icon: "slider.horizontal.3", title: tr("Drag things where you want them"), text: tr("Click this icon in the open notch. Other modules wait under “…”.")) {}
            Divider()
            WelcomeRow(icon: "power", title: tr("Launch at login"), text: tr("You can turn it off in Settings.")) { VStack(alignment: .trailing) { LoginToggle().labelsHidden().toggleStyle(.switch) } }
            Divider()
            WelcomeRow(icon: "arrow.down.circle", title: tr("Tell me about new versions"), text: tr("Asks GitHub once a day. Sends nothing about you.")) {
                Toggle(tr("Tell me about new versions"), isOn: $prefs.d.tellUpdates).labelsHidden().toggleStyle(.switch)
            }
        }
    }
}

private struct WelcomeHeading: View {
    let title: String, text: String
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.title2.weight(.semibold))
            Text(text).foregroundStyle(.secondary)
        }
    }
}

/// The apps for the island while the user is choosing them. Nothing is kept until `save`.
@MainActor final class AppChoice: ObservableObject {
    @Published private(set) var on = Array(Launcher.items.prefix(Launcher.most))
    @Published var query = ""
    /// Why a click did nothing.
    @Published private(set) var note: String?
    /// The chosen ones, then what is used most, then the rest by name with the system's utilities last. The order stays while choosing.
    var all: [String] {
        if let o = order, o.language == Language.shared.code { return o.apps }
        var seen = Set<String>()
        let rest = Launcher.installed(), tools = rest.filter { $0.contains("/Utilities/") }
        let apps = (on + DockApps.ranked(DockApps.read(), browser: DockApps.browser).map(\.path) + rest.filter { !tools.contains($0) } + tools).filter { seen.insert($0).inserted }
        order = (Language.shared.code, apps)
        return apps
    }
    private var order: (language: String, apps: [String])?
    var found: [String] { AppSearch.match(query, in: all) }

    func toggle(_ p: String) {
        note = nil
        if on.contains(p) { on.removeAll { $0 == p } } else if on.count < Launcher.most { on.append(p) } else { note = tr("Eight fit. Click a chosen one first.") }
    }
    /// False when there is nothing to save.
    func save(fresh: Bool) -> Bool {
        guard !on.isEmpty else { note = tr("Pick at least one app."); return false }
        let p = Prefs.shared
        if on != Array(Launcher.items.prefix(Launcher.most)) { if fresh { p.d.launcherItems = on } else { p.change(tr("Apps changed")) { $0.launcherItems = on } } }
        return true
    }
}

private struct AppChooser: View {
    @ObservedObject var choice: AppChoice
    var body: some View {
        let found = choice.found
        HStack(alignment: .bottom) {
            WelcomeHeading(title: tr("Pick your apps"), text: tr("The ones you use most are already chosen."))
            Spacer()
            TextField(tr("Search"), text: $choice.query).textFieldStyle(.roundedBorder).frame(width: 150)
                .onSubmit { if !choice.query.isEmpty, let p = found.first { choice.toggle(p); choice.query = "" } }
        }
        ScrollView {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 8), spacing: 4) {
                ForEach(found, id: \.self) { p in ChoiceCell(path: p, on: choice.on.contains(p)) { choice.toggle(p) } }
            }.padding(1)
        }
        .frame(maxHeight: .infinity)
        .overlay { if found.isEmpty { Text(tr("No app with this name")).foregroundStyle(.secondary) } }
        .onAppear { SmallIcons.warm(choice.all) }
    }
}

private struct ChoiceCell: View {
    let path: String, on: Bool, action: () -> Void
    @State private var hover = false
    @ObservedObject private var prefs = Prefs.shared
    var body: some View {
        let name = Launcher.name(path), shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        Button(action: action) {
            VStack(spacing: 3) {
                SmallIcon(path: path).frame(width: 34, height: 34)
                Text(name).font(.system(size: 10.5)).lineLimit(1)
            }
            .padding(.horizontal, 4).padding(.vertical, 6).frame(maxWidth: .infinity)
            .background(.primary.opacity(on || hover ? 0.08 : 0), in: shape)
            .overlay { if on { shape.strokeBorder(prefs.chosenAccent, lineWidth: 2) } }
            .overlay(alignment: .topTrailing) { if on { Image(systemName: "checkmark.circle.fill").font(.system(size: 14)).symbolRenderingMode(.palette).foregroundStyle(.black, prefs.chosenAccent).padding(4) } }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hover = $0 }.help(name).accessibilityLabel(name).accessibilityAddTraits(on ? .isSelected : [])
    }
}

private struct WelcomeRow<Trailing: View>: View {
    let icon: String
    let title: String
    let text: String
    @ViewBuilder let trailing: Trailing
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 16)).foregroundStyle(.secondary).frame(width: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            trailing
        }
        .padding(.vertical, 11)
    }
}

/// Only what the chosen set can use. Spotify and Apple Music appear on their own and connect only for full control.
private struct WelcomeConnections: View {
    let set: StarterSet?
    @ObservedObject private var prefs = Prefs.shared
    @ObservedObject private var calendar = CalendarService.shared

    var body: some View {
        VStack(spacing: 0) {
            if set == .work || set == nil {
                row("calendar", tr("Calendar"), tr("Shows your next events. They stay on this Mac."), calendar.access) { calendar.requestEvents() }
                Divider()
                row("checklist", tr("Reminders"), tr("Keeps your tasks the same here and in Reminders"), prefs.d.syncReminders && calendar.remindersAccess) { TodoStore.shared.enableSync() }
                Divider()
            }
            row("play.rectangle", "YouTube Music", tr("macOS will ask for permission. Karb sends YouTube the id of the song to learn its title. Does not work in Firefox."), prefs.d.youtubeMusic) { prefs.d.youtubeMusic = true }
            if set == .music || set == nil {
                Divider()
                row("music.note", tr("Spotify and Apple Music"), tr("They show up on their own. Connect them for full control."), prefs.d.mediaConnected) { MediaService.shared.connect() }
            }
        }
    }

    private func row(_ icon: String, _ title: String, _ text: String, _ on: Bool, _ action: @escaping () -> Void) -> some View {
        WelcomeRow(icon: icon, title: title, text: text) {
            if on { Label(tr("On"), systemImage: "checkmark.circle.fill").foregroundStyle(.green) } else { Button(tr("Turn on"), action: action).accessibilityLabel("\(tr("Turn on")) \(title)") }
        }
    }
}

/// The open notch in miniature, as the given settings would draw it.
struct NotchPreview: View {
    let d: PrefsData
    var frame: Color?
    /// In place of the chosen colour.
    var accent: Color?
    /// Shows only the first few widgets and icons, for a narrow place.
    var compact = false
    /// The icons to draw in the Apps widget in place of its name.
    var apps: [String]?
    private var modules: [ModuleID] { d.moduleOrder.filter { !d.disabledModules.contains($0) && (d.developerMode || !$0.forDevelopers) } }
    private var hides: Bool { d.moduleOrder.contains { d.disabledModules.contains($0) && (d.developerMode || !$0.forDevelopers) } }
    private var shape: UnevenRoundedRectangle { UnevenRoundedRectangle(bottomLeadingRadius: 20, bottomTrailingRadius: 20, style: .continuous) }
    private var cell: CGFloat { modules.count > 14 ? 23 : 27 }
    private var slots: [WidgetID] { (d.profiles.first { $0.id == d.activeProfile } ?? d.profiles.first)?.slots ?? [] }

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 7) {
                ForEach(Array(slots.prefix(compact ? 3 : 5).enumerated()), id: \.offset) { _, w in
                    Group {
                        if w == .launcher, let apps {
                            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 4), spacing: 4) {
                                ForEach(apps, id: \.self) { SmallIcon(path: $0).aspectRatio(1, contentMode: .fit).frame(height: 19) }
                            }
                        } else {
                            VStack(alignment: .leading, spacing: 6) {
                                Image(systemName: w.icon).font(.system(size: 14)).foregroundStyle(.white)
                                Text(w.title).font(.system(size: 11)).foregroundStyle(.white.opacity(0.7)).lineLimit(1).minimumScaleFactor(0.7)
                            }
                        }
                    }
                    .padding(.vertical, 10).padding(.horizontal, compact ? 7 : 10)
                    .frame(maxWidth: .infinity, minHeight: 62, alignment: .topLeading)
                    .background(.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
            }
            HStack(spacing: 0) {
                ForEach(compact ? Array(modules.prefix(6)) : modules) { m in
                    Image(systemName: m.icon).font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(m == d.defaultModule ? .black : .white.opacity(0.65))
                        .frame(width: cell, height: 20)
                        .background { if m == d.defaultModule { Capsule().fill(accent ?? Color(hex: d.accentHex)) } }
                }
                if hides || compact && modules.count > 6 { Image(systemName: "ellipsis").font(.system(size: 10.5, weight: .medium)).foregroundStyle(.white.opacity(0.65)).frame(width: cell, height: 20) }
            }
            .padding(3)
            .background(.white.opacity(0.07), in: Capsule())
        }
        .padding(.horizontal, 14).padding(.top, compact ? 14 : 34).padding(.bottom, 10)
        .background(.black, in: shape)
        .overlay { if let frame { shape.stroke(frame, lineWidth: 2).padding(.top, -3).clipped() } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(modules.map(\.title).joined(separator: ", "))
    }
}
