import AppKit
import SwiftUI
import Testing
@testable import Karb

extension NotchBehaviour {
    /// Going from the end of one section to another must not open the second one at its end.
    @Test(.enabled(if: !NSScreen.screens.isEmpty)) func everySettingsSectionOpensAtTheTop() async throws {
        _ = NSApplication.shared
        let host = NSHostingView(rootView: PaneView(pane: .focus))
        let w = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: 560, height: 420), styleMask: [.titled], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false; w.contentView = host; w.orderFrontRegardless()
        defer { w.close() }
        func scroll(_ v: NSView) -> NSScrollView? { (v as? NSScrollView) ?? v.subviews.lazy.compactMap(scroll).first }
        func settle() async { try? await Task.sleep(for: .milliseconds(500)) }
        await settle()
        let first = try #require(scroll(host)), top = first.contentView.bounds.minY
        let end = try #require(first.documentView).frame.height - first.contentView.bounds.height
        #expect(end > 100)
        first.contentView.scroll(to: NSPoint(x: 0, y: end)); first.reflectScrolledClipView(first.contentView)
        await settle()
        #expect(first.contentView.bounds.minY > top + 100)
        host.rootView = PaneView(pane: .live)
        await settle()
        #expect(try #require(scroll(host)).contentView.bounds.minY == top)
    }
}
