import SwiftUI

/// What the island says about a new version: that there is one, how far the download is, and that Karb has restarted.
/// Also what it says first after Karb has come to Applications.
struct UpdateIsland: View {
    /// Beside the camera, where there is room for a ring only.
    let small: Bool
    @ObservedObject private var u = UpdateService.shared
    @ObservedObject private var prefs = Prefs.shared

    var body: some View {
        if u.stage == .moved {
            if small { Image(nsImage: icon).resizable().frame(width: 20, height: 20) } else {
                HStack(spacing: 13) {
                    Image(nsImage: icon).resizable().frame(width: 38, height: 38)
                    Text(tr("Karb is ready")).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                    Spacer(minLength: 0)
                    MusicBars(color: prefs.accent, playing: true).frame(width: 22, height: 16).accessibilityHidden(true)
                }
                .padding(.horizontal, 28).padding(.bottom, 6)
                .accessibilityElement(children: .combine)
            }
        } else if small { UpdateRing(value: value, size: 15, line: 2.2, color: prefs.accent) { EmptyView() } } else {
            HStack(spacing: 13) {
                UpdateRing(value: value, size: 42, line: 2.6, color: prefs.accent) {
                    ZStack {
                        Image(nsImage: icon).resizable().frame(width: 33, height: 33)
                            .scaleEffect(ready ? 0.4 : 1).opacity(ready ? 0 : 1)
                        Circle().fill(prefs.accent).frame(width: 28, height: 28).scaleEffect(ready ? 1 : 0.3).opacity(ready ? 1 : 0)
                        Tick().trim(from: 0, to: ready ? 1 : 0).stroke(.black, style: StrokeStyle(lineWidth: 2.6, lineCap: .round, lineJoin: .round)).frame(width: 13, height: 10)
                            .animation(Motion.calm(.easeOut(duration: 0.32).delay(ready ? 0.12 : 0)), value: ready)
                    }
                    .animation(Motion.calm(.spring(response: 0.42, dampingFraction: 0.58)), value: ready)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                    UpdateLabel(small: false).font(.system(size: 11.5)).monospacedDigit().foregroundStyle(.soft(0.7))
                }
                .lineLimit(1)
                .frame(minWidth: 118, alignment: .leading)
            }
            .padding(.bottom, 6)
            .accessibilityElement(children: .combine)
        }
    }
    private var icon: NSImage { NSImage(named: NSImage.applicationIconName) ?? NSImage() }
    private var ready: Bool { u.stage == .restarting }
    private var value: Double {
        switch u.stage { case .working(let p): p; case .restarting, .done: 1; default: 0 }
    }
    private var title: String {
        switch u.stage {
        case .working, .restarting: tr("Updating Karb")
        case .done: "Karb \(u.current)"
        default: "Karb \(u.available ?? u.current)"
        }
    }
}

/// The words under the title, or a shorter form beside the camera.
struct UpdateLabel: View {
    let small: Bool
    @ObservedObject private var u = UpdateService.shared
    var body: some View {
        if u.stage == .moved { MusicBars(color: Prefs.shared.accent, playing: true).frame(width: 18, height: 13) } else if small { Text(text).font(.system(size: 11, weight: .semibold, design: .rounded)).monospacedDigit().foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.7) } else { Text(text) }
    }
    private var text: String {
        switch u.stage {
        case .working(let p): "\(Int(p * 100))%"
        case .restarting: small ? "✓" : tr("Ready")
        case .done: small ? u.current : tr("You are up to date")
        default: small ? u.available ?? "" : tr("New version")
        }
    }
}

/// A ring that closes as the update comes along, around whatever stands in it.
struct UpdateRing<Middle: View>: View {
    let value: Double, size: CGFloat, line: CGFloat, color: Color
    var track: Color = .white.opacity(0.18)
    @ViewBuilder let middle: () -> Middle
    var body: some View {
        ZStack {
            Circle().stroke(track, lineWidth: line)
            Circle().trim(from: 0, to: value).stroke(color, style: StrokeStyle(lineWidth: line, lineCap: .round)).rotationEffect(.degrees(-90))
                .opacity(value > 0 ? 1 : 0)
                .animation(Motion.calm(.linear(duration: 0.12)), value: value)
            middle()
        }
        .frame(width: size, height: size)
    }
}

private struct Tick: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.midY)); p.addLine(to: CGPoint(x: r.minX + r.width * 0.36, y: r.maxY)); p.addLine(to: CGPoint(x: r.maxX, y: r.minY))
        return p
    }
}

/// A light that runs once along the edge of the island, from one top corner to the other.
struct IslandLight: View {
    static let duration = 1.15
    let color: Color, outline: NotchShape
    @State private var at: CGFloat = 0
    var body: some View {
        Streak(at: at, color: color, outline: outline)
            .onAppear { withAnimation(.timingCurve(0.45, 0, 0.3, 1, duration: Self.duration)) { at = 1 } }
            .allowsHitTesting(false).accessibilityHidden(true)
    }

    /// Both ends move, so the line has to be worked out for every frame.
    private struct Streak: View, Animatable {
        var at: CGFloat
        let color: Color, outline: NotchShape
        var animatableData: CGFloat { get { at } set { at = newValue } }
        var body: some View {
            let head = at * 1.35
            outline.trim(from: max(0, head - 0.35), to: min(1, head))
                .stroke(color, style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
                .shadow(color: color.opacity(0.9), radius: 6)
        }
    }
}
