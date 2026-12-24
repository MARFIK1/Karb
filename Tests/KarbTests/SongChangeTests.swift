import AppKit
import SwiftUI
import Testing
@testable import Karb

private typealias Grab = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?

extension NotchBehaviour {
    @Test func onlyAFreshPressOfPreviousGoesBackwards() {
        let m = MediaService()
        m.turn(); #expect(m.way == 1)
        m.pressed = (-1, .now); m.turn(); #expect(m.way == -1)
        m.pressed = (-1, .now.addingTimeInterval(-10)); m.turn(); #expect(m.way == 1)
    }

    /// The card used to shrink when the words of the old song went away and to grow again with the new ones.
    /// With KARB_FRAMES=<folder> every frame is saved for looking at.
    @Test(.enabled(if: Filming.works)) func lockScreenCardKeepsItsSizeWhenTheSongChanges() async throws {
        let grab = unsafeBitCast(try #require(dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage")), to: Grab.self)
        let folder = ProcessInfo.processInfo.environment["KARB_FRAMES"].map { URL(fileURLWithPath: $0) }
        let p = Prefs.shared, before = p.d, m = MediaService.shared, l = LyricsService.shared, ask = l.ask, old = (m.track, m.artwork, m.tint, m.playing)
        p.d.showLyrics = true; p.d.lockLyrics = true; p.d.mediaConnected = true // shows the buttons
        l.ask = { t in
            try? await Task.sleep(for: .milliseconds(800))
            return t.title.hasPrefix("Silent") ? .init() : .init(lines: (0..<20).map { LyricLine(id: $0, time: Double($0) * 4, text: "\(t.title), line \($0)") }, synced: t.title != "Plain")
        }
        /// The cover comes a moment after the title, as it does from a player.
        func play(_ title: String, _ color: NSColor, way: CGFloat = 1) {
            m.pressed = (way, .now); m.turn()
            m.track = Track(title: title, artist: "Band of \(title)", album: "", duration: 200, id: title); m.artwork = nil; l.trackChanged(m.track!)
            Task {
                try? await Task.sleep(for: .milliseconds(150))
                m.artwork = NSImage(size: NSSize(width: 120, height: 120), flipped: false) { color.setFill(); $0.fill(); NSColor.white.setFill(); NSRect(x: 45, y: 45, width: 30, height: 30).fill(); return true }
                m.tint = Color(nsColor: color)
            }
        }
        let size = LockScreenMusic.size, w = NSPanel(contentRect: NSRect(origin: NSScreen.screens[0].visibleFrame.origin, size: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        w.isOpaque = false; w.backgroundColor = .clear; w.hasShadow = false; w.isReleasedWhenClosed = false; w.level = .floating; w.ignoresMouseEvents = true
        w.contentView = NSHostingView(rootView: LockMusicCard())
        w.orderFrontRegardless()
        defer { w.close(); l.ask = ask; (m.track, m.artwork, m.tint, m.playing) = old; m.pressed = nil; m.turn(); l.lines = []; l.synced = false; p.d = before }

        /// Height of the card in every frame.
        func film(_ name: String, _ ms: Int, _ change: () -> Void) async throws -> [(ms: Int, height: Int, words: Int)] {
            var shots: [(ms: Int, image: CGImage)] = []
            change()
            let t = ContinuousClock.now
            while t.duration(to: .now) < .milliseconds(ms) {
                if let i = grab(.null, 8, UInt32(w.windowNumber), 1)?.takeRetainedValue() { shots.append((Int(t.duration(to: .now) / .milliseconds(1)), i)) }
                try await Task.sleep(for: .milliseconds(15))
            }
            if let d = folder?.appendingPathComponent(name) {
                try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
                for s in shots { try NSBitmapImageRep(cgImage: s.image).representation(using: .png, properties: [:])!.write(to: d.appendingPathComponent(String(format: "%04d.png", s.ms))) }
            }
            return shots.map { ($0.ms, height($0.image), words($0.image)) }
        }
        /// Bright dots where the words are.
        func words(_ i: CGImage) -> Int {
            let s = CGFloat(i.height) / size.height, r = CGRect(x: 0, y: CGFloat(i.height) - 223 * s, width: CGFloat(i.width), height: 130 * s)
            guard let part = i.cropping(to: r), let c = CGContext(data: nil, width: part.width, height: part.height, bitsPerComponent: 8, bytesPerRow: part.width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0) else { return -1 }
            c.draw(part, in: CGRect(x: 0, y: 0, width: part.width, height: part.height))
            let p = c.data!.bindMemory(to: UInt8.self, capacity: part.width * part.height)
            return (0..<part.width * part.height).count { p[$0] > 150 }
        }
        /// From the first row that is not see-through in the middle to the bottom, in points.
        func height(_ i: CGImage) -> Int {
            let h = i.height
            guard let c = CGContext(data: nil, width: 1, height: h, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return 0 }
            c.draw(i, in: CGRect(x: -i.width / 2, y: 0, width: i.width, height: h))
            let p = c.data!.bindMemory(to: UInt8.self, capacity: h * 4)
            return ((0..<h).first { p[$0 * 4 + 3] > 80 }.map { h - $0 } ?? 0) * Int(size.height) / h
        }
        m.playing = true
        play("First", .systemPurple)
        try await Task.sleep(for: .milliseconds(1700))
        let next = try await film("next", 1700) { play("Second", .systemOrange) }
        let tall = try #require(next.first?.height)
        // The old words go away and do not come back while the new ones are looked for.
        let gone = try #require(next.firstIndex { $0.words == 0 }), new = next[gone...].firstIndex { $0.words > 0 } ?? 0
        #expect(next[0].words > 100 && next.last!.words > 100 && next[new].ms > 780)
        #expect(tall > 250 && next.allSatisfy { abs($0.height - tall) <= 1 })
        let back = try await film("back", 1300) { play("First", .systemPurple, way: -1) }
        #expect(back.allSatisfy { abs($0.height - tall) <= 1 })
        // Pressed again before the first change is over.
        let quick = try await film("quick", 1900) { play("Second", .systemOrange); Task { try? await Task.sleep(for: .milliseconds(260)); play("Third", .systemGreen) } }
        #expect(quick.allSatisfy { abs($0.height - tall) <= 1 })
        #expect(try await film("pause", 700) { m.playing = false }.allSatisfy { abs($0.height - tall) <= 1 })
        #expect(try await film("resume", 700) { m.playing = true }.allSatisfy { abs($0.height - tall) <= 1 })
        // Words without times show too.
        let plain = try await film("plain", 1700) { play("Plain", .systemTeal) }
        #expect(plain.allSatisfy { abs($0.height - tall) <= 1 } && plain.last!.words > 100)
        // Locking the Mac makes a new card and only then asks for the words. The notch does not show them at that time.
        p.d.showLyrics = false; l.trackChanged(m.track!); LockScreenMusic.shared.locked = true
        defer { LockScreenMusic.shared.locked = false }
        let locking = try await film("lock", 1700) { w.contentView = FlushHostingView(rootView: LockMusicCard()); l.load(m.track!) }
        #expect(locking.last!.height == tall && locking.last!.words > 100)
        // While the card is still low the words would lie over the title.
        #expect(locking.allSatisfy { $0.height > tall - 40 || $0.words < 100 })
        // Locked again during the same song: the words are known, so the card has its full size from the start.
        let again = try await film("again", 700) { w.contentView = FlushHostingView(rootView: LockMusicCard()) }
        #expect(again.drop { $0.height == 0 }.allSatisfy { abs($0.height - tall) <= 1 } && again.last!.words > 100)
        // A song without words makes the card small once, without growing back.
        try await Task.sleep(for: .milliseconds(200))
        let silent = try await film("silent", 1700) { play("Silent", .systemPink) }.map(\.height)
        #expect(silent.last! < tall - 100 && zip(silent, silent.dropFirst()).allSatisfy { $1 <= $0 + 1 })
    }
}
