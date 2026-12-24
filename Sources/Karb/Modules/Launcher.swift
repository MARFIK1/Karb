import SwiftUI

/// The apps in the dashboard's Apps widget.
@MainActor enum Launcher {
    static let most = 8
    static let screenshot = "/System/Applications/Utilities/Screenshot.app"

    /// What almost everyone uses, shown until the user picks their own.
    static var basics: [String] {
        let web = Demo.active ? nil : URL(string: "https://example.com").flatMap { NSWorkspace.shared.urlForApplication(toOpen: $0)?.path }
        let system = ["Mail", "Messages", "Calendar", "Photos", "Notes", "System Settings"].map { "/System/Applications/\($0).app" }
        return (["/System/Library/CoreServices/Finder.app", web ?? "/Applications/Safari.app"] + system).filter { FileManager.default.fileExists(atPath: $0) }
    }
    static var items: [String] { Prefs.shared.d.launcherItems.isEmpty ? basics : Prefs.shared.d.launcherItems }

    /// A name short enough to sit under an icon.
    static func name(_ path: String) -> String {
        if path.hasSuffix("/System Settings.app") { return tr("Settings") }
        if let n = names[path] { return n }
        var n = FileManager.default.displayName(atPath: path)
        if n.hasSuffix(".app") { n.removeLast(4) }
        for maker in ["Google ", "Microsoft ", "Adobe "] where n.hasPrefix(maker) { n.removeFirst(maker.count) }
        if n.hasSuffix(" Browser") { n.removeLast(8) }
        names[path] = n
        return n
    }

    /// Safari in /Applications is a link, whose own icon has an arrow on it.
    static func icon(_ path: String) -> NSImage {
        if let i = icons[path] { return i }
        let i = NSWorkspace.shared.icon(forFile: URL(fileURLWithPath: path).resolvingSymlinksInPath().path)
        icons[path] = i
        return i
    }
    /// Asked for on every step of a drag, so looked up only once.
    private static var names: [String: String] = [:], icons: [String: NSImage] = [:]

    static func add(_ paths: [String]) {
        let new = paths.filter { !items.contains($0) }
        guard let first = new.first else { return }
        let all = items + new
        Prefs.shared.change(tr("Added: %@", name(first))) { $0.launcherItems = all }
    }
    /// The last one stays, because an empty list means the basic apps.
    static func remove(_ path: String) {
        let left = items.filter { $0 != path }
        guard !left.isEmpty, left.count < items.count else { return }
        Prefs.shared.change(tr("Removed: %@", name(path))) { $0.launcherItems = left }
    }

    static func move(_ from: Int, _ to: Int) {
        var all = items
        guard from != to, all.indices.contains(from), all.indices.contains(to) else { return }
        let p = all.remove(at: from)
        all.insert(p, at: to)
        Prefs.shared.change(tr("Moved: %@", name(p))) { $0.launcherItems = all }
    }

    /// Lets the user choose apps that are kept elsewhere. False when nothing was chosen.
    static func pick() -> Bool {
        let o = NSOpenPanel()
        o.allowsMultipleSelection = true; o.canChooseDirectories = true; o.canChooseFiles = true; o.directoryURL = URL(fileURLWithPath: "/Applications")
        NSApp.activate(ignoringOtherApps: true)
        guard o.runModal() == .OK else { return false }
        add(o.urls.map(\.path))
        return true
    }

    /// Every app on this Mac, by name.
    static func installed() -> [String] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let apps = ((Demo.active ? [] : ["/Applications", home + "/Applications"]) + ["/System/Applications", "/System/Applications/Utilities"]).flatMap { dir in
            ((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []).filter { $0.hasSuffix(".app") && !$0.hasPrefix(".") }.map { dir + "/" + $0 }
        }
        return (["/System/Library/CoreServices/Finder.app"] + apps).map { ($0, name($0)) }.sorted { $0.1.localizedCaseInsensitiveCompare($1.1) == .orderedAscending }.map(\.0)
    }
}

/// An app being dragged over the grid of apps.
struct GridDrag: Equatable {
    static let columns = 4
    var from: Int
    var by: CGSize
    static func place(_ i: Int, _ step: CGSize) -> CGSize { CGSize(width: CGFloat(i % columns) * step.width, height: CGFloat(i / columns) * step.height) }

    func target(_ count: Int, _ step: CGSize) -> Int {
        let column = min(max(from % Self.columns + Int((by.width / step.width).rounded()), 0), Self.columns - 1)
        let row = min(max(from / Self.columns + Int((by.height / step.height).rounded()), 0), (count - 1) / Self.columns)
        return min(row * Self.columns + column, count - 1)
    }
    /// How far an item moves aside to make room, or follows the pointer.
    func offset(_ i: Int, _ count: Int, _ step: CGSize) -> CGSize {
        if i == from { return by }
        let to = target(count, step), j = i > from && i <= to ? i - 1 : i < from && i >= to ? i + 1 : i
        let a = Self.place(i, step), b = Self.place(j, step)
        return CGSize(width: b.width - a.width, height: b.height - a.height)
    }
}

struct LauncherWidget: View {
    /// While customizing, a click removes an app, dragging moves it and "+" adds one.
    var editing = false
    @ObservedObject private var prefs = Prefs.shared
    @EnvironmentObject private var vm: NotchVM
    @State private var drag: GridDrag?

    var body: some View {
        let items = Array(Launcher.items.prefix(Launcher.most))
        GeometryReader { g in
            let named = (g.size.width - 12) / 4 >= 46
            let step = CGSize(width: (g.size.width + 4) / 4, height: named ? 48 : 39)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 4), spacing: named ? 5 : 7) {
                ForEach(Array(items.enumerated()), id: \.element) { i, p in
                    let name = Launcher.name(p)
                    Button { if !editing { NSWorkspace.shared.open(URL(fileURLWithPath: p)) } else { withAnimation { Launcher.remove(p) } } } label: {
                        cell(name, named) { Image(nsImage: Launcher.icon(p)).resizable() }
                            .overlay(alignment: .top) {
                                if editing, items.count > 1 {
                                    Image(systemName: "minus.circle.fill").font(.system(size: 13)).symbolRenderingMode(.palette).foregroundStyle(.black, Color(white: 0.85)).offset(x: -14, y: -4)
                                }
                            }
                    }
                    .buttonStyle(.plain).help(editing ? tr("Remove %@", name) : name).accessibilityLabel(editing ? tr("Remove %@", name) : name)
                    .offset(drag?.offset(i, items.count, step) ?? .zero)
                    .zIndex(drag?.from == i ? 1 : 0)
                    .animation(drag == nil || drag?.from == i ? nil : .spring(response: 0.28, dampingFraction: 0.85), value: drag?.target(items.count, step))
                    .highPriorityGesture(DragGesture(minimumDistance: 4, coordinateSpace: .named("root"))
                        .onChanged { drag = GridDrag(from: i, by: $0.translation) }
                        .onEnded { v in
                            let to = GridDrag(from: i, by: v.translation).target(items.count, step)
                            drag = nil
                            Launcher.move(i, to)
                        }, including: editing ? .all : .subviews)
                }
                if editing, items.count < Launcher.most {
                    Button { vm.pick(.app) } label: {
                        cell(tr("Add"), named) { Image(systemName: "plus").font(.system(size: 13, weight: .semibold)).frame(maxWidth: .infinity, maxHeight: .infinity).background(.white.opacity(0.15), in: RoundedRectangle(cornerRadius: 8)) }
                    }
                    .buttonStyle(.plain).help(tr("Add an app")).accessibilityLabel(tr("Add an app"))
                }
            }.frame(maxHeight: .infinity)
        }
        .onAppear { if editing { SmallIcons.warm(Launcher.installed()) } }
    }

    private func cell(_ name: String, _ named: Bool, _ icon: () -> some View) -> some View {
        VStack(spacing: 1) {
            icon().frame(width: named ? 30 : 32, height: named ? 30 : 32)
            if named { WidgetLabel(text: name) }
        }.foregroundStyle(.white).frame(maxWidth: .infinity).contentShape(Rectangle())
    }
}

/// What the user types to find an app.
@MainActor final class AppSearch: ObservableObject {
    @Published var text = ""
    /// Apps that can still be added.
    @Published var apps: [String] = []

    func load() { let have = Set(Launcher.items); apps = Launcher.installed().filter { !have.contains($0) } }

    var found: [String] {
        let q = text.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return apps }
        // Names that start with it come first, then those with such a word, then the rest.
        var ranked: [[String]] = [[], [], []]
        for p in apps {
            let n = Launcher.name(p)
            func starts(_ t: some StringProtocol) -> Bool { t.range(of: q, options: [.caseInsensitive, .diacriticInsensitive, .anchored]) != nil }
            if starts(n) { ranked[0].append(p) } else if n.split(separator: " ").contains(where: { starts($0) }) { ranked[1].append(p) } else if n.localizedStandardContains(q) { ranked[2].append(p) }
        }
        return ranked.flatMap { $0 }
    }
}

struct AppSearchField: View {
    @ObservedObject var search: AppSearch
    @EnvironmentObject private var vm: NotchVM
    @FocusState private var focus: Bool

    var body: some View {
        TextField("", text: $search.text, prompt: Text(tr("Search")).foregroundStyle(.white.opacity(0.45)))
            .textFieldStyle(.plain).font(.system(size: 11.5)).foregroundStyle(.white).focused($focus)
            .padding(.horizontal, 10).frame(maxWidth: 170).frame(height: 22)
            .background(.white.opacity(0.12), in: Capsule())
            .accessibilityLabel(tr("Search"))
            .onSubmit { if !search.text.isEmpty, let p = search.found.first { withAnimation { Launcher.add([p]); vm.picking = nil } } }
            .onAppear {
                NotchManager.shared.notches.first { $0.vm === vm }?.panel.makeKey()
                focus = true
            }
        Spacer(minLength: 0)
    }
}

/// All apps that are not in the widget yet, in place of the dashboard. See `WidgetPicker` for why it is not a menu.
struct AppPicker: View {
    @ObservedObject var search: AppSearch
    @EnvironmentObject private var vm: NotchVM
    @State private var over: Int?
    @State private var place = Place()
    static let columns = 8, row: CGFloat = 50

    /// Where the pointer is and how far the list is scrolled. Not published: only another highlighted app redraws the list.
    private final class Place { var pointer: CGPoint?; var scrolled: CGFloat = 0 }

    static func index(at p: CGPoint, scrolled: CGFloat, width: CGFloat, count: Int) -> Int? {
        guard width > 0, p.x >= 0, p.x < width, p.y >= 0, p.y + scrolled >= 0 else { return nil }
        let i = Int((p.y + scrolled) / row) * columns + Int(p.x / width * CGFloat(columns))
        return i < count ? i : nil
    }

    var body: some View {
        let found = search.found
        GeometryReader { g in
            let light = {
                let i = place.pointer.flatMap { Self.index(at: $0, scrolled: place.scrolled, width: g.size.width, count: found.count) }
                if i != over { over = i }
            }
            ScrollView(showsIndicators: false) {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: Self.columns), spacing: 0) {
                    ForEach(Array(found.enumerated()), id: \.element) { i, p in
                        // Return adds the first one found, so that one is marked until the pointer picks another.
                        AppCell(path: p, on: over == i, next: over == nil && i == 0 && !search.text.isEmpty) { withAnimation { Launcher.add([p]); vm.picking = nil } }.equatable()
                    }
                }
                .background(GeometryReader { c in Color.clear.onChange(of: c.frame(in: .named("apps")).minY, initial: true) { _, y in place.scrolled = -y; light() } })
            }
            .coordinateSpace(name: "apps")
            .id(search.text)
            .contentShape(Rectangle())
            .onContinuousHover(coordinateSpace: .named("apps")) { phase in
                if case .active(let p) = phase { place.pointer = p } else { place.pointer = nil }
                light()
            }
            .onChange(of: search.text) { place.scrolled = 0; light() }
            .overlay { if found.isEmpty, !search.apps.isEmpty { Text(tr("No app with this name")).dim(12) } }
        }
        .onAppear { search.load() }
    }
}

/// Small pictures of app icons, made away from the main thread. Loading one takes several milliseconds, which would
/// make the list of all apps stutter at every new row.
@MainActor enum SmallIcons {
    private(set) static var ready: [String: CGImage] = [:]
    private static let maker = Maker()

    static func load(_ path: String) async -> CGImage? {
        if let i = ready[path] { return i }
        let i = await maker.make(path)
        ready[path] = i
        return i
    }
    static func warm(_ paths: [String]) { Task(priority: .utility) { for p in paths { _ = await load(p) } } }

    /// One at a time, so that it never takes more than one processor core.
    private actor Maker {
        func make(_ path: String) -> CGImage? {
            let side = 64
            guard let c = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.displayP3)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            let icon = NSWorkspace.shared.icon(forFile: URL(fileURLWithPath: path).resolvingSymlinksInPath().path)
            NSGraphicsContext.saveGraphicsState()
            defer { NSGraphicsContext.restoreGraphicsState() }
            NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
            NSAppearance(named: .darkAqua)?.performAsCurrentDrawingAppearance { icon.draw(in: NSRect(x: 0, y: 0, width: side, height: side)) }
            return c.makeImage()
        }
    }
}

private struct SmallIcon: View {
    let path: String
    @State private var image: CGImage?
    var body: some View {
        ZStack { if let i = image ?? SmallIcons.ready[path] { Image(decorative: i, scale: 2).resizable() } else { Color.clear } }
            .task(id: path) { if SmallIcons.ready[path] == nil { image = await SmallIcons.load(path) } }
    }
}

private struct AppCell: View, Equatable {
    let path: String
    let on: Bool
    let next: Bool
    let add: () -> Void
    nonisolated static func == (a: AppCell, b: AppCell) -> Bool { a.path == b.path && a.on == b.on && a.next == b.next }

    var body: some View {
        let name = Launcher.name(path)
        Button(action: add) {
            VStack(spacing: 1) {
                SmallIcon(path: path).frame(width: 30, height: 30)
                Text(name).font(.system(size: 9.5, weight: .medium)).foregroundStyle(on ? .black : .white.opacity(0.85)).lineLimit(1).frame(height: 12)
            }
            .padding(.horizontal, 4)
            .frame(maxWidth: .infinity).frame(height: AppPicker.row - 2)
            .background(on ? Prefs.shared.accent : .white.opacity(next ? 0.16 : 0), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .padding(1)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityLabel(name)
    }
}

/// The name under an icon in a widget.
struct WidgetLabel: View {
    let text: String
    var body: some View { Text(text).font(.system(size: 9.5, weight: .medium)).foregroundStyle(.white.opacity(0.8)).lineLimit(1).minimumScaleFactor(0.8).frame(height: 12) }
}

struct TogglesWidget: View {
    @ObservedObject private var q = QuickToggles.shared
    @EnvironmentObject private var vm: NotchVM
    var body: some View {
        GeometryReader { g in
            let named = (g.size.width - 12) / 3 >= 44
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: named ? 5 : 7) {
                // The open notch would be in the way of the picture.
                action("camera.viewfinder", tr("Screenshot"), tr("Take a screenshot"), false, named) { vm.close(); NSWorkspace.shared.open(URL(fileURLWithPath: Launcher.screenshot)) }
                action("arrow.down.circle", tr("Downloads"), tr("Open the Downloads folder"), false, named) { if let u = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first { NSWorkspace.shared.open(u) } }
                action("circle.lefthalf.filled", tr("Dark mode"), tr("Dark or light mode"), q.dark, named) { q.toggleDark() }
                action("cup.and.saucer.fill", tr("Stay awake"), tr("Keep awake"), q.awake, named) { q.toggleAwake() }
                action(q.muted ? "speaker.slash.fill" : "speaker.wave.2.fill", tr("Mute"), tr("Mute sound"), q.muted, named) { q.toggleMute() }
                Menu {
                    ForEach([15, 30, 60, 120], id: \.self) { m in Button(durationText(Double(m) * 60)) { q.setSleep(minutes: m) } }
                    if q.sleepAt != nil { Button(tr("Cancel sleep timer")) { q.setSleep(minutes: nil) } }
                } label: { ToggleFace(icon: "moon.zzz.fill", title: named ? tr("Sleep timer") : nil, on: q.sleepAt != nil) }
                    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).help(q.sleepAt.map { tr("Sleeps at %@", $0.clock) } ?? tr("Sleep timer")).accessibilityLabel(tr("Sleep timer"))
            }.frame(maxHeight: .infinity)
        }
        .onAppear { q.refresh() }
        .onReceive(DistributedNotificationCenter.default().publisher(for: .init("AppleInterfaceThemeChangedNotification")).receive(on: RunLoop.main)) { _ in q.refresh() }
    }
    private func action(_ icon: String, _ title: String, _ help: String, _ on: Bool, _ named: Bool, _ run: @escaping () -> Void) -> some View {
        Button(action: run) { ToggleFace(icon: icon, title: named ? title : nil, on: on) }.buttonStyle(.plain).help(help).accessibilityLabel(help).accessibilityAddTraits(on ? .isSelected : [])
    }
}

struct ToggleFace: View {
    let icon: String, title: String?, on: Bool
    @ObservedObject private var prefs = Prefs.shared
    var body: some View {
        VStack(spacing: 1) {
            Image(systemName: icon).font(.system(size: 13, weight: .medium)).foregroundStyle(on ? .black : .white).frame(maxWidth: .infinity).frame(height: title == nil ? 36 : 30).background(on ? prefs.accent : .white.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
            if let title { WidgetLabel(text: title) }
        }.contentShape(Rectangle())
    }
}
