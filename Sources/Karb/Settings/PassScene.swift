import SwiftUI

/// The way into the Applications folder leads over a mountain pass. "Karb" is a notch, and also a pass in the Tatras, between
/// Kościelec and Mały Kościelec. The gap in this ridge is a notch, with the sun in it.
/// The window of the disk image has the same picture, made from this one by scripts/disk-window.swift.
struct PassScene: View, Animatable {
    static let size = CGSize(width: 560, height: 340)
    /// Where the two icons stand, and how large they are with their empty edges. In the window of the disk image macOS draws them there.
    static let start = CGPoint(x: 122, y: 214), end = CGPoint(x: 438, y: 214), icon: CGFloat = 112
    /// How long the parts of the way take, in seconds: up, over the pass into the folder, and until the folder rests.
    nonisolated static let lift = 0.17, flight = 1.15, rest = 0.38, length = lift + flight + rest

    /// Seconds on the way. At 0 Karb stands in front of the trail.
    var time = 0.0
    /// How much of the tick on the sun is there, up to 1.
    var tick = 0.0
    /// A light on the trail shows the way, from 0 to 1.
    var light = 0.0
    /// How far the user has dragged Karb from its place, and how near that is to the folder, up to 1.
    var held = CGSize.zero
    var near = 0.0
    /// Without the icons and their names, for the disk image.
    var bare = false
    var karb = NSImage(named: NSImage.applicationIconName) ?? NSImage()
    var folder = NSWorkspace.shared.icon(forFile: "/Applications")
    var folderName = FileManager.default.displayName(atPath: "/Applications")

    typealias Two = AnimatablePair<Double, Double>
    var animatableData: AnimatablePair<AnimatablePair<Two, Two>, CGSize.AnimatableData> {
        get { AnimatablePair(AnimatablePair(Two(time, tick), Two(light, near)), held.animatableData) }
        set {
            time = newValue.first.first.first; tick = newValue.first.first.second
            light = newValue.first.second.first; near = newValue.first.second.second
            held.animatableData = newValue.second
        }
    }

    /// Where Karb is at a moment, how large, and how far along the way.
    static func place(at time: Double) -> (point: CGPoint, scale: Double, way: Double) {
        let q = min(1, max(0, (time - lift) / flight)), way = q < 0.5 ? 4 * q * q * q : 1 - pow(2 - 2 * q, 3) / 2
        var p = Self.way.trimmedPath(from: 0, to: max(way, 0.0001)).currentPoint ?? start
        // At the end it sinks behind the front of the folder.
        p.y += CGFloat(max(0, way - 0.9) * 180)
        let small = 0.6, big = 1 + 0.09 * min(1, max(0, time / lift))
        return (p, way < 0.5 ? big - (big - small) * sin(way * .pi) : small - (small - 0.5) * max(0, way * 4 - 3), way)
    }

    var body: some View {
        Canvas { c, size in
            let k = size.width / Self.size.width
            c.scaleBy(x: k, y: k)
            var (at, scale, way) = Self.place(at: time)
            at.x += held.width; at.y += held.height; scale *= 1 - 0.5 * near
            // The sun shines brighter while Karb passes in front of it.
            let away = Double(abs(at.x - 280)), glow: Double = time > 0 ? max(0, 1 - away / 90) : 0
            landscape(c, height: size.height / k, glow: glow)
            trail(c, done: min(1, max(0, (way - 0.1) * 1.18)))
            if tick > 0 { c.stroke(Self.tickShape.trimmedPath(from: 0, to: tick), with: .color(Color(hex: "#C4582F")), style: StrokeStyle(lineWidth: 7, lineCap: .round, lineJoin: .round)) }
            if !bare { icons(c, at, scale, way) }
        }
    }

    // MARK: Drawing

    private func landscape(_ c: GraphicsContext, height: CGFloat, glow: Double) {
        let all = Path(CGRect(x: 0, y: 0, width: Self.size.width, height: height)), top = CGPoint.zero, bottom = CGPoint(x: 0, y: Self.size.height)
        c.fill(all, with: .linearGradient(Self.sky, startPoint: top, endPoint: bottom))
        for (x, y, r, o) in Self.stars { c.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)), with: .color(.white.opacity(o))) }
        let sun = CGPoint(x: 280, y: 112), wide = 150 + 34 * glow, r = 31 + 5 * glow
        c.fill(Path(ellipseIn: CGRect(x: sun.x - wide, y: sun.y - wide, width: 2 * wide, height: 2 * wide)), with: .radialGradient(Self.shine, center: sun, startRadius: 0, endRadius: wide))
        c.fill(Path(ellipseIn: CGRect(x: sun.x - r, y: sun.y - r, width: 2 * r, height: 2 * r)), with: .color(Color(hex: "#FFF3D9")))
        c.fill(Self.far, with: .color(Color(hex: "#C67F80").opacity(0.55)))
        c.fill(Self.ridge, with: .linearGradient(Self.rock, startPoint: top, endPoint: bottom))
        for f in Self.lit { c.fill(f, with: .color(Color(hex: "#6D4A72").opacity(0.75))) }
        c.fill(Path(CGRect(x: 0, y: 168, width: Self.size.width, height: height - 168)), with: .linearGradient(Self.mist, startPoint: CGPoint(x: 0, y: 168), endPoint: bottom))
        for (x, y, s) in Self.trees { c.fill(Self.tree.applying(CGAffineTransform(translationX: x, y: y).scaledBy(x: s, y: s)), with: .color(Color(hex: "#43315A"))) }
    }

    private func trail(_ c: GraphicsContext, done: Double) {
        func dots(_ from: Double, _ to: Double, _ o: Double) {
            c.stroke(Self.trailLine.trimmedPath(from: from, to: to), with: .color(.white.opacity(o)), style: StrokeStyle(lineWidth: 5, lineCap: .round, dash: [0.1, 12.2], dashPhase: from * Self.trailLength))
        }
        dots(0, 0.94, bare ? 0.85 : 0.5)
        if done > 0 { dots(0, min(done, 0.94), 1) }
        if light > 0, light < 1 { dots(max(0, light * 1.4 - 0.4), min(0.94, light * 1.4), 1) }
        c.stroke(Self.trailHead, with: .color(.white), style: StrokeStyle(lineWidth: 4.5, lineCap: .round, lineJoin: .round))
    }

    private func icons(_ c: GraphicsContext, _ at: CGPoint, _ scale: Double, _ way: Double) {
        let q = min(1, max(0, (time - Self.lift) / Self.flight)), r = min(1, max(0, (time - Self.lift - Self.flight) / Self.rest))
        func square(_ p: CGPoint, _ s: Double) -> CGRect { let w = Self.icon * s; return CGRect(x: p.x - w / 2, y: p.y - w / 2, width: w, height: w) }
        // The folder is one picture from macOS. Its lower part is drawn once more, over Karb, which so falls into it as into a pocket.
        let box = square(Self.end, 1 + 0.13 * sin(r * .pi) * (1 - 0.4 * r) + 0.08 * near), image = Image(nsImage: folder)
        c.draw(image, in: box)
        let open = q > 0.35 && way < 1, foot = box.minY + box.height * 0.87
        let sheet = Path(roundedRect: CGRect(x: box.minX + box.width * 0.042, y: box.minY + box.height * 0.265, width: box.width * 0.916, height: box.height * 0.6), cornerRadius: box.width * 0.06)
        if open { c.fill(sheet, with: .color(Self.inside)) }
        if way < 1 { c.draw(Image(nsImage: karb), in: square(at, scale)) }
        if open {
            var front = c
            let bend = 1 - 0.2 * sin((q - 0.35) / 0.65 * .pi)
            front.translateBy(x: 0, y: foot); front.scaleBy(x: 1, y: bend); front.translateBy(x: 0, y: -foot)
            front.clip(to: sheet)
            front.draw(image, in: box)
        }
        func name(_ t: String, _ p: CGPoint, _ o: Double) { c.draw(Text(t).font(.system(size: 13)).foregroundStyle(.black.opacity(0.85 * o)), at: CGPoint(x: p.x, y: p.y + Self.icon / 2 + 11)) }
        name("Karb", Self.start, held == .zero ? 1 - min(1, max(0, time / Self.lift)) : 0)
        name(folderName, Self.end, 1)
    }

    // MARK: Shapes and colours

    /// Folders can have any colour, so the one behind the front is taken from the picture, right above that front.
    private static let inside: Color = {
        let n = 64, c = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        var r = CGRect(x: 0, y: 0, width: n, height: n)
        guard let c, let i = NSWorkspace.shared.icon(forFile: "/Applications").cgImage(forProposedRect: &r, context: nil, hints: nil) else { return Color(hex: "#3A9FD8") }
        c.draw(i, in: r)
        let p = c.data!.bindMemory(to: UInt8.self, capacity: n * n * 4), o = (n * 24 / 100 * n + n * 3 / 4) * 4
        return p[o + 3] < 250 ? Color(hex: "#3A9FD8") : Color(.sRGB, red: Double(p[o]) / 255, green: Double(p[o + 1]) / 255, blue: Double(p[o + 2]) / 255)
    }()
    private static func gradient(_ s: [(Double, String, Double)]) -> Gradient { Gradient(stops: s.map { .init(color: Color(hex: $0.1).opacity($0.2), location: $0.0) }) }
    private static let sky = gradient([(0, "#232B58", 1), (0.28, "#4F4D7E", 1), (0.52, "#A56C80", 1), (0.72, "#EE9C73", 1), (1, "#FFD9A6", 1)])
    private static let shine = gradient([(0, "#FFE9BF", 0.95), (0.35, "#FFCF98", 0.5), (1, "#FFB27D", 0)])
    private static let rock = gradient([(0, "#2B2147", 1), (1, "#5A4068", 1)])
    private static let mist = gradient([(0, "#FBE6D8", 0), (0.5, "#FBE6D8", 0.93), (1, "#FDF1E8", 1)])
    private static let stars: [(CGFloat, CGFloat, CGFloat, Double)] = [(46, 30, 1.2, 0.8), (104, 58, 0.9, 0.6), (238, 24, 1, 0.7), (330, 40, 1.2, 0.7), (418, 22, 1, 0.8), (474, 54, 1.3, 0.7), (528, 28, 0.9, 0.7), (196, 46, 0.8, 0.5)]
    private static let trees: [(CGFloat, CGFloat, CGFloat)] = [(20, 300, 1.15), (50, 316, 0.8), (538, 296, 1.25), (506, 316, 0.85)]

    private static func shape(_ p: [(CGFloat, CGFloat)]) -> Path { Path { s in s.addLines(p.map { CGPoint(x: $0.0, y: $0.1) }); s.closeSubpath() } }
    private static let far = shape([(0, 176), (38, 150), (70, 160), (112, 128), (150, 152), (206, 138), (280, 150), (344, 132), (396, 146), (446, 116), (488, 142), (522, 130), (560, 152), (560, 340), (0, 340)])
    private static let ridge = Path { s in
        s.addLines([(0, 212), (34, 182), (62, 176), (92, 138), (108, 128), (138, 84), (152, 60), (162, 50), (172, 60), (184, 82), (200, 92), (212, 108), (224, 114), (238, 114)].map { CGPoint(x: $0.0, y: $0.1) })
        // The notch.
        s.addArc(tangent1End: CGPoint(x: 238, y: 141), tangent2End: CGPoint(x: 280, y: 141), radius: 11)
        s.addArc(tangent1End: CGPoint(x: 322, y: 141), tangent2End: CGPoint(x: 322, y: 112), radius: 11)
        for (x, y) in [(322, 112), (334, 112), (350, 100), (364, 88), (380, 82), (394, 92), (410, 112), (436, 126), (458, 150), (494, 164), (526, 188), (560, 202), (560, 340), (0, 340)] as [(CGFloat, CGFloat)] { s.addLine(to: CGPoint(x: x, y: y)) }
        s.closeSubpath()
    }
    /// The slopes that face the sun.
    private static let lit = [
        shape([(162, 50), (172, 60), (184, 82), (200, 92), (212, 108), (224, 114), (238, 114), (238, 130), (222, 150), (204, 142), (192, 118), (178, 104), (170, 78)]),
        shape([(380, 82), (364, 88), (350, 100), (334, 112), (322, 112), (322, 130), (340, 146), (352, 128), (366, 122), (374, 102)]),
    ]
    private static let tree = shape([(0, -34), (9, -18), (5, -18), (13, -4), (8, -4), (17, 12), (-17, 12), (-8, -4), (-13, -4), (-5, -18), (-9, -18)])
    private static func curve(_ from: CGPoint, _ parts: [(CGFloat, CGFloat, CGFloat, CGFloat, CGFloat, CGFloat)]) -> Path {
        Path { s in s.move(to: from); for p in parts { s.addCurve(to: CGPoint(x: p.4, y: p.5), control1: CGPoint(x: p.0, y: p.1), control2: CGPoint(x: p.2, y: p.3)) } }
    }
    /// Through the middle of the gap.
    private static let way = curve(start, [(132, 150, 196, 112, 280, 112), (364, 112, 424, 118, end.x, end.y - 2)])
    private static let trailLine = curve(CGPoint(x: 180, y: 168), [(209, 143, 241, 131, 280, 131), (315, 131, 347, 142, 374, 164)])
    private static let trailLength = 210.8
    private static let trailHead = Path { $0.addLines([CGPoint(x: 364, y: 166), CGPoint(x: 377, y: 165.5), CGPoint(x: 374.5, y: 153)]) }
    private static let tickShape = Path { $0.addLines([CGPoint(x: 266, y: 113), CGPoint(x: 276, y: 123), CGPoint(x: 295, y: 101)]) }
}
