import AppKit
import SwiftUI
import Testing
@testable import Karb

/// Readings recorded from a real MacBook sensor with a phone showing plain colours at the camera.
private let red = (185.4, 96.5, 7.1), green = (152.2, 326.0, 69.9), blue = (110.0, 33.3, 583.9), white = (515.7, 528.1, 707.0), burgundy = (49.0, 23.7, 7.9), dark = (0.0, 0.0, 0.0)
private func run(_ s: inout ColorSense, _ v: (Double, Double, Double), _ n: Int, from t: Double = 0) -> LinearColor? {
    var out: LinearColor?
    for i in 0..<n { out = s.feed(v.0, v.1, v.2, at: t + Double(i) / 10) ?? out }
    return out
}

@Test func recordedColorsAreRecognised() throws {
    for (v, strongest) in [(red, \LinearColor.r), (green, \LinearColor.g), (blue, \LinearColor.b), (burgundy, \LinearColor.r)] as [((Double, Double, Double), KeyPath<LinearColor, Double>)] {
        var s = ColorSense()
        #expect(run(&s, dark, 20) == nil)
        let c = try #require(run(&s, v, 10))
        #expect(c[keyPath: strongest] == c.top && c.saturation > 0.85)
        #expect(run(&s, dark, 10) == nil)
    }
}

@Test func ordinaryLightLeavesTheNotchBlack() {
    var s = ColorSense()
    #expect(run(&s, dark, 50) == nil)
    #expect(run(&s, white, 50) == nil)
    // A warm 2700 K lamp, from the first reading on.
    var lamp = ColorSense()
    #expect(run(&lamp, (109.8, 100, 35.6), 100) == nil)
    // The same lamp switched on after a while in the dark, in a room that had daylight before.
    var evening = ColorSense()
    #expect(run(&evening, white, 50) == nil)
    #expect(run(&evening, dark, 60, from: 5) == nil)
    #expect(run(&evening, (109.8, 100, 35.6), 100, from: 11) == nil)
    // Something red still counts under that lamp.
    #expect(run(&evening, burgundy, 10, from: 21) != nil)
    // A glance: too short to count.
    var quick = ColorSense()
    #expect(run(&quick, red, ColorSense.needed - 1) == nil)
    // Colours that keep changing, such as a film.
    var film = ColorSense()
    for i in 0..<60 { let v = [red, green, blue][i / 3 % 3]; #expect(film.feed(v.0, v.1, v.2, at: Double(i) / 10) == nil) }
}

@Test func coloredRoomBecomesTheNewWhite() throws {
    var s = ColorSense()
    #expect(run(&s, burgundy, 700) != nil)
    #expect(run(&s, burgundy, 50, from: 70) == nil)
    let c = try #require(run(&s, blue, 10, from: 76))
    #expect(c.top == c.b)
}

@Test func coversAreMatchedNotGuessed() {
    let s = Track(title: "Song", artist: "Zoë", album: "B", duration: 1, id: "spotify:track:abc")
    #expect(CoverLookup.request(.spotify, s)?.absoluteString == "https://open.spotify.com/oembed?url=spotify:track:abc")
    #expect(CoverLookup.request(.spotify, Track(title: "x", artist: "y", album: "", duration: 1, id: "spotify:local:x")) == nil)
    #expect(CoverLookup.cover(.spotify, s, in: Data(#"{"thumbnail_url":"http://plain/x"}"#.utf8)) == nil)
    let d = Data(#"{"results":[{"trackName":"Song (Live)","artistName":"Zoe","artworkUrl100":"https://a/1/100x100bb.jpg"},{"trackName":"song","artistName":"ZOE","collectionName":"A","artworkUrl100":"https://a/2/100x100bb.jpg"},{"trackName":"Song","artistName":"Zoe","collectionName":"b","artworkUrl100":"https://a/3/100x100bb.jpg"}]}"#.utf8)
    #expect(CoverLookup.cover(.music, s, in: d)?.absoluteString == "https://a/3/300x300bb.jpg")
}

/// Prints what a recording would have done: KARB_REPLAY=<file with "time x y z" lines>.
@Test(.enabled(if: ProcessInfo.processInfo.environment["KARB_REPLAY"] != nil)) func replay() throws {
    var s = ColorSense(), last = ""
    for l in try String(contentsOfFile: ProcessInfo.processInfo.environment["KARB_REPLAY"]!, encoding: .utf8).split(separator: "\n") {
        let v = l.split(separator: " ").compactMap { Double($0) }
        let c = s.feed(v[1], v[2], v[3], at: v[0]).map { String(format: "%.1f %.1f %.1f", $0.r, $0.g, $0.b) } ?? "-"
        if c != last { print("replay", v[0], c); last = c }
    }
}

@MainActor @Test func coverTintFollowsTheCover() {
    let i = NSImage(size: NSSize(width: 300, height: 300), flipped: false) { _ in NSColor(srgbRed: 0.1, green: 0.3, blue: 0.9, alpha: 1).setFill(); NSRect(x: 40, y: 40, width: 220, height: 220).fill(); return true }
    let c = NSColor(MediaService.averageColor(i)).usingColorSpace(.sRGB)!
    #expect(c.blueComponent > 0.7 && c.redComponent < 0.4)
}

/// Asks the real services for the cover of a well-known song. Runs only with KARB_LIVE=1.
@Test(.enabled(if: ProcessInfo.processInfo.environment["KARB_LIVE"] != nil)) func liveCovers() async throws {
    let s = await CoverLookup.image(.spotify, Track(title: "", artist: "", album: "", duration: 0, id: "spotify:track:4uLU6hMCjMI75M1A2tKUQC"))
    let a = await CoverLookup.image(.music, Track(title: "Never Gonna Give You Up (2022 Remaster)", artist: "Rick Astley", album: "", duration: 0, id: "x"))
    #expect((s?.representations.first?.pixelsWide ?? 0) >= 300)
    #expect((a?.representations.first?.pixelsWide ?? 0) >= 300)
}

/// Recorded while a burgundy phone was moved in front of the camera in a dark room, lit only by the screen.
private let darkScans = ["0.44,0.10,0.65 0.47,0.20,0.68 1.17,0.79,1.21 2.55,1.99,2.42 3.03,2.08,2.81 2.69,1.74,2.52 1.74,0.84,1.77 1.17,0.30,1.22 1.33,0.78,1.30 1.12,0.58,1.20 0.86,0.41,0.87 0.44,0.11,0.50 0.29,0.08,0.23 0.49,0.12,0.68 0.73,0.31,0.79 1.00,0.52,1.07 1.48,0.89,1.60 1.36,0.79,1.44 0.87,0.39,1.19 0.87,0.20,1.33 0.89,0.23,1.02 0.74,0.32,0.92 0.38,0.09,0.55 0.18,0.05,0.21 0.08,0.03,0.00 0.00,0.00,0.00 0.08,0.03,0.00 0.08,0.03,0.00",
    "0.00,0.00,0.00 0.00,0.00,0.00 0.00,0.00,0.00 0.00,0.00,0.00 1.72,1.15,1.73 3.80,3.02,3.71 3.09,2.13,3.06 2.37,1.44,2.44 1.39,0.55,1.68 0.46,0.13,0.32 0.29,0.07,0.33 0.08,0.03,0.00 0.10,0.04,0.00 0.30,0.08,0.34 0.49,0.12,0.56 0.76,0.23,1.19 0.46,0.11,0.64 0.48,0.12,0.67 0.57,0.15,0.66 0.78,0.19,1.05 0.84,0.34,1.02 1.09,0.59,1.28 1.32,0.74,1.47 1.10,0.60,1.29 1.06,0.59,1.13 0.78,0.29,0.95 0.17,0.04,0.19 0.08,0.03,0.00",
    "1.09,0.67,1.10 2.07,1.54,1.95 1.70,0.91,1.65 1.85,1.08,1.79 2.06,1.20,1.98 1.60,0.78,1.78 1.10,0.32,1.27 0.78,0.20,0.78 1.14,0.62,1.33 1.04,0.51,1.19 1.32,0.78,1.30 2.33,1.66,2.26 2.61,1.73,2.58 2.63,1.70,2.69 2.07,1.25,2.17 1.14,0.33,1.45 0.45,0.12,0.42 0.27,0.07,0.31 0.08,0.03,0.00 0.09,0.03,0.00 0.77,0.19,1.04 1.02,0.48,1.16 0.28,0.07,0.31 0.00,0.00,0.00 0.00,0.00,0.00 0.88,0.36,1.07 1.51,0.98,1.54 1.44,0.89,1.52 1.22,0.69,1.24 1.09,0.56,1.17 0.72,0.28,0.76 0.73,0.27,0.99 0.83,0.19,1.27 0.77,0.31,0.94 0.84,0.27,0.98 0.63,0.15,0.85 0.08,0.03,0.00 0.00,0.00,0.00"]
/// The same phone with a warm lamp on, from uncovered to covered and back.
private let lampCover = "91.53,81.73,24.51 91.10,81.47,24.25 91.12,81.56,24.27 91.14,81.46,24.30 91.35,81.53,24.44 91.14,81.46,24.30 91.10,81.47,24.25 90.99,81.34,24.28 91.10,81.47,24.25 91.14,81.46,24.30 91.34,81.62,24.27 91.02,81.34,24.47 91.14,81.46,24.30 91.02,81.34,24.47 91.10,81.47,24.25 91.14,81.46,24.30 91.03,81.33,24.33 91.14,81.46,24.30 91.03,81.33,24.33 90.87,81.27,24.32 91.05,81.24,24.31 90.78,81.05,24.33 91.49,81.75,24.46 90.78,81.05,24.33 91.02,81.30,25.01 77.72,69.34,21.59 24.44,21.31,7.23 21.62,18.52,6.46 16.38,13.83,4.99 10.50,8.31,3.26 6.71,4.98,2.48 6.02,4.24,2.26 4.96,3.19,1.95 3.08,1.66,1.40 1.60,0.59,0.56 1.36,0.62,0.57 0.65,0.25,0.07 0.49,0.16,0.08 0.78,0.28,0.19 0.84,0.29,0.33 0.86,0.37,0.28 0.62,0.20,0.10 0.63,0.24,0.07 1.79,0.94,0.67 2.69,1.66,0.96 2.38,1.41,0.80 2.24,1.28,0.51 1.91,1.09,0.33 2.50,1.64,0.47 9.11,7.70,2.12 14.37,12.25,3.13 34.03,29.98,8.61 89.28,79.91,23.64 89.52,80.01,23.64 89.73,80.30,23.59 90.14,80.48,24.06 90.12,80.58,24.08 90.21,80.71,24.02 90.87,81.27,24.32 91.13,81.47,24.44"
private func readings(_ s: String) -> [ScanSense.Reading] { s.split(separator: " ").map { let v = $0.split(separator: ",").compactMap { Double($0) }; return (v[0], v[1], v[2]) } }
private func hue(_ c: LinearColor) -> Double { NSColor(c.color(brightness: 0.5)).usingColorSpace(.sRGB)!.hueComponent * 360 }

@Test func burgundyIsBurgundyInTheDark() throws {
    for d in darkScans {
        var s = ScanSense(), out: LinearColor?
        for r in readings(d) where out == nil { out = s.feed(r.x, r.y, r.z) }
        let c = try #require(out)
        print("scan", hue(c), c)
        #expect((330...355).contains(hue(c)) && c.saturation > 0.6)
        // The automatic mode leaves such weak light alone instead of guessing.
        var a = ColorSense()
        #expect(readings(d).enumerated().allSatisfy { a.feed($1.x, $1.y, $1.z, at: Double($0) / 10) == nil })
    }
}

@Test func scanIgnoresWhiteThingsAndNothing() {
    var none = ScanSense(), paper = ScanSense(), still = ScanSense()
    for i in 0..<100 {
        #expect(none.feed(0, 0, 0) == nil)
        let k = 1 + 0.8 * sin(Double(i) / 4)
        #expect(paper.feed(1.9 * k, 2 * k - 0.28, 2.18 * k + 0.29) == nil)
        #expect(still.feed(1.1, 0.6, 1.26) == nil)
    }
}

@Test func coveringTheSensorInALitRoomIsNoticed() {
    var c = CoverSense(), hits = 0
    for (i, r) in readings(lampCover).enumerated() where c.feed(r.x, r.y, r.z, at: Double(i) / 10) != nil { hits += 1 }
    #expect(hits == 1)
    // The lamp is switched off.
    var off = CoverSense()
    for i in 0..<100 { let k = i < 50 ? 1.0 : 0; #expect(off.feed(90 * k, 81 * k, 24 * k, at: Double(i) / 10) == nil) }
}

/// Changes the shared settings, so it takes turns with the other tests that do.
extension NotchBehaviour {
    @Test func frameModesKeepTheirPromises() {
        let s = AmbientColorService.shared, before = Prefs.shared.d
        defer { Prefs.shared.d = before; s.apply(.off) }
        Prefs.shared.d.frameMode = .live
        s.show(LinearColor(r: 1, g: 0.1, b: 0.3))
        let saved = Prefs.shared.d.frameColor
        #expect(s.color != nil && !saved.isEmpty)
        // All black hides the colour but does not forget it.
        Prefs.shared.d.frameMode = .off; s.apply(.off)
        #expect(s.color == nil && Prefs.shared.d.frameColor == saved)
        Prefs.shared.d.frameMode = .saved; s.apply(.saved)
        #expect(s.color?.hexString == saved)
        s.pick(Color(hex: "#6B1F36"))
        #expect(Prefs.shared.d.frameColor == "#6B1F36" && s.color?.hexString == "#6B1F36")
        s.clear()
        #expect(s.color == nil && Prefs.shared.d.frameColor.isEmpty)
    }

    @Test func frameFollowsTheAccentAndTheCover() async {
        let s = AmbientColorService.shared, m = MediaService.shared, before = Prefs.shared.d, playing = m.playing, tint = m.tint
        defer { m.playing = playing; m.tint = tint; Prefs.shared.d = before; s.apply(.off) }
        Prefs.shared.d.frameMode = .accent; Prefs.shared.d.accentHex = "#4C9BFF"; s.apply(.accent)
        #expect(s.color?.hexString == "#4C9BFF")
        m.playing = true; m.tint = Color(hex: "#E0564A")
        Prefs.shared.d.frameMode = .cover; s.apply(.cover)
        #expect(s.color?.hexString == "#E0564A")
        // Nothing plays, so there is no cover to follow.
        m.playing = false; s.apply(.cover)
        #expect(s.color == nil)
        // The sensor starts from black, not from the last cover.
        m.playing = true; s.apply(.cover); Prefs.shared.d.frameMode = .live; s.apply(.live)
        #expect(s.color == nil)
        // "Back to black" has to last, although the next song has a cover too.
        Prefs.shared.d.frameMode = .cover; s.apply(.cover); s.clear()
        #expect(s.color == nil && Prefs.shared.d.frameMode == .off)
    }
}

@Test func existingUsersKeepTheirFrame() throws {
    #expect(PrefsData().frameMode == .cover) // a new install
    var saved = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(PrefsData())) as? [String: Any])
    for m in ["live", "saved", "off"] { saved["frameMode"] = m; #expect(PrefsData.merged(saved: saved).frameMode.rawValue == m) }
}

@Test func darkAccentsBecomeReadable() {
    #expect(Color(hex: "#FF8A4C").readableOnBlack.hexString == "#FF8A4C")
    for a in AppearancePane.accents { #expect(Color(hex: a.hex).readableOnBlack.hexString == a.hex) }
    let navy = NSColor(Color(hex: "#000080").readableOnBlack).usingColorSpace(.sRGB)!
    #expect(navy.blueComponent > navy.redComponent && navy.brightnessComponent > 0.6)
}

@MainActor @Test func coverColorIsVividNotMuddy() {
    func hue(_ parts: [(NSColor, CGFloat)]) -> (h: Double, s: Double) {
        let i = NSImage(size: NSSize(width: 240, height: 240), flipped: false) { _ in
            var x: CGFloat = 0
            for (c, w) in parts { c.setFill(); NSRect(x: x, y: 0, width: 240 * w, height: 240).fill(); x += 240 * w }
            return true
        }
        let c = NSColor(MediaService.averageColor(i)).usingColorSpace(.sRGB)!
        return (c.hueComponent * 360, c.saturationComponent)
    }
    let red = NSColor(srgbRed: 0.85, green: 0.1, blue: 0.1, alpha: 1), green = NSColor(srgbRed: 0.1, green: 0.7, blue: 0.2, alpha: 1), black = NSColor(srgbRed: 0.05, green: 0.05, blue: 0.05, alpha: 1), grey = NSColor(srgbRed: 0.5, green: 0.5, blue: 0.5, alpha: 1)
    // The average of these two would be olive.
    let r = hue([(red, 0.6), (green, 0.4)])
    #expect((r.h < 15 || r.h > 345) && r.s > 0.7)
    // A small red mark on black is what people remember.
    let mark = hue([(black, 0.85), (red, 0.15)])
    #expect((mark.h < 15 || mark.h > 345) && mark.s > 0.7)
    #expect(hue([(black, 0.5), (grey, 0.5)]).s < 0.1)
}
