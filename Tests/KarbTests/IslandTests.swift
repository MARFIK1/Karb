import AppKit
import Testing
@testable import Karb

@Test func islandItemsMoveBetweenZones() {
    var l = IslandLayout.large
    let r1 = l.move(.clock, to: .left, before: .cover)
    #expect(r1)
    #expect(l.left == [.clock, .cover])
    let r2 = l.move(.cover, to: .right)
    #expect(r2)
    #expect(l.left == [.clock] && l.right == [.bars, .cover])
    let r3 = l.move(.title, to: nil)
    #expect(r3)
    #expect(!l.all.contains(.title))
    // An item is never in two places.
    #expect(Set(l.all).count == l.all.count)
}

@Test func fullZoneRefusesAndKeepsEverything() {
    var l = IslandLayout(left: [.clock, .date, .battery], right: [.cpu])
    let before = l
    let r4 = l.move(.cpu, to: .left)
    #expect(!r4)
    #expect(l == before)
    // Reordering inside a full zone still works.
    let r5 = l.move(.battery, to: .left, before: .clock)
    #expect(r5)
    #expect(l.left == [.battery, .clock, .date])
}

@Test func everyIslandArrangementFitsThePanel() {
    let notch = CGSize(width: 220, height: 38)
    let widest = IslandItem.allCases.sorted { $0.width > $1.width }.prefix(3)
    let s = IslandLayout(left: Array(widest), right: [.cover], below: [.title, .progress, .clock]).size(notch: notch)
    #expect(s.width < 1120 && s.height < 200)
    #expect(IslandLayout.small.extra == 0)
    #expect(IslandLayout.large.bigCover == .left)
}

@Test func islandLayoutsSurviveSaving() throws {
    var p = PrefsData()
    p.idleIsland = IslandLayout(left: [.clock], right: [.battery])
    let raw = try JSONSerialization.jsonObject(with: JSONEncoder().encode(p)) as! [String: Any]
    #expect(PrefsData.merged(saved: raw).idleIsland == p.idleIsland)
}

@MainActor @Test func rowDragFindsItsTarget() {
    #expect(RowDrag(from: 1, dx: 0).target(4, 100) == 1)
    #expect(RowDrag(from: 1, dx: 160).target(4, 100) == 3)
    #expect(RowDrag(from: 1, dx: -900).target(4, 100) == 0)
}

/// Screen width, housing width and height in points for the scales a 13 and 14 inch MacBook offers, and a 15 inch one.
private let macs: [(CGFloat, CGSize)] = [(1024, .init(width: 125, height: 22)), (1147, .init(width: 140, height: 25)), (1280, .init(width: 156, height: 28)), (1470, .init(width: 179, height: 32)),
                                         (1512, .init(width: 185, height: 32)), (1710, .init(width: 208, height: 37)), (1920, .init(width: 208, height: 37))]

@Test func islandLeavesRoomForTheMenuBarOnEveryMac() {
    let widest = Array(IslandItem.allCases.sorted { $0.width > $1.width }.prefix(6))
    let full = IslandLayout(left: Array(widest[0..<3]), right: Array(widest[3..<6]), below: [.cover])
    let mixed = IslandLayout(left: [.previous, .playPause, .next], right: [.cover, .title, .clock], below: [.title, .progress, .battery])
    for (w, notch) in macs {
        for l in [IslandLayout.large, .slim, .small, full, mixed] {
            let f = IslandFit(l, notch: notch, screen: w)
            let most: CGFloat = w * IslandFit.share + 0.5, item: CGFloat = 22 * f.scale, room: CGFloat = notch.height - 4
            #expect(f.size.width <= most, "\(w)")
            #expect(item <= room, "\(w)")
            let widths: [CGFloat] = f.items.values.joined().map(\.width)
            #expect(widths.allSatisfy { $0 > 8 })
        }
        // The ready-made layouts keep everything they have.
        for l in [IslandLayout.large, .slim, .small, .init(left: [.clock], right: [.battery])] {
            let f = IslandFit(l, notch: notch, screen: w)
            let kept: Int = f.items.values.map(\.count).reduce(0, +), big: Int = l.bigCover == nil ? 0 : 1
            let all: Int = l.left.count + l.right.count - big
            #expect(kept == all)
        }
    }
    // Nothing changes on a large screen.
    #expect(IslandFit(mixed, notch: macs[6].1, screen: 1920).size == mixed.size(notch: macs[6].1))
}

@MainActor @Test(.enabled(if: !NSScreen.screens.isEmpty)) func openNotchFitsEveryMac() {
    for (w, notch) in macs {
        let vm = NotchVM(screen: NSScreen.screens[0], width: w, notch: notch)
        for m in [NotchVM.Mode.drop, .snap] { vm.mode = m; #expect(vm.size.width <= w - 40) }
        vm.mode = .open
        // The smallest 13 inch scale is 665 points high.
        for m in ModuleID.allCases { vm.module = m; let s = vm.size; #expect(s.width <= w - 40); #expect(s.height <= 440) }
    }
}
