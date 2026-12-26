import SwiftUI

/// What the island says about batteries: of this Mac, and of headphones and the like.
struct PowerIsland: View {
    @ObservedObject private var power = Power.shared
    /// Stays while the island closes over it.
    @State private var last: Power.News?

    var body: some View {
        ZStack {
            // One notice gives way to another as a whole, for example when the charger comes right after a warning.
            if let n = power.news ?? last { PowerNotice(news: n, battery: power.battery, settled: power.settled).id(Self.name(n)).transition(.swap) }
        }
        .onAppear { last = power.news }
        .onChange(of: power.news) { _, new in if let new { last = new } }
    }
    private static func name(_ n: Power.News) -> String {
        // Plugged in or not, the ring stays and only the words change. The same goes for headphones, unless the ring has another place.
        switch n { case .charger, .unplugged: "charger"; case .low: "low"; case .gear(let d, let g): g == .gone && d.levels.count > 1 ? d.id + "-gone" : d.id }
    }
    /// All of them have one size, a little wider than other large notices because of the longest words and the three rings of AirPods.
    static let extra: CGFloat = 30
}

/// Gets everything it shows from outside, so that it keeps its own numbers while it goes away.
private struct PowerNotice: View {
    let news: Power.News, battery: Battery?, settled: Bool

    var body: some View {
        let w = Power.words(news, battery, settled: settled), parts = PowerLook.parts(news)
        HStack(spacing: 13) {
            PowerRing(news: news, battery: battery, settled: settled, size: 42, line: 2.8)
            VStack(alignment: .leading, spacing: 1) {
                line(Text(w.title).font(.system(size: 13, weight: .semibold)).foregroundColor(.white), w.title).minimumScaleFactor(0.85)
                line(Text(w.detail).font(.system(size: 11.5)).foregroundColor(.soft(0.7)), w.detail).minimumScaleFactor(0.85)
            }
            .monospacedDigit().lineLimit(1)
            // Room for the time, which comes a little later, so that nothing moves aside for it.
            .frame(minWidth: news == .charger || news == .unplugged ? 150 : parts.isEmpty ? 104 : 0, alignment: .leading)
            if !parts.isEmpty {
                Spacer(minLength: 0)
                HStack(spacing: 11) { ForEach(parts, id: \.0) { p in part(p.0, p.1) } }.fixedSize()
            }
        }
        .padding(.horizontal, 20).padding(.bottom, 6)
        .accessibilityElement(children: .combine)
    }
    private func line(_ t: Text, _ s: String) -> some View { ZStack(alignment: .leading) { t.id(s).transition(.swap) } }

    /// Left, right and the case of headphones that say so.
    private func part(_ name: String, _ level: Int) -> some View {
        VStack(spacing: 2) {
            FillingRing(value: Double(level) / 100, size: 25, line: 2.2, color: PowerLook.color(level)) {
                Text("\(level)").font(.system(size: 9.5, weight: .semibold, design: .rounded)).foregroundStyle(.white)
            }
            Text(name == BTDevice.box ? tr("Case") : name).font(.system(size: 9.5, weight: .medium)).foregroundStyle(.soft(0.7))
        }
    }
}

extension AnyTransition {
    /// The old one is gone before the new one comes, because two texts in one place cannot be read.
    static var swap: AnyTransition { .asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.2).delay(0.1)), removal: .opacity.animation(.easeOut(duration: 0.1))) }
}

/// The two sides of the camera: when a window leaves no room below it, and while the battery stays very low.
struct PowerSide: View {
    let left: Bool
    /// The one that stays, and not a short notice.
    var stays = false
    @ObservedObject private var power = Power.shared
    @State private var last: Power.News?
    var body: some View {
        let n = stays ? .low : power.news ?? last ?? .low
        Group {
            if left { PowerRing(news: n, battery: power.battery, settled: power.settled, size: 17, line: 2.2) } else {
                Text(text(n)).font(.system(size: 11, weight: .semibold, design: .rounded)).monospacedDigit().foregroundStyle(n == .low ? PowerLook.color(n, power.battery, power.settled) : .white)
                    .lineLimit(1).minimumScaleFactor(0.7).padding(.horizontal, 6)
            }
        }
        .onAppear { last = power.news }
        .accessibilityElement(children: .ignore)
        .accessibilityHidden(left)
        .accessibilityLabel(Power.words(n, power.battery, settled: power.settled).title)
    }
    private func text(_ n: Power.News) -> String {
        if case .gear(let d, let g) = n { return g == .gone ? tr("Off") : d.charge.map { "\($0)%" } ?? tr("On") }
        return power.battery.map { "\($0.percent)%" } ?? ""
    }
}

@MainActor enum PowerLook {
    static let green = Color(hex: "#4CD07D"), yellow = Color(hex: "#FFC53D"), red = Color(hex: "#FF5A4F")

    static func color(_ n: Power.News, _ b: Battery?, _ settled: Bool) -> Color {
        switch n {
        case .charger: settled && b?.starved == true ? yellow : green
        case .unplugged where (b?.percent ?? 0) > Power.levels[0]: .white
        case .unplugged, .low: (b?.percent ?? 0) > Power.levels[1] ? yellow : red
        case .gear(_, let g): g == .weak ? yellow : Prefs.shared.accent
        }
    }
    static func color(_ level: Int) -> Color { level <= 15 ? yellow : Prefs.shared.accent }
    static func icon(_ n: Power.News, _ b: Battery?, _ settled: Bool) -> String {
        switch n {
        case .charger: settled && b?.starved == true ? "bolt.slash.fill" : "bolt.fill"
        case .unplugged, .low:
            switch b?.percent ?? 0 {
            case 88...: "battery.100percent"
            case 63..<88: "battery.75percent"
            case 38..<63: "battery.50percent"
            case 11..<38: "battery.25percent"
            default: "battery.0percent"
            }
        case .gear(let d, _): d.icon
        }
    }
    static func value(_ n: Power.News, _ b: Battery?) -> Double? {
        if case .gear(let d, let g) = n { return g == .gone ? 0 : d.charge.map { Double($0) / 100 } }
        return b.map { Double($0.percent) / 100 }
    }
    /// Only for what has more than one battery.
    static func parts(_ n: Power.News) -> [(String, Int)] {
        if case .gear(let d, let g) = n, g != .gone, d.levels.count > 1 { return d.levels }
        return []
    }
}

/// How full it is, around a picture of what it is.
private struct PowerRing: View {
    let news: Power.News, battery: Battery?, settled: Bool, size: CGFloat, line: CGFloat
    @ObservedObject private var prefs = Prefs.shared
    var body: some View {
        let c = PowerLook.color(news, battery, settled), v = PowerLook.value(news, battery), icon = PowerLook.icon(news, battery, settled)
        FillingRing(value: v ?? 0, size: size, line: line, color: c) {
            ZStack {
                Image(systemName: icon).font(.system(size: size * (size > 20 ? 0.42 : 0.46), weight: .semibold)).foregroundStyle(news == .charger ? c : gone ? .soft(0.55) : .white)
                    .modifier(Beat(on: news == .charger && battery?.charging == true && size > 20))
                    .id(icon).transition(.swap)
            }
        }
        .background { if size > 20, news == .low { Wave(color: c) } }
        .accessibilityHidden(true)
    }
    private var gone: Bool { if case .gear(_, .gone) = news { true } else { false } }
}

/// Fills up once the island has opened. Before that a movement would be lost, because SwiftUI takes the view out for a moment.
private struct FillingRing<Middle: View>: View {
    let value: Double, size: CGFloat, line: CGFloat, color: Color
    @ViewBuilder let middle: () -> Middle
    @State private var filled = Demo.active || Motion.shared.reduced
    var body: some View {
        UpdateRing(value: filled ? value : 0, size: size, line: line, color: color, pace: 0.8, middle: middle)
            .task { if !filled { try? await Task.sleep(for: .milliseconds(size > 20 ? 380 : 60)); filled = true } }
    }
}

/// The bolt beats softly while the battery fills.
private struct Beat: ViewModifier {
    let on: Bool
    @ObservedObject private var motion = Motion.shared
    func body(content: Content) -> some View {
        if !on || motion.reduced || Demo.active { content } else {
            content.phaseAnimator([1.0, 0.45]) { v, p in v.opacity(p).scaleEffect(0.92 + 0.08 * p) } animation: { _ in .easeInOut(duration: 0.9) }
                // Otherwise it would also go to its place this slowly, behind the ring.
                .geometryGroup()
        }
    }
}

/// Two or three waves around something important once the island has opened, and then it is quiet.
struct Wave: View {
    let color: Color
    var times = 2
    @ObservedObject private var motion = Motion.shared
    @State private var begun = false
    var body: some View {
        ZStack { if begun { Ripple(color: color, times: times) } }
            .task {
                guard !motion.reduced, !Demo.active else { return }
                try? await Task.sleep(for: .milliseconds(420))
                if !Task.isCancelled { begun = true }
            }
    }
    private struct Ripple: View {
        let color: Color, times: Int
        @State private var out = false
        var body: some View {
            Circle().stroke(color, lineWidth: 2).scaleEffect(out ? 1.4 : 1).opacity(out ? 0 : 0.9)
                .onAppear { withAnimation(.easeOut(duration: 1.3).repeatCount(times, autoreverses: false)) { out = true } }
        }
    }
}
