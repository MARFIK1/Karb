import Foundation
import Testing
@testable import Karb

extension NotchBehaviour {
    @Test func systemWindowsAreNotScreenTime() {
        let p = Prefs.shared, t = ScreenTimeService.shared, saved = p.d, day = t.today
        defer { p.d = saved; t.today = day }
        p.d = PrefsData()
        #expect(p.countsScreenTime)
        t.activated("com.example.one")
        let before = t.today.switches
        for id in ScreenTimeService.system {
            t.activated(id)
            #expect(t.current == nil)
            t.activated("com.example.one")
        }
        #expect(t.current == "com.example.one" && t.today.switches == before)
        t.activated("com.example.two")
        #expect(t.current == "com.example.two" && t.today.switches == before + 1)
        #expect(ScreenTimeService.system.allSatisfy { t.today.apps[$0] == nil })
    }
}
