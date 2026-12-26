import AppKit
import SwiftUI

@MainActor final class NotchVM: ObservableObject {
    enum Mode { case closed, open, drop, snap }

    @Published var mode: Mode = .closed
    @Published var module: ModuleID { didSet { if module != oldValue { picking = nil } } }
    @Published var pinned = false
    /// A window lies where the island would reach below the menu bar.
    @Published var crowded = false
    @Published var hovering = false
    /// While on, widgets and icons can be dragged around and the notch stays open.
    @Published var arranging = false { didSet { if arranging { ask(nil) } else { picking = nil } } }
    /// A list to choose from is shown in place of the dashboard.
    enum Picking: Equatable { case widget(WidgetPick), app, action }
    @Published var picking: Picking? { didSet { if picking != oldValue { search.text = "" } } }
    let search = AppSearch()
    let keys = KeyNav()
    /// The question at the bottom of the open notch, and what takes it away when nobody answers.
    @Published private(set) var asking: TimeQuestion?
    private var askingEnds: Task<Void, Never>?
    private var patience = 10.0
    /// What has been chosen for the timer so far, before it starts.
    @MainActor struct Timing { var sleeps = false; var minutes = Prefs.shared.d.timerMinutes }
    @Published var timing = Timing()
    func ask(_ q: TimeQuestion?, seconds: Double = 10) {
        askingEnds?.cancel()
        if asking == nil, q != nil { timing = Timing() }
        patience = seconds
        withAnimation(.easeOut(duration: 0.15)) { asking = q }
        if q != nil { askingEnds = Task { [weak self] in try? await Task.sleep(for: .seconds(seconds)); if !Task.isCancelled { self?.ask(nil) } } }
    }
    /// The bar also lists the modules that are normally left out of it.
    @Published var showingAll = false
    @Published var dropHover: String?
    @Published var snapHover: SnapLayout?
    /// Tile frames in the root view's coordinates (top-left origin), for hit testing during a window drag.
    var snapFrames: [SnapLayout: CGRect] = [:]
    /// Where the buttons to join a call are, in the same coordinates.
    var joins: [String: CGRect] = [:]
    /// The pointer is on such a button of the closed island, or almost.
    func onJoin(_ p: CGPoint) -> Bool { mode == .closed && Calls.shared.waiting && joins.values.contains { $0.insetBy(dx: -5, dy: -6).contains(p) } }

    /// The tallest content since the notch opened, and whether the undo notice was there. Shrinking would pull the bar
    /// from under the pointer, and the notch would close because the pointer seems to have left it.
    @Published private var tallest: CGFloat = 0
    @Published private var hadNotice = false

    let screen: NSScreen
    let physical: Bool
    /// The camera housing and the screen as they are.
    let housing: CGSize
    private let fullWidth: CGFloat

    /// Everything on the island is laid out in its normal size and then enlarged as a whole, so the housing and the
    /// screen count as that much smaller here. Only the window and the mouse use real points.
    var scale: CGFloat { Prefs.shared.d.textSize.scale }
    var notch: CGSize { CGSize(width: housing.width / scale, height: housing.height / scale) }
    var screenWidth: CGFloat { fullWidth / scale }
    /// The size on the screen.
    var realSize: CGSize { let s = size, k = scale; return CGSize(width: s.width * k, height: s.height * k) }

    static let panelSize = CGSize(width: 1120, height: 440)
    static let tabBar: CGFloat = 38
    static let noticeBar: CGFloat = 26

    /// A made-up size stands in for the real screen in tests and pictures.
    init(screen: NSScreen, width: CGFloat? = nil, notch fake: CGSize? = nil) {
        self.screen = screen
        fullWidth = width ?? screen.frame.width
        module = Prefs.shared.d.defaultModule
        if let fake {
            physical = true
            housing = fake
        } else if screen.safeAreaInsets.top > 0, let l = screen.auxiliaryTopLeftArea, let r = screen.auxiliaryTopRightArea {
            physical = true
            housing = CGSize(width: r.minX - l.maxX, height: screen.safeAreaInsets.top)
        } else {
            physical = false
            let bar = screen.frame.maxY - screen.visibleFrame.maxY
            housing = CGSize(width: Prefs.shared.d.virtualNotchWidth, height: bar > 15 ? min(bar, 32) : 26)
        }
    }

    var contentHeight: CGFloat { max(module.contentHeight, tallest) }
    /// Something goes on that has buttons at the bottom of the open notch.
    var strips: Bool { Downloads.shared.strip || Countdown.shared.stage != .off || Calls.shared.waiting }
    private var hasNotice: Bool { arranging || asking != nil || LayoutHistory.shared.notice != nil || strips }
    var noticeHeight: CGFloat { hadNotice || hasNotice ? Self.noticeBar : 0 }

    /// Remembers the current size while the pointer is on the notch.
    func keepSize() {
        guard mode == .open else { return }
        if tallest < module.contentHeight { tallest = module.contentHeight }
        if !hadNotice, hasNotice { hadNotice = true }
    }
    /// The pointer is elsewhere, so the notch may take its natural size again.
    func releaseSize() {
        guard tallest > 0 || hadNotice else { return }
        withAnimation(.spring(response: 0.34, dampingFraction: 0.9)) { tallest = 0; hadNotice = false }
    }

    var openWidth: CGFloat { min(780 * Prefs.shared.d.widthScale, Self.panelSize.width - 60, screenWidth - 60) }

    func layout(_ i: LiveItem, crowded: Bool? = nil) -> IslandLayout? { crowded ?? self.crowded ? i.layout?.inMenuBar : i.layout }
    /// How much room the button to join a call or the numbers of a timer take where the music bars usually are.
    var barsWidth: CGFloat? { LiveCenter.shared.joinsMusic ? JoinButton.width(small: true) : Countdown.shared.counting ? (Countdown.shared.isLong ? 48 : 36) : nil }
    /// An event waits for a long time, so its name makes room too. Short notices and questions keep their text.
    func below(_ i: LiveItem, crowded: Bool? = nil) -> String? {
        if case .event = i.kind, crowded ?? self.crowded { return nil }
        if isLarge(i, crowded: crowded) { return nil }
        return i.below
    }
    /// An update, news about a download or a battery, a call and the end of a timer have a picture and two lines under the camera, or only a small sign beside it when there is no room.
    static let largeSize = CGSize(width: 300, height: 58)
    func isLarge(_ i: LiveItem, crowded: Bool? = nil) -> Bool { !(crowded ?? self.crowded) && (i.kind == .update || i.kind == .bell || i.kind == .power || (i.kind == .call && (Calls.shared.large || Calls.shared.opening)) || (i.kind == .download && Downloads.shared.news != nil)) }
    private func largeSize(_ i: LiveItem, crowded: Bool) -> CGSize? {
        guard isLarge(i, crowded: crowded) else { return nil }
        return CGSize(width: max(Self.largeSize.width + (i.kind == .power ? PowerIsland.extra : i.kind == .call ? CallIsland.extra : 0), notch.width + 24), height: notch.height + Self.largeSize.height)
    }
    /// What the closed island would cover below the menu bar if it did not make room, in real points: how wide and how far down.
    var reachBelow: CGSize? {
        guard let i = LiveCenter.shared.current else { return nil }
        let s = largeSize(i, crowded: false) ?? layout(i, crowded: false)?.size(notch: notch, screen: screenWidth, bars: barsWidth) ?? CGSize(width: notch.width + i.wing * 2, height: notch.height + (below(i, crowded: false) == nil ? 0 : 24))
        return s.height > notch.height + 1 ? CGSize(width: s.width * scale, height: (s.height - notch.height) * scale) : nil
    }

    /// The camera housing has no pixels, so a frame right at its edge would be half hidden there and look uneven.
    /// This much lower, the whole line lies under the housing.
    private var lineRoom: CGFloat { physical && AmbientColorService.shared.color != nil ? IslandFrame.width / 2 + 0.5 : 0 }

    var size: CGSize { size(mode) }
    func size(_ m: Mode) -> CGSize {
        switch m {
        case .open: return CGSize(width: openWidth, height: max(notch.height, 34) + contentHeight + Self.tabBar + 10 + noticeHeight)
        case .drop:
            let rows = CGFloat((DropRunner.tiles.count + 6) / 7)
            return CGSize(width: min(max(520, CGFloat(min(DropRunner.tiles.count, 7)) * 92 + 32), screenWidth - 40), height: notch.height + max(1, rows) * 88 + 20)
        case .snap: return CGSize(width: 620, height: notch.height + (Prefs.shared.d.snapLayouts.count > 8 ? 142 : 78))
        case .closed:
            guard let l = LiveCenter.shared.current else {
                // A little larger than the housing when it has a colour to show.
                let c: CGFloat = AmbientColorService.shared.color == nil && !LiveCenter.shared.light ? 0 : 1
                return CGSize(width: notch.width + max(c * 12, hovering ? 14 : 0), height: notch.height + max(c * 5, hovering ? 4 : 0))
            }
            let s = largeSize(l, crowded: crowded) ?? layout(l)?.size(notch: notch, screen: screenWidth, bars: barsWidth) ?? CGSize(width: notch.width + l.wing * 2, height: notch.height + (below(l) == nil ? 0 : 24))
            return CGSize(width: s.width + (hovering ? 10 : 0), height: max(s.height, notch.height + lineRoom) + (hovering ? 3 : 0))
        }
    }

    /// Where somebody was when the pointer slipped off the notch.
    private struct Place { let module: ModuleID, showingAll: Bool, asking: TimeQuestion?, patience: Double, timing: Timing, left: Date }
    private var place: Place?

    func open(_ m: ModuleID? = nil, now: Date = .now) {
        let asked = !PermissionCenter.shared.pending.isEmpty && Prefs.shared.isOn(.aiCoding)
        let back = m == nil && mode == .closed && !asked ? place.flatMap { now.timeIntervalSince($0.left) <= Unfinished.Kind.place.patience ? $0 : nil } : nil
        if mode == .closed { place = nil; Unfinished.shared.opens(now) }
        if let m { module = m } else if let back { module = back.module } else if mode == .closed, asked { module = .aiCoding } else if !Prefs.shared.d.rememberLastModule, mode == .closed { module = Prefs.shared.d.defaultModule }
        // A module asked for by name opens even when it is not in the bar.
        if !(m == nil && back == nil ? Prefs.shared.enabledModules : Prefs.shared.availableModules).contains(module) { module = Prefs.shared.enabledModules.first ?? .dashboard }
        if module == .notifications { NotificationsService.shared.unread = 0 }
        guard mode != .open else { return }
        Countdown.shared.hush()
        if Prefs.shared.d.haptics { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
        if let back {
            showingAll = back.showingAll
            if let q = back.asking { ask(q, seconds: back.patience); timing = back.timing }
        }
        withAnimation(.spring(response: 0.38, dampingFraction: 0.78)) { mode = .open }
    }

    /// The pointer has left, maybe only by accident. Whoever comes back soon finds everything as it was.
    func slip(now: Date = .now) {
        guard mode == .open else { return close() }
        let p = Place(module: module, showingAll: showingAll, asking: asking, patience: patience, timing: timing, left: now)
        close(slipped: true, now)
        place = p
    }

    func close() { close(slipped: false, .now) }
    private func close(slipped: Bool, _ now: Date) {
        guard mode != .closed else { return }
        place = nil
        if mode == .open { Countdown.shared.read(); Calls.shared.seen(); Unfinished.shared.closes(slipped: slipped, now) }
        withAnimation(.spring(response: 0.34, dampingFraction: 0.9)) { mode = .closed }
        arranging = false
        if asking != nil { ask(nil) }
        showingAll = false
        tallest = 0
        hadNotice = false
        dropHover = nil
        snapHover = nil
    }

    /// Whether a point in the root view is on the island or close to it. Dragging something further away cancels the move.
    func reaches(_ p: CGPoint) -> Bool {
        let w = size.width, all = min(Self.panelSize.width, screen.frame.width / scale)
        return CGRect(x: (all - w) / 2, y: 0, width: w, height: size.height).insetBy(dx: -24, dy: -24).contains(p)
    }

    func pick(_ p: Picking) { withAnimation(.easeOut(duration: 0.15)) { picking = p } }
    func stopPicking() { withAnimation(.easeOut(duration: 0.15)) { picking = nil } }

    func select(_ m: ModuleID) {
        if m == .notifications { NotificationsService.shared.unread = 0 }
        if hovering { keepSize() }
        if asking != nil { ask(nil) }
        withAnimation(.spring(response: 0.32, dampingFraction: 0.85)) { module = m }
    }

    func step(_ delta: Int) {
        let all = Prefs.shared.enabledModules
        guard !all.isEmpty else { return }
        let i = all.firstIndex(of: module) ?? 0
        select(all[(i + delta + all.count) % all.count])
    }
}
