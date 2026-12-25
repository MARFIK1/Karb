import AppKit
import SwiftUI

/// Knows whether the screens are on and whether the Mac is locked. Clocks and looks at the windows wait until somebody can see the island.
@MainActor final class Display: ObservableObject {
    static let shared = Display()
    @Published private(set) var awake = Display.on
    /// False on a dark screen and also while the Mac is locked, because then only the music card is there.
    @Published private(set) var seen = true
    private var locked = LockScreenMusic.macIsLocked

    private init() {
        seen = awake && !locked
        let d = DistributedNotificationCenter.default()
        d.addObserver(forName: .init("com.apple.screenIsLocked"), object: nil, queue: .main) { _ in MainActor.assumeIsolated { Display.shared.lock(true) } }
        d.addObserver(forName: .init("com.apple.screenIsUnlocked"), object: nil, queue: .main) { _ in MainActor.assumeIsolated { Display.shared.lock(false) } }
        let c = NSWorkspace.shared.notificationCenter
        c.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { _ in MainActor.assumeIsolated { Display.shared.turn(false) } }
        c.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { _ in MainActor.assumeIsolated { Display.shared.turn(true) } }
    }
    /// Karb may also start while the screens are dark.
    nonisolated static var on: Bool { CGDisplayIsAsleep(CGMainDisplayID()) == 0 }
    func turn(_ on: Bool) { if on != awake { awake = on }; settle() }
    func lock(_ on: Bool) { locked = on; settle() }
    private func settle() { let s = awake && !locked; if s != seen { seen = s } }
}

extension NSWindow {
    /// SwiftUI keeps the clocks and questions of a closed window going for as long as the window exists, so its contents have to go as well.
    func finish() {
        close()
        emptySoon()
    }
    /// Not at once: when a field goes away under the cursor while its text is just being changed, SwiftUI brings the whole app down.
    /// Off the screen everything settles in a moment.
    func emptySoon() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            guard !self.isVisible else { return }
            self.contentView?.layoutSubtreeIfNeeded()
            self.makeFirstResponder(nil)
            self.contentView = nil
        }
    }

    /// The same for a window with a close button. `then` forgets it, and the next time it is made anew.
    func finishWhenClosed(_ then: @escaping @MainActor () -> Void) {
        let once = Once()
        once.token = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: self, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                once.token.map(NotificationCenter.default.removeObserver)
                once.token = nil
                then()
                self?.emptySoon()
            }
        }
    }
    private final class Once: @unchecked Sendable { var token: NSObjectProtocol? }
}
