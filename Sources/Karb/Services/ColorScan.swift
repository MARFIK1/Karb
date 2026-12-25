import AppKit
import SwiftUI

/// Reads one colour while the screen lights the object. So little light comes back that the sensor's own offset
/// matters: a constant is missing from some channels, which turns dark red into purple. The offset is the same at
/// every distance, so the colour is taken from how the readings change together while the object moves.
struct ScanSense {
    typealias Reading = (x: Double, y: Double, z: Double)
    /// What reached the sensor before the screen lit up, such as lamp light passing the object.
    var before: Reading = (0, 0, 0)
    private var readings: [Reading] = []
    private var last: LinearColor?
    private var agreed = 0

    init(before: Reading = (0, 0, 0)) { self.before = before }

    static func estimate(_ all: [Reading]) -> LinearColor? {
        // Below this a channel may have been cut off at zero.
        let r = all.filter { $0.y > 0.25 && $0.x + $0.y + $0.z > 0.8 }
        guard r.count >= 10, let low = r.map(\.x).min(), let high = r.map(\.x).max() else { return nil }
        let n = Double(r.count), mx = r.map(\.x).reduce(0, +) / n, my = r.map(\.y).reduce(0, +) / n, mz = r.map(\.z).reduce(0, +) / n
        var c: LinearColor
        if mx + my + mz > 40 { c = ColorSense.linear(mx, my, mz) } else {
            guard high - low > 0.8, high > low * 1.8 else { return nil }
            var xx = 0.0, xy = 0.0, xz = 0.0, yy = 0.0, zz = 0.0
            for v in r { let x = v.x - mx, y = v.y - my, z = v.z - mz; xx += x * x; xy += x * y; xz += x * z; yy += y * y; zz += z * z }
            // Readings that do not rise and fall together are not one object.
            guard xy > 0, xz > 0, xy * xy > 0.8 * xx * yy, xz * xz > 0.6 * xx * zz else { return nil }
            c = ColorSense.linear(1, xy / xx, xz / xx)
        }
        guard c.saturation > 0.35 else { return nil }
        // A shiny surface mixes in the white of the screen itself; take most of that out.
        let w = min(c.r, c.g, c.b) * 0.8
        c = LinearColor(r: c.r - w, g: c.g - w, b: c.b - w)
        return LinearColor(r: c.r / c.top, g: c.g / c.top, b: c.b / c.top)
    }

    mutating func feed(_ x: Double, _ y: Double, _ z: Double) -> LinearColor? {
        readings.append((max(0, x - before.x), max(0, y - before.y), max(0, z - before.z)))
        if readings.count > 40 { readings.removeFirst() }
        guard let c = Self.estimate(readings) else { return nil }
        if let l = last, abs(l.r - c.r) < 0.12, abs(l.g - c.g) < 0.12, abs(l.b - c.b) < 0.12 { agreed += 1 } else { agreed = 0 }
        last = c
        return agreed >= 3 ? c : nil
    }
}

/// Notices that something was put in front of the sensor in a lit room: most of the light goes away at once, but
/// not all of it. Switching the lamp off leaves nothing.
struct CoverSense {
    private var litSince: Double?
    private var lit = (level: 0.0, at: -100.0)
    private var covered: [ScanSense.Reading] = []

    /// Returns the light that still gets past the object once it is held there.
    mutating func feed(_ x: Double, _ y: Double, _ z: Double, at t: Double) -> ScanSense.Reading? {
        let sum = x + y + z
        if sum > 30 {
            covered = []
            if litSince == nil { litSince = t }
            if t - litSince! > 2 { lit = (sum, t) }
            return nil
        }
        litSince = nil
        guard t - lit.at < 2.5 else { covered = []; return nil }
        guard sum > 0.3, sum < min(12, lit.level * 0.1) else { return nil }
        covered.append((x, y, z))
        guard covered.count >= 7 else { return nil }
        let l = covered.suffix(5), n = Double(l.count)
        covered = []
        lit.at = -100
        return (l.map(\.x).reduce(0, +) / n, l.map(\.y).reduce(0, +) / n, l.map(\.z).reduce(0, +) / n)
    }
}

/// Turns the area around the notch into a lamp for a few seconds, so a colour can be read in a dark room.
@MainActor final class ColorScan {
    static let shared = ColorScan()
    nonisolated static let seconds = 10.0
    private var panel: NSPanel?
    private var sense = ScanSense()
    private var timeout: Task<Void, Never>?
    private var display: CGDirectDisplayID = 0
    private var before: Float?
    private var raised: Float = 0
    var active: Bool { panel != nil }

    private typealias Get = @convention(c) (UInt32, UnsafeMutablePointer<Float>) -> Int32
    private typealias Set = @convention(c) (UInt32, Float) -> Int32
    private static let library = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_NOW)
    private var brightness: Float? {
        guard let p = dlsym(Self.library, "DisplayServicesGetBrightness") else { return nil }
        var b: Float = 0
        return unsafeBitCast(p, to: Get.self)(display, &b) == 0 ? b : nil
    }
    private func setBrightness(_ b: Float) { if let p = dlsym(Self.library, "DisplayServicesSetBrightness") { _ = unsafeBitCast(p, to: Set.self)(display, b) } }

    func start(before light: ScanSense.Reading = (0, 0, 0), seconds: Double = ColorScan.seconds, quiet: Bool = false) {
        guard !active, !Demo.active, let screen = NSScreen.screens.first(where: \.isBuiltin) else { return }
        // Asking for a scan means wanting that colour, so the modes that would not keep it give way.
        if ![.live, .saved].contains(Prefs.shared.d.frameMode) { Prefs.shared.d.frameMode = .saved }
        AmbientColorService.shared.listen(true)
        guard AmbientColorService.shared.available == true else { return }
        display = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID ?? CGMainDisplayID()
        let size = CGSize(width: min(1000, screen.frame.width), height: 520)
        let mid = screen.auxiliaryTopLeftArea.flatMap { l in screen.auxiliaryTopRightArea.map { (l.maxX + $0.minX) / 2 } } ?? screen.frame.midX
        let p = NSPanel(contentRect: NSRect(x: mid - size.width / 2, y: screen.frame.maxY - size.height, width: size.width, height: size.height), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.isReleasedWhenClosed = false
        p.hidesOnDeactivate = false
        p.animationBehavior = .none
        p.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 2)
        p.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        p.contentView = FlushHostingView(rootView: ScanLight())
        p.orderFrontRegardless()
        panel = p
        before = nil
        if let b = brightness, b < 0.9 { before = b; raised = 0.9; setBrightness(raised) }
        sense = ScanSense(before: light)
        timeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            self?.stop()
            if quiet { return }
            LiveCenter.shared.post(icon: "eyedropper", text: "", below: tr("No color seen. Move it slowly towards the camera."), seconds: 5)
        }
    }

    func receive(_ x: Double, _ y: Double, _ z: Double) {
        guard let c = sense.feed(x, y, z) else { return }
        stop()
        AmbientColorService.shared.show(c)
        // The object hides the notch, so a sound says that it can be taken away.
        NSSound(named: "Glass")?.play()
    }

    func stop() {
        timeout?.cancel()
        panel?.finish()
        panel = nil
        // Leave the brightness alone if it was changed by hand in the meantime.
        if let b = before, let now = brightness, abs(now - raised) < 0.05 { setBrightness(b) }
        before = nil
        AmbientColorService.shared.listen(Prefs.shared.d.frameMode == .live)
    }
}

struct ScanLight: View {
    var body: some View {
        ZStack(alignment: .bottom) {
            UnevenRoundedRectangle(bottomLeadingRadius: 60, bottomTrailingRadius: 60, style: .continuous).fill(.white)
            VStack(spacing: 4) {
                Text(tr("Move something colorful slowly towards the camera")).font(.system(size: 19, weight: .semibold))
                Text(tr("Wait for the sound. Click here to cancel.")).font(.system(size: 14))
            }.foregroundStyle(.black.opacity(0.75)).padding(.bottom, 34)
        }
        .contentShape(Rectangle())
        .onTapGesture { ColorScan.shared.stop() }
        .environment(\.colorScheme, .light)
    }
}
