import AppKit
import SwiftUI

/// Moving through the open notch with the arrow keys. Nothing here exists until the first arrow is pressed: only then does every
/// button put down a mark that says where it is, so using the mouse costs nothing.
@MainActor final class KeyNav: ObservableObject {
    @Published fileprivate(set) var on = false
    @Published fileprivate(set) var focused: UUID?
    /// Where the outline was last, for when its button went away.
    fileprivate var last: CGRect?
    private weak var view: NSView?
    /// The module on show. The one before it is still there while it fades away, and does not count.
    var current: () -> ModuleID? = { nil }
    private var waiting: Task<Void, Never>?

    enum Way { case left, right, up, down }

    func off() { waiting?.cancel(); waiting = nil; if on { on = false }; if focused != nil { focused = nil }; last = nil }

    func move(_ way: Way, in view: NSView) {
        self.view = view
        guard on else { on = true; settle(); return }
        guard waiting == nil else { return }
        let all = marks()
        guard let from = all.first(where: { $0.id == focused })?.place ?? last else { choose(first(all)); return }
        let scroll = all.first { $0.id == focused }?.enclosingScrollView
        // A list is gone through to its end. From elsewhere only what can be seen in it counts.
        let near = all.filter { $0.id != focused && $0.enclosingScrollView === scroll && scroll != nil }
        choose(Self.next(from, way, near.map(\.place)).map { near[$0] } ?? {
            let seen = all.filter { $0.id != focused && $0.seen }
            return Self.next(from, way, seen.map(\.place)).map { seen[$0] }
        }())
    }

    /// Runs what the outline is on.
    func press() -> Bool {
        guard on, let m = marks().first(where: { $0.id == focused }) else { return false }
        m.press()
        // The button may be gone now, with a different list in its place.
        waiting?.cancel(); waiting = nil
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(380))
            guard let self, self.on, self.waiting == nil, let v = self.view, !(v.window?.firstResponder is NSText) else { return }
            let all = self.marks()
            if !all.contains(where: { $0.id == self.focused }) { self.choose(self.first(all)) }
        }
        return true
    }

    /// Back from a text field to the outline.
    func leaveField(in view: NSView) { self.view = view; view.window?.makeFirstResponder(nil) }

    /// The marks appear with the next drawing, not at once.
    private func settle() {
        waiting?.cancel()
        waiting = Task { [weak self] in
            for _ in 0..<20 {
                try? await Task.sleep(for: .milliseconds(12))
                guard let self, !Task.isCancelled else { return }
                if let m = self.first(self.marks()) { self.choose(m); break }
            }
            self?.waiting = nil
        }
    }

    private func choose(_ m: KeyMark.Spot?) {
        guard let m else { return }
        if m.enclosingScrollView != nil { m.scrollToVisible(m.bounds.insetBy(dx: -8, dy: -8)) }
        focused = m.id; last = m.place
    }

    /// The top left one of the module, not of the bar above it.
    private func first(_ all: [KeyMark.Spot]) -> KeyMark.Spot? {
        let seen = all.filter(\.seen), main = seen.filter { $0.module != nil }
        return (main.isEmpty ? seen : main).min { a, b in abs(a.place.maxY - b.place.maxY) > 12 ? a.place.maxY > b.place.maxY : a.place.minX < b.place.minX }
    }

    private func marks() -> [KeyMark.Spot] {
        var out: [KeyMark.Spot] = []
        let now = current()
        func walk(_ v: NSView) { if let s = v as? KeyMark.Spot { if s.usable, s.module == nil || s.module == now { out.append(s) } } else if !v.isHidden { v.subviews.forEach(walk) } }
        if let view { walk(view) }
        return out
    }
    var count: Int { marks().count }
    var focusedModule: ModuleID? { marks().first { $0.id == focused }?.module }
    var places: [UUID: CGRect] { Dictionary(uniqueKeysWithValues: marks().map { ($0.id, $0.place) }) }

    /// The closest one that way. Left and right stay in the row. The origin is at the bottom left.
    nonisolated static func next(_ from: CGRect, _ way: Way, _ all: [CGRect]) -> Int? {
        func gap(_ a: ClosedRange<CGFloat>, _ b: ClosedRange<CGFloat>) -> CGFloat { max(0, max(a.lowerBound, b.lowerBound) - min(a.upperBound, b.upperBound)) }
        let flat = way == .left || way == .right
        var best: (Int, CGFloat)?
        for (i, r) in all.enumerated() where r.width > 0 && r.height > 0 {
            let dx = r.midX - from.midX, dy = r.midY - from.midY
            let along = switch way { case .left: -dx; case .right: dx; case .up: dy; case .down: -dy }
            let aside = flat ? gap(from.minY...from.maxY, r.minY...r.maxY) : gap(from.minX...from.maxX, r.minX...r.maxX)
            guard along > 5, !flat || aside < 8 else { continue }
            let score = along + aside * 2 + abs(flat ? dy : dx) * 0.3
            if best == nil || score < best!.1 { best = (i, score) }
        }
        return best?.0
    }
}

private struct KeyNavKey: EnvironmentKey { static let defaultValue: KeyNav? = nil }
private struct KeyModuleKey: EnvironmentKey { static let defaultValue: ModuleID? = nil }
extension EnvironmentValues {
    /// Nil outside the notch, so the same buttons in windows and on the lock screen have no marks.
    var keyNav: KeyNav? { get { self[KeyNavKey.self] } set { self[KeyNavKey.self] = newValue } }
    /// Set in the module itself, where the outline starts, and not in the bars around it.
    var keyModule: ModuleID? { get { self[KeyModuleKey.self] } set { self[KeyModuleKey.self] = newValue } }
}

/// Every button in the notch uses this style: it looks like `.plain` and can be reached with the arrow keys.
struct NotchButtonStyle: PrimitiveButtonStyle {
    func makeBody(configuration c: Configuration) -> some View { Button(c).buttonStyle(.plain).keyTarget { c.trigger() } }
}
extension PrimitiveButtonStyle where Self == NotchButtonStyle { static var notch: NotchButtonStyle { NotchButtonStyle() } }

extension View {
    /// Lets the arrow keys reach something that is not a button.
    func keyTarget(_ action: @escaping () -> Void) -> some View { modifier(KeyMark(action: action)) }
    /// Return starts typing in the field.
    func keyField() -> some View { modifier(KeyMark(action: nil)) }
}

struct KeyMark: ViewModifier {
    /// Nil for a text field.
    let action: (() -> Void)?
    @Environment(\.keyNav) private var nav

    func body(content: Content) -> some View {
        content.overlay { if let nav { Live(nav: nav, action: action).allowsHitTesting(false).accessibilityHidden(true) } }
    }

    private struct Live: View {
        @ObservedObject var nav: KeyNav
        let action: (() -> Void)?
        @State private var id = UUID()
        @Environment(\.isEnabled) private var enabled
        @Environment(\.keyModule) private var module
        var body: some View {
            if nav.on {
                Mark(id: id, module: module, usable: enabled, action: action)
                if nav.focused == id { Outline() }
            }
        }
    }

    private struct Outline: View {
        @ObservedObject private var prefs = Prefs.shared
        var body: some View { RoundedRectangle(cornerRadius: 13).stroke(prefs.accent, lineWidth: 2).padding(-3) }
    }

    private struct Mark: NSViewRepresentable {
        let id: UUID, module: ModuleID?, usable: Bool, action: (() -> Void)?
        func makeNSView(context: Context) -> Spot { Spot() }
        func updateNSView(_ v: Spot, context: Context) { v.id = id; v.module = module; v.usable = usable; v.action = action }
    }

    final class Spot: NSView {
        var id = UUID(), module: ModuleID?, usable = true
        var action: (() -> Void)?
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override var acceptsFirstResponder: Bool { false }
        var place: CGRect { convert(bounds, to: nil) }
        var seen: Bool { !visibleRect.isEmpty }
        @MainActor func press() { if let action { action() } else { startTyping() } }
        /// The field lies under this mark.
        private func startTyping() {
            if let f = fieldHere { window?.makeFirstResponder(f) }
        }
    }
}

extension NSView {
    /// The text field in the same place as this view.
    var fieldHere: NSView? {
        let mine = convert(bounds, to: nil)
        func find(_ v: NSView) -> NSView? {
            if (v as? NSTextField)?.isEditable == true || (v as? NSTextView)?.isEditable == true, v.convert(v.bounds, to: nil).intersects(mine) { return v }
            for s in v.subviews { if let f = find(s) { return f } }
            return nil
        }
        return window?.contentView.flatMap(find)
    }
}
