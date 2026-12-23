import AppKit
import SwiftUI

@MainActor final class NotchVM: ObservableObject {
    enum Mode { case closed, open, drop, snap }

    @Published var mode: Mode = .closed
    @Published var module: ModuleID
    @Published var pinned = false
    @Published var hovering = false
    /// While on, widgets and icons can be dragged around and the notch stays open.
    @Published var arranging = false
    @Published var dropHover: String?
    @Published var snapHover: SnapLayout?
    /// Tile frames in the root view's coordinates (top-left origin), for hit testing during a window drag.
    var snapFrames: [SnapLayout: CGRect] = [:]

    let screen: NSScreen
    let screenWidth: CGFloat
    let physical: Bool
    let notch: CGSize

    static let panelSize = CGSize(width: 1120, height: 440)
    static let tabBar: CGFloat = 38

    /// A made-up size stands in for the real screen in tests and pictures.
    init(screen: NSScreen, width: CGFloat? = nil, notch fake: CGSize? = nil) {
        self.screen = screen
        screenWidth = width ?? screen.frame.width
        module = Prefs.shared.d.defaultModule
        if let fake {
            physical = true
            notch = fake
        } else if screen.safeAreaInsets.top > 0, let l = screen.auxiliaryTopLeftArea, let r = screen.auxiliaryTopRightArea {
            physical = true
            notch = CGSize(width: r.minX - l.maxX, height: screen.safeAreaInsets.top)
        } else {
            physical = false
            let bar = screen.frame.maxY - screen.visibleFrame.maxY
            notch = CGSize(width: Prefs.shared.d.virtualNotchWidth, height: bar > 15 ? min(bar, 32) : 26)
        }
    }

    var openWidth: CGFloat { min(780 * Prefs.shared.d.widthScale, Self.panelSize.width - 60, screenWidth - 60) }

    var size: CGSize {
        switch mode {
        case .open: return CGSize(width: openWidth, height: max(notch.height, 34) + module.contentHeight + Self.tabBar + 10)
        case .drop:
            let rows = CGFloat((DropRunner.tiles.count + 6) / 7)
            return CGSize(width: min(max(520, CGFloat(min(DropRunner.tiles.count, 7)) * 92 + 32), screenWidth - 40), height: notch.height + max(1, rows) * 88 + 20)
        case .snap: return CGSize(width: 620, height: notch.height + (Prefs.shared.d.snapLayouts.count > 8 ? 142 : 78))
        case .closed:
            guard let l = LiveCenter.shared.current else {
                // A little larger than the housing when it has a colour to show.
                let c: CGFloat = AmbientColorService.shared.color == nil ? 0 : 1
                return CGSize(width: notch.width + max(c * 12, hovering ? 14 : 0), height: notch.height + max(c * 5, hovering ? 4 : 0))
            }
            if let s = l.layout?.size(notch: notch, screen: screenWidth) { return CGSize(width: s.width + (hovering ? 10 : 0), height: s.height + (hovering ? 3 : 0)) }
            return CGSize(width: notch.width + l.wing * 2 + (hovering ? 10 : 0), height: notch.height + (l.below == nil ? 0 : 24) + (hovering ? 3 : 0))
        }
    }

    func open(_ m: ModuleID? = nil) {
        if let m { module = m } else if mode == .closed, !PermissionCenter.shared.pending.isEmpty, Prefs.shared.isOn(.aiCoding) { module = .aiCoding } else if !Prefs.shared.d.rememberLastModule, mode == .closed { module = Prefs.shared.d.defaultModule }
        if !Prefs.shared.isOn(module) { module = Prefs.shared.enabledModules.first ?? .dashboard }
        if module == .notifications { NotificationsService.shared.unread = 0 }
        guard mode != .open else { return }
        if Prefs.shared.d.haptics { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
        withAnimation(.spring(response: 0.38, dampingFraction: 0.78)) { mode = .open }
    }

    func close() {
        guard mode != .closed else { return }
        withAnimation(.spring(response: 0.34, dampingFraction: 0.9)) { mode = .closed }
        arranging = false
        dropHover = nil
        snapHover = nil
    }

    func select(_ m: ModuleID) {
        if m == .notifications { NotificationsService.shared.unread = 0 }
        withAnimation(.spring(response: 0.32, dampingFraction: 0.85)) { module = m }
    }

    func step(_ delta: Int) {
        let all = Prefs.shared.enabledModules
        guard !all.isEmpty else { return }
        let i = all.firstIndex(of: module) ?? 0
        select(all[(i + delta + all.count) % all.count])
    }
}
