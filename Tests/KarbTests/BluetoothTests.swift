import AppKit
import SwiftUI
import Foundation
import Testing
@testable import Karb

private func report(_ connected: [String], _ other: [String], on: Bool = true, level: Bool = true) -> Data {
    let kinds = ["AA:00:00:00:00:01": ("Buds", "Headset"), "AA:00:00:00:00:02": ("Speaker", "Speaker"), "AA:00:00:00:00:03": ("Mouse", "Mouse"), "AA:00:00:00:00:04": ("Phone", "")]
    func list(_ ids: [String], _ c: Bool) -> [[String: Any]] {
        // macOS leaves the kind out for a device that is not connected.
        ids.map { id in [kinds[id]!.0: ["device_address": id].merging(c ? ["device_minorType": kinds[id]!.1].merging(level ? ["device_batteryLevelMain": "82%"] : [:]) { $1 } : [:]) { $1 }] }
    }
    return try! JSONSerialization.data(withJSONObject: ["SPBluetoothDataType": [["controller_properties": ["controller_state": on ? "attrib_on" : "attrib_off"], "device_connected": list(connected, true), "device_not_connected": list(other, false)]]])
}
private let buds = "AA:00:00:00:00:01", speaker = "AA:00:00:00:00:02", mouse = "AA:00:00:00:00:03", phone = "AA:00:00:00:00:04"
private let paired = [PairedDevice(id: "aa-00-00-00-00-01", major: 4, used: Date(timeIntervalSince1970: 100)), PairedDevice(id: "aa-00-00-00-00-02", major: 4, used: Date(timeIntervalSince1970: 200)),
                      PairedDevice(id: "aa-00-00-00-00-03", major: 5, used: Date(timeIntervalSince1970: 300)), PairedDevice(id: "aa-00-00-00-00-04", major: 2, used: Date(timeIntervalSince1970: 400))]

@Test func bluetoothReportIsParsed() throws {
    let j = #"{"SPBluetoothDataType":[{"device_connected":[{"AirPods":{"device_address":"AA","device_minorType":"Headphones","device_batteryLevelLeft":"86%","device_batteryLevelRight":"84 %","device_batteryLevelCase":"12%"}},{"Mouse":{"device_minorType":"Mouse"}}],"device_not_connected":[{"Old":{}}]}]}"#
    let r = try #require(BluetoothService.parse(Data(j.utf8)))
    #expect(r.on && r.devices.map(\.name) == ["AirPods", "Mouse", "Old"] && r.devices.map(\.connected) == [true, true, false])
    // An empty case says nothing about how long the music will play.
    #expect(r.devices[0].levels.map(\.1) == [86, 84, 12] && r.devices[0].charge == 84)
    #expect(r.devices[1].levels.isEmpty && r.devices[1].charge == nil)
    #expect(BluetoothService.parse(Data("oops".utf8)) == nil && BluetoothService.parse(report([], [], on: false))?.on == false)
}

/// The lines are the ones that macOS 26 writes.
@Test func levelsOfOtherMakersAreFound() {
    let text = "Now drawing from 'AC Power'\n -InternalBattery-0 (id=4242)\t80%; AC attached; not charging present: true\n -Some Buds 2 (id=4711)\t30%; discharging present: true\n"
        + " -Kasia's (id=7) buds (id=1)\t100%; charged present: true\n -Pair (id=2)\t60%; discharging present: true\n -Pair (id=3)\t40%; discharging present: true\n -Gone (id=4)\t10%; discharging present: false\n -Odd (id=5)\t(no estimate)\n"
    #expect(BluetoothService.levels(text) == ["InternalBattery-0": 80, "Some Buds 2": 30, "Kasia's (id=7) buds": 100, "Pair": 40])
    #expect(BluetoothService.levels("").isEmpty)
}

@Test func theHeadphonesUsedLastAreFound() throws {
    func all(_ c: [String], _ o: [String], last: String = "", _ p: [PairedDevice] = paired) -> [BTDevice] { BluetoothService.sort(BluetoothService.parse(report(c, o))!.devices, paired: p, last: last) }
    func pick(_ d: [BTDevice], _ last: String = "") -> String? { BluetoothService.headphones(d, last: last)?.id }
    // Nothing remembered yet: the most recent one that plays sound, so neither the mouse nor the phone.
    #expect(pick(all([], [buds, speaker, mouse, phone])) == speaker)
    #expect(pick(all([], [buds, speaker, mouse]), buds) == buds)
    // What is connected now comes first, whatever was used before.
    #expect(pick(all([speaker], [buds]), buds) == speaker && pick(all([speaker, buds], []), buds) == buds)
    #expect(pick(all([mouse], [phone])) == nil && pick([]) == nil)
    // Remembered headphones are known as such even when macOS says nothing about them.
    #expect(pick(all([], [buds], last: buds, []), buds) == buds)
    // Phones connect only by themselves, so there is no button for them.
    #expect(all([mouse], [phone, speaker, buds], last: buds).map(\.id) == [mouse, buds, speaker])
    #expect(BluetoothService.same("AA:0b:00", "aa-0B-00") && !BluetoothService.same("AA:0b:00", "aa-0B-01"))
}

extension NotchBehaviour {
    /// A service whose headphones exist only here.
    private func fake(_ state: Fake) -> BluetoothService {
        let b = BluetoothService()
        b.allowed = true; b.pause = .zero
        b.report = { report(state.connected, [buds, speaker].filter { !state.connected.contains($0) }, on: state.on) }
        b.paired = { paired }
        b.open = { id in state.asked.append(id); if state.inRange { state.connected.append(id) }; return state.inRange }
        b.shut = { id in state.connected.removeAll { $0 == id } }
        b.listen = { state.listening = $0 }
        b.power = { state.on = $0 }
        b.openSettings = { state.settings += 1 }
        return b
    }
    @MainActor private final class Fake { var connected: [String] = [], asked: [String] = [], inRange = true, on = true, listening: String?, settings = 0 }

    @Test func oneButtonConnectsAndDisconnectsTheHeadphones() async {
        let p = Prefs.shared, saved = p.d, s = Fake(), b = fake(s)
        defer { p.d = saved }
        p.d = PrefsData(); p.d.liveBluetooth = false; p.d.lastAudioDevice = buds
        await b.refresh()
        #expect(b.headphones?.id == buds && b.headphones?.connected == false)
        await b.toggleHeadphones()
        #expect(b.headphones?.connected == true && b.headphones?.charge == 82 && s.listening == buds && b.busy.isEmpty && b.failed == nil)
        await b.toggleHeadphones()
        #expect(b.headphones?.connected == false && s.connected.isEmpty && s.asked == [buds])

        // The speaker, connected from the list, is what the button is about from now on.
        await b.toggle(b.devices.first { $0.id == speaker }!)
        #expect(p.d.lastAudioDevice == speaker && b.headphones?.id == speaker)
        await b.toggleHeadphones()
        #expect(b.headphones?.id == speaker && b.headphones?.connected == false)

        // Out of range or turned off: says so, and can be tried again.
        s.inRange = false
        await b.toggleHeadphones()
        #expect(b.failed == speaker && b.busy.isEmpty && b.headphones?.connected == false)
        s.inRange = true
        await b.toggleHeadphones()
        #expect(b.failed == nil && b.headphones?.connected == true)
    }

    /// The report has no level for these, and what follows batteries learns it only a moment after they connect.
    @Test func headphonesThatSayLaterHowFullTheyAre() async {
        let p = Prefs.shared, saved = p.d, s = Fake(), b = fake(s), power = Power.shared
        defer { p.d = saved; power.hide() }
        p.d = PrefsData(); p.d.lastAudioDevice = buds
        var line = "", looks = 0, said: [String] = []
        s.connected = [buds]; b.patience = .milliseconds(30)
        b.report = { report(s.connected, [buds].filter { !s.connected.contains($0) }, level: false) }
        b.batteries = {
            looks += 1
            if let n = power.news { said.append(Power.words(n, nil, settled: true).detail) }
            if looks == 3 { line = " -Buds (id=1)\t30%; discharging present: true\n" }
            return line
        }
        await b.welcome(buds, "Buds")
        #expect(said == [tr("Connected"), tr("Connected")] && looks == 3 && b.headphones?.charge == 30)
        #expect(power.news.map { Power.words($0, nil, settled: true).detail } == "\(tr("Connected")) · 30%")
        // Known at once: says so at once, and does not ask again.
        looks = 10; await b.welcome(buds, "Buds")
        #expect(looks == 11 && power.news.map { Power.words($0, nil, settled: true).detail } == "\(tr("Connected")) · 30%")
        // Off again before it has said anything.
        line = ""; looks = 20
        b.batteries = { looks += 1; if looks == 22, let d = b.headphones { power.show(.gear(d, .gone)) }; return "" }
        await b.welcome(buds, "Buds")
        #expect(looks == 22 && power.news.map { Power.words($0, nil, settled: true).detail } == tr("Disconnected"))
        // Nearly empty is a warning here too, and nothing is asked when the report knows the level.
        b.batteries = { looks += 1; return " -Buds (id=1)\t12%; discharging present: true\n" }
        await b.welcome(buds, "Buds")
        #expect(power.news.map { Power.words($0, nil, settled: true).detail } == "\(tr("Low battery")) · 12%")
        looks = 30; b.report = { report([buds], []) }; await b.refresh()
        #expect(looks == 30 && b.headphones?.charge == 82)
    }

    @Test func theHeadphonesButtonTurnsBluetoothOnAndHelpsWithoutHeadphones() async {
        let p = Prefs.shared, saved = p.d, s = Fake(), b = fake(s)
        defer { p.d = saved }
        p.d = PrefsData(); p.d.liveBluetooth = false; p.d.lastAudioDevice = buds
        s.on = false
        await b.refresh()
        #expect(!b.on)
        await b.toggleHeadphones()
        #expect(b.on && b.headphones?.connected == true)
        // macOS may refuse to switch; then its own settings open.
        b.power = { _ in }
        await b.setPower(false)
        #expect(b.on && s.settings == 1)
        b.report = { report([mouse], []) }; p.d.lastAudioDevice = ""
        await b.refresh(); await b.toggleHeadphones()
        #expect(b.headphones == nil && s.settings == 2)
    }

    @Test func quickActionsCanBeChosenAndTakenBack() throws {
        let p = Prefs.shared, h = LayoutHistory.shared, saved = p.d
        defer { p.d = saved; h.clear() }
        p.d = PrefsData(); h.clear()
        #expect(QuickAction.shown.count == QuickAction.most && QuickAction.left == [.bluetooth])
        QuickAction.add(.bluetooth) // no room
        #expect(h.steps.isEmpty)
        QuickAction.remove(.mute); QuickAction.add(.bluetooth); QuickAction.move(7 - 1, 0)
        #expect(QuickAction.shown.first == .timer && QuickAction.shown.last == .bluetooth && QuickAction.left == [.mute] && h.steps.count == 3)
        h.undo(); h.undo(); h.undo()
        #expect(p.d.quickActions == QuickAction.usual)
        p.d.quickActions = [.airdrop]; h.clear()
        QuickAction.remove(.airdrop)
        #expect(p.d.quickActions == [.airdrop] && h.steps.isEmpty)
        // Settings from 0.2 know nothing about the choice, the last headphones or the buttons in the cover's colour.
        var old = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(PrefsData())) as? [String: Any])
        for k in ["quickActions", "lastAudioDevice", "coverButtons"] { old[k] = nil }
        old["accentHex"] = "#C77DFF"
        let d = PrefsData.merged(saved: old)
        #expect(d.quickActions == QuickAction.usual && !d.coverButtons && d.accentHex == "#C77DFF")
        // The timer stands where the sleep timer stood until 0.5.
        old["quickActions"] = ["sleepTimer", "airdrop"]
        #expect(PrefsData.merged(saved: old).quickActions == [.timer, .airdrop])
    }

    @Test(.enabled(if: !NSScreen.screens.isEmpty)) func actionsAreRemovedAndAddedOnTheIsland() async throws {
        _ = NSApplication.shared
        let p = Prefs.shared, h = LayoutHistory.shared, saved = p.d
        p.d = PrefsData(); StarterSet.work.apply(to: &p.d, fresh: true); h.clear()
        let n = NotchController(screen: NSScreen.screens[0]), f = n.panel.frame, vm = n.vm
        defer { n.destroy(); p.d = saved; h.clear() }
        n.pointer = { NSPoint(x: f.midX, y: f.maxY - 60) }
        vm.open(.dashboard); n.panel.ignoresMouseEvents = false; vm.arranging = true
        let size = vm.size, left = (f.width - size.width) / 2 + 16, step = (size.width - 22) / 3, inside = step - 10 - 22, cell = (inside + 6) / 4
        let top = max(vm.notch.height, 34) + 6
        func click(_ x: CGFloat, _ y: CGFloat) async throws {
            try await Task.sleep(for: .milliseconds(700))
            for t in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                n.panel.sendEvent(try #require(NSEvent.mouseEvent(with: t, location: NSPoint(x: x, y: f.height - y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: n.panel.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)))
            }
            try await Task.sleep(for: .milliseconds(100))
        }
        let card = left + step * 2 + 11, row = top + 11 + 18 + 7
        try await click(card + cell * 1 + 20, row + 15) // the second one, AirDrop
        #expect(QuickAction.shown == QuickAction.usual.filter { $0 != .airdrop } && vm.arranging)
        try await click(card + cell * 3 + 20, row + 48 + 15) // "+", now in the last place
        #expect(vm.picking == .action && vm.size == size)
        try await click(left + (size.width - 32) * 0.375, top + 30) // the second tile, Bluetooth
        #expect(vm.picking == nil && vm.arranging && QuickAction.shown.last == .bluetooth && p.currentProfile.slots == StarterSet.work.widgets)
    }

    @Test func buttonsFollowTheCoverOnlyWhenAsked() {
        let s = AmbientColorService.shared, m = MediaService.shared, p = Prefs.shared, before = p.d, playing = m.playing, tint = m.tint
        defer { m.playing = playing; m.tint = tint; p.d = before; s.apply(.off) }
        p.d.accentHex = "#C77DFF"; p.d.frameMode = .cover; p.d.coverButtons = false
        m.playing = true; m.tint = Color(hex: "#4C8FD6"); s.apply(.cover)
        #expect(s.color?.hexString == "#4C8FD6" && p.accent.hexString == "#C77DFF")
        p.d.coverButtons = true; s.apply(.cover)
        #expect(p.accent.hexString == "#4C8FD6" && p.chosenAccent.hexString == "#C77DFF")
        // A dark cover is lightened, because black symbols go on top.
        m.tint = Color(hex: "#1A1AA6"); s.apply(.cover)
        #expect(p.accent.hexString != "#1A1AA6" && p.accent.hexString == Color(hex: "#1A1AA6").readableOnBlack.hexString)
        // Without music, or with another frame, the chosen colour is back.
        m.playing = false; s.apply(.cover)
        #expect(p.accent.hexString == "#C77DFF")
        m.playing = true; s.apply(.cover); p.d.frameMode = .accent; s.apply(.accent)
        #expect(p.accent.hexString == "#C77DFF" && s.color?.hexString == "#C77DFF")
    }
}
