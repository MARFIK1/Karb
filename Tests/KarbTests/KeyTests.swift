import AppKit
import SwiftUI
import Testing
@testable import Karb

@Test func arrowsGoToTheClosestButton() {
    // Three in a row, one below the middle, the bar far below.
    let r = [CGRect(x: 0, y: 100, width: 40, height: 40), CGRect(x: 50, y: 100, width: 40, height: 40), CGRect(x: 100, y: 102, width: 40, height: 30), CGRect(x: 50, y: 50, width: 40, height: 40), CGRect(x: 0, y: 0, width: 140, height: 20)]
    func go(_ i: Int, _ w: KeyNav.Way) -> Int? { KeyNav.next(r[i], w, r.enumerated().map { $0.offset == i ? .zero : $0.element }) }
    #expect(go(0, .right) == 1 && go(1, .right) == 2 && go(2, .right) == nil)
    #expect(go(1, .down) == 3 && go(3, .down) == 4 && go(3, .up) == 1 && go(3, .left) == nil)
}

extension NotchBehaviour {
    @MainActor @Test(.enabled(if: !NSScreen.screens.isEmpty)) func openNotchWorksWithTheKeyboard() async throws {
        let p = Prefs.shared, prefs = p.d, notes = NotesStore.shared.notes, todo = TodoStore.shared.items
        StarterSet.work.apply(to: &p.d, fresh: true); p.d.textSize = .normal; LayoutHistory.shared.clear()
        let n = NotchController(screen: NSScreen.screens[0]), f = n.panel.frame, vm = n.vm
        defer { n.destroy(); p.d = prefs; NotesStore.shared.notes = notes; TodoStore.shared.items = todo; LayoutHistory.shared.clear() }
        n.pointer = { NSPoint(x: f.midX, y: f.maxY - 60) }
        func wait(_ ms: Int) async throws { try await Task.sleep(for: .milliseconds(ms)) }
        /// Waits as long as needed instead of a fixed time, which a busy machine can exceed.
        func soon(_ ok: () -> Bool) async throws -> Bool { for _ in 0..<150 { if ok() { return true }; try await wait(20) }; return ok() }
        func press(_ code: UInt16) throws -> Bool {
            n.key(try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: n.panel.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code)))
        }
        #expect(try !press(125)) // closed: the key is not ours
        vm.open(.dashboard); vm.pinned = true
        try await wait(500)
        #expect(!vm.keys.on && vm.keys.count == 0) // costs nothing until an arrow is pressed
        #expect(try !press(36))
        #expect(try press(125))
        #expect(try await soon { vm.keys.on && vm.keys.focused != nil })
        try await wait(50)
        print("marks on the dashboard:", vm.keys.count)
        #expect(vm.keys.count > 20)
        // Every button can be reached from the first one, and the way there really goes where it is worked out to go.
        let places = Array(vm.keys.places), at = places.map(\.value), start = try #require(places.firstIndex { $0.key == vm.keys.focused })
        func from(_ i: Int, _ w: KeyNav.Way) -> Int? { KeyNav.next(at[i], w, at.enumerated().map { $0.offset == i ? .zero : $0.element }) }
        var reached: Set<Int> = [start], todo2 = [start]
        while let i = todo2.popLast() { for w in [KeyNav.Way.left, .right, .up, .down] { if let k = from(i, w), reached.insert(k).inserted { todo2.append(k) } } }
        #expect(reached.count == at.count, "cannot be reached: \(at.indices.filter { !reached.contains($0) }.map { "\(at[$0])" })")
        var here = start
        for (code, w) in [(124, .right), (124, .right), (125, .down), (124, .right), (126, .up), (126, .up), (123, .left), (125, .down)] as [(UInt16, KeyNav.Way)] {
            here = from(here, w) ?? here
            #expect(try press(code)); #expect(vm.keys.focused == places[here].key)
        }
        // Down to the bar, and Return opens another module.
        for _ in 0..<8 { _ = try press(125) }
        for _ in 0..<14 { _ = try press(123) }
        _ = try press(124); #expect(try press(36))
        #expect(try await soon { vm.module != .dashboard && vm.keys.focused != nil })
        #expect(try press(53)); #expect(vm.mode == .closed)
        #expect(try await soon { !vm.keys.on })
        // A field: Return starts typing, sideways arrows stay in the text, up and down lead out, and Esc leads back before it closes.
        vm.open(.todo); vm.pinned = true; try await wait(500)
        n.panel.makeKey(); _ = try press(125); #expect(try await soon { vm.keys.focused != nil }); try await wait(50)
        for _ in 0..<12 where !(n.panel.firstResponder is NSTextView) { _ = try press(36); try await wait(60); if !(n.panel.firstResponder is NSTextView) { _ = try press(125) } }
        #expect(n.panel.firstResponder is NSTextView)
        #expect(try !press(123)); #expect(try !press(36))
        #expect(try press(53)); #expect(vm.mode == .open && !(n.panel.firstResponder is NSTextView))
        #expect(try press(53)); #expect(vm.mode == .closed)
    }

    @MainActor @Test(.enabled(if: Filming.works)) func keyboardOutlineLooksRight() async throws {
        let grab = unsafeBitCast(try #require(dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage")), to: (@convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?).self)
        let folder = ProcessInfo.processInfo.environment["KARB_FRAMES"].map { URL(fileURLWithPath: $0).appendingPathComponent("keys") }
        if let folder { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        let p = Prefs.shared, prefs = p.d
        StarterSet.work.apply(to: &p.d, fresh: true); LayoutHistory.shared.clear()
        defer { p.d = prefs; LayoutHistory.shared.clear() }
        for size in [TextSize.normal, .extraLarge] {
            p.d.textSize = size
            let n = NotchController(screen: NSScreen.screens[0]), f = n.panel.frame, root = try #require(n.panel.contentView)
            defer { n.destroy() }
            n.pointer = { NSPoint(x: f.midX, y: f.maxY - 60) }
            func shoot(_ name: String) async throws -> CGImage? {
                try await Task.sleep(for: .milliseconds(200))
                let i = grab(.null, 8, UInt32(n.panel.windowNumber), 1)?.takeRetainedValue()
                if let folder, let i { try NSBitmapImageRep(cgImage: i).representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent("\(size)-\(name).png")) }
                return i
            }
            n.vm.open(.dashboard); n.vm.pinned = true
            try await Task.sleep(for: .milliseconds(450))
            let before = try await shoot("0")
            n.vm.keys.move(.down, in: root)
            let first = try await shoot("1")
            #expect(before != nil && first != nil && before?.dataProvider?.data != first?.dataProvider?.data)
            for (i, w) in [KeyNav.Way.right, .right, .right, .down, .down, .down].enumerated() { n.vm.keys.move(w, in: root); _ = try await shoot("\(i + 2)") }
            n.vm.keys.off()
            // Right after a change of modules the one before is still fading away. The outline must not go to its buttons.
            for m in [ModuleID.todo, .notes, .media] {
                n.vm.select(m); try await Task.sleep(for: .milliseconds(60)); n.vm.keys.move(.down, in: root); _ = try await shoot("\(m)")
                #expect(n.vm.keys.focusedModule == m)
                n.vm.keys.off()
            }
        }
    }
}
