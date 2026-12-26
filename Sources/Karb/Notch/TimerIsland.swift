import SwiftUI

/// What the island says when the time is up.
struct TimerIsland: View {
    @ObservedObject private var timer = Countdown.shared
    @ObservedObject private var prefs = Prefs.shared
    var body: some View {
        HStack(spacing: 14) {
            RingingBell(icon: timer.sleeps ? "moon.fill" : "bell.fill", size: 40, color: prefs.accent, rings: timer.rings).frame(width: 40, height: 40)
            VStack(alignment: .leading, spacing: 1) {
                Text(timer.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                Text(timer.detail).font(.system(size: 11.5)).foregroundStyle(.soft(0.7))
            }
            .lineLimit(1)
            .frame(minWidth: 104, alignment: .leading)
        }
        .padding(.horizontal, 22).padding(.bottom, 6)
        .accessibilityElement(children: .combine)
    }
}

/// How long the timer was, when a window leaves no room below the camera.
struct TimerLength: View {
    @ObservedObject private var timer = Countdown.shared
    var body: some View {
        Text(Countdown.length(timer.total)).font(.system(size: 11, weight: .semibold, design: .rounded)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.7).padding(.horizontal, 6)
    }
}

/// Small sign that the time is up.
struct TimerDot: View {
    @ObservedObject private var timer = Countdown.shared
    @ObservedObject private var prefs = Prefs.shared
    var body: some View {
        RingingBell(icon: timer.sleeps ? "moon.fill" : "bell.fill", size: 17, color: prefs.accent, rings: timer.rings).frame(width: 17, height: 17)
    }
}

/// Wakes up when another second is over, counted from the end, so that the numbers change exactly then.
struct Seconds: TimelineSchedule {
    /// Nil stands still.
    let ends: Date?
    var on = true
    func entries(from start: Date, mode: TimelineScheduleMode) -> AnyIterator<Date> {
        var next: Date? = start
        return AnyIterator {
            guard let now = next else { return nil }
            next = nil
            if on, let ends {
                let after = ends.timeIntervalSince(now), whole = (after - 0.001).rounded(.down)
                if whole >= 0 { next = ends.addingTimeInterval(-whole) }
            }
            return now
        }
    }
}

/// What is left, with numbers that roll over.
struct TimerTime: View {
    var size: CGFloat = 11
    var color = Color.white
    @ObservedObject private var timer = Countdown.shared
    @ObservedObject private var display = Display.shared
    var body: some View {
        TimelineView(Seconds(ends: timer.ends, on: display.seen)) { t in
            let text = mmss(timer.left(at: max(t.date, .now)))
            RollingDigits(text: text, size: size, color: timer.stage == .paused ? .soft(0.6) : color)
                .accessibilityElement(children: .ignore).accessibilityLabel(tr("Timer")).accessibilityValue(text)
        }
    }
}

/// Empties until the end.
struct TimerRing: View {
    var size: CGFloat = 16
    @ObservedObject private var timer = Countdown.shared
    @ObservedObject private var display = Display.shared
    @ObservedObject private var prefs = Prefs.shared
    var body: some View {
        TimelineView(Seconds(ends: timer.ends, on: display.seen)) { t in
            // Already on its way to where it is a second later.
            let left = timer.left(at: max(t.date, .now)) - (timer.stage == .running ? 1 : 0)
            UpdateRing(value: timer.total > 0 ? max(0, left / timer.total) : 0, size: size, line: 2.2, color: prefs.accent, pace: 1, back: true) {
                Image(systemName: icon).font(.system(size: size * 0.42, weight: .heavy)).foregroundStyle(.white)
            }
        }
        .accessibilityHidden(true)
    }
    private var icon: String { timer.stage == .paused ? "pause.fill" : timer.sleeps ? "moon.fill" : "stopwatch.fill" }
}

/// At the bottom of the open notch while a timer is there.
struct TimerStrip: View {
    /// Shares the place with downloads.
    var tight = false
    @ObservedObject private var timer = Countdown.shared

    private var end: String {
        guard timer.stage != .paused else { return tr("paused") }
        let at = (timer.ends ?? .now.addingTimeInterval(timer.left())).clock
        return timer.sleeps ? tr("Sleeps at %@", at) : tr("until %@", at)
    }

    var body: some View {
        HStack(spacing: 8) {
            if timer.stage == .over {
                TimerDot()
                Text(timer.title).strong(11.5).fixedSize()
                if !tight { Text(timer.sleeps ? timer.detail : Countdown.length(timer.total)).dim(11).fixedSize() }
                PillButton(title: timer.sleeps ? tr("Stay awake") : tr("Done"), prominent: true) { timer.off() }.fixedSize()
                if !timer.sleeps { PillButton(title: "+1 min") { timer.start(60) }.fixedSize() }
            } else {
                TimerRing()
                TimerTime(size: 13).frame(minWidth: 34, alignment: .leading)
                if !tight { Text(end).monospacedDigit().dim(11).fixedSize() }
                PillButton(title: timer.stage == .paused ? tr("Resume") : tr("Pause")) { if timer.stage == .paused { timer.resume() } else { timer.pause() } }.fixedSize()
                if !tight { PillButton(title: "+1 min") { timer.add() }.fixedSize() }
                PillButton(title: tr("Cancel")) { timer.off() }.fixedSize()
            }
        }
        .padding(.horizontal, 18)
    }
}

/// Asks for how long. One click on a time starts it.
struct TimerChoice: View {
    @ObservedObject var vm: NotchVM
    private var sleeps: Bool { vm.timing.sleeps }
    private var minutes: Int { vm.timing.minutes }
    static let usual = [5, 10, 15, 30, 60]

    var body: some View {
        HStack(spacing: 6) {
            if vm.asking == .minutes {
                IconButton(icon: "minus", size: 10, help: tr("One minute less")) { set(minutes - 1) }
                TimeRuler(minutes: minutes, set: set)
                IconButton(icon: "plus", size: 10, help: tr("One minute more")) { set(minutes + 1) }
                Text("\(minutes) min").strong(12).monospacedDigit().contentTransition(.numericText(value: Double(minutes))).frame(width: 46)
                PillButton(title: tr("Start"), icon: sleeps ? "moon.fill" : nil, prominent: true) { Prefs.shared.d.timerMinutes = minutes; start(minutes) }
                PillButton(title: tr("Back")) { ask(.timer) }
            } else {
                Text(tr("Timer for")).dim(11)
                ForEach(Self.usual, id: \.self) { m in PillButton(title: Countdown.length(Double(m) * 60)) { start(m) } }
                PillButton(title: tr("Other time")) { ask(.minutes) }
                PillButton(title: tr("Then sleep"), icon: sleeps ? "moon.fill" : "moon", prominent: sleeps) { ask(.timer); vm.timing.sleeps.toggle() }
                    .accessibilityAddTraits(sleeps ? .isSelected : []).help(tr("The Mac goes to sleep when the time is up")).padding(.leading, 10)
            }
        }.fixedSize()
    }
    /// Nobody should lose the question while answering it.
    private func ask(_ q: TimeQuestion) { vm.ask(q, seconds: Self.patience) }
    static let patience = 30.0
    private func set(_ m: Int) {
        let n = min(max(m, 1), TimeRuler.most)
        guard n != minutes else { return }
        ask(.minutes)
        if Prefs.shared.d.haptics { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
        withAnimation(.easeOut(duration: 0.12)) { vm.timing.minutes = n }
    }
    private func start(_ m: Int) {
        Countdown.shared.start(Double(m) * 60, sleeps: sleeps)
        vm.ask(nil)
    }
}

/// A ruler to drag along. The marks rise around the chosen place.
struct TimeRuler: View {
    static let most = 60
    static let size = CGSize(width: 200, height: 22)
    private static let edge: CGFloat = 4
    let minutes: Int, set: (Int) -> Void
    @ObservedObject private var prefs = Prefs.shared

    private static func place(_ minutes: Double) -> CGFloat { edge + CGFloat((minutes - 1) / Double(most - 1)) * (size.width - edge * 2) }
    static func minutes(at x: CGFloat) -> Int {
        let part = Double((x - edge) / (size.width - edge * 2))
        return Int((1 + min(max(part, 0), 1) * Double(most - 1)).rounded())
    }

    var body: some View {
        let x = Self.place(Double(minutes)), color = prefs.accent
        Canvas { c, s in
            let step = (s.width - Self.edge * 2) / 20
            for i in 0...20 {
                let at = Self.edge + CGFloat(i) * step, far = Double((at - x) / 16)
                let near = exp(-far * far), h = CGFloat(6 + 8 * near)
                c.fill(Path(roundedRect: CGRect(x: at - 0.75, y: (s.height - h) / 2, width: 1.5, height: h), cornerRadius: 0.75), with: .color(.white.opacity(0.3 + 0.4 * near)))
            }
            c.fill(Path(roundedRect: CGRect(x: x - 2, y: 1, width: 4, height: s.height - 2), cornerRadius: 2), with: .color(color))
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0).onChanged { set(Self.minutes(at: $0.location.x)) })
        .accessibilityElement()
        .accessibilityLabel(tr("Timer")).accessibilityValue("\(minutes) min")
        .accessibilityAdjustableAction { d in set(minutes + (d == .increment ? 1 : -1)) }
    }
}

// MARK: Moved by Core Animation, outside Karb

/// Numbers that roll over one by one when they change.
struct RollingDigits: NSViewRepresentable {
    let text: String, size: CGFloat, color: Color

    func makeNSView(context: Context) -> DigitsView { DigitsView() }
    func updateNSView(_ v: DigitsView, context: Context) { v.update(text, size, NSColor(color), roll: !Motion.shared.reduced) }
    func sizeThatFits(_ p: ProposedViewSize, nsView: DigitsView, context: Context) -> CGSize? { DigitsView.size(text, size) }

    final class DigitsView: NSView {
        private(set) var text: [Character] = []
        private var size: CGFloat = 0
        private var color = NSColor.white
        private(set) var digits: [CATextLayer] = []
        /// Faded away already, and taken out with the next change.
        private var gone: [CALayer] = []

        override init(frame: NSRect) { super.init(frame: frame); wantsLayer = true }
        required init?(coder: NSCoder) { nil }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        static func font(_ size: CGFloat) -> NSFont {
            let f = NSFont.monospacedDigitSystemFont(ofSize: size, weight: .semibold)
            return f.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: size) } ?? f
        }
        private static func width(_ c: Character, _ f: NSFont) -> CGFloat { (String(c) as NSString).size(withAttributes: [.font: f]).width }
        static func size(_ s: String, _ size: CGFloat) -> CGSize {
            let f = font(size)
            return CGSize(width: s.map { width($0, f) }.reduce(0, +).rounded(.up), height: (f.ascender - f.descender).rounded(.up))
        }

        func update(_ s: String, _ size: CGFloat, _ color: NSColor, roll: Bool) {
            let new = Array(s), same = size == self.size && color == self.color
            guard new != text || !same else { return }
            let f = Self.font(size), h = (f.ascender - f.descender).rounded(.up), old = text, before = digits, moves = roll && window != nil && same
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for l in gone { l.removeFromSuperlayer() }
            gone = []
            digits = []
            var x: CGFloat = 0
            for (i, c) in new.enumerated() {
                // Counted from the right, where the seconds are.
                let was = old.count - (new.count - i), w = Self.width(c, f)
                let stays = same && old.indices.contains(was) && old[was] == c
                let l = stays ? before[was] : CATextLayer()
                l.frame = CGRect(x: x, y: 0, width: w + 1, height: h)
                if !stays {
                    l.string = NSAttributedString(string: String(c), attributes: [.font: f, .foregroundColor: color])
                    // The island may be enlarged.
                    l.contentsScale = 3
                    layer?.addSublayer(l)
                    if moves { Self.roll(l, from: -h * 0.6, to: 0, 0, 1) }
                }
                digits.append(l)
                x += w
            }
            for l in before where !digits.contains(where: { $0 === l }) {
                if moves {
                    l.opacity = 0
                    Self.roll(l, from: 0, to: h * 0.6, 1, 0)
                    gone.append(l)
                } else { l.removeFromSuperlayer() }
            }
            CATransaction.commit()
            text = new; self.size = size; self.color = color
        }

        private static func roll(_ l: CALayer, from: CGFloat, to: CGFloat, _ a: Float, _ b: Float) {
            let move = CABasicAnimation(keyPath: "transform.translation.y"), fade = CABasicAnimation(keyPath: "opacity"), g = CAAnimationGroup()
            move.fromValue = from; move.toValue = to
            fade.fromValue = a; fade.toValue = b
            g.animations = [move, fade]
            g.duration = 0.28
            g.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.3, 1)
            g.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
            l.add(g, forKey: "roll")
        }
    }
}

/// A bell that swings, with a wave around it, once for every sound.
struct RingingBell: NSViewRepresentable {
    let icon: String, size: CGFloat, color: Color, rings: Int

    func makeNSView(context: Context) -> BellView { BellView(size) }
    func updateNSView(_ v: BellView, context: Context) { v.update(icon, NSColor(color).cgColor, rings, still: Motion.shared.reduced) }

    final class BellView: NSView {
        private let disc = CALayer(), wave = CALayer()
        let bell = CALayer()
        private let size: CGFloat
        private var icon = "", rings = 0, still = false

        init(_ size: CGFloat) {
            self.size = size
            super.init(frame: NSRect(x: 0, y: 0, width: size, height: size))
            wantsLayer = true
            wave.borderWidth = max(1, size / 20)
            wave.opacity = 0
            for l in [wave, disc, bell] { layer?.addSublayer(l) }
            for l in [wave, disc] { l.frame = CGRect(x: 0, y: 0, width: size, height: size); l.cornerRadius = size / 2 }
        }
        required init?(coder: NSCoder) { nil }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override var intrinsicContentSize: NSSize { NSSize(width: size, height: size) }

        func update(_ icon: String, _ color: CGColor, _ rings: Int, still: Bool) {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            if disc.backgroundColor != color { disc.backgroundColor = color; wave.borderColor = color }
            if icon != self.icon {
                self.icon = icon
                let look = NSImage.SymbolConfiguration(pointSize: size * 0.52, weight: .semibold).applying(NSImage.SymbolConfiguration(paletteColors: [.black]))
                if let i = NSImage(systemSymbolName: icon, accessibilityDescription: nil)?.withSymbolConfiguration(look) {
                    bell.contentsScale = 3
                    bell.contents = i.layerContents(forContentsScale: 3)
                    // A bell hangs from its top.
                    bell.anchorPoint = CGPoint(x: 0.5, y: 0.9)
                    bell.bounds = CGRect(origin: .zero, size: i.size)
                    bell.position = CGPoint(x: size / 2, y: size / 2 + i.size.height * 0.4)
                }
            }
            CATransaction.commit()
            self.still = still
            let again = rings != self.rings
            self.rings = rings
            if again { ring() }
        }
        /// It rings already when it comes to the screen, but the island is only just opening, and once it is open, SwiftUI takes
        /// the view out for a moment, which ends all movement.
        static let pause = 0.4
        private var came: Date?, waiting = false
        private(set) var swings = 0
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil, came == nil else { return }
            came = .now
            if rings > 0 { ring() }
        }

        private func ring() {
            guard window != nil, let came, !still, !waiting, icon == "bell.fill" else { return }
            let rest = Self.pause - Date.now.timeIntervalSince(came)
            guard rest <= 0 else {
                waiting = true
                DispatchQueue.main.asyncAfter(deadline: .now() + rest) { [weak self] in self?.waiting = false; self?.ring() }
                return
            }
            swings += 1
            let swing = CAKeyframeAnimation(keyPath: "transform.rotation.z")
            swing.values = [0, 0.28, -0.25, 0.18, -0.12, 0.05, 0]
            swing.timingFunctions = Array(repeating: CAMediaTimingFunction(name: .easeInEaseOut), count: 6)
            swing.duration = 1
            bell.add(swing, forKey: "swing")
            let grow = CABasicAnimation(keyPath: "transform.scale"), fade = CABasicAnimation(keyPath: "opacity"), g = CAAnimationGroup()
            grow.fromValue = 1; grow.toValue = 1.45
            fade.fromValue = 0.9; fade.toValue = 0
            g.animations = [grow, fade]
            g.duration = 1.1
            g.timingFunction = CAMediaTimingFunction(name: .easeOut)
            wave.add(g, forKey: "wave")
        }
    }
}
