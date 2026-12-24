import AppKit
import Combine
import SwiftUI

final class NotchPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    // AppKit would otherwise push the window below the menu bar.
    override func constrainFrameRect(_ r: NSRect, to screen: NSScreen?) -> NSRect { r }
}

/// The panel overlaps the camera housing, so the usual safe area must not shift the content.
final class FlushHostingView<V: View>: NSHostingView<V> {
    override var safeAreaInsets: NSEdgeInsets { NSEdgeInsets() }
    override var safeAreaRect: NSRect { bounds }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// One notch per screen. The mouse is watched globally, and the panel only accepts clicks
/// while the pointer is over the visible shape, so everything else stays click-through.
@MainActor final class NotchController {
    let vm: NotchVM
    let panel: NotchPanel
    private var openTask: Task<Void, Never>?
    private var closeTask: Task<Void, Never>?
    private var bag: Set<AnyCancellable> = []
    /// Replaced in tests.
    var pointer: () -> NSPoint = { NSEvent.mouseLocation }

    init(screen: NSScreen) {
        vm = NotchVM(screen: screen)
        panel = NotchPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.isMovable = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.hidesOnDeactivate = false
        // Karb is almost never the active app, and macOS hides tooltips of inactive ones.
        panel.allowsToolTipsWhenApplicationIsInactive = true
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        panel.ignoresMouseEvents = true
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.contentView = FlushHostingView(rootView: NotchRootView(vm: vm))
        place()
        applyPrefs()
        panel.orderFrontRegardless()
        vm.$mode.receive(on: RunLoop.main).sink { [weak self] m in
            guard let self else { return }
            if m == .closed, self.panel.isKeyWindow { self.panel.makeFirstResponder(nil); self.panel.resignKey(); if !self.hidden { self.panel.orderFrontRegardless() } }
            self.mouseMoved(self.pointer())
        }.store(in: &bag)
    }

    func place() {
        let f = vm.screen.frame, s = NotchVM.panelSize, w = min(s.width, f.width)
        // On screens with a camera housing the housing centre is authoritative, not the screen centre.
        let mid = vm.screen.auxiliaryTopLeftArea.map { $0.maxX + vm.notch.width / 2 } ?? f.midX
        panel.setFrame(NSRect(x: mid - w / 2, y: f.maxY - s.height - Prefs.shared.d.verticalNudge, width: w, height: s.height), display: true)
    }

    func applyPrefs() {
        let p = Prefs.shared.d
        panel.sharingType = p.hideFromCapture ? .none : .readOnly
        var b: NSWindow.CollectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        b.insert(p.showInFullscreen ? .fullScreenAuxiliary : .fullScreenNone)
        panel.collectionBehavior = b
        place()
    }

    /// Visible shape in screen coordinates, extended upward so the very top pixel row counts.
    private var shape: NSRect {
        let s = vm.size
        return NSRect(x: panel.frame.midX - s.width / 2, y: panel.frame.maxY - s.height, width: s.width, height: s.height + 6)
    }
    private var editing: Bool { panel.isKeyWindow && panel.firstResponder is NSTextView }

    /// While a menu is open the notch stays as it is. Every change of it would redraw the menu too, which makes the
    /// pointer stutter, and a menu reaching past the edge does not mean that the user has left.
    static var menuOpen = false

    func mouseMoved(_ p: NSPoint) {
        guard !hidden, !Self.menuOpen else { return }
        let inside = shape.contains(p)
        if panel.ignoresMouseEvents == inside { panel.ignoresMouseEvents = !inside }
        if vm.hovering != inside { withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) { vm.hovering = inside } }
        switch vm.mode {
        case .closed:
            if inside, Prefs.shared.d.openOnHover, NSEvent.pressedMouseButtons == 0 {
                guard openTask == nil else { return }
                openTask = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(Prefs.shared.d.hoverDelay))
                    guard let self, !Task.isCancelled else { return }
                    self.openTask = nil
                    if self.shape.contains(self.pointer()), self.vm.mode == .closed { self.vm.open() }
                }
            } else { openTask?.cancel(); openTask = nil }
        case .open:
            if inside { vm.keepSize() } else if NSEvent.pressedMouseButtons == 0, !shape.insetBy(dx: -14, dy: -14).contains(p) { vm.releaseSize() }
            if shape.insetBy(dx: -14, dy: -14).contains(p) || vm.pinned || vm.arranging || editing || NSEvent.pressedMouseButtons != 0 {
                closeTask?.cancel(); closeTask = nil
            } else if closeTask == nil {
                closeTask = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(Prefs.shared.d.closeDelay))
                    guard let self, !Task.isCancelled else { return }
                    self.closeTask = nil
                    if !self.vm.pinned, !self.vm.arranging, !self.editing, self.vm.mode == .open { self.vm.close() }
                }
            }
        case .drop, .snap: break
        }
    }

    /// A click elsewhere ends text editing and customizing, and closes the notch.
    func clickedOutside(_ p: NSPoint) {
        guard vm.mode == .open, !shape.contains(p) else { return }
        if !vm.pinned { vm.close() } else if vm.arranging { withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { vm.arranging = false } }
    }

    func fileDrag(_ p: NSPoint) {
        guard !hidden else { return }
        let near = NSRect(x: panel.frame.midX - 260, y: panel.frame.maxY - 90, width: 520, height: 100).contains(p)
        if vm.mode != .drop, near { withAnimation(.spring(response: 0.36, dampingFraction: 0.78)) { vm.mode = .drop } }
        if vm.mode == .drop {
            let over = shape.insetBy(dx: -30, dy: -30).contains(p)
            panel.ignoresMouseEvents = !over
            if !over { vm.close() }
        }
    }

    func windowDrag(_ p: NSPoint) {
        guard !hidden else { return }
        let zone = NSRect(x: panel.frame.midX - 330, y: panel.frame.maxY - 60, width: 660, height: 70)
        if vm.mode != .snap, zone.contains(p) { withAnimation(.spring(response: 0.36, dampingFraction: 0.78)) { vm.mode = .snap } }
        guard vm.mode == .snap else { return }
        guard shape.insetBy(dx: -40, dy: -40).contains(p) else { vm.close(); return }
        let local = CGPoint(x: p.x - panel.frame.minX, y: panel.frame.maxY - p.y)
        let hit = vm.snapFrames.first { $0.value.contains(local) }?.key
        if hit != vm.snapHover {
            vm.snapHover = hit
            if hit != nil, Prefs.shared.d.haptics { NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now) }
        }
    }

    func dragEnded() {
        if vm.mode == .snap {
            if let l = vm.snapHover { SnapService.shared.drop(l, on: vm.screen) }
            vm.close()
        } else if vm.mode == .drop {
            // Give the drop itself time to arrive before the tiles disappear.
            Task { try? await Task.sleep(for: .milliseconds(350)); if vm.mode == .drop { vm.close() } }
        }
    }

    /// Off the screen and deaf to the mouse, because the user hid it or a full-screen video plays.
    private(set) var hidden = false
    func setHidden(_ on: Bool, animated: Bool = true) {
        guard on != hidden else { return }
        hidden = on
        if on {
            openTask?.cancel(); openTask = nil
            panel.ignoresMouseEvents = true
            vm.pinned = false; vm.hovering = false; vm.close()
        } else { panel.orderFrontRegardless() }
        NSAnimationContext.runAnimationGroup({ c in
            c.duration = animated ? 0.25 : 0
            panel.animator().alphaValue = on ? 0 : 1
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated { if let self, self.hidden { self.panel.orderOut(nil) } }
        })
        if !on { mouseMoved(pointer()) }
    }

    func destroy() { openTask?.cancel(); closeTask?.cancel(); bag = []; panel.close() }
}

/// Owns all notches and routes mouse, drag and hot key events to them.
@MainActor final class NotchManager {
    static let shared = NotchManager()
    private(set) var notches: [NotchController] = []
    private var monitors: [Any] = []
    private var dragCount = 0
    private var fileDragging = false
    private var bag: Set<AnyCancellable> = []
    private var pointerTimer: Timer?
    private var snoozeTimer: Timer?
    private(set) var snoozedUntil: Date?
    private(set) var hiddenByUser = false
    /// The user brought the island back over a video, until that app leaves full screen.
    private var shownOverVideo = false
    /// Full-screen apps, by display, in which a video has played. Pausing it does not bring the island back.
    private var videos: [CGDirectDisplayID: String] = [:]
    private var fullscreenTimer: Timer?

    func start() {
        rebuild()
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .debounce(for: .milliseconds(400), scheduler: RunLoop.main).sink { [weak self] _ in self?.rebuild() }.store(in: &bag)
        Prefs.shared.$d.map { "\($0.screenMode)\($0.virtualNotchWidth)" }.removeDuplicates().dropFirst()
            .receive(on: RunLoop.main).sink { [weak self] _ in self?.rebuild() }.store(in: &bag)
        Prefs.shared.$d.map { "\($0.hideFromCapture)\($0.showInFullscreen)\($0.verticalNudge)" }.removeDuplicates().dropFirst()
            .receive(on: RunLoop.main).sink { [weak self] _ in self?.notches.forEach { $0.applyPrefs() } }.store(in: &bag)

        let ws = NSWorkspace.shared.notificationCenter
        for n in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didActivateApplicationNotification] {
            ws.publisher(for: n).receive(on: RunLoop.main).sink { [weak self] _ in self?.checkFullscreen() }.store(in: &bag)
        }
        MediaService.shared.$playing.removeDuplicates().dropFirst().receive(on: RunLoop.main).sink { [weak self] _ in self?.checkFullscreen() }.store(in: &bag)
        Prefs.shared.$d.map(\.hideOverVideo).removeDuplicates().dropFirst().receive(on: RunLoop.main).sink { [weak self] _ in self?.checkFullscreen() }.store(in: &bag)

        NotificationCenter.default.publisher(for: NSMenu.didBeginTrackingNotification).sink { _ in NotchController.menuOpen = true }.store(in: &bag)

        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDown, .leftMouseDragged, .leftMouseUp, .rightMouseDown]
        if let g = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] e in self?.global(e.type) }) { monitors.append(g) }
        if let l = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseUp, .keyDown], handler: { [weak self] e in
            guard let self else { return e }
            if e.type == .keyDown {
                if e.keyCode == 53, let n = self.notches.first(where: { $0.panel === e.window }) { if n.vm.picking != nil { n.vm.stopPicking(); return nil }; n.vm.pinned = false; n.vm.close(); return nil }
            } else { self.moved() }
            return e
        }) { monitors.append(l) }
        // While a notch is open the pointer may leave without another app receiving a move event.
        pointerTimer = Timer.scheduledTimer(withTimeInterval: 0.15, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                // This timer rests while a menu is open, so if it runs, there is none.
                NotchController.menuOpen = false
                if NSEvent.pressedMouseButtons == 0 { self.notches.filter { $0.vm.mode == .drop || $0.vm.mode == .snap }.forEach { $0.dragEnded() } }
                if self.notches.contains(where: { $0.vm.mode == .open || $0.vm.hovering }) { self.moved() }
            }
        }
        pointerTimer?.tolerance = 0.05
    }

    private func moved() { let p = NSEvent.mouseLocation; notches.forEach { $0.mouseMoved(p) } }

    private func global(_ type: NSEvent.EventType) {
        let p = NSEvent.mouseLocation
        switch type {
        case .mouseMoved: moved()
        case .leftMouseDown, .rightMouseDown:
            dragCount = NSPasteboard(name: .drag).changeCount
            fileDragging = false
            // A click that only puts away a menu is not meant for what is behind it.
            if !NotchController.menuOpen { notches.forEach { $0.clickedOutside(p) } }
            if type == .leftMouseDown { SnapService.shared.mouseDown(at: p) }
        case .leftMouseDragged:
            if !fileDragging {
                let pb = NSPasteboard(name: .drag)
                if pb.changeCount != dragCount { dragCount = pb.changeCount; fileDragging = pb.types?.contains(.fileURL) ?? false }
            }
            if fileDragging { if !Prefs.shared.d.dropActions.isEmpty { notches.forEach { $0.fileDrag(p) } } } else {
                SnapService.shared.mouseDragged()
                if SnapService.shared.dragging { notches.forEach { $0.windowDrag(p) } }
            }
        case .leftMouseUp:
            notches.forEach { $0.dragEnded() }
            fileDragging = false
            SnapService.shared.end()
            moved()
        default: break
        }
    }

    func rebuild() {
        notches.forEach { $0.destroy() }
        notches = []
        guard snoozedUntil == nil else { return }
        let all = NSScreen.screens
        let chosen: [NSScreen] = switch Prefs.shared.d.screenMode {
        case .all: all
        case .main: Array(all.prefix(1))
        case .builtin: all.filter(\.isBuiltin).isEmpty ? Array(all.prefix(1)) : all.filter(\.isBuiltin)
        }
        notches = chosen.map(NotchController.init)
        checkFullscreen(animated: false)
    }

    // MARK: Hiding

    /// Nothing of the island is on any screen.
    var hidden: Bool { hiddenByUser || (!notches.isEmpty && notches.allSatisfy(\.hidden)) }

    /// The shortcut and the menu command. While a video hides the island, this brings it back.
    func toggleHidden() {
        if snoozedUntil != nil { hiddenByUser = false; wake(); return }
        if hiddenByUser || notches.contains(where: \.hidden) { reveal() } else { hiddenByUser = true; shownOverVideo = false; checkFullscreen() }
    }
    private func reveal() {
        guard hiddenByUser || notches.contains(where: \.hidden) else { return }
        hiddenByUser = false
        shownOverVideo = true
        checkFullscreen()
    }

    func checkFullscreen(animated: Bool = true) {
        let watch = Prefs.shared.d.hideOverVideo
        var full = false
        for n in notches {
            let id = n.vm.screen.displayID, s = watch ? Fullscreen.probe(n.vm.screen) : nil
            if let s { full = true; if s.video { videos[id] = s.key } else if videos[id] != s.key { videos[id] = nil } } else { videos[id] = nil }
        }
        if !full { shownOverVideo = false }
        for n in notches { n.setHidden(hiddenByUser || (videos[n.vm.screen.displayID] != nil && !shownOverVideo), animated: animated) }
        // A video can start or stop without any notice, so look again now and then, but only over a full-screen app.
        if full, fullscreenTimer == nil {
            fullscreenTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in Task { @MainActor in self?.checkFullscreen() } }
            fullscreenTimer?.tolerance = 0.5
        } else if !full { fullscreenTimer?.invalidate(); fullscreenTimer = nil }
    }

    /// The notch on the screen with the pointer, or the first one.
    var active: NotchController? { notches.first { $0.vm.screen.frame.contains(NSEvent.mouseLocation) } ?? notches.first }

    func show(_ m: ModuleID, focus: Bool = false) {
        reveal()
        guard let n = active else { return }
        n.vm.open(m)
        n.vm.pinned = true
        if focus { n.panel.makeKey() }
    }

    func toggle() {
        reveal()
        guard let n = active else { return }
        if n.vm.mode == .open { n.vm.pinned = false; n.vm.close() } else { n.vm.open(); n.vm.pinned = true }
    }

    func snooze() {
        if snoozedUntil != nil { wake(); return }
        let s = Double(Prefs.shared.d.snoozeMinutes) * 60
        snoozedUntil = .now.addingTimeInterval(s)
        rebuild()
        snoozeTimer = Timer.scheduledTimer(withTimeInterval: s, repeats: false) { [weak self] _ in Task { @MainActor in self?.wake() } }
    }
    func wake() { snoozeTimer?.invalidate(); snoozedUntil = nil; rebuild() }
}
