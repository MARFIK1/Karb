import AppKit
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
    private(set) var locked = false

    func start() {
        guard !Demo.active else { return }
        let c = DistributedNotificationCenter.default()
        c.addObserver(forName: .init("com.apple.screenIsLocked"), object: nil, queue: .main) { _ in MainActor.assumeIsolated { LockScreenMusic.shared.lock() } }
        c.addObserver(forName: .init("com.apple.screenIsUnlocked"), object: nil, queue: .main) { _ in MainActor.assumeIsolated { LockScreenMusic.shared.unlock() } }
    }

    private func lock() {
        locked = true
        guard Prefs.shared.d.lockMusic else { return }
        show()
    }

    func unlock() {
        locked = false
        panel?.close()
        panel = nil
    }

    static let size = CGSize(width: 380, height: 210)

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
    @ObservedObject private var m = MediaService.shared
    @ObservedObject private var l = LyricsService.shared
    @ObservedObject private var prefs = Prefs.shared

    var body: some View {
        VStack {
            Spacer(minLength: 0)
            if let t = m.track {
                VStack(spacing: 10) {
                    HStack(spacing: 13) {
                        ArtworkView(size: 58, radius: 10)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(t.title).strong(15)
                            Text(t.artist).font(.system(size: 12.5)).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                        MusicBars(color: m.tint, playing: m.playing).frame(width: 20, height: 15)
                    }
                    if prefs.d.showLyrics, !l.lines.isEmpty, l.synced {
                        TimelineView(.periodic(from: .now, by: 0.3)) { c in
                            Text(l.index(at: m.position(at: c.date)).map { l.lines[$0].text } ?? "♪").font(.system(size: 13, weight: .semibold)).foregroundStyle(.white.opacity(0.92)).lineLimit(1).minimumScaleFactor(0.7)
                        }
                    }
                    if t.duration > 0 { SeekBar() }
                    if m.canControl { TransportView(size: 15) }
                }
                .padding(16)
                .background {
                    RoundedRectangle(cornerRadius: 24, style: .continuous).fill(.black.opacity(0.62))
                        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(LinearGradient(colors: [m.tint.opacity(0.35), .clear], startPoint: .topLeading, endPoint: .bottomTrailing)))
                        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).stroke(.white.opacity(0.14)))
                }
                .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .environment(\.colorScheme, .dark)
        .animation(.easeInOut(duration: 0.25), value: m.track?.id)
    }
}
