import SwiftUI

/// Covers made ready for the size they are shown at. The screen itself looks at only a few of the picture's dots when it
/// shrinks one, so a detailed cover turns into noise. Here every dot counts.
@MainActor enum SmoothCover {
    private final class Copies { var bySide: [Int: NSImage] = [:] }
    /// A copy lives as long as its cover.
    private static let made = NSMapTable<NSImage, Copies>.weakToStrongObjects()

    static func fit(_ i: NSImage, _ side: CGFloat, _ scale: CGFloat) -> NSImage {
        let px = Int((side * scale).rounded(.up))
        if let known = made.object(forKey: i)?.bySide[px] { return known }
        let copies = made.object(forKey: i) ?? Copies()
        // The original stays when it is no larger than needed.
        let small = shrink(i, px).map { NSImage(cgImage: $0, size: NSSize(width: CGFloat($0.width) / scale, height: CGFloat($0.height) / scale)) } ?? i
        copies.bySide[px] = small
        made.setObject(copies, forKey: i)
        return small
    }

    /// The shorter side becomes `px`, because covers fill a square. Going down by halves averages neighbouring dots.
    static func shrink(_ i: NSImage, _ px: Int) -> CGImage? {
        guard px > 0, var now = i.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let k = Double(px) / Double(min(now.width, now.height))
        guard k < 1 else { return nil }
        let w = max(Int((Double(now.width) * k).rounded()), px), h = max(Int((Double(now.height) * k).rounded()), px)
        let space = now.colorSpace.flatMap { $0.model == .rgb && $0.supportsOutput ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!
        func draw(_ from: CGImage, _ w: Int, _ h: Int) -> CGImage? {
            guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            c.interpolationQuality = .high
            c.draw(from, in: CGRect(x: 0, y: 0, width: w, height: h))
            return c.makeImage()
        }
        while now.width >= w * 2, now.height >= h * 2 {
            guard let half = draw(now, now.width / 2, now.height / 2) else { return nil }
            now = half
        }
        return now.width == w && now.height == h ? now : draw(now, w, h)
    }
}

/// A cover that fills a square.
struct CoverImage: View {
    let image: NSImage, side: CGFloat
    @Environment(\.displayScale) private var scale
    var body: some View { Image(nsImage: SmoothCover.fit(image, side, scale)).resizable().interpolation(.high).aspectRatio(contentMode: .fill).frame(width: side, height: side) }
}

struct ArtworkView: View {
    var size: CGFloat
    var radius: CGFloat = 10
    @ObservedObject private var m = MediaService.shared
    var body: some View { CoverView(image: m.artwork, tint: m.tint, size: size, radius: radius) }
}

struct CoverView: View {
    let image: NSImage?, tint: Color, size: CGFloat, radius: CGFloat
    var body: some View {
        Group {
            if let image { CoverImage(image: image, side: size) } else {
                LinearGradient(colors: [tint, tint.opacity(0.4)], startPoint: .topLeading, endPoint: .bottomTrailing)
                    .overlay(Image(systemName: "music.note").font(.system(size: size * 0.4, weight: .semibold)).foregroundStyle(.soft(0.85)))
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
}

struct TransportView: View {
    var size: CGFloat = 16
    var lively = false
    @ObservedObject private var m = MediaService.shared
    var body: some View {
        HStack(spacing: size * 0.6) {
            IconButton(icon: "backward.fill", size: size * 0.85, box: size * 2, help: tr("Previous"), lively: lively, push: lively ? -6 : 0) { m.previous() }
            IconButton(icon: m.playing ? "pause.fill" : "play.fill", size: size * 1.25, box: size * 2.2, help: tr("Play or pause"), lively: lively) { m.playPause() }
            IconButton(icon: "forward.fill", size: size * 0.85, box: size * 2, help: tr("Next"), lively: lively, push: lively ? 6 : 0) { m.next() }
        }
    }
}

/// A clock for what moves along with a song. It stands still while the song does. Something else may redraw a view between
/// two ticks, and then the date of the last one is already old, so views ask for the time themselves.
struct Ticks: TimelineSchedule {
    let every: Double, on: Bool
    func entries(from start: Date, mode: TimelineScheduleMode) -> AnyIterator<Date> {
        var n = 0.0
        return AnyIterator { defer { n += 1 }; return n == 0 || on ? start.addingTimeInterval(n * every) : nil }
    }
}

/// A view with this wakes up at given moments and rests between them.
struct Moments: TimelineSchedule {
    let dates: [Date]
    func entries(from start: Date, mode: TimelineScheduleMode) -> [Date] { [start] + dates.filter { $0 > start }.sorted() }
}

struct SeekBar: View {
    /// Moves between two looks at the time too, and has its own colour.
    var smooth: Color?
    @ObservedObject private var m = MediaService.shared
    @State private var drag: Double?
    var body: some View {
        TimelineView(Ticks(every: 0.5, on: m.playing)) { t in
            let dur = max(m.track?.duration ?? 1, 1), pos = drag.map { $0 * dur } ?? m.position(at: max(t.date, .now))
            HStack(spacing: 8) {
                Text(mmss(pos)).dim(10).monospacedDigit()
                GeometryReader { g in
                    Bar(value: pos / dur, color: smooth ?? m.tint, height: 5).animation(smooth != nil && drag == nil ? Motion.calm(.easeOut(duration: 0.5)) : nil, value: m.jumps).frame(maxHeight: .infinity).contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 0)
                            .onChanged { drag = min(max($0.location.x / g.size.width, 0), 1) }
                            .onEnded { _ in if let d = drag { m.seek(d * dur) }; drag = nil })
                }.frame(height: 16)
                Text("-" + mmss(dur - pos)).dim(10).monospacedDigit()
            }
        }
    }
}

struct MediaModule: View {
    @ObservedObject private var m = MediaService.shared
    @ObservedObject private var prefs = Prefs.shared
    private var web: (title: String, action: () -> Void)? { prefs.d.youtubeMusic ? nil : (tr("Turn on YouTube Music"), { prefs.d.youtubeMusic = true }) }
    var body: some View {
        if let t = m.track {
            HStack(spacing: 18) {
                ArtworkView(size: 126, radius: 14).shadow(color: m.tint.opacity(0.5), radius: 18).onTapGesture { m.openPlayer() }
                VStack(alignment: .leading, spacing: 5) {
                    Text(t.title).strong(16)
                    Text(t.artist).dim(12.5)
                    if let e = m.error { Text(e).font(.system(size: 10)).foregroundStyle(.orange).lineLimit(2) } else { Text(m.external != nil ? [t.album, m.sourceName].filter { !$0.isEmpty }.joined(separator: " · ") : t.album).dim(11) }
                    Spacer(minLength: 0)
                    if t.duration > 0 { SeekBar() }
                    HStack {
                        TransportView()
                        Spacer()
                        if m.player == .music { IconButton(icon: m.favorite ? "star.fill" : "star", active: m.favorite, help: tr("Favorite")) { m.toggleFavorite() } }
                        IconButton(icon: "quote.bubble", active: prefs.d.showLyrics, help: tr("Lyrics from lrclib.net")) {
                            prefs.d.showLyrics.toggle()
                            if prefs.d.showLyrics { LyricsService.shared.load(t) }
                        }
                    }
                }
                if prefs.d.showLyrics { LyricsView().frame(width: 230) }
            }
            .padding(.vertical, 8)
            .task { while !Task.isCancelled { if prefs.d.mediaConnected { await m.refresh() }; try? await Task.sleep(for: .seconds(4)) } }
        } else if prefs.d.mediaConnected {
            EmptyState(icon: "music.note", text: m.error ?? tr("Play something in Spotify, Apple Music or YouTube Music."), button: tr("Check again"), second: web) { Task { await m.refresh() } }
        } else {
            EmptyState(icon: "music.note", text: m.error ?? tr("Spotify and Apple Music appear here on their own. For full control, connect them; macOS will ask for permission."), button: tr("Connect"), second: web) { m.connect() }
        }
    }
}

/// The words on the island can be scrolled. On the lock screen they glide along by themselves.
struct LyricsView: View {
    var size: CGFloat = 12
    /// Words for the lock screen. Their song may be over already, and then they stay where they are.
    var given: [LyricLine]?, frozen = false, dimmed = false
    /// Words without times have no line to point at, so they only move along with the song, about as fast as it goes.
    var timed = true
    @State private var last: Int?
    @ObservedObject private var l = LyricsService.shared
    @ObservedObject private var m = MediaService.shared

    /// The line being sung has to stand out at a glance, also from across the room and while the song is paused.
    static func light(_ line: Int, now: Int?, paused: Bool, timed: Bool = true) -> Double {
        guard timed else { return 0.8 }
        return line == now ? (paused ? 0.85 : 1) : line > now ?? -1 ? 0.38 : 0.28
    }

    var body: some View {
        let lines = given ?? l.lines
        if lines.isEmpty {
            Text(l.loading ? tr("Looking for lyrics…") : tr("No lyrics found.")).dim(11).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if given != nil {
            TimelineView(cues(lines, early: Self.early)) { t in gliding(lines, m.position(at: max(t.date, .now))) }
        } else {
            TimelineView(cues(lines)) { t in scrolling(lines, l.index(at: m.position(at: max(t.date, .now)))) }
                .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.2), .init(color: .black, location: 0.8), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
        }
    }

    /// With this start the movement is halfway through just when the line is sung.
    private static let early = 0.1

    /// Only the moments when another line begins. Looking all the time whether it does kept the Mac awake for nothing.
    private func cues(_ lines: [LyricLine], early: Double = 0) -> Moments {
        guard m.playing, !frozen, given != nil || l.synced else { return Moments(dates: []) }
        let now = Date.now, at = m.position(at: now)
        // A moment later, so that by then it has surely begun.
        return Moments(dates: LyricsService.begins(lines, timed: timed, m.track?.duration ?? 0).map { now.addingTimeInterval($0 - (timed ? early : 0) - at + 0.02) })
    }

    private func gliding(_ lines: [LyricLine], _ at: Double) -> some View {
        let place = frozen ? last : timed ? LyricsService.index(lines, at + Self.early) : LyricsService.about(lines, at, m.track?.duration ?? 0)
        return GlidingLines(words: .init(lines: lines, size: size, timed: timed), place: place, dimmed: dimmed, still: Motion.shared.reduced) { m.seek($0.time) }
            .onChange(of: place, initial: true) { _, n in if !frozen { last = n } }
    }

    private func scrolling(_ lines: [LyricLine], _ now: Int?) -> some View {
        ScrollViewReader { p in
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: size * 0.6) {
                    ForEach(lines) { line in
                        Text(line.text.isEmpty ? l.synced ? "♪" : " " : line.text)
                            .font(.system(size: size, weight: line.id == now ? .bold : .medium))
                            .foregroundStyle(.soft(Self.light(line.id, now: now, paused: false, timed: l.synced)))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .animation(.easeInOut(duration: 0.35), value: now).id(line.id)
                            .onTapGesture { if l.synced { m.seek(line.time) } }
                    }
                }.padding(.vertical, 30)
            }
            .onChange(of: now) { _, n in if let n { withAnimation(.easeInOut(duration: 0.35)) { p.scrollTo(n, anchor: .center) } } }
            // Opened in the middle of a song.
            .onAppear { if let now { p.scrollTo(now, anchor: .center) } }
        }
    }
}
