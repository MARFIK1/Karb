import SwiftUI

/// The apps in the dashboard's Apps widget.
@MainActor enum Launcher {
    nonisolated static let most = 8
    static let screenshot = "/System/Applications/Utilities/Screenshot.app"

    /// What almost everyone uses, for whoever has too little in the Dock.
    static var basics: [String] {
        let web = Demo.active ? nil : URL(string: "https://example.com").flatMap { NSWorkspace.shared.urlForApplication(toOpen: $0).map { DockApps.usual($0.path) } }
        let system = ["Mail", "Messages", "Calendar", "Photos", "Notes", "System Settings"].map { "/System/Applications/\($0).app" }
        return (["/System/Library/CoreServices/Finder.app", web ?? "/Applications/Safari.app"] + system).filter { FileManager.default.fileExists(atPath: $0) }
    }
    static var items: [String] { Prefs.shared.d.launcherItems.isEmpty ? basics : Prefs.shared.d.launcherItems }

    /// A name short enough to sit under an icon.
    static func name(_ path: String) -> String {
        if path.hasSuffix("/System Settings.app") { return tr("Settings") }
        if language != Language.shared.code { language = Language.shared.code; names = [:]; searched = [:] }
        if let n = names[path] { return n }
        var n = Language.appName(path)
        for maker in ["Google ", "Microsoft ", "Adobe "] where n.hasPrefix(maker) { n.removeFirst(maker.count) }
        if n.hasSuffix(" Browser") { n.removeLast(8) }
        names[path] = n
        return n
    }

    /// Everything an app may be called: under its icon, in Finder, and in English.
    static func allNames(_ path: String) -> [String] {
        // First, because it forgets the names in another language.
        var all = [name(path)]
        if let n = searched[path] { return n }
        for n in [Language.appName(path), (path as NSString).lastPathComponent].map({ $0.hasSuffix(".app") ? String($0.dropLast(4)) : $0 }) where !all.contains(n) { all.append(n) }
        searched[path] = all
        return all
    }

    /// Safari in /Applications is a link, whose own icon has an arrow on it.
    static func icon(_ path: String) -> NSImage {
        if let i = icons[path] { return i }
        let i = NSWorkspace.shared.icon(forFile: URL(fileURLWithPath: path).resolvingSymlinksInPath().path)
        icons[path] = i
        return i
    }
    /// Asked for on every step of a drag, so looked up only once.
    private static var names: [String: String] = [:], searched: [String: [String]] = [:], icons: [String: NSImage] = [:]
    private static var language = Language.start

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

    /// Chooses once, so that the icons do not jump about later. A list that somebody made stays as it is.
    static func start() { if Prefs.shared.d.launcherItems.isEmpty { Prefs.shared.d.launcherItems = DockApps.most() } }
    /// Chooses again. False when nothing would change.
    static func fill() -> Bool {
        let new = DockApps.most()
        guard new != Array(items.prefix(most)) else { return false }
        Prefs.shared.change(tr("Apps taken from the Dock")) { $0.launcherItems = new }
        return true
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
    /// Away from the island: letting go there changes nothing.
    var away = false
    static func place(_ i: Int, _ step: CGSize) -> CGSize { CGSize(width: CGFloat(i % columns) * step.width, height: CGFloat(i / columns) * step.height) }

    func target(_ count: Int, _ step: CGSize) -> Int {
        if away { return from }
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

/// Two rows of small things in a widget. While customizing, a click removes one, dragging moves it and "+" adds another.
struct EditableGrid<Item: Hashable, Face: View, Working: View>: View {
    let items: [Item]
    let most: Int
    let editing: Bool
    /// Height of a row with and without names, and the space between rows.
    let named: (row: CGFloat, gap: CGFloat), plain: (row: CGFloat, gap: CGFloat)
    var gap: CGFloat = 4
    /// From the middle of the cell to the minus sign.
    var minus: CGFloat = -14
    let name: (Item) -> String
    /// What it looks like; nil is the "+". The flag says whether there is room for names.
    let face: (Item?, Bool) -> Face
    /// The working control, when not customizing.
    let working: (Item, Bool) -> Working
    let remove: (Item) -> Void, move: (Int, Int) -> Void
    let add: (help: String, run: () -> Void)
    @State private var drag: GridDrag?
    @EnvironmentObject private var vm: NotchVM

    var body: some View {
        GeometryReader { g in
            let roomy = (g.size.width - 3 * gap) / 4 >= 46, size = roomy ? named : plain
            let step = CGSize(width: (g.size.width + gap) / 4, height: size.row + size.gap)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: gap), count: 4), spacing: size.gap) {
                ForEach(Array(items.enumerated()), id: \.element) { i, item in
                    if editing { removable(i, item, roomy, step) } else { working(item, roomy) }
                }
                if editing, items.count < most {
                    Button(action: add.run) { face(nil, roomy) }.buttonStyle(.notch).help(add.help).accessibilityLabel(add.help)
                }
            }.frame(maxHeight: .infinity)
        }
    }

    private func removable(_ i: Int, _ item: Item, _ roomy: Bool, _ step: CGSize) -> some View {
        Button { withAnimation { remove(item) } } label: {
            face(item, roomy).overlay(alignment: .top) {
                if items.count > 1 { Image(systemName: "minus.circle.fill").font(.system(size: 13)).symbolRenderingMode(.palette).foregroundStyle(.black, Color(white: 0.85)).offset(x: minus, y: -4) }
            }
        }
        .buttonStyle(.notch).help(tr("Remove %@", name(item))).accessibilityLabel(tr("Remove %@", name(item)))
        .offset(drag?.offset(i, items.count, step) ?? .zero)
        .zIndex(drag?.from == i ? 1 : 0)
        .animation(drag == nil || drag?.from == i ? nil : Motion.calm(.spring(response: 0.28, dampingFraction: 0.85)), value: drag?.target(items.count, step))
        .highPriorityGesture(DragGesture(minimumDistance: 4, coordinateSpace: .named("root"))
            .onChanged { drag = GridDrag(from: i, by: $0.translation, away: !vm.reaches($0.location)) }
            .onEnded { v in
                let to = GridDrag(from: i, by: v.translation, away: !vm.reaches(v.location)).target(items.count, step)
                drag = nil
                move(i, to)
            })
    }
}

/// Next to the name of the Apps widget while customizing.
struct FillFromDock: View {
    /// Narrow widgets have room only for one word or a symbol.
    enum Room { case full, word, symbol }
    var room = Room.full
    /// Says for a moment that the apps are the right ones already.
    @State private var same = false
    var body: some View {
        Button { var done = false; withAnimation { done = Launcher.fill() }; if done { return }; same = true; Task { try? await Task.sleep(for: .seconds(1.8)); same = false } } label: {
            ZStack {
                Group { if room == .symbol { Image(systemName: "dock.rectangle") } else { Text(room == .word ? "Dock" : tr("Fill from the Dock")) } }.opacity(same ? 0 : 1)
                Group { if room != .full { Image(systemName: "checkmark") } else { Text(tr("Nothing to change")) } }.opacity(same ? 1 : 0)
            }
            .font(.system(size: 10, weight: .semibold)).lineLimit(1).fixedSize().foregroundStyle(.white)
            .padding(.horizontal, 7).frame(height: 18).background(.white.opacity(0.16), in: Capsule()).contentShape(Capsule())
        }
        .buttonStyle(.notch).help(tr("Picks the apps from your Dock that you use most")).accessibilityLabel(same ? tr("Nothing to change") : tr("Fill from the Dock"))
    }
}

struct LauncherWidget: View {
    var editing = false
    @ObservedObject private var prefs = Prefs.shared
    @EnvironmentObject private var vm: NotchVM

    var body: some View {
        EditableGrid(items: Array(Launcher.items.prefix(Launcher.most)), most: Launcher.most, editing: editing, named: (43, 5), plain: (32, 7), name: Launcher.name,
                     face: { p, named in cell(p, named) },
                     working: { p, named in Button { NSWorkspace.shared.open(URL(fileURLWithPath: p)) } label: { cell(p, named) }.buttonStyle(.notch).help(Launcher.name(p)).accessibilityLabel(Launcher.name(p)) },
                     remove: Launcher.remove, move: Launcher.move, add: (tr("Add an app"), { vm.pick(.app) }))
            .onAppear { if editing { SmallIcons.warm(Launcher.installed()) } }
    }

    private func cell(_ path: String?, _ named: Bool) -> some View {
        VStack(spacing: 1) {
            Group {
                if let path { Image(nsImage: Launcher.icon(path)).resizable() } else {
                    Image(systemName: "plus").font(.system(size: 13, weight: .semibold)).frame(maxWidth: .infinity, maxHeight: .infinity).background(.white.opacity(0.15), in: RoundedRectangle(cornerRadius: 8))
                }
            }.frame(width: named ? 30 : 32, height: named ? 30 : 32)
            if named { WidgetLabel(text: path.map(Launcher.name) ?? tr("Add")) }
        }.foregroundStyle(.white).frame(maxWidth: .infinity).contentShape(Rectangle())
    }
}

/// What the user types to find an app.
@MainActor final class AppSearch: ObservableObject {
    @Published var text = ""
    /// Apps that can still be added.
    @Published var apps: [String] = []

    func load() { let have = Set(Launcher.items); apps = Launcher.installed().filter { !have.contains($0) } }

    var found: [String] { Self.match(text, in: apps) }

    static func match(_ text: String, in apps: [String]) -> [String] {
        let q = text.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return apps }
        // Names that start with it come first, then those with such a word, then the rest.
        var ranked: [[String]] = [[], [], []]
        for p in apps {
            let n = Launcher.allNames(p)
            func starts(_ t: some StringProtocol) -> Bool { t.range(of: q, options: [.caseInsensitive, .diacriticInsensitive, .anchored]) != nil }
            if n.contains(where: { starts($0) }) { ranked[0].append(p) } else if n.contains(where: { $0.split(separator: " ").contains { starts($0) } }) { ranked[1].append(p) } else if n.contains(where: { $0.localizedStandardContains(q) }) { ranked[2].append(p) }
        }
        return ranked.flatMap { $0 }
    }
}

struct AppSearchField: View {
    @ObservedObject var search: AppSearch
    @EnvironmentObject private var vm: NotchVM
    @FocusState private var focus: Bool

    var body: some View {
        TextField("", text: $search.text, prompt: Text(tr("Search")).foregroundStyle(.soft(0.45)))
            .textFieldStyle(.plain).font(.system(size: 11.5)).foregroundStyle(.white).focused($focus)
            .padding(.horizontal, 10).frame(maxWidth: 170).frame(height: 22)
            .background(.white.opacity(0.12), in: Capsule()).keyField()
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

struct SmallIcon: View {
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
                Text(name).font(.system(size: 9.5, weight: .medium)).foregroundStyle(on ? .black : .soft(0.85)).lineLimit(1).frame(height: 12)
            }
            .padding(.horizontal, 4)
            .frame(maxWidth: .infinity).frame(height: AppPicker.row - 2)
            .background(on ? Prefs.shared.accent : .white.opacity(next ? 0.16 : 0), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .padding(1)
            .contentShape(Rectangle())
        }
        .buttonStyle(.notch).accessibilityLabel(name)
    }
}

/// The name under an icon in a widget.
struct WidgetLabel: View {
    let text: String
    var body: some View { Text(text).font(.system(size: 9.5, weight: .medium)).foregroundStyle(.soft(0.8)).lineLimit(1).minimumScaleFactor(0.8).frame(height: 12) }
}
