import AppKit

/// An invisible area around the notch that macOS reports on when the pointer enters it. It is deaf again at once, so a click
/// always reaches what is underneath.
final class PointerSensor: NSPanel {
    var onEnter: () -> Void = {}

    init(level: NSWindow.Level) {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isMovable = false
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        animationBehavior = .none
        self.level = level
        // There is nothing to see in a picture of the screen.
        sharingType = .none
        ignoresMouseEvents = true
        contentView = Area()
        setAccessibilityElement(false)
    }
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ r: NSRect, to screen: NSScreen?) -> NSRect { r }

    private final class Area: NSView {
        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            // Moves count as well, in case the pointer was there already.
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect], owner: self))
        }
        private func enter() { (window as? PointerSensor)?.onEnter() }
        override func mouseEntered(with e: NSEvent) { enter() }
        override func mouseMoved(with e: NSEvent) { enter() }
        override func mouseDown(with e: NSEvent) { enter() }
        override func rightMouseDown(with e: NSEvent) { enter() }
    }
}

/// Follows every move of the mouse only while the pointer is near a notch. Hearing about each move on the whole screen took more
/// power than everything else Karb does while somebody uses the Mac.
@MainActor final class PointerWatch {
    private(set) var following = false
    private var monitor: Any?
    var sensors: () -> [PointerSensor] = { [] }
    /// Something needs every move: the pointer is near, or a notch is open.
    var needed: () -> Bool = { false }
    var onMove: () -> Void = {}
    /// Replaced in tests.
    var pressed: () -> Bool = { NSEvent.pressedMouseButtons != 0 }

    /// Looks again whether the moves are needed.
    func settle() {
        // Other apps have to be able to take what is dragged over the sensors, and those hear nothing of a drag.
        if needed() || pressed() { follow() } else { rest() }
    }
    func follow() {
        for s in sensors() where !s.ignoresMouseEvents { s.ignoresMouseEvents = true }
        guard !following else { return }
        following = true
        monitor = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved) { [weak self] _ in MainActor.assumeIsolated { self?.onMove() } }
    }
    private func rest() {
        for s in sensors() where s.ignoresMouseEvents { s.ignoresMouseEvents = false }
        guard following else { return }
        following = false
        monitor.map(NSEvent.removeMonitor)
        monitor = nil
    }
}
