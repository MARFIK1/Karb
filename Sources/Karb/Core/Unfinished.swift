import AppKit
import SwiftUI

/// What was begun in the open notch. The pointer slips off it easily, and whoever comes back should find everything as it was.
@MainActor final class Unfinished {
    static let shared = Unfinished()

    enum Kind: CaseIterable {
        /// Where somebody was and what they had chosen. After a while the notch begins at its start again.
        case place
        /// Nobody wants to type a sentence twice.
        case text
        /// Seconds since the notch closed.
        var patience: Double { self == .place ? 30 : 600 }
    }
    private var kept: [Kind: [String: Any]] = [:]
    private var closed: Date?

    subscript(name: String, kind: Kind) -> Any? {
        get { kept[kind]?[name] }
        set { kept[kind, default: [:]][name] = newValue }
    }

    func opens(_ now: Date = .now) {
        guard let c = closed else { return }
        for k in Kind.allCases where now.timeIntervalSince(c) > k.patience { kept[k] = nil }
        closed = nil
    }
    /// Closed on purpose, only the text stays.
    func closes(slipped: Bool, _ now: Date = .now) {
        closed = now
        if !slipped { kept[.place] = nil }
    }
}

/// Like @State, but still there when the notch opens again soon.
@MainActor @propertyWrapper struct Kept<T>: DynamicProperty {
    @State private var value: T
    private let name: String
    private let kind: Unfinished.Kind

    init(wrappedValue: T, _ name: String, _ kind: Unfinished.Kind = .place) {
        self.name = name
        self.kind = kind
        _value = State(initialValue: Unfinished.shared[name, kind] as? T ?? wrappedValue)
    }
    var wrappedValue: T {
        get { value }
        nonmutating set { value = newValue; Unfinished.shared[name, kind] = newValue }
    }
    var projectedValue: Binding<T> { Binding(get: { value }, set: { wrappedValue = $0 }) }
}

extension View {
    /// Goes into a list that scrolls, and brings it back to the same place.
    func keepsScroll(_ name: String) -> some View { background(ScrollKeeper(name: name)) }
}

private struct ScrollKeeper: NSViewRepresentable {
    let name: String
    func makeNSView(context: Context) -> Mark { Mark(name) }
    func updateNSView(_ v: Mark, context: Context) {}

    final class Mark: NSView {
        private let name: String
        init(_ name: String) { self.name = "scroll " + name; super.init(frame: .zero) }
        required init?(coder: NSCoder) { nil }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            NotificationCenter.default.removeObserver(self)
            guard window != nil else { return }
            // The list has its height only after this.
            DispatchQueue.main.async { [weak self] in self?.follow() }
        }
        private func follow() {
            guard window != nil, let s = enclosingScrollView else { return }
            guard let y = Unfinished.shared[name, .place] as? CGFloat, y > 1 else { return listen(s) }
            scroll(s, y)
            // The notch grows while it opens, which moves the list by a few points.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [weak self] in
                guard let self, self.window != nil, let s = self.enclosingScrollView else { return }
                if abs(s.contentView.bounds.minY - y) < 20 { self.scroll(s, y) }
                self.listen(s)
            }
        }
        private func scroll(_ s: NSScrollView, _ y: CGFloat) {
            let clip = s.contentView, most = (s.documentView?.frame.height ?? 0) - clip.bounds.height
            clip.scroll(to: NSPoint(x: clip.bounds.minX, y: max(0, min(y, most))))
            s.reflectScrolledClipView(clip)
        }
        private func listen(_ s: NSScrollView) {
            Unfinished.shared[name, .place] = s.contentView.bounds.minY
            s.contentView.postsBoundsChangedNotifications = true
            NotificationCenter.default.addObserver(self, selector: #selector(moved), name: NSView.boundsDidChangeNotification, object: s.contentView)
        }
        @objc private func moved(_ n: Notification) {
            if let clip = n.object as? NSClipView { Unfinished.shared[name, .place] = clip.bounds.minY }
        }
    }
}
