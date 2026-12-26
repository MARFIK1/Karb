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
                DoneRing(value: value, done: ready, color: prefs.accent) { Image(nsImage: icon).resizable().frame(width: 33, height: 33) }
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
    /// Seconds between two values, so that the ring goes on without a stop.
    var pace = 0.12
    /// Opens clockwise instead, as when time runs out.
    var back = false
    @ViewBuilder let middle: () -> Middle
    var body: some View {
        ZStack {
            // On top and not beside it: a view of AppKit has a line of text of its own, which would move the row in Settings.
            Circle().stroke(track, lineWidth: line).overlay { RingArc(value: value, line: line, color: color, pace: pace, back: back) }
            middle()
        }
        .frame(width: size, height: size)
    }
}

/// The part of a ring that is done. A download can take an hour, so Core Animation moves it outside Karb, as with `MusicBars`.
struct RingArc: NSViewRepresentable {
    let value: Double, line: CGFloat, color: Color, pace: Double
    var back = false

    func makeNSView(context: Context) -> ArcView { let v = ArcView(frame: .zero); v.back = back; return v }
    func updateNSView(_ v: ArcView, context: Context) { v.update(CGFloat(min(max(value, 0), 1)), line, NSColor(color).cgColor, pace: Motion.shared.reduced ? 0 : pace) }

    final class ArcView: NSView {
        let arc = CAShapeLayer()
        var back = false
        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            arc.fillColor = nil
            arc.lineCap = .round
            arc.strokeEnd = 0
            arc.isHidden = true
            layer?.addSublayer(arc)
        }
        required init?(coder: NSCoder) { nil }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        func update(_ value: CGFloat, _ line: CGFloat, _ color: CGColor, pace: Double) {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            if arc.lineWidth != line { arc.lineWidth = line }
            if arc.strokeColor != color { arc.strokeColor = color }
            // Less than a dot on the screen cannot be seen.
            if abs(value - arc.strokeEnd) > 0.004 || (value != arc.strokeEnd && (value == 0 || value == 1)) {
                let from = arc.presentation()?.strokeEnd ?? arc.strokeEnd
                arc.strokeEnd = value
                // A round end would leave a spot at the top.
                arc.isHidden = value == 0
                arc.removeAnimation(forKey: "value")
                if pace > 0, window != nil {
                    let a = CABasicAnimation(keyPath: "strokeEnd")
                    a.fromValue = from
                    a.toValue = value
                    a.duration = pace
                    a.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 60, preferred: 30)
                    arc.add(a, forKey: "value")
                }
            }
            CATransaction.commit()
        }

        override func layout() {
            super.layout()
            guard arc.frame != bounds else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            arc.frame = bounds
            // From the top, to the right or to the left.
            let p = CGMutablePath()
            p.addArc(center: CGPoint(x: bounds.midX, y: bounds.midY), radius: bounds.width / 2, startAngle: .pi / 2, endAngle: back ? .pi * 2.5 : -.pi * 1.5, clockwise: !back)
            arc.path = p
            CATransaction.commit()
        }
    }
}

/// The same with something in it that turns into a check mark at the end.
struct DoneRing<Middle: View>: View {
    let value: Double, done: Bool, color: Color
    var pace = 0.12
    @ViewBuilder let middle: () -> Middle
    var body: some View {
        UpdateRing(value: value, size: 42, line: 2.6, color: color, pace: done ? 0.12 : pace) {
            ZStack {
                middle().scaleEffect(done ? 0.4 : 1).opacity(done ? 0 : 1)
                Circle().fill(color).frame(width: 28, height: 28).scaleEffect(done ? 1 : 0.3).opacity(done ? 1 : 0)
                Tick().trim(from: 0, to: done ? 1 : 0).stroke(.black, style: StrokeStyle(lineWidth: 2.6, lineCap: .round, lineJoin: .round)).frame(width: 13, height: 10)
                    .animation(Motion.calm(.easeOut(duration: 0.32).delay(done ? 0.12 : 0)), value: done)
            }
            .animation(Motion.calm(.spring(response: 0.42, dampingFraction: 0.58)), value: done)
        }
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
