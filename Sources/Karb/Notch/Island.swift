import SwiftUI

/// Everything that can be placed on the closed island.
enum IslandItem: String, Codable, CaseIterable, Identifiable {
    case cover, bars, title, artist, progress, previous, playPause, next
    case clock, date, battery, weather, cpu, event

    var id: String { rawValue }
    var isMusic: Bool { [.cover, .bars, .title, .artist, .progress, .previous, .playPause, .next].contains(self) }

    var name: String {
        switch self {
        case .cover: tr("Cover")
        case .bars: tr("Music bars")
        case .title: tr("Title")
        case .artist: tr("Artist")
        case .progress: tr("Progress and times")
        case .previous: tr("Previous")
        case .playPause: tr("Play or pause")
        case .next: tr("Next")
        case .clock: tr("Clock")
        case .date: tr("Date")
        case .battery: tr("Battery")
        case .weather: tr("Weather")
        case .cpu: "CPU"
        case .event: tr("Upcoming event")
        }
    }

    var icon: String {
        switch self {
        case .cover: "photo"
        case .bars: "waveform"
        case .title: "textformat"
        case .artist: "person.fill"
        case .progress: "slider.horizontal.below.rectangle"
        case .previous: "backward.fill"
        case .playPause: "playpause.fill"
        case .next: "forward.fill"
        case .clock: "clock"
        case .date: "calendar"
        case .battery: "battery.75percent"
        case .weather: "cloud.sun.fill"
        case .cpu: "cpu"
        case .event: "calendar.badge.clock"
        }
    }

    /// Room it takes next to the camera housing.
    var width: CGFloat {
        switch self {
        case .cover, .bars: 22
        case .previous, .playPause, .next: 18
        case .title, .artist: 84
        case .progress: 56
        case .clock: 38
        case .date: 46
        case .battery, .weather, .cpu: 42
        case .event: 92
        }
    }
}

enum IslandZone: String, CaseIterable { case left, right, below }

/// Which items sit left and right of the camera housing and in the rows under it.
struct IslandLayout: Codable, Equatable {
    var left: [IslandItem] = []
    var right: [IslandItem] = []
    var below: [IslandItem] = []

    static let large = IslandLayout(left: [.cover], right: [.bars], below: [.title, .artist, .progress])
    static let slim = IslandLayout(left: [.cover], right: [.bars], below: [.progress])
    static let small = IslandLayout(left: [.cover], right: [.bars])

    var all: [IslandItem] { left + right + below }
    var isEmpty: Bool { all.isEmpty }

    subscript(_ z: IslandZone) -> [IslandItem] {
        get { switch z { case .left: left; case .right: right; case .below: below } }
        set { switch z { case .left: left = newValue; case .right: right = newValue; case .below: below = newValue } }
    }

    static func limit(_ z: IslandZone) -> Int { z == .below ? 6 : 3 }

    /// Moves an item to a zone, before another item or to the end; `zone` nil takes it off the island.
    /// Returns false and changes nothing when the zone is full.
    @discardableResult mutating func move(_ i: IslandItem, to zone: IslandZone?, before other: IslandItem? = nil) -> Bool {
        guard i != other else { return true }
        var c = self
        for z in IslandZone.allCases { c[z].removeAll { $0 == i } }
        if let zone {
            guard c[zone].count < Self.limit(zone) else { return false }
            c[zone].insert(i, at: other.flatMap { c[zone].firstIndex(of: $0) } ?? c[zone].count)
        }
        self = c
        return true
    }

    // MARK: Measures

    enum Row: Equatable { case text([IslandItem]), progress, inline([IslandItem])
        var height: CGFloat { switch self { case .text: 15; case .progress: 13; case .inline: 18 } }
    }
    /// Title and artist share a line, progress gets its own, and the rest goes side by side.
    var rows: [Row] {
        var out: [Row] = []
        let text = below.filter { $0 == .title || $0 == .artist }, rest = below.filter { ![.title, .artist, .progress, .cover].contains($0) }
        for i in below {
            let r: Row? = switch i { case .title, .artist: .text(text); case .progress: .progress; case .cover: nil; default: .inline(rest) }
            if let r, !out.contains(r) { out.append(r) }
        }
        return out
    }
    static let coverSide: CGFloat = 64
    var extra: CGFloat { rows.isEmpty ? 0 : rows == [.progress] ? 14 : rows.map(\.height).reduce(0, +) + CGFloat(rows.count - 1) * 3 + 8 }
    /// With tall content below, a cover at either side fills the whole height.
    var bigCover: IslandZone? { extra < 30 ? nil : left.contains(.cover) ? .left : right.contains(.cover) ? .right : nil }
    func small(_ z: IslandZone) -> [IslandItem] { self[z].filter { !($0 == .cover && bigCover == z) } }
    private func width(_ z: IslandZone) -> CGFloat {
        let s = small(z), w = s.map(\.width).reduce(0, +) + CGFloat(max(0, s.count - 1)) * 7
        return (bigCover == z ? Self.coverSide : 0) + (s.isEmpty ? 0 : w + 16)
    }
    /// Both sides are equally wide, because the camera housing sits in the middle of the screen.
    var wing: CGFloat { max(width(.left), width(.right), below.isEmpty ? 0 : 20) }
    func size(notch: CGSize) -> CGSize { CGSize(width: notch.width + wing * 2, height: notch.height + extra) }
}

struct IslandView: View {
    let layout: IslandLayout
    let notch: CGSize
    @ObservedObject private var m = MediaService.shared

    var body: some View {
        let size = layout.size(notch: notch), big = layout.bigCover
        ZStack(alignment: .top) {
            HStack(spacing: 0) {
                side(.left).padding(.leading, big == .left ? IslandLayout.coverSide : 0).frame(width: layout.wing)
                Color.clear.frame(width: notch.width)
                side(.right).padding(.trailing, big == .right ? IslandLayout.coverSide : 0).frame(width: layout.wing)
            }.frame(height: notch.height)
            VStack(spacing: 3) {
                ForEach(Array(layout.rows.enumerated()), id: \.offset) { _, r in row(r).frame(height: r.height) }
            }
            .padding(.leading, big == .left ? IslandLayout.coverSide : 18)
            .padding(.trailing, big == .right ? IslandLayout.coverSide : 18)
            .padding(.top, notch.height)
            if let big {
                ArtworkView(size: 46, radius: 10).frame(width: IslandLayout.coverSide, height: size.height)
                    .frame(maxWidth: .infinity, alignment: big == .left ? .leading : .trailing)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .top)
    }

    private func side(_ z: IslandZone) -> some View {
        HStack(spacing: 7) { ForEach(layout.small(z)) { i in IslandItemView(item: i).frame(width: i.width) } }.frame(maxWidth: .infinity)
    }

    @ViewBuilder private func row(_ r: IslandLayout.Row) -> some View {
        switch r {
        case .text(let l):
            l.reduce(Text("")) { t, i in
                let s = i == .title ? m.track?.title ?? tr("Title") : m.track?.artist ?? tr("Artist")
                return t + (i == l.first ? Text("") : Text("  ")) + (i == .title ? Text(s).foregroundColor(.white).fontWeight(.semibold) : Text(s).foregroundColor(.white.opacity(0.6)))
            }.font(.system(size: 11.5)).lineLimit(1).truncationMode(.tail).frame(maxWidth: .infinity, alignment: layout.bigCover == nil ? .center : .leading)
        case .progress:
            TimelineView(.periodic(from: .now, by: 1)) { t in
                let d = m.track?.duration ?? 0, p = m.position(at: t.date)
                HStack(spacing: 7) {
                    if layout.extra > 14 { Text(mmss(p)) }
                    Bar(value: d > 0 ? p / d : 0, color: m.tint, height: layout.extra > 14 ? 4 : 3)
                    if layout.extra > 14 { Text(d > 0 ? mmss(d) : "–:––") }
                }.font(.system(size: 10, weight: .medium)).monospacedDigit().foregroundStyle(.white.opacity(0.65))
            }
        case .inline(let l):
            HStack(spacing: 14) { ForEach(l) { IslandItemView(item: $0) } }.frame(maxWidth: .infinity)
        }
    }
}

struct IslandItemView: View {
    let item: IslandItem
    @ObservedObject private var m = MediaService.shared
    var body: some View {
        switch item {
        case .cover: ArtworkView(size: 22, radius: 5)
        case .bars: MusicBars(color: m.tint, playing: m.playing).frame(width: 20, height: 14)
        case .title: Text(m.track?.title ?? tr("Title")).strong(11)
        case .artist: Text(m.track?.artist ?? tr("Artist")).dim(11)
        case .progress: TimelineView(.periodic(from: .now, by: 1)) { t in Bar(value: m.position(at: t.date) / max(m.track?.duration ?? 1, 1), color: m.tint, height: 4) }
        case .previous: button("backward.fill") { m.previous() }
        case .playPause: button(m.playing ? "pause.fill" : "play.fill") { m.playPause() }
        case .next: button("forward.fill") { m.next() }
        case .clock: TimelineView(.everyMinute) { t in label(t.date.formatted(date: .omitted, time: .shortened)) }
        case .date: TimelineView(.everyMinute) { t in label(t.date.formatted(.dateTime.weekday(.abbreviated).day())) }
        case .battery: BatteryItem()
        case .weather: WeatherItem()
        case .cpu: CPUItem()
        case .event: EventItemView()
        }
    }
    private func label(_ s: String) -> some View { Text(s).font(.system(size: 11.5, weight: .medium, design: .rounded)).monospacedDigit().foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.75) }
    private func button(_ icon: String, _ f: @escaping () -> Void) -> some View {
        Button(action: f) { Image(systemName: icon).font(.system(size: 11)).foregroundStyle(.white).frame(width: 18, height: 20).contentShape(Rectangle()) }
            .buttonStyle(.plain).disabled(!m.canControl).accessibilityLabel(item.name)
    }
}

private struct SmallLabel: View {
    let icon: String, text: String
    var body: some View { HStack(spacing: 3) { Image(systemName: icon).font(.system(size: 10)); Text(text).font(.system(size: 11, weight: .medium, design: .rounded)).monospacedDigit() }.foregroundStyle(.white).lineLimit(1).fixedSize() }
}
private struct BatteryItem: View {
    var body: some View {
        // Read once a minute rather than through the system monitor, which samples far more often.
        TimelineView(.everyMinute) { _ in
            let b = Battery.read()
            SmallLabel(icon: b?.charging == true ? "battery.100percent.bolt" : "battery.75percent", text: b.map { "\($0.percent)%" } ?? "–")
        }
    }
}
private struct WeatherItem: View {
    @ObservedObject private var w = WeatherService.shared
    var body: some View { SmallLabel(icon: w.forecast.map { Forecast.symbol($0.code, day: $0.isDay) } ?? "cloud", text: w.forecast.map { "\(Int($0.temp.rounded()))°" } ?? "–") }
}
private struct CPUItem: View {
    @ObservedObject private var s = SystemMonitor.shared
    var body: some View { SmallLabel(icon: "cpu", text: "\(Int(min(max(s.cpu, 0), 1) * 100))%").onAppear { s.retain() }.onDisappear { s.release() } }
}
private struct EventItemView: View {
    @ObservedObject private var c = CalendarService.shared
    var body: some View {
        if let e = c.next { HStack(spacing: 4) { RoundedRectangle(cornerRadius: 1.5).fill(e.color).frame(width: 3, height: 12); Text(e.start.formatted(date: .omitted, time: .shortened) + " " + e.title).strong(10.5) } } else { Text(tr("No events")).dim(10.5) }
    }
}
