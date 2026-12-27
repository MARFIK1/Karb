import AppKit
import Combine
import SwiftUI
import Testing
@testable import Karb

/// The battery of this Mac is never touched here. Its states are made up.
extension NotchBehaviour {
    /// Changes the made up battery and tells Karb, as macOS would.
    private func with(_ start: Battery, _ body: (Power, (Battery) -> Void) async throws -> Void) async rethrows {
        let w = Power.shared, p = Prefs.shared, prefs = p.d, m = MediaService.shared, old = (m.track, m.playing, w.read, w.patience)
        p.d = PrefsData(); m.track = nil; m.playing = false
        Countdown.shared.off(); LiveCenter.shared.demo(nil)
        w.read = { start }; w.demo(nil); w.start()
        defer { w.hide(); w.demo(nil); (m.track, m.playing, w.read, w.patience) = old; p.d = prefs; LiveCenter.shared.demo(nil) }
        try await body(w) { b in w.read = { b }; w.changed() }
    }
    private func on(_ n: Int, _ left: Int? = nil) -> Battery { Battery(percent: n, onAC: false, charging: false, toEmpty: left) }

    @Test func aLowBatteryWarnsOnceAtEachStep() async {
        await with(on(60)) { w, now in
            let live = LiveCenter.shared
            now(on(21)); #expect(w.news == nil && live.current == nil)
            now(on(20, 52)); #expect(w.news == .low && live.current?.kind == .power && !w.sign)
            w.hide(); now(on(19)); now(on(12)); #expect(w.news == nil && live.current == nil)
            now(on(10)); #expect(w.news == .low)
            // Afterwards a small sign stays, and whoever sees it is not told again.
            w.hide(); #expect(w.sign && live.current?.kind == .low)
            now(on(8)); now(on(5)); #expect(w.news == nil && live.current?.kind == .low)
            // The charger ends all that, and the next time everything begins anew.
            // In one step, or the warning would show the numbers of the charger while it goes away.
            var steps = 0
            let watch = w.objectWillChange.sink { steps += 1 }
            now(Battery(percent: 6, onAC: true, charging: true)); #expect(!w.sign && w.news == .charger && steps == 1)
            watch.cancel()
            w.hide(); now(Battery(percent: 40, onAC: true, charging: true)); #expect(w.news == nil)
            now(on(40)); #expect(w.news == .unplugged && live.current?.kind == .power)
            now(on(20)); #expect(w.news == .low)
        }
    }

    @Test func musicAndTheTimerGoBeforeTheSmallSign() async {
        await with(on(11)) { w, now in
            let live = LiveCenter.shared, m = MediaService.shared
            m.track = Track(title: "Song", artist: "Band", album: "", duration: 200, id: "x"); m.playing = true
            now(on(10)); #expect(live.current?.kind == .power)
            w.hide(); #expect(w.sign && live.current?.kind == .media)
            // So this once it says it again.
            now(on(6)); #expect(w.news == nil)
            now(on(5)); #expect(w.news == .low && live.current?.kind == .power)
            w.hide(); now(on(4)); #expect(w.news == nil)
            m.playing = false; #expect(live.current?.kind == .low)
            Countdown.shared.start(600); #expect(live.current?.kind == .timer(long: false)); Countdown.shared.off()
            Prefs.shared.d.hudLow = false; #expect(live.current == nil)
        }
    }

    @Test func whatWasLowBeforeKarbStartedIsNoNews() async {
        await with(on(9)) { w, now in
            #expect(w.news == nil && LiveCenter.shared.current?.kind == .low)
            now(on(8)); #expect(w.news == nil)
        }
        // A Mac that slept through both steps warns once. One without a battery says nothing.
        await with(on(60)) { w, now in now(on(7)); #expect(w.news == .low); w.hide(); now(on(6)); #expect(w.news == nil) }
        await with(Battery(percent: 14, onAC: true, charging: true)) { w, now in now(on(14)); #expect(w.news == .low && LiveCenter.shared.notice == nil) }
        let w = Power.shared, read = w.read
        w.read = { nil }; w.start(); w.changed(); #expect(w.news == nil && !w.sign); w.read = read
    }

    @Test func theSwitchesTurnTheNoticesOff() async {
        await with(on(30)) { w, now in
            Prefs.shared.d.hudLow = false; Prefs.shared.d.hudPower = false
            now(on(20)); now(on(10)); now(on(5)); #expect(w.news == nil && LiveCenter.shared.current == nil)
            now(Battery(percent: 5, onAC: true, charging: true)); #expect(w.news == nil)
            now(on(5)); #expect(w.news == nil && LiveCenter.shared.notice == nil)
        }
    }

    @Test func theChargerSaysOnlyWhatIsKnown() async throws {
        let at = { (n: Int, charging: Bool, m: Int?) in Battery(percent: n, onAC: true, charging: charging, toFull: m) }
        func say(_ b: Battery, _ settled: Bool = true) -> [String] { let w = Power.words(.charger, b, settled: settled); return [w.title, w.detail] }
        #expect(say(at(62, true, 82)) == ["Charging · 62%", "Full in about 1 h 20 min"])
        #expect(say(at(62, true, nil)) == ["Charging · 62%", "Charger connected"])
        // In the first moment nobody knows whether it is going to charge.
        #expect(say(at(62, false, nil), false) == ["Charger connected", "62%"])
        #expect(say(at(62, false, nil)) == ["Not charging · 62%", "The charger may be too weak"])
        #expect(say(at(80, false, nil)) == ["Paused at 80%", "macOS is protecting the battery"])
        #expect(say(Battery(percent: 100, onAC: true, charging: false, full: true)) == ["Fully charged", "100%"])
        #expect(Power.words(.low, on(20, 52), settled: true) == ("20% battery left", "Enough for about 50 min"))
        #expect(Power.words(.low, on(20), settled: true) == ("20% battery left", "Low battery"))
        #expect(Power.words(.low, on(10, 24), settled: true) == ("10% battery left", "Plug in the charger · about 25 min left"))
        #expect([1, 14, 17, 18, 58, 60, 82, 121].map(Power.time) == ["1 min", "14 min", "15 min", "20 min", "1 h", "1 h", "1 h 20 min", "2 h"])
        try await with(on(80)) { w, now in
            w.patience = 0.2
            now(at(80, false, nil)); #expect(w.news == .charger && !w.settled)
            for _ in 0..<100 where !w.settled { try await Task.sleep(for: .milliseconds(20)) }
            #expect(w.settled && w.battery?.starved == false && at(34, false, nil).starved)
            // Taken out again, the other notice comes at once.
            now(on(80)); #expect(w.news == .unplugged)
            #expect(Power.words(.unplugged, on(80), settled: true) == ("On battery · 80%", "Charger disconnected"))
            #expect(Power.words(.unplugged, on(80, 381), settled: true) == ("On battery · 80%", "Enough for about 6 h 20 min"))
        }
    }

    /// On the real island: large with room, small without, and the ring ends where the battery is.
    @Test(.enabled(if: !NSScreen.screens.isEmpty)) func theRingFillsUpToTheBattery() async throws {
        _ = NSApplication.shared
        // With Reduce motion, as on the computers of GitHub, nothing would move.
        Motion.shared.forced = false
        defer { Motion.shared.forced = nil }
        try await with(on(40)) { w, now in
            let n = NotchController(screen: NSScreen.screens[0]), vm = n.vm
            n.pointer = { NSPoint(x: 0, y: 0) }
            n.panel.orderFrontRegardless()
            defer { n.destroy() }
            @MainActor func arcs(_ v: NSView?) -> [RingArc.ArcView] {
                guard let v else { return [] }
                if let a = v as? RingArc.ArcView { return [a] }
                return v.subviews.flatMap { arcs($0) }
            }
            try await Task.sleep(for: .milliseconds(200))
            let small = vm.size
            now(Battery(percent: 41, onAC: true, charging: true, toFull: 100))
            #expect(vm.size.height == vm.notch.height + NotchVM.largeSize.height && vm.size.width > small.width)
            // It moves for less than a second, and nobody knows when a busy Mac begins with it.
            var moves = false
            for _ in 0..<300 where !moves {
                try await Task.sleep(for: .milliseconds(20))
                moves = arcs(n.panel.contentView).contains { abs($0.arc.strokeEnd - 0.41) < 0.001 && $0.arc.animation(forKey: "value") != nil }
            }
            #expect(moves, "the ring does not move")
            vm.crowded = true; #expect(vm.size.height < vm.notch.height + 8)
            vm.crowded = false
            let buds = BTDevice(id: "1", name: "Buds", kind: "Headphones", levels: [("L", 86), ("R", 84), (BTDevice.box, 10)], audio: true)
            // Plugged in or taken out, all of them have one size.
            let large = vm.size
            now(on(41)); #expect(w.news == .unplugged && vm.size == large)
            for g in [Power.Gear.gone, .weak, .connected] { w.show(.gear(buds, g)); #expect(vm.size == large) }
            var ends: [Int] = []
            for _ in 0..<200 where ends != [10, 84, 84, 86] {
                try await Task.sleep(for: .milliseconds(20))
                ends = arcs(n.panel.contentView).map { Int(($0.arc.strokeEnd * 100).rounded()) }.sorted()
            }
            #expect(ends == [10, 84, 84, 86], "\(ends)")
            // By itself it is gone after a while.
            for _ in 0..<300 where w.news != nil { try await Task.sleep(for: .milliseconds(20)) }
            #expect(w.news == nil && vm.size == small)
        }
    }

    @Test func aNearlyEmptyDeviceSaysSoOnce() async {
        await with(on(60)) { w, _ in
            let b = BluetoothService.shared, old = (b.report, b.paired, b.devices)
            defer { (b.report, b.paired) = (old.0, old.1); b.devices = old.2 }
            func report(_ n: Int) -> Data { Data("{\"SPBluetoothDataType\":[{\"device_connected\":[{\"Mouse \(n > 0 ? "A" : "B")\":{\"device_address\":\"00-power-test\",\"device_minorType\":\"Mouse\",\"device_batteryLevelMain\":\"\(n)%\"}}]}]}".utf8) }
            b.paired = { [] }
            b.report = { report(12) }; await b.refresh()
            #expect(w.news.map { Power.words($0, nil, settled: true) == ("Mouse A", "Low battery · 12%") } == true)
            w.hide(); b.report = { report(11) }; await b.refresh(); #expect(w.news == nil)
            b.report = { report(90) }; await b.refresh()
            Prefs.shared.d.liveBluetooth = false; b.report = { report(9) }; await b.refresh(); #expect(w.news == nil)
            b.report = { report(90) }; await b.refresh()
        }
    }
}
