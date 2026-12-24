import Foundation
import Testing
@testable import Karb

@Test func versionsAreComparedByNumber() {
    #expect(UpdateService.newer("0.10", than: "0.9.3") && UpdateService.newer("1.0", than: "0.9") && UpdateService.newer("0.3.1", than: "0.3"))
    #expect(!UpdateService.newer("0.3.0", than: "0.3") && !UpdateService.newer("0.2.9", than: "0.3"))
    func v(_ s: String) -> String? { UpdateService.version(in: Data(s.utf8)) }
    #expect(v(#"{"tag_name":"v0.4.0"}"#) == "0.4.0" && v(#"{"tag_name":"0.4"}"#) == "0.4")
    #expect(v(#"{"tag_name":"v0.4 <b>now</b>"}"#) == nil && v(#"{"message":"Not Found"}"#) == nil && v("no") == nil)
}

extension NotchBehaviour {
    @MainActor @Test func updatesAreAskedForOnlyWhenTurnedOn() async throws {
        let p = Prefs.shared, was = p.d.tellUpdates, name = "karb.tests.updates", store = try #require(UserDefaults(suiteName: name))
        store.removePersistentDomain(forName: name)
        defer { p.d.tellUpdates = was; store.removePersistentDomain(forName: name) }
        let u = UpdateService(current: "0.3.0", store: store), day = 86400.0, t = Date.now
        var asked = 0, told: [String] = [], newest = "0.3.0", seen = true
        u.ask = { asked += 1; return newest }
        u.announce = { if seen { told.append($0) }; return seen }
        #expect(!PrefsData().tellUpdates)
        p.d.tellUpdates = false
        await u.look(now: t); #expect(asked == 0)
        // Once a day.
        p.d.tellUpdates = true
        await u.look(now: t); await u.look(now: t + 3600); #expect(asked == 1 && u.available == nil && told.isEmpty)
        // A new version waits until the island can be seen, and is told about once.
        newest = "0.4.0"; seen = false
        await u.look(now: t + day); #expect(asked == 2 && u.available == "0.4.0" && told.isEmpty)
        seen = true
        await u.look(now: t + day + 3600); await u.look(now: t + 2 * day); #expect(asked == 3 && told == ["0.4.0"])
        // Skipped, it is quiet until the next one. That is remembered after a restart.
        u.skip("0.4.0"); #expect(u.available == nil)
        #expect(UpdateService(current: "0.3.0", store: store).skipped == "0.4.0")
        newest = "0.5.0"
        await u.look(now: t + 3 * day); #expect(u.available == "0.5.0" && told == ["0.4.0", "0.5.0"])
        // Without a connection nothing is lost, and the next look tries again.
        u.ask = { asked += 1; throw URLError(.notConnectedToInternet) }
        let before = asked
        await u.look(now: t + 4 * day); await u.look(now: t + 4 * day + 3600); #expect(u.failed && asked == before + 2 && u.available == "0.5.0")
        // The version already installed is not offered.
        #expect(UpdateService(current: "0.5.0", store: store).available == nil)
    }
}
