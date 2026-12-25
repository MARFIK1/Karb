import AppKit
import SwiftUI

enum SettingsPane: String, CaseIterable, Identifiable {
    case general, appearance, music, closed, open, files, tools, shortcuts, permissions
    var id: String { rawValue }
    var title: String {
        switch self {
        case .general: tr("General")
        case .appearance: tr("Appearance")
        case .music: tr("Music")
        case .closed: tr("Closed island")
        case .open: tr("Open island")
        case .files: tr("Files and windows")
        case .tools: tr("Tools")
        case .shortcuts: tr("Keyboard shortcuts")
        case .permissions: tr("Permissions")
        }
    }
    var icon: String {
        switch self {
        case .general: "gearshape"
        case .appearance: "paintpalette"
        case .music: "music.note"
        case .closed: "capsule.inset.filled"
        case .open: "rectangle.topthird.inset.filled"
        case .files: "macwindow"
        case .tools: "wrench.and.screwdriver"
        case .shortcuts: "keyboard"
        case .permissions: "lock.shield"
        }
    }
}

/// Which section is shown, and which folded groups are open.
@MainActor final class SettingsState: ObservableObject {
    static let shared = SettingsState()
    @Published var pane: SettingsPane = .general
    @Published var open: Set<String> = []
}

@MainActor enum SettingsWindow {
    private static var window: NSWindow?
    /// Where it was closed, to open it there again.
    private static var place: NSRect?

    /// `fold` is a group to open as well, such as a tool.
    static func show(_ pane: SettingsPane? = nil, fold: String? = nil) {
        if let pane { SettingsState.shared.pane = pane }
        if let fold { SettingsState.shared.open.insert(fold) }
        if window == nil {
            let w = make()
            if let place { w.setFrame(place, display: false) }
            w.finishWhenClosed { place = window?.frame; window = nil }
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    static func make() -> NSWindow {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 780, height: 560), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        w.title = tr("Karb Settings")
        w.isReleasedWhenClosed = false
        w.contentView = NSHostingView(rootView: SettingsView())
        let bar = NSTitlebarAccessoryViewController(), undo = NSHostingView(rootView: Localized { UndoButton() })
        undo.frame.size = undo.fittingSize
        bar.view = undo
        bar.layoutAttribute = .right
        w.addTitlebarAccessoryViewController(bar)
        w.center()
        return w
    }
    static var isKey: Bool { window?.isKeyWindow ?? false }
    static var isOpen: Bool { window?.isVisible ?? false }
}

struct SettingsView: View {
    @ObservedObject private var s = SettingsState.shared
    @ObservedObject private var language = Language.shared
    var body: some View {
        NavigationSplitView {
            List(SettingsPane.allCases, selection: Binding(get: { s.pane }, set: { if let p = $0 { s.pane = p } })) { p in Label(p.title, systemImage: p.icon).tag(p) }
                .id(language.code).navigationSplitViewColumnWidth(200)
        } detail: {
            PaneView(pane: s.pane).id(language.code).navigationTitle(s.pane.title)
        }
        .frame(minWidth: 720, minHeight: 480)
        .environment(\.locale, regionLocale)
    }
}

struct PaneView: View {
    let pane: SettingsPane

    var body: some View {
        Form {
            switch pane {
            case .general: GeneralPane()
            case .appearance: AppearancePane()
            case .music: MusicPane()
            case .closed: ClosedPane()
            case .open: OpenPane()
            case .files: FilesPane()
            case .tools: ToolsPane()
            case .shortcuts: ShortcutsPane()
            case .permissions: PermissionsPane()
            }
        }
        .formStyle(.grouped)
        // A section of its own, or it would open where the last one was scrolled to.
        .id(pane)
        .safeAreaInset(edge: .bottom, spacing: 0) { ResetBar(pane: pane) }
    }
}

/// Offers the defaults only when something differs from them, and the way back right after.
private struct ResetBar: View {
    let pane: SettingsPane
    @ObservedObject private var prefs = Prefs.shared
    @ObservedObject private var history = LayoutHistory.shared
    var body: some View {
        let last = history.steps.last.flatMap { $0.reset?.pane == pane ? $0.what : nil }, changed = SettingsReset.changed(pane, prefs.d)
        if last != nil || changed > 0 {
            VStack(spacing: 0) {
                Divider()
                HStack {
                    Text(last.map { tr("%@. Other sections stay as they were.", $0) } ?? tr("Different from the defaults: %d", changed)).foregroundStyle(.secondary)
                    Spacer()
                    if last != nil { Button(tr("Undo")) { history.undo() } }
                    if changed > 0 { Button(tr("Restore defaults")) { SettingsReset.run(pane) }.help(tr("Only this section. Permissions, language, widgets, icons, city, folders and keys stay.")) }
                }
                .padding(.horizontal, 20).padding(.vertical, 10)
            }
            .background(.bar)
        }
    }
}

/// A row that shows more rows under it.
struct Fold<Content: View>: View {
    let id: String, title: String
    var icon: String?
    var value = ""
    @ViewBuilder let content: () -> Content
    @ObservedObject private var s = SettingsState.shared

    var body: some View {
        let open = s.open.contains(id)
        Button { withAnimation(.easeOut(duration: 0.15)) { if open { s.open.remove(id) } else { s.open.insert(id) } } } label: {
            HStack {
                if let icon { Label(title, systemImage: icon) } else { Text(title) }
                Spacer()
                if !value.isEmpty { Text(value).foregroundStyle(.secondary).lineLimit(1) }
                Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary).rotationEffect(.degrees(open ? 90 : 0))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityValue(open ? tr("Expanded") : tr("Collapsed"))
        if open { Group(content: content).padding(.leading, 14) }
    }
}

/// An explanation under the settings it is about.
struct Caption: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
}
