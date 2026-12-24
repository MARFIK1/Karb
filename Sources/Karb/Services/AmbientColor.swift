import AppKit
import Combine
import IOKit
import SwiftUI

/// A colour in linear light, sRGB primaries.
struct LinearColor: Equatable {
    var r: Double, g: Double, b: Double
    var top: Double { max(r, g, b) }
    var saturation: Double { top > 0 ? (top - min(r, g, b)) / top : 0 }

    /// Bright enough to recognise, dark enough for white text on top.
    func color(brightness: Double) -> Color {
        guard top > 0 else { return .black }
        func enc(_ v: Double) -> CGFloat { let x = max(v, 0) / top; return CGFloat(x <= 0.0031308 ? 12.92 * x : 1.055 * pow(x, 1 / 2.4) - 0.055) }
        let c = NSColor(srgbRed: enc(r), green: enc(g), blue: enc(b), alpha: 1)
        return Color(hue: c.hueComponent, saturation: min(c.saturationComponent, 0.92), brightness: brightness)
    }
}

/// Decides when something coloured is being held at the light sensor. Input is the sensor's CIE XYZ.
/// The usual light in the room counts as white, so a warm lamp does not turn everything orange.
struct ColorSense {
    static let needed = 8
    private var room: LinearColor?
    /// A strongly coloured light that has been on for a while, such as an LED strip.
    private var coloredRoom: LinearColor?
    private var recent: [LinearColor] = []
    private var steadySince: Double?
    private var darkSince: Double?

    static func linear(_ x: Double, _ y: Double, _ z: Double) -> LinearColor {
        LinearColor(r: max(0, 3.2406 * x - 1.5372 * y - 0.4986 * z), g: max(0, -0.9689 * x + 1.8758 * y + 0.0415 * z), b: max(0, 0.0557 * x - 0.2040 * y + 1.0570 * z))
    }

    /// True for the colours that lamps and daylight have, from a warm bulb to a blue sky (Krystek's formula).
    static func isLamp(_ x: Double, _ y: Double, _ z: Double) -> Bool {
        let d = x + 15 * y + 3 * z, u = 4 * x / d, v = 6 * y / d
        return stride(from: 2000.0, through: 15000, by: 100).contains { t in
            let a = (0.860117757 + 1.54118254e-4 * t + 1.28641212e-7 * t * t) / (1 + 8.42420235e-4 * t + 7.08145163e-7 * t * t)
            let b = (0.317398726 + 4.22806245e-5 * t + 4.20481691e-8 * t * t) / (1 - 2.89741816e-5 * t + 1.61456053e-7 * t * t)
            return hypot(u - a, v - b) < 0.015
        }
    }

    /// Returns a colour, scaled so its strongest part is 1, once it has been steady for `needed` readings.
    mutating func feed(_ x: Double, _ y: Double, _ z: Double, at t: Double) -> LinearColor? {
        guard x + y + z > 12 else {
            recent = []; steadySince = nil
            // After a while in the dark the light may be a different one, so learn it again.
            if darkSince == nil { darkSince = t }
            if t - darkSince! > 5 { room = nil; coloredRoom = nil }
            return nil
        }
        darkSince = nil
        let raw = Self.linear(x, y, z)
        if let k = coloredRoom, raw.top > 0 {
            let n = LinearColor(r: raw.r / raw.top, g: raw.g / raw.top, b: raw.b / raw.top)
            if abs(n.r - k.r) < 0.15, abs(n.g - k.g) < 0.15, abs(n.b - k.b) < 0.15 { recent = []; steadySince = nil; return nil }
        }
        var c = raw
        if let w = room { c = LinearColor(r: raw.r / w.r, g: raw.g / w.g, b: raw.b / w.b) }
        guard c.top > 0 else { return nil }
        c = LinearColor(r: c.r / c.top, g: c.g / c.top, b: c.b / c.top)
        guard c.saturation > 0.5, room != nil || !Self.isLamp(x, y, z) else {
            recent = []; steadySince = nil; coloredRoom = nil
            learn(raw)
            return nil
        }
        recent.append(c)
        if recent.count > Self.needed { recent.removeFirst() }
        guard recent.count == Self.needed, recent.allSatisfy({ abs($0.r - c.r) < 0.12 && abs($0.g - c.g) < 0.12 && abs($0.b - c.b) < 0.12 }) else { steadySince = nil; return nil }
        if steadySince == nil { steadySince = t }
        // Nobody holds a phone there this long: it is the light in the room.
        if t - steadySince! > 60 { coloredRoom = LinearColor(r: raw.r / raw.top, g: raw.g / raw.top, b: raw.b / raw.top); recent = []; steadySince = nil; return nil }
        let n = Double(recent.count)
        return LinearColor(r: recent.map(\.r).reduce(0, +) / n, g: recent.map(\.g).reduce(0, +) / n, b: recent.map(\.b).reduce(0, +) / n)
    }

    /// Follows the room slowly. The limits keep a strongly coloured light from cancelling out a real colour.
    private mutating func learn(_ raw: LinearColor) {
        let n = LinearColor(r: max(raw.r / raw.top, 0.12), g: max(raw.g / raw.top, 0.12), b: max(raw.b / raw.top, 0.12))
        guard let w = room else { if n.saturation < 0.8 { room = n }; return }
        let k = 0.02
        room = LinearColor(r: w.r + (n.r - w.r) * k, g: w.g + (n.g - w.g) * k, b: w.b + (n.b - w.b) * k)
    }
}

/// Reads the colour sensor next to the camera, the one True Tone uses. There is no public interface for it,
/// so this goes through IOKit's private HID event functions. It is a light meter, not a camera: it gives one
/// average colour and no picture, and nothing it reads is stored or sent.
@MainActor final class AmbientColorService: ObservableObject {
    static let shared = AmbientColorService()
    /// What the frame shows now. The inside of the island always stays black.
    @Published private(set) var color: Color?
    private var shown: LinearColor?
    /// Nil until the sensor was looked for.
    @Published private(set) var available: Bool?
    private var client: AnyObject?
    private var sense = ColorSense()
    private var cover = CoverSense()
    private var reset: Task<Void, Never>?

    private typealias Create = @convention(c) (CFAllocator?) -> Unmanaged<AnyObject>?
    private typealias Services = @convention(c) (AnyObject) -> Unmanaged<CFArray>?
    private typealias CopyEvent = @convention(c) (AnyObject, Int64, Int32, Int64) -> Unmanaged<AnyObject>?
    private typealias SetProperty = @convention(c) (AnyObject, CFString, AnyObject) -> Bool
    private typealias Callback = @convention(c) (UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, AnyObject) -> Void
    private typealias Register = @convention(c) (AnyObject, Callback, UnsafeMutableRawPointer?, UnsafeMutableRawPointer?) -> Void
    private typealias Schedule = @convention(c) (AnyObject, CFRunLoop, CFString) -> Void
    private typealias EventType = @convention(c) (AnyObject) -> UInt32
    private typealias Value = @convention(c) (AnyObject, Int32) -> Double
    nonisolated private static let kind: Int32 = 12 // ambient light

    nonisolated private static func function<T>(_ n: String, _ t: T.Type) -> T? { dlsym(UnsafeMutableRawPointer(bitPattern: -2), n).map { unsafeBitCast($0, to: t) } }
    nonisolated private static let eventType = function("IOHIDEventGetType", EventType.self)
    nonisolated private static let value = function("IOHIDEventGetFloatValue", Value.self)

    private var bag: Set<AnyCancellable> = []
    private var last: FrameMode?

    /// Keeps the frame up to date with the settings and with the music.
    func follow() {
        Prefs.shared.$d.map(\.frameMode).removeDuplicates().receive(on: RunLoop.main).sink { [weak self] in self?.apply($0) }.store(in: &bag)
        Prefs.shared.$d.map(\.accentHex).removeDuplicates().dropFirst().receive(on: RunLoop.main).sink { [weak self] _ in self?.refresh(.accent) }.store(in: &bag)
        Prefs.shared.$d.map(\.coverButtons).removeDuplicates().dropFirst().receive(on: RunLoop.main).sink { [weak self] _ in self?.refresh(.cover) }.store(in: &bag)
        // Between two songs players report a short pause, which should not make the frame blink.
        let m = MediaService.shared
        m.$playing.removeDuplicates().map { _ in () }.merge(with: m.$tint.map { _ in () }).debounce(for: .milliseconds(500), scheduler: RunLoop.main)
            .sink { [weak self] in self?.refresh(.cover) }.store(in: &bag)
    }
    private func refresh(_ m: FrameMode) { if Prefs.shared.d.frameMode == m { apply(m) } }

    func apply(_ mode: FrameMode) {
        listen(mode == .live)
        reset?.cancel()
        let saved = Prefs.shared.d.frameColor
        switch mode {
        case .off: set(nil)
        case .accent: set(Prefs.shared.chosenAccent)
        case .cover: set(MediaService.shared.playing ? MediaService.shared.tint : nil)
        case .saved: set(saved.isEmpty ? nil : Color(hex: saved))
        // Only a colour that was held or picked stays for its time.
        case .live: if last == .accent || last == .cover { set(nil) } else if color != nil { expire() }
        }
        last = mode
        let p = Prefs.shared, tint = mode == .cover && p.d.coverButtons && MediaService.shared.playing ? MediaService.shared.tint.readableOnBlack : nil
        if p.coverAccent != tint { withAnimation(.easeInOut(duration: 0.8)) { p.coverAccent = tint } }
    }
    func listen(_ on: Bool) { on ? start() : stop() }

    private func start() {
        guard client == nil, !Demo.active else { return }
        guard let create = Self.function("IOHIDEventSystemClientCreate", Create.self), let services = Self.function("IOHIDEventSystemClientCopyServices", Services.self),
              let copy = Self.function("IOHIDServiceClientCopyEvent", CopyEvent.self), let set = Self.function("IOHIDServiceClientSetProperty", SetProperty.self),
              let register = Self.function("IOHIDEventSystemClientRegisterEventCallback", Register.self), let schedule = Self.function("IOHIDEventSystemClientScheduleWithRunLoop", Schedule.self),
              Self.eventType != nil, Self.value != nil, let c = create(kCFAllocatorDefault)?.takeRetainedValue() else { available = false; return }
        let sensors = (services(c)?.takeRetainedValue() as? [AnyObject] ?? []).filter { copy($0, Int64(Self.kind), 0, 0)?.takeRetainedValue() != nil }
        available = !sensors.isEmpty
        guard !sensors.isEmpty else { return }
        for s in sensors { _ = set(s, "ReportInterval" as CFString, 100_000 as NSNumber) }
        register(c, { _, _, _, e in
            guard AmbientColorService.eventType?(e) == 12, let v = AmbientColorService.value else { return }
            func field(_ i: Int32) -> Double { v(e, 12 << 16 | i) }
            // Older sensors report brightness only and leave these at zero.
            let x = field(7), y = field(8), z = field(9)
            MainActor.assumeIsolated { AmbientColorService.shared.receive(x, y, z) }
        }, nil, nil)
        schedule(c, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        client = c
    }

    private func stop() {
        if let c = client { Self.function("IOHIDEventSystemClientUnscheduleWithRunLoop", Schedule.self)?(c, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue) }
        client = nil
        sense = ColorSense()
        cover = CoverSense()
    }

    private func receive(_ x: Double, _ y: Double, _ z: Double) {
        if ColorScan.shared.active { ColorScan.shared.receive(x, y, z); return }
        guard client != nil else { return }
        let t = ProcessInfo.processInfo.systemUptime
        if let light = cover.feed(x, y, z, at: t), Prefs.shared.d.ambientLight { ColorScan.shared.start(before: light, seconds: 4, quiet: true); return }
        guard let c = sense.feed(x, y, z, at: t) else { return }
        show(c)
    }

    func show(_ c: LinearColor) {
        if let o = shown, color != nil, abs(o.r - c.r) + abs(o.g - c.g) + abs(o.b - c.b) < 0.06 {} else {
            shown = c
            pick(c.color(brightness: 0.62))
        }
        if Prefs.shared.d.frameMode == .live { expire() }
    }

    /// Saves a colour, from the sensor or chosen by hand, and shows it.
    func pick(_ c: Color) {
        if !Demo.active { Prefs.shared.d.frameColor = c.hexString }
        set(c)
    }

    /// Back to black. This forgets the user's own colour, and turns off the modes that would bring one back by themselves.
    func clear() {
        reset?.cancel()
        switch Prefs.shared.d.frameMode {
        case .saved: if !Demo.active { Prefs.shared.d.frameColor = "" }
        case .accent, .cover: Prefs.shared.d.frameMode = .off
        case .live, .off: break
        }
        set(nil)
    }

    private func set(_ c: Color?) {
        if c == nil { shown = nil }
        if c != color { withAnimation(.easeInOut(duration: 0.8)) { color = c } }
    }

    private func expire() {
        reset?.cancel()
        let keep = Prefs.shared.d.liveKeep
        guard keep > 0, !Demo.active else { return }
        reset = Task { [weak self] in
            try? await Task.sleep(for: .seconds(keep))
            if !Task.isCancelled { self?.set(nil) }
        }
    }
}
