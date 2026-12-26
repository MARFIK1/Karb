import SwiftUI

/// Everything that can be placed on the closed island.
enum IslandItem: String, Codable, CaseIterable, Identifiable {
    case cover, bars, title, artist, progress, previous, playPause, next
    case clock, date, battery, weather, cpu, event

    var id: String { rawValue }
    /// Can be cut short when there is little room.
    var isText: Bool { [.title, .artist, .event].contains(self) }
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
    /// Beside the camera, where a timer or a button can stand in their place.
    var hasBars: Bool { (left + right).contains(.bars) }

    /// The same without anything under the camera. The rest fits in the menu bar.
    var inMenuBar: IslandLayout {
        guard !below.isEmpty else { return self }
        // Nothing beside the camera would leave nothing at all.
        return left.isEmpty && right.isEmpty && below.contains(where: \.isMusic) ? .small : IslandLayout(left: left, right: right)
    }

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
    func size(notch: CGSize, screen: CGFloat = .infinity, bars: CGFloat? = nil) -> CGSize { IslandFit(self, notch: notch, screen: screen, bars: bars).size }
}

/// A layout fitted to one screen. Smaller screens have less room in the menu bar and a lower camera housing,
/// so long texts get shorter first, and then the items farthest from the camera's own edge are left out.
struct IslandFit {
    let layout: IslandLayout
    let notch: CGSize
    private(set) var items: [IslandZone: [(item: IslandItem, width: CGFloat)]] = [:]
    /// Both sides are equally wide, because the camera housing sits in the middle of the screen.
    private(set) var wing: CGFloat = 0
    /// Makes 22 point items fit beside a housing that is lower than usual.
    let scale: CGFloat

    /// The most of the screen's width that the closed island may take.
    static let share: CGFloat = 0.42
    static let shortest: CGFloat = 48

    /// `bars` is how wide something that stands in place of the music bars is.
    init(_ layout: IslandLayout, notch: CGSize, screen: CGFloat = .infinity, bars: CGFloat? = nil) {
        self.layout = layout
        self.notch = notch
        scale = min(1, max(0.5, (notch.height - 5) / 24))
        let most = max((screen * Self.share - notch.width) / 2, IslandLayout.coverSide)
        for z in [IslandZone.left, .right] {
            var l = layout[z].filter { !($0 == .cover && layout.bigCover == z) }.map { (item: $0, width: ($0 == .bars ? bars ?? $0.width : $0.width) * scale) }
            let big = layout.bigCover == z ? IslandLayout.coverSide : 0
            func total() -> CGFloat { big + (l.isEmpty ? 0 : l.map(\.width).reduce(0, +) + CGFloat(l.count - 1) * 7 + 16) }
            for i in l.indices.reversed() where total() > most && l[i].item.isText { l[i].width = max(Self.shortest * scale, l[i].width - (total() - most)) }
            // What stands in place of the bars is more important than the rest, so it always stays.
            while total() > most, let i = l.lastIndex(where: { bars == nil || $0.item != .bars }) { l.remove(at: i) }
            items[z] = l
            wing = max(wing, total())
        }
        if !layout.below.isEmpty { wing = max(wing, 20) }
    }
    var size: CGSize { CGSize(width: notch.width + wing * 2, height: notch.height + layout.extra) }
}

/// The size of the island in every frame while it grows and shrinks. The black shape, what it cuts off and what is in it all go
/// by this one value. SwiftUI by itself moves each of them on its own, a frame or two apart, and puts something new where it
/// will be in the end, where it waits for the edge of the island.
struct IslandSize: ViewModifier, Animatable {
    var size: CGSize
    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { .init(size.width, size.height) }
        set { size = CGSize(width: newValue.first, height: newValue.second) }
    }
    func body(content: Content) -> some View {
        content.environment(\.islandWidth, size.width).frame(width: max(0, size.width), height: max(0, size.height), alignment: .top)
    }
}
private struct IslandWidthKey: EnvironmentKey { static let defaultValue: CGFloat? = nil }
extension EnvironmentValues { var islandWidth: CGFloat? { get { self[IslandWidthKey.self] } set { self[IslandWidthKey.self] = newValue } } }
private struct AtEdges: ViewModifier {
    let width: CGFloat
    @Environment(\.islandWidth) private var now
    func body(content: Content) -> some View { content.frame(width: now ?? width) }
}
extension View {
    /// Both sides stay at the edges of the island. `width` is for an island that does not move, as in the settings.
    func atEdges(_ width: CGFloat) -> some View { modifier(AtEdges(width: width)) }
}

struct IslandView: View {
    let layout: IslandLayout
    let notch: CGSize
    var screen: CGFloat = .infinity
    /// A timer counts, and its numbers stand in place of the music bars.
    var time: CGFloat?
    /// A call is about to begin, and the way into it stands there instead.
    var joins = false
    @ObservedObject private var m = MediaService.shared
    @ObservedObject private var display = Display.shared

    var body: some View {
        let fit = IslandFit(layout, notch: notch, screen: screen, bars: time), size = fit.size, big = layout.bigCover
        ZStack(alignment: .top) {
            HStack(spacing: 0) {
                side(.left, fit).padding(.leading, big == .left ? IslandLayout.coverSide : 0).frame(width: fit.wing)
                Spacer(minLength: 0)
                side(.right, fit).padding(.trailing, big == .right ? IslandLayout.coverSide : 0).frame(width: fit.wing)
            }.frame(height: notch.height)
            VStack(spacing: 3) {
                ForEach(Array(layout.rows.enumerated()), id: \.offset) { _, r in row(r).frame(height: r.height) }
            }
            .padding(.leading, big == .left ? IslandLayout.coverSide : 18)
            .padding(.trailing, big == .right ? IslandLayout.coverSide : 18)
            .padding(.top, notch.height)
            // Wider with the island, but never so narrow that a title would lose its end on the way.
            .frame(minWidth: size.width).atEdges(size.width)
            if let big {
                ArtworkView(size: 46, radius: 10).frame(width: IslandLayout.coverSide, height: size.height)
                    .frame(maxWidth: .infinity, alignment: big == .left ? .leading : .trailing)
            }
        }
        .atEdges(size.width)
        .frame(height: size.height, alignment: .top)
    }

    private func side(_ z: IslandZone, _ fit: IslandFit) -> some View {
        HStack(spacing: 7) {
            ForEach(fit.items[z] ?? [], id: \.item) { i, w in
                IslandItemView(item: i, time: time != nil, joins: joins).frame(width: w / fit.scale).scaleEffect(fit.scale).frame(width: w)
            }
        }.frame(maxWidth: .infinity)
    }

    @ViewBuilder private func row(_ r: IslandLayout.Row) -> some View {
        switch r {
        case .text(let l):
            l.reduce(Text("")) { t, i in
                let s = i == .title ? m.track?.title ?? tr("Title") : m.track?.artist ?? tr("Artist")
                return t + (i == l.first ? Text("") : Text("  ")) + (i == .title ? Text(s).foregroundColor(.white).fontWeight(.semibold) : Text(s).foregroundColor(.soft(0.6)))
            }.font(.system(size: 11.5)).lineLimit(1).truncationMode(.tail).frame(maxWidth: .infinity, alignment: layout.bigCover == nil ? .center : .leading)
        case .progress:
            TimelineView(Ticks(every: 1, on: m.playing && display.seen)) { t in
                let d = m.track?.duration ?? 0, p = m.position(at: max(t.date, .now))
                HStack(spacing: 7) {
                    if layout.extra > 14 { Text(mmss(p)) }
                    Bar(value: d > 0 ? p / d : 0, color: m.tint, height: layout.extra > 14 ? 4 : 3)
                    if layout.extra > 14 { Text(d > 0 ? mmss(d) : "–:––") }
                }.font(.system(size: 10, weight: .medium)).monospacedDigit().foregroundStyle(.soft(0.65))
            }
        case .inline(let l):
            HStack(spacing: 14) { ForEach(l) { IslandItemView(item: $0, time: time != nil, joins: joins) } }.frame(maxWidth: .infinity)
        }
    }
}

struct IslandItemView: View {
    let item: IslandItem
    var time = false, joins = false
    @ObservedObject private var m = MediaService.shared
    @ObservedObject private var display = Display.shared
    @ObservedObject private var downloads = Downloads.shared
    @ObservedObject private var prefs = Prefs.shared
    var body: some View {
        switch item {
        case .cover: ArtworkView(size: 22, radius: 5)
        case .bars: ZStack { if joins { JoinButton(small: true, place: "bars").transition(.scale(scale: 0.5).combined(with: .opacity)) } else if time { TimerTime(color: prefs.accent).transition(.scale(scale: 0.5).combined(with: .opacity)) } else if downloads.going { DownloadRing().transition(.scale(scale: 0.5).combined(with: .opacity)) } else { MusicBars(color: m.tint, playing: m.playing).frame(width: 20, height: 14).transition(.opacity) } }
        case .title: Text(m.track?.title ?? tr("Title")).strong(11)
        case .artist: Text(m.track?.artist ?? tr("Artist")).dim(11)
        case .progress: TimelineView(Ticks(every: 1, on: m.playing && display.seen)) { t in Bar(value: m.position(at: max(t.date, .now)) / max(m.track?.duration ?? 1, 1), color: m.tint, height: 4) }
        case .previous: button("backward.fill") { m.previous() }
        case .playPause: button(m.playing ? "pause.fill" : "play.fill") { m.playPause() }
        case .next: button("forward.fill") { m.next() }
        case .clock: TimelineView(.everyMinute) { t in label(t.date.formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(regionLocale))) }
        case .date: TimelineView(.everyMinute) { t in label(t.date.formatted(.dateTime.weekday(.abbreviated).day().locale(regionLocale))) }
        case .battery: BatteryItem()
        case .weather: WeatherItem()
        case .cpu: CPUItem()
        case .event: EventItemView()
        }
    }
    private func label(_ s: String) -> some View { Text(s).font(.system(size: 11.5, weight: .medium, design: .rounded)).monospacedDigit().foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.75) }
    private func button(_ icon: String, _ f: @escaping () -> Void) -> some View {
        Button(action: f) { Image(systemName: icon).font(.system(size: 11)).foregroundStyle(.white).frame(width: 18, height: 20).contentShape(Rectangle()) }
            .buttonStyle(.notch).disabled(!m.canControl).accessibilityLabel(item.name)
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
        if let e = c.next { HStack(spacing: 4) { RoundedRectangle(cornerRadius: 1.5).fill(e.color).frame(width: 3, height: 12); Text(e.start.formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(regionLocale)) + " " + e.title).strong(10.5) } } else { Text(tr("No events")).dim(10.5) }
    }
}
