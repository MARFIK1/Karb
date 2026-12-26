import AppKit
import Combine
import SwiftUI

final class NotchPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    /// Letters are drawn for the size they end up at. Without this, enlarging the island would blur them.
    var density: CGFloat = 1
    override var backingScaleFactor: CGFloat { super.backingScaleFactor * density }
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
    let sensor = PointerSensor(level: NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 2))
    private var openTask: Task<Void, Never>?
    private var closeTask: Task<Void, Never>?
    private var bag: Set<AnyCancellable> = []
    /// The notch is larger than usual or under the pointer, so somebody has to notice when the pointer leaves.
    var busy: Bool { vm.mode != .closed || vm.hovering }
    var onBusy: () -> Void = {}
    /// Replaced in tests.
    var pointer: () -> NSPoint = { NSEvent.mouseLocation }
    /// While a button is held, something is being dragged. Replaced in tests, or they would depend on whoever uses the Mac meanwhile.
    static var pressed: () -> Bool = { NSEvent.pressedMouseButtons != 0 }

    init(screen: NSScreen) {
        vm = NotchVM(screen: screen)
        panel = NotchPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView], backing: .buffered, defer: false)
        panel.density = vm.scale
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
        vm.keys.current = { [weak vm] in vm?.module }
        // Before it gets its contents: in a window without a size they are laid out in the wrong place, and if the island opens
        // right then, the way to the right one becomes part of the animation and widgets show outside the black shape.
        place()
        panel.contentView = FlushHostingView(rootView: Localized { [vm] in NotchRootView(vm: vm) })
        applyPrefs()
        sensor.orderFrontRegardless()
        panel.orderFrontRegardless()
        vm.$mode.receive(on: RunLoop.main).sink { [weak self] m in
            guard let self else { return }
            if m != .open { self.vm.keys.off() }
            if m == .closed, self.panel.isKeyWindow { self.panel.makeFirstResponder(nil); self.panel.resignKey(); if !self.hidden { self.panel.orderFrontRegardless() } }
            self.mouseMoved(self.pointer())
        }.store(in: &bag)
        LiveCenter.shared.objectWillChange.merge(with: Downloads.shared.objectWillChange, Countdown.shared.objectWillChange, Power.shared.objectWillChange, Calls.shared.objectWillChange).receive(on: RunLoop.main).sink { [weak self] _ in self?.placeSensor() }.store(in: &bag)
        vm.$mode.map { $0 != .closed }.combineLatest(vm.$hovering).map { $0 || $1 }.removeDuplicates().sink { [weak self] in if $0 { self?.onBusy() } }.store(in: &bag)
    }

    func place() {
        let f = vm.screen.frame, k = vm.scale, h = NotchVM.panelSize.height * k, w = min(NotchVM.panelSize.width * k, f.width)
        // On screens with a camera housing the housing centre is authoritative, not the screen centre.
        let mid = vm.screen.auxiliaryTopLeftArea.map { $0.maxX + vm.housing.width / 2 } ?? f.midX
        panel.setFrame(NSRect(x: mid - w / 2, y: f.maxY - h - Prefs.shared.d.verticalNudge, width: w, height: h), display: true)
        placeSensor()
    }

    func applyPrefs() {
        let p = Prefs.shared.d
        panel.sharingType = p.hideFromCapture ? .none : .readOnly
        var b: NSWindow.CollectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        b.insert(p.showInFullscreen ? .fullScreenAuxiliary : .fullScreenNone)
        panel.collectionBehavior = b
        sensor.collectionBehavior = b
        place()
    }

    /// Two looks in a row without a window let the island grow again, so that switching between windows does not make it jump.
    private var clearLooks = 0
    /// `windows` is asked only when the island would reach below the menu bar.
    func makeRoom(_ windows: () -> [CGRect], animated: Bool = true) {
        var taken = false
        if Prefs.shared.d.makeRoom, !hidden, let r = vm.reachBelow {
            let first = NSScreen.screens.first?.frame.maxY ?? 0
            taken = Underneath.taken(CGRect(x: panel.frame.midX - r.width / 2, y: first - panel.frame.maxY + vm.housing.height, width: r.width, height: r.height), by: windows())
        }
        clearLooks = taken ? 0 : clearLooks + 1
        let on = taken || (vm.crowded && clearLooks < 2 && Prefs.shared.d.makeRoom)
        guard on != vm.crowded else { return }
        withAnimation(animated ? .spring(response: 0.34, dampingFraction: 0.86) : nil) { vm.crowded = on }
        placeSensor()
    }

    /// Visible shape in screen coordinates, extended upward so the very top pixel row counts.
    private var shape: NSRect {
        let s = vm.realSize
        return NSRect(x: panel.frame.midX - s.width / 2, y: panel.frame.maxY - s.height, width: s.width, height: s.height + 6)
    }
    private var editing: Bool { panel.isKeyWindow && panel.firstResponder is NSTextView }

    /// While a menu is open the notch stays as it is. Every change of it would redraw the menu too, which makes the
    /// pointer stutter, and a menu reaching past the edge does not mean that the user has left.
    static var menuOpen = false

    /// The mouse moves all the time and all over the screen. A closed island that the pointer has already left cares only about
    /// what is around it. No larger than that: an app loses the pointer for a moment where this begins, and a menu on a web page
    /// that opens under the pointer would close.
    private var zone: NSRect {
        let s = vm.size(.closed), w = min(panel.frame.width, s.width * vm.scale + 120), h = s.height * vm.scale + 40
        return NSRect(x: panel.frame.midX - w / 2, y: panel.frame.maxY - h, width: w, height: h)
    }
    /// The island changes its size with the song or when it makes room for a window.
    func placeSensor() { let z = zone; if sensor.frame != z { sensor.setFrame(z, display: false) } }
    func cares(about p: NSPoint) -> Bool {
        guard !hidden else { return false }
        guard vm.mode == .closed, !vm.hovering, openTask == nil, panel.ignoresMouseEvents else { return true }
        let z = zone
        return p.y > z.minY && p.x > z.minX && p.x < z.maxX
    }

    /// The pointer rests where a call can be joined.
    func onJoin(_ p: NSPoint) -> Bool { !hidden && vm.onJoin(CGPoint(x: (p.x - panel.frame.minX) / vm.scale, y: (panel.frame.maxY - p.y) / vm.scale)) }
    /// A call is opening, and the pointer has only just pressed the button. It must leave the island before that opens again.
    private var joined = false

    func mouseMoved(_ p: NSPoint) {
        guard !hidden, !Self.menuOpen else { return }
        let inside = shape.contains(p)
        joined = inside && vm.mode == .closed && (joined || Calls.shared.opening)
        if panel.ignoresMouseEvents == inside { panel.ignoresMouseEvents = !inside }
        if vm.hovering != inside { withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) { vm.hovering = inside } }
        if inside { Countdown.shared.hush() }
        switch vm.mode {
        case .closed:
            if inside, Prefs.shared.d.openOnHover, !Self.pressed(), !joined, !onJoin(p) {
                guard openTask == nil else { return }
                openTask = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(Prefs.shared.d.hoverDelay))
                    guard let self, !Task.isCancelled else { return }
                    self.openTask = nil
                    if self.shape.contains(self.pointer()), !self.onJoin(self.pointer()), self.vm.mode == .closed { self.vm.open() }
                }
            } else { openTask?.cancel(); openTask = nil }
        case .open:
            if inside { vm.keepSize() } else if !Self.pressed(), !shape.insetBy(dx: -14, dy: -14).contains(p) { vm.releaseSize() }
            if shape.insetBy(dx: -14, dy: -14).contains(p) || vm.pinned || vm.arranging || editing || Self.pressed() {
                closeTask?.cancel(); closeTask = nil
            } else if closeTask == nil {
                closeTask = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(Prefs.shared.d.closeDelay))
                    guard let self, !Task.isCancelled else { return }
                    self.closeTask = nil
                    if !self.vm.pinned, !self.vm.arranging, !self.editing, self.vm.mode == .open { self.vm.slip() }
                }
            }
        case .drop, .snap: break
        }
    }

    /// A click elsewhere ends text editing and customizing, and closes the notch.
    func clickedOutside(_ p: NSPoint) {
        guard vm.mode == .open, !shape.contains(p) else { return }
        if !vm.pinned { vm.slip() } else if vm.arranging { withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { vm.arranging = false } }
    }

    /// Arrows move an outline between the buttons of the open notch, Return or the space bar runs the one it is on. True if the key was used.
    func key(_ e: NSEvent) -> Bool {
        guard vm.mode == .open, let root = panel.contentView else { return false }
        let typing = panel.firstResponder as? NSTextView
        if e.keyCode == 53 {
            // From a field back to the outline, unless Esc has something to take back there.
            if typing != nil, vm.keys.on, vm.picking == nil, TaskEdit.latest?.editing == nil { vm.keys.leaveField(in: root) } else { escape() }
            return true
        }
        guard e.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty else { return false }
        switch e.keyCode {
        case 123...126:
            let way: KeyNav.Way = [123: .left, 124: .right, 125: .down, 126: .up][e.keyCode]!
            // In text the arrows belong to the text. In a single line up and down do nothing there, so they lead out of it.
            if let typing {
                guard typing.isFieldEditor, way == .up || way == .down else { return false }
                vm.keys.leaveField(in: root)
            }
            vm.keys.move(way, in: root)
            return true
        case 36, 49, 76: return typing == nil && vm.keys.press()
        default: return false
        }
    }

    /// Esc takes one step back: from a question, from editing a task, from a list, then from customizing, and only then closes the notch.
    func escape() {
        if vm.asking != nil { vm.ask(nil) } else if let e = TaskEdit.latest, e.editing != nil { e.cancel() } else if vm.picking != nil { vm.stopPicking() } else if vm.arranging { withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { vm.arranging = false } } else { vm.pinned = false; vm.close() }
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
        let local = CGPoint(x: (p.x - panel.frame.minX) / vm.scale, y: (panel.frame.maxY - p.y) / vm.scale)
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
            sensor.orderOut(nil)
        } else { sensor.orderFrontRegardless(); panel.orderFrontRegardless() }
        NSAnimationContext.runAnimationGroup({ c in
            c.duration = animated ? 0.25 : 0
            panel.animator().alphaValue = on ? 0 : 1
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated { if let self, self.hidden { self.panel.orderOut(nil) } }
        })
        if !on { mouseMoved(pointer()) }
    }

    func destroy() { openTask?.cancel(); closeTask?.cancel(); bag = []; sensor.close(); panel.finish() }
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
    private let watch = PointerWatch()
    private var snoozeTimer: Timer?
    private(set) var snoozedUntil: Date?
    private(set) var hiddenByUser = false
    /// The user brought the island back over a video, until that app leaves full screen.
    private var shownOverVideo = false
    /// Full-screen apps, by display, in which a video has played. Pausing it does not bring the island back.
    private var videos: [CGDirectDisplayID: String] = [:]
    private var fullscreenTimer: Timer?
    private var roomTimer: Timer?

    func start() {
        watch.sensors = { [weak self] in self?.notches.filter { !$0.hidden }.map { $0.placeSensor(); return $0.sensor } ?? [] }
        watch.needed = { [weak self] in guard let self else { return false }; let p = NSEvent.mouseLocation; return self.notches.contains { $0.cares(about: p) } }
        watch.onMove = { [weak self] in self?.moved() }
        rebuild()
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .debounce(for: .milliseconds(400), scheduler: RunLoop.main).sink { [weak self] _ in self?.rebuild() }.store(in: &bag)
        Prefs.shared.$d.map { "\($0.screenMode)\($0.virtualNotchWidth)\($0.textSize)" }.removeDuplicates().dropFirst()
            .receive(on: RunLoop.main).sink { [weak self] _ in self?.rebuild() }.store(in: &bag)
        Prefs.shared.$d.map { "\($0.hideFromCapture)\($0.showInFullscreen)\($0.verticalNudge)" }.removeDuplicates().dropFirst()
            .receive(on: RunLoop.main).sink { [weak self] _ in self?.notches.forEach { $0.applyPrefs() } }.store(in: &bag)

        let ws = NSWorkspace.shared.notificationCenter
        for n in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didActivateApplicationNotification] {
            ws.publisher(for: n).receive(on: RunLoop.main).sink { [weak self] _ in self?.checkFullscreen(); self?.makeRoom() }.store(in: &bag)
        }
        Prefs.shared.$d.map(\.makeRoom).removeDuplicates().dropFirst().receive(on: RunLoop.main).sink { [weak self] _ in self?.makeRoom() }.store(in: &bag)
        // Windows move without telling anyone. One look takes about a millisecond, and there is none while the island is small anyway.
        lookAtWindows()
        // News about a download comes while the browser lies right there, and should not first grow over it and then shrink.
        Downloads.shared.onNews = { [weak self] in self?.makeRoom(animated: false) }
        Countdown.shared.onNews = { [weak self] in self?.makeRoom(animated: false) }
        Calls.shared.onNews = { [weak self] in self?.makeRoom(animated: false) }
        Calls.shared.held = { [weak self] in let p = NSEvent.mouseLocation; return self?.notches.contains { $0.onJoin(p) } ?? false }
        Display.shared.$seen.dropFirst().filter { $0 }.receive(on: RunLoop.main).sink { [weak self] _ in self?.makeRoom(animated: false); self?.lookAtWindows() }.store(in: &bag)
        MediaService.shared.$playing.removeDuplicates().dropFirst().receive(on: RunLoop.main).sink { [weak self] _ in self?.checkFullscreen() }.store(in: &bag)
        Prefs.shared.$d.map(\.hideOverVideo).removeDuplicates().dropFirst().receive(on: RunLoop.main).sink { [weak self] _ in self?.checkFullscreen() }.store(in: &bag)

        NotificationCenter.default.publisher(for: NSMenu.didBeginTrackingNotification).sink { [weak self] _ in NotchController.menuOpen = true; self?.watchPointer() }.store(in: &bag)

        let mask: NSEvent.EventTypeMask = [.leftMouseDown, .leftMouseDragged, .leftMouseUp, .rightMouseDown]
        if let g = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] e in self?.global(e.type) }) { monitors.append(g) }
        if let l = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDown, .leftMouseUp, .keyDown], handler: { [weak self] e in
            guard let self else { return e }
            if e.type == .keyDown {
                if let n = self.notches.first(where: { $0.panel === e.window }), n.key(e) { return nil }
            } else if e.type == .leftMouseDown { self.notches.forEach { $0.vm.keys.off() }; self.watch.follow() } else { self.moved() }
            return e
        }) { monitors.append(l) }
    }

    /// While a notch is open the pointer may leave without another app receiving a move event. A closed one needs no such look,
    /// so then the clock stops and the Mac can rest.
    private func watchPointer() {
        watch.follow()
        guard pointerTimer == nil else { return }
        pointerTimer = Timer.scheduledTimer(withTimeInterval: 0.15, repeats: true) { [weak self] _ in Task { @MainActor in self?.lookAtPointer() } }
        pointerTimer?.tolerance = 0.05
    }
    private func lookAtPointer() {
        // This clock rests while a menu is open, so if it runs, there is none.
        NotchController.menuOpen = false
        if NSEvent.pressedMouseButtons == 0 { notches.filter { $0.vm.mode == .drop || $0.vm.mode == .snap }.forEach { $0.dragEnded() } }
        if notches.contains(where: { $0.vm.mode == .open || $0.vm.hovering }) { moved() }
        if !notches.contains(where: \.busy) { pointerTimer?.invalidate(); pointerTimer = nil; watch.settle() }
    }

    /// Looks again soon while the Mac is in use, and rarely when nobody has touched it for a while: windows seldom move on their own.
    private func lookAtWindows() {
        roomTimer?.invalidate()
        guard Display.shared.seen else { return }
        let away = ScreenTimeService.idleSeconds > 5
        roomTimer = Timer.scheduledTimer(withTimeInterval: away ? 2 : 0.5, repeats: false) { [weak self] _ in Task { @MainActor in self?.makeRoom(); self?.watch.settle(); self?.lookAtWindows() } }
        roomTimer?.tolerance = away ? 0.5 : 0.15
    }

    /// One look at the windows serves all screens.
    private func makeRoom(animated: Bool = true) {
        var seen: [CGRect]?
        for n in notches { n.makeRoom({ if seen == nil { seen = Underneath.windows() }; return seen! }, animated: animated) }
    }

    private func moved() {
        let p = NSEvent.mouseLocation
        for n in notches where n.cares(about: p) { n.mouseMoved(p) }
        watch.settle()
    }

    private func global(_ type: NSEvent.EventType) {
        let p = NSEvent.mouseLocation
        switch type {
        case .leftMouseDown, .rightMouseDown:
            watch.follow()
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
            makeRoom()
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
        for n in notches {
            n.onBusy = { [weak self] in self?.watchPointer() }
            n.sensor.onEnter = { [weak self] in self?.watch.follow(); self?.moved() }
        }
        checkFullscreen(animated: false)
        makeRoom(animated: false)
        watch.settle()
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

    /// Opens the dashboard ready to be changed.
    func customize() {
        reveal()
        guard let n = active else { return }
        n.vm.open(.dashboard)
        n.vm.arranging = true
    }

    func toggle() {
        reveal()
        guard let n = active else { return }
        if n.vm.mode == .open { n.vm.pinned = false; n.vm.close() } else {
            n.vm.open(); n.vm.pinned = true
            // Opened with a shortcut or from the menu bar, it can be used with the keyboard right away.
            n.panel.makeKey()
        }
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
