import AppKit
import SwiftUI

/// Follows System Settings → Accessibility → Motion → Reduce motion. Things then fade or change at once instead of growing and sliding.
@MainActor final class Motion: ObservableObject {
    static let shared = Motion()
    @Published private(set) var reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    /// Set in tests in place of the system's setting.
    var forced: Bool? { didSet { look() } }

    private init() {
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { Motion.shared.look() }
        }
    }
    private func look() {
        let now = forced ?? NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if now != reduced { reduced = now }
    }

    static func calm(_ a: Animation?) -> Animation? { shared.reduced ? nil : a }
}

/// Used everywhere in Karb in place of the one in SwiftUI, so that no change forgets about Reduce motion.
@MainActor func withAnimation<R>(_ a: Animation? = .default, _ body: () throws -> R) rethrows -> R { try SwiftUI.withAnimation(Motion.calm(a), body) }
