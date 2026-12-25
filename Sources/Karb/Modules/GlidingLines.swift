import AppKit
import SwiftUI

/// The words of a song, one line under another, with a given one always in the same spot. Each line is drawn once, and then macOS
/// moves and lights it by itself. Working out every step of the way here took more power than all the rest of the card.
struct GlidingLines: NSViewRepresentable {
    /// What is drawn. Anything else only moves or lights it.
    struct Words: Equatable { var lines: [LyricLine] = [], size: CGFloat = 18, timed = true }
    let words: Words
    /// The line in the spot. Only words with times have one that is being sung.
    let place: Int?
    var dimmed = false, still = false
    var tapped: (LyricLine) -> Void = { _ in }

    func makeNSView(context: Context) -> LinesView { LinesView() }
    func updateNSView(_ v: LinesView, context: Context) { v.tapped = tapped; v.show(words, place: place, dimmed: dimmed, still: still) }
    func sizeThatFits(_ p: ProposedViewSize, nsView: LinesView, context: Context) -> CGSize? { p.replacingUnspecifiedDimensions() }

    final class LinesView: NSView {
        /// How far down the spot is. There is more to see below it, because that is what comes next.
        static let spot: CGFloat = 0.36
        /// Lines that are not sung are drawn smaller instead of set smaller: set in another size they could break elsewhere.
        static let small: CGFloat = 0.86
        private static let glide = (0.65, CAMediaTimingFunction(controlPoints: 0.4, 0, 0.2, 1)), drift = (1.2, CAMediaTimingFunction(name: .easeInEaseOut)), dim = (0.3, CAMediaTimingFunction(name: .easeInEaseOut))

        var tapped: (LyricLine) -> Void = { _ in }
        private let holder = CALayer(), fade = CAGradientLayer()
        let column = CALayer()
        private(set) var rows: [Int: CALayer] = [:]
        private var words = Words(), dimmed = false
        private(set) var place: Int?
        /// Lines are measured only when they are needed, on the way from those that already are. The first one needed begins at 0.
        private var tops: [Int: CGFloat] = [:], heights: [Int: CGFloat] = [:], low = 0, high = -1
        private var drawnFor = CGSize.zero, moves = 0, movedAt = Date.distantPast, pressed: Int?

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            layerContentsRedrawPolicy = .never
            column.anchorPoint = .zero
            fade.colors = [NSColor.clear, .black, .black, .clear].map(\.cgColor)
            fade.locations = [0, 0.2, 0.8, 1]
            holder.anchorPoint = .zero
            holder.masksToBounds = true
            holder.mask = fade
            holder.addSublayer(column)
            layer?.addSublayer(holder)
        }
        required init?(coder: NSCoder) { nil }

        // MARK: Where things are, in points from the top

        private var pixel: CGFloat { 1 / (window?.backingScaleFactor ?? NSScreen.screens.first?.backingScaleFactor ?? 2) }
        private func whole(_ v: CGFloat) -> CGFloat { (v / pixel).rounded() * pixel }

        private func measure(_ i: Int) {
            func height(_ i: Int) -> CGFloat { var h: CGFloat = 0; renderer(i).render { size, _ in h = size.height }; return h }
            let gap = words.size * 0.6
            if low > high { low = i; high = i; tops[i] = 0; heights[i] = height(i) }
            while high < i { high += 1; tops[high] = tops[high - 1]! + heights[high - 1]! + gap; heights[high] = height(high) }
            while low > i { low -= 1; heights[low] = height(low); tops[low] = tops[low + 1]! - gap - heights[low]! }
        }
        /// How far the column is moved down when a line is in the spot.
        private func shift(_ line: Int) -> CGFloat { measure(line); return whole((bounds.height - heights[line]!) * Self.spot - tops[line]!) }
        private func visible(_ line: Int) -> ClosedRange<Int> {
            let by = shift(line)
            var a = line, b = line
            while a > 0 { measure(a - 1); if by + tops[a - 1]! + heights[a - 1]! < 0 { break }; a -= 1 }
            while b < words.lines.count - 1 { measure(b + 1); if by + tops[b + 1]! > bounds.height { break }; b += 1 }
            return a...b
        }
        private var spotLine: Int { min(max(place ?? 0, 0), words.lines.count - 1) }
        private func sung(_ i: Int) -> Bool { words.timed && i == place }
        private func light(_ i: Int) -> CGFloat {
            let o = LyricsView.light(i, now: words.timed ? place : nil, paused: dimmed, timed: words.timed)
            return o + (1 - o) * Prefs.shared.d.textSize.lift
        }
        /// The place of a line's words in this view.
        private func area(_ i: Int) -> CGRect {
            guard let r = rows[i] else { return .null }
            let k = sung(i) ? 1 : Self.small, middle = bounds.height - shift(spotLine) + r.position.y
            return CGRect(x: 0, y: middle - r.bounds.height * k / 2, width: r.bounds.width * k, height: r.bounds.height * k)
        }

        // MARK: Drawing

        private func renderer(_ i: Int) -> ImageRenderer<some View> {
            let text = words.lines[i].text
            // All are equally bold: a line that turns bold gets wider and may break elsewhere.
            let r = ImageRenderer(content: Text(text.isEmpty ? words.timed ? "♪" : " " : text).font(.system(size: words.size, weight: words.timed ? .bold : .medium)).foregroundStyle(.white))
            r.proposedSize = ProposedViewSize(width: bounds.width, height: nil)
            r.scale = 1 / pixel
            return r
        }
        private func row(_ i: Int) {
            guard rows[i] == nil, let image = renderer(i).cgImage else { return }
            let l = CALayer()
            l.anchorPoint = CGPoint(x: 0, y: 0.5)
            l.contents = image
            l.contentsScale = 1 / pixel
            l.bounds = CGRect(x: 0, y: 0, width: CGFloat(image.width) * pixel, height: CGFloat(image.height) * pixel)
            l.position = CGPoint(x: 0, y: -whole(tops[i]!) - l.bounds.height / 2)
            l.opacity = Float(light(i))
            if !sung(i) { l.setAffineTransform(CGAffineTransform(scaleX: Self.small, y: Self.small)) }
            column.addSublayer(l)
            rows[i] = l
        }
        /// Everything anew, without moving.
        private func draw() {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            defer { CATransaction.commit() }
            rows.values.forEach { $0.removeFromSuperlayer() }
            rows = [:]; tops = [:]; heights = [:]; low = 0; high = -1
            column.removeAllAnimations()
            drawnFor = bounds.size
            holder.frame = bounds
            fade.frame = bounds
            fade.startPoint = CGPoint(x: 0.5, y: 0); fade.endPoint = CGPoint(x: 0.5, y: 1)
            guard bounds.width > 0, bounds.height > 0, !words.lines.isEmpty else { return }
            column.position = CGPoint(x: 0, y: bounds.height - shift(spotLine))
            visible(spotLine).forEach(row)
        }
        override func layout() { super.layout(); if bounds.size != drawnFor { draw() } }
        override func viewDidChangeBackingProperties() { super.viewDidChangeBackingProperties(); draw() }

        // MARK: Moving

        func show(_ w: Words, place p: Int?, dimmed d: Bool, still: Bool) {
            guard w == words, bounds.size == drawnFor, !rows.isEmpty else { words = w; place = p; dimmed = d; draw(); return }
            guard p != place || d != dimmed else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            defer { CATransaction.commit() }
            let from = visible(spotLine), moving = p != place
            // Those on the way come with the light they had, so that they change it together with the rest.
            let to = visible(min(max(p ?? 0, 0), w.lines.count - 1)), all = min(from.lowerBound, to.lowerBound)...max(from.upperBound, to.upperBound)
            all.forEach(row)
            // Lines that went out of sight, unless they may still be on their way.
            if Date.now.timeIntervalSince(movedAt) > 1.5 { for (i, r) in rows where !all.contains(i) { r.removeFromSuperlayer(); rows[i] = nil } }
            place = p; dimmed = d
            let how = !moving ? Self.dim : still ? nil : w.timed ? Self.glide : Self.drift
            if moving { movedAt = .now; change(column, "position.y", to: bounds.height - shift(spotLine), how) }
            for (i, r) in rows {
                change(r, "opacity", to: light(i), how)
                // Not in depth as well, because then macOS leaves the scale out when it draws a picture of the window.
                for k in ["x", "y"] { change(r, "transform.scale.\(k)", to: sung(i) ? 1 : Self.small, how) }
            }
        }
        private func change(_ l: CALayer, _ key: String, to new: CGFloat, _ how: (Double, CAMediaTimingFunction)?) {
            let old = (l.value(forKeyPath: key) as? NSNumber)?.doubleValue ?? new
            guard abs(old - new) > 0.0001 else { return }
            l.setValue(new, forKeyPath: key)
            guard let how else { return }
            // It adds what is left of the way, under a name of its own. So when the next line comes before the last one has arrived,
            // the two movements run together, without a jerk.
            let a = CABasicAnimation(keyPath: key)
            a.fromValue = old - new; a.toValue = 0; a.isAdditive = true
            a.duration = how.0; a.timingFunction = how.1
            // A frame may be drawn just before the movement begins, and without this it shows the words already at the end of the way.
            a.fillMode = .backwards
            moves += 1
            l.add(a, forKey: "\(key) \(moves)")
        }

        // MARK: Clicks and VoiceOver

        private func line(at p: NSPoint) -> Int? { rows.keys.first { area($0).contains(p) } }
        override func hitTest(_ point: NSPoint) -> NSView? { words.timed && line(at: convert(point, from: superview)) != nil ? self : nil }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with e: NSEvent) { pressed = line(at: convert(e.locationInWindow, from: nil)) }
        override func mouseUp(with e: NSEvent) {
            if let i = pressed, line(at: convert(e.locationInWindow, from: nil)) == i, words.lines.indices.contains(i) { tapped(words.lines[i]) }
            pressed = nil
        }
        override func isAccessibilityElement() -> Bool { false }
        override func accessibilityChildren() -> [Any]? {
            guard !rows.isEmpty else { return [] }
            return visible(spotLine).filter { !words.lines[$0].text.isEmpty }.map { i in
                let e = NSAccessibilityElement()
                e.setAccessibilityRole(.staticText)
                e.setAccessibilityValue(words.lines[i].text)
                e.setAccessibilityParent(self)
                e.setAccessibilityFrameInParentSpace(area(i))
                return e
            }
        }
    }
}
