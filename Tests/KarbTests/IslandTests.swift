import Foundation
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
