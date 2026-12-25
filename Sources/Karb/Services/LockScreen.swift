import AppKit
import Combine
import SwiftUI

/// A window space above the lock screen. macOS has no public way to show anything there, so this uses the
/// private SkyLight framework. It only places Karb's own window; it reads nothing and unlocks nothing.
@MainActor final class LockScreenSpace {
    private typealias Main = @convention(c) () -> Int32
    private typealias Create = @convention(c) (Int32, Int32, CFDictionary?) -> Int32
    private typealias Level = @convention(c) (Int32, Int32, Int32) -> Int32
    private typealias Spaces = @convention(c) (Int32, CFArray) -> Int32
    private typealias Move = @convention(c) (Int32, Int32, CFArray, Int32) -> Int32
    private let connection: Int32
    private let space: Int32
    private let move: Move

    init?() {
        guard let h = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_NOW),
              let m = dlsym(h, "SLSMainConnectionID"), let c = dlsym(h, "SLSSpaceCreate"), let l = dlsym(h, "SLSSpaceSetAbsoluteLevel"),
              let s = dlsym(h, "SLSShowSpaces"), let a = dlsym(h, "SLSSpaceAddWindowsAndRemoveFromSpaces") else { return nil }
        connection = unsafeBitCast(m, to: Main.self)()
        space = unsafeBitCast(c, to: Create.self)(connection, 1, nil)
        guard space != 0 else { return nil }
        move = unsafeBitCast(a, to: Move.self)
        _ = unsafeBitCast(l, to: Level.self)(connection, space, 400) // the lock screen itself is at 300
        _ = unsafeBitCast(s, to: Spaces.self)(connection, [space] as CFArray)
    }

    func add(_ w: NSWindow) { _ = move(connection, space, [w.windowNumber] as CFArray, 7) }
}

/// Shows a music card while the Mac is locked and something is playing or was just paused.
@MainActor final class LockScreenMusic {
    static let shared = LockScreenMusic()
    private var space: LockScreenSpace?
    private var panel: NSPanel?
    private var dark: AnyCancellable?
    var locked = false
    var wantsLyrics: Bool { locked && Prefs.shared.d.lockMusic && Prefs.shared.d.lockLyrics }

    func start() {
        guard !Demo.active else { return }
        let c = DistributedNotificationCenter.default()
        c.addObserver(forName: .init("com.apple.screenIsLocked"), object: nil, queue: .main) { _ in MainActor.assumeIsolated { LockScreenMusic.shared.lock() } }
        c.addObserver(forName: .init("com.apple.screenIsUnlocked"), object: nil, queue: .main) { _ in MainActor.assumeIsolated { LockScreenMusic.shared.unlock() } }
        // Music often plays on for hours while the screen is dark.
        dark = Display.shared.$awake.dropFirst().receive(on: RunLoop.main).sink { on in
            MainActor.assumeIsolated { let l = LockScreenMusic.shared; if !on { l.putAway() } else if l.locked { l.lock() } }
        }
        // Nobody tells about a Mac that was locked before Karb started, for example again after an update.
        if Self.macIsLocked { lock() }
    }
    nonisolated static var macIsLocked: Bool { (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool == true }

    func lock() {
        locked = true
        // Most Macs lock themselves only when the screen is dark already. Then the card comes with the light.
        guard Prefs.shared.d.lockMusic, Display.shared.awake else { return }
        show()
        let m = MediaService.shared
        if let t = m.track { LyricsService.shared.load(t) }
        // The words follow the position, so it should be exact.
        if wantsLyrics, Prefs.shared.d.mediaConnected { Task { await m.refresh() } }
    }

    func unlock() {
        locked = false
        putAway()
    }
    private func putAway() { panel?.finish(); panel = nil }
    var shown: Bool { panel != nil }

    /// The card sits at the bottom, so lyrics make it grow upwards.
    static let size = CGSize(width: 380, height: 370)

    /// Above the password field, which sits in the lowest part of the screen.
    static func frame(in s: NSRect) -> NSRect { NSRect(x: s.midX - size.width / 2, y: s.minY + s.height * 0.24, width: size.width, height: size.height) }

    func show() {
        guard panel == nil, let screen = NSScreen.screens.first(where: \.isBuiltin) ?? NSScreen.screens.first else { return }
        space = space ?? LockScreenSpace()
        guard let space else { return }
        let p = NSPanel(contentRect: Self.frame(in: screen.frame), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.isReleasedWhenClosed = false
        p.hidesOnDeactivate = false
        p.animationBehavior = .none
        p.level = .screenSaver
        p.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        p.appearance = NSAppearance(named: .darkAqua)
        p.contentView = FlushHostingView(rootView: LockMusicCard())
        p.orderFrontRegardless()
        space.add(p)
        panel = p
    }
}

/// Buttons here can only control playback: the card never opens apps, links or text fields.
struct LockMusicCard: View {
    /// What the card shows. It changes all at once, when the cover of the next song is there too.
    private struct Song: Equatable { var key: String, title: String, artist: String, cover: NSImage?, tint: Color, way: CGFloat }
    private struct Names: Equatable { let title: String, artist: String }
    private struct Words: Equatable { var key = "", lines: [LyricLine] = [], way: CGFloat = 1, timed = true }

    @ObservedObject private var m = MediaService.shared
    @ObservedObject private var l = LyricsService.shared
    @ObservedObject private var prefs = Prefs.shared
    @State private var song: Song?
    @State private var waiting: Task<Void, Never>?
    @State private var words = Words()
    /// The room for the words stays while those of the next song are on their way, so that the card does not shrink and grow again.
    @State private var tall = false
    @State private var patience: Task<Void, Never>?
    @State private var resting = false
    @State private var changedAt = Date.distantPast

    private var key: String? { m.track.map { $0.title + "\n" + $0.artist } }
    private var current: Song? { m.track.map { Song(key: key ?? "", title: $0.title, artist: $0.artist, cover: m.artwork, tint: m.tint, way: m.way) } }

    private func songChanged() {
        waiting?.cancel()
        changedAt = .now
        guard song != nil, m.track != nil else { show(); return }
        waiting = Task { try? await Task.sleep(for: .milliseconds(500)); if !Task.isCancelled { show() } }
    }
    private func coverChanged() {
        guard m.artwork != nil else { return }
        if song?.key != key { show() } else { withAnimation(.easeInOut(duration: 0.3)) { song?.cover = m.artwork; song?.tint = m.tint } }
    }
    private func show(first: Bool = false) {
        waiting?.cancel()
        let new = current
        withAnimation(.easeInOut(duration: 0.6)) { song = new }
        fit(new, first: first)
    }
    private func fit() { fit(song) }
    private func fit(_ s: Song?, first: Bool = false) {
        // Until the next song is shown, the words of the old one stay too.
        guard s?.key == key else { return }
        patience?.cancel()
        let found = prefs.d.lockLyrics ? l.lines : []
        words = Words(key: (s?.key ?? "") + (found.isEmpty ? "" : "\nwords"), lines: found, way: s?.way ?? 1, timed: l.synced)
        if !found.isEmpty { grow(true, at: first) } else if !l.loading || !prefs.d.lockLyrics { grow(false) } else if tall {
            patience = Task { try? await Task.sleep(for: .seconds(4)); if !Task.isCancelled { grow(false) } }
        }
    }
    /// A new card whose words are known already has its full size at once.
    private func grow(_ on: Bool, at once: Bool = false) { if once { tall = on } else if tall != on { withAnimation(.spring(response: 0.42, dampingFraction: 0.9)) { tall = on } } }
    /// Players often report a short pause between two songs.
    private func rest() {
        let calm = Animation.spring(response: 0.38, dampingFraction: 0.62)
        if m.playing { withAnimation(calm) { resting = false }; return }
        Task {
            if Date.now.timeIntervalSince(changedAt) < 1.5 { try? await Task.sleep(for: .milliseconds(600)) }
            if !m.playing { withAnimation(calm) { resting = true } }
        }
    }

    var body: some View {
        VStack {
            Spacer(minLength: 0)
            // The first drawing comes before anything is kept here.
            if let s = song ?? current, let t = m.track {
                VStack(spacing: 10) {
                    HStack(spacing: 13) {
                        Sliding(s, key: s.key, way: s.way, distance: 66, shrink: 0.3) { s, _ in CoverView(image: s.cover, tint: s.tint, size: 58, radius: 10) }
                            .frame(width: 58, height: 58).scaleEffect(resting ? 0.84 : 1).zIndex(1)
                        Sliding(Names(title: s.title, artist: s.artist), key: s.key, way: s.way, distance: 46, delay: 0.04, alignment: .leading) { n, _ in
                            VStack(alignment: .leading, spacing: 3) {
                                Text(n.title).strong(15)
                                Text(n.artist).font(.system(size: 12.5)).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
                            }.frame(maxWidth: .infinity, alignment: .leading)
                        }
                        // Fades out just before the cover instead of being cut off.
                        .padding(.leading, 13).mask { HStack(spacing: 0) { LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing).frame(width: 13); Color.black } }.padding(.leading, -13)
                        MusicBars(color: s.tint, playing: !resting).frame(width: 20, height: 15)
                    }
                    if tall {
                        Sliding(words, key: words.key, way: words.way, distance: 34) { words, leaving in
                            if words.lines.isEmpty { Color.clear } else {
                                LyricsView(size: 18, given: words.lines, frozen: leaving || s.key != key, dimmed: resting, timed: words.timed)
                            }
                        }.frame(height: 150)
                            // The card needs a moment to make room, and until then the words would lie over the title.
                            .transition(.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.25).delay(0.2)), removal: .opacity.animation(.easeOut(duration: 0.1))))
                    }
                    if t.duration > 0 { SeekBar(smooth: s.tint) }
                    if m.canControl { TransportView(size: 15, lively: true) }
                }
                .padding(16)
                .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                .background {
                    RoundedRectangle(cornerRadius: 24, style: .continuous).fill(.black.opacity(0.62))
                        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(LinearGradient(colors: [s.tint.opacity(0.35), .clear], startPoint: .topLeading, endPoint: .bottomTrailing)))
                        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).stroke(.white.opacity(0.14)))
                }
                .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .environment(\.colorScheme, .dark)
        .animation(.easeInOut(duration: 0.25), value: m.track == nil)
        .onAppear { resting = !m.playing; show(first: true) }
        .onChange(of: key) { songChanged() }
        .onChange(of: m.artwork) { coverChanged() }
        .onChange(of: m.playing) { rest() }
        .onChange(of: l.lines) { fit() }
        .onChange(of: l.loading) { fit() }
        .onChange(of: prefs.d.lockLyrics) { fit() }
    }
}
