import SwiftUI

struct ArtworkView: View {
    var size: CGFloat
    var radius: CGFloat = 10
    @ObservedObject private var m = MediaService.shared
    var body: some View {
        Group {
            if let a = m.artwork { Image(nsImage: a).resizable().aspectRatio(contentMode: .fill) } else {
                LinearGradient(colors: [m.tint, m.tint.opacity(0.4)], startPoint: .topLeading, endPoint: .bottomTrailing)
                    .overlay(Image(systemName: "music.note").font(.system(size: size * 0.4, weight: .semibold)).foregroundStyle(.white.opacity(0.85)))
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
}

struct TransportView: View {
    var size: CGFloat = 16
    @ObservedObject private var m = MediaService.shared
    var body: some View {
        HStack(spacing: size * 0.6) {
            IconButton(icon: "backward.fill", size: size * 0.85, box: size * 2, help: tr("Previous")) { m.previous() }
            IconButton(icon: m.playing ? "pause.fill" : "play.fill", size: size * 1.25, box: size * 2.2, help: tr("Play or pause")) { m.playPause() }
            IconButton(icon: "forward.fill", size: size * 0.85, box: size * 2, help: tr("Next")) { m.next() }
        }
    }
}

struct SeekBar: View {
    @ObservedObject private var m = MediaService.shared
    @State private var drag: Double?
    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { t in
            let dur = max(m.track?.duration ?? 1, 1), pos = drag.map { $0 * dur } ?? m.position(at: t.date)
            HStack(spacing: 8) {
                Text(mmss(pos)).dim(10).monospacedDigit()
                GeometryReader { g in
                    Bar(value: pos / dur, color: m.tint, height: 5).frame(maxHeight: .infinity).contentShape(Rectangle())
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

struct LyricsView: View {
    var size: CGFloat = 12
    @ObservedObject private var l = LyricsService.shared
    @ObservedObject private var m = MediaService.shared
    var body: some View {
        if l.lines.isEmpty {
            Text(l.loading ? tr("Looking for lyrics…") : tr("No lyrics found.")).dim(11).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            TimelineView(.periodic(from: .now, by: 0.3)) { t in
                let now = l.index(at: m.position(at: t.date))
                ScrollViewReader { p in
                    ScrollView(showsIndicators: false) {
                        VStack(alignment: .leading, spacing: size * 0.6) {
                            ForEach(l.lines) { line in
                                Text(line.text.isEmpty ? "♪" : line.text)
                                    .font(.system(size: size, weight: line.id == now ? .bold : .medium))
                                    .foregroundStyle(.white.opacity(now == nil ? 0.8 : line.id == now ? 1 : 0.35))
                                    .frame(maxWidth: .infinity, alignment: .leading).id(line.id)
                                    .onTapGesture { if l.synced { m.seek(line.time) } }
                            }
                        }.padding(.vertical, 30)
                    }
                    .onChange(of: now) { _, n in if let n { withAnimation(.easeInOut(duration: 0.35)) { p.scrollTo(n, anchor: .center) } } }
                }
            }
            .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.2), .init(color: .black, location: 0.8), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
        }
    }
}
