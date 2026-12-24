import AppKit
import Testing
@testable import Karb

@MainActor @Test func onlyWindowsInTheWayCount() {
    let area = CGRect(x: 792, y: 37, width: 336, height: 40)
    #expect(Underneath.taken(area, by: [CGRect(x: 100, y: 42, width: 1559, height: 1051)])) // a browser right below the menu bar
    #expect(!Underneath.taken(area, by: [CGRect(x: 100, y: 88, width: 1351, height: 1027), CGRect(x: 0, y: 37, width: 700, height: 900)])) // lower, and beside
    #expect(!Underneath.taken(area, by: [CGRect(x: 100, y: 75, width: 1300, height: 900), CGRect(x: 900, y: 40, width: 60, height: 20)])) // just touching, and tiny
    #expect(!Underneath.taken(area, by: []))
}

@Test func smallIslandKeepsWhatIsBesideTheCamera() {
    #expect(IslandLayout.large.inMenuBar == .small && IslandLayout.small.inMenuBar == .small)
    #expect(IslandLayout(left: [.clock], below: [.weather]).inMenuBar == IslandLayout(left: [.clock]))
    #expect(IslandLayout(below: [.title, .progress]).inMenuBar == .small)
    #expect(IslandLayout(below: [.clock]).inMenuBar.isEmpty)
}

extension NotchBehaviour {
    @MainActor @Test(.enabled(if: !NSScreen.screens.isEmpty)) func islandMakesRoomForWindows() async throws {
        let p = Prefs.shared, prefs = p.d, live = LiveCenter.shared
        p.d.musicIsland = .large; p.d.makeRoom = true; live.demo(LiveItem(id: "media", kind: .media))
        let screen = NSScreen.screens[0], n = NotchController(screen: screen), vm = n.vm
        defer { n.destroy(); p.d = prefs; live.demo(nil) }
        n.pointer = { NSPoint(x: screen.frame.midX, y: screen.frame.minY) }
        let browser = [CGRect(x: 0, y: vm.housing.height + 4, width: screen.frame.width, height: 600)], bar = vm.notch.height, large = vm.size(.closed)
        #expect(large.height > bar + 30)
        n.makeRoom { browser }
        #expect(vm.crowded && vm.size(.closed).height == bar && vm.size(.closed).width <= large.width)
        // One look without the window can be a change of windows. The second one counts.
        n.makeRoom { [] }; #expect(vm.crowded)
        n.makeRoom { browser }; n.makeRoom { [] }; #expect(vm.crowded)
        n.makeRoom { [] }; #expect(!vm.crowded && vm.size(.closed) == large)
        // Turned off, it stays large and nobody looks at the windows.
        n.makeRoom { browser }; p.d.makeRoom = false
        n.makeRoom { Issue.record("looked"); return browser }; #expect(!vm.crowded)
        p.d.makeRoom = true; p.d.musicIsland = .small
        n.makeRoom { Issue.record("looked"); return browser }; #expect(!vm.crowded)
        // The name of an event makes room too, a short notice does not.
        let e = LiveItem(id: "n", kind: .notice(icon: "airpodspro", image: nil, text: "84%"), below: "AirPods Pro")
        live.demo(e); n.makeRoom { browser }; #expect(vm.crowded && vm.below(e) == "AirPods Pro" && vm.size(.closed).height > bar)
        // Larger text: the area is measured as it is on the screen.
        live.demo(LiveItem(id: "media", kind: .media)); p.d.musicIsland = .large; p.d.textSize = .extraLarge
        #expect(abs((vm.reachBelow?.height ?? 0) - IslandLayout.large.extra * 1.3) < 0.01)
    }

    /// The camera housing used to hide half of the frame's lower line.
    @MainActor @Test(.enabled(if: !NSScreen.screens.isEmpty), arguments: TextSize.allCases) func wholeFrameShowsUnderTheCamera(_ text: TextSize) {
        let p = Prefs.shared, prefs = p.d, live = LiveCenter.shared, color = AmbientColorService.shared
        defer { color.clear(); live.demo(nil); p.d = prefs }
        p.d.textSize = text; p.d.musicIsland = .small; p.d.frameMode = .saved; live.demo(LiveItem(id: "media", kind: .media))
        let vm = NotchVM(screen: NSScreen.screens[0], width: 1920, notch: CGSize(width: 208, height: 37))
        color.clear(); #expect(abs(vm.realSize.height - 37) < 0.01)
        color.show(LinearColor(r: 0, g: 0.1, b: 1))
        let line = vm.realSize.height - IslandFrame.width / 2 * vm.scale
        #expect(line > 37.4 && line < 38)
        // With something under the camera the line is far below anyway.
        p.d.musicIsland = .large; let large = vm.size.height; color.clear(); #expect(vm.size.height == large)
    }
}
