import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import Karb

private func tempDir() throws -> URL {
    let d = FileManager.default.temporaryDirectory.appendingPathComponent("karb-tests-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
    return d
}

@Test func uniqueNeverReturnsATakenName() throws {
    let d = try tempDir()
    defer { try? FileManager.default.removeItem(at: d) }
    let f = d.appendingPathComponent("File.txt")
    #expect(DropRunner.unique(f) == f)
    try Data("a".utf8).write(to: f)
    #expect(DropRunner.unique(f).lastPathComponent == "File 2.txt")
    try Data("b".utf8).write(to: d.appendingPathComponent("File 2.txt"))
    #expect(DropRunner.unique(f).lastPathComponent == "File 3.txt")
}

@Test func convertKeepsTheOriginal() throws {
    let d = try tempDir()
    defer { try? FileManager.default.removeItem(at: d) }
    let ctx = CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    let png = d.appendingPathComponent("a.png")
    let dest = CGImageDestinationCreateWithURL(png as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
    #expect(CGImageDestinationFinalize(dest))
    let before = try Data(contentsOf: png)
    #expect(DropRunner.convert(png, to: .jpeg))
    #expect(DropRunner.convert(png, to: .png))
    #expect(try Data(contentsOf: png) == before)
    #expect(Set(try FileManager.default.contentsOfDirectory(atPath: d.path)) == ["a.png", "a.jpeg", "a 2.png"])
    let text = d.appendingPathComponent("t.txt")
    try Data("x".utf8).write(to: text)
    #expect(!DropRunner.convert(text, to: .jpeg))
}

@MainActor @Test func lyricsAreParsedAndSorted() {
    let l = LyricsService.parse("[ar:Someone]\n[00:12.50] Second\n[00:01.00] First\nnoise\n[01:02.00]")
    #expect(l.map(\.text) == ["First", "Second", ""])
    #expect(l.map(\.time) == [1, 12.5, 62])
}

@Test func bluetoothReportIsParsed() {
    let j = #"{"SPBluetoothDataType":[{"device_connected":[{"AirPods":{"device_address":"AA","device_minorType":"Headphones","device_batteryLevelLeft":"86%","device_batteryLevelRight":"84 %"}},{"Mouse":{"device_minorType":"Mouse"}}],"device_not_connected":[{"Old":{}}]}]}"#
    let d = BluetoothService.parse(Data(j.utf8))
    #expect(d.map(\.name) == ["AirPods", "Mouse"])
    #expect(d[0].levels.map(\.1) == [86, 84])
    #expect(d[1].levels.isEmpty)
    #expect(BluetoothService.parse(Data("oops".utf8)).isEmpty)
}

@Test func weatherSkipsPastHours() {
    let now = Date(timeIntervalSince1970: 7200)
    let j = #"{"current":{"temperature_2m":3.4,"apparent_temperature":1,"weather_code":61,"is_day":1,"relative_humidity_2m":80,"wind_speed_10m":10,"surface_pressure":1000,"uv_index":0},"hourly":{"time":[3600,7200,10800,14400],"temperature_2m":[1,2,3,4],"weather_code":[0,0,0,0],"precipitation_probability":[0,0,null,0],"is_day":[1,1,1,0]},"daily":{"time":[0],"weather_code":[3],"temperature_2m_max":[5],"temperature_2m_min":[-2],"sunrise":[100],"sunset":[200]}}"#
    let f = WeatherService.parse(Data(j.utf8), now: now)
    #expect(f?.temp == 3.4)
    #expect(f?.hours.map(\.temp) == [3, 4])
    #expect(f?.days.first?.lo == -2)
    #expect(WeatherService.parse(Data("{}".utf8)) == nil)
}

@MainActor @Test func scheduleHandlesMidnight() {
    #expect(Prefs.contains(23, 22, 6) && Prefs.contains(3, 22, 6) && !Prefs.contains(12, 22, 6))
    #expect(Prefs.contains(9, 9, 17) && !Prefs.contains(17, 9, 17))
}

@Test func snapLayoutsStayOnScreen() {
    for l in SnapLayout.allCases {
        #expect(CGRect(x: 0, y: 0, width: 1.0001, height: 1.0001).contains(l.unit), "\(l)")
    }
}

@Test func settingsSurviveUnknownAndMissingKeys() throws {
    var p = PrefsData()
    p.pomoWork = 42
    p.dropActions = [.zip]
    var saved = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(p)) as? [String: Any])
    saved["somethingOld"] = 1
    saved["snapLayouts"] = ["noSuchLayout"] // e.g. written by a newer version
    saved.removeValue(forKey: "accentHex")
    let out = PrefsData.merged(saved: saved)
    #expect(out.pomoWork == 42)
    #expect(out.dropActions == [.zip])
    #expect(out.accentHex == PrefsData().accentHex)
    #expect(out.snapLayouts == PrefsData().snapLayouts)
}

@Test func programmingToolsStayWithThoseWhoHadThem() throws {
    #expect(!PrefsData().developerMode) // a new install
    var old = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(PrefsData())) as? [String: Any])
    #expect(!PrefsData.merged(saved: old).developerMode)
    old.removeValue(forKey: "developerMode")
    #expect(PrefsData.merged(saved: old).developerMode)
    old["disabledModules"] = ["aiCoding", "codeHosting"]
    #expect(!PrefsData.merged(saved: old).developerMode)
}

extension NotchBehaviour {
    @Test func programmingToolsAppearOnRequest() {
        let p = Prefs.shared, before = p.d
        defer { p.d = before }
        p.d = PrefsData()
        #expect(!p.isOn(.aiCoding) && !p.isOn(.codeHosting) && p.enabledModules.count == ModuleID.allCases.count - 2)
        #expect(!p.availableModules.contains(.aiCoding))
        // Moving icons keeps the unseen ones in place.
        let at = p.d.moduleOrder.firstIndex(of: .aiCoding)
        p.moveModule(0, p.enabledModules.count - 1)
        #expect(p.enabledModules.last == .dashboard && p.d.moduleOrder.firstIndex(of: .aiCoding) == at)

        p.d.disabledModules = [.aiCoding]
        p.setDeveloperMode(true)
        #expect(p.isOn(.aiCoding) && p.isOn(.codeHosting))
        // Something is always left, even if only the programming tools were showing.
        p.d.disabledModules = ModuleID.allCases.filter { !$0.forDevelopers }
        p.setDeveloperMode(false)
        #expect(p.enabledModules == [.dashboard])
    }
}

@Test func programmingSettingsSitTogetherAboveAbout() {
    #expect(SettingsPane.allCases.suffix(3) == [.ai, .code, .about])
    #expect(SettingsPane.allCases.filter(\.forDevelopers) == [.ai, .code])
}
