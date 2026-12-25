import AppKit
import CoreAudio
import IOKit.ps
import IOKit.pwr_mgt
import SwiftUI

// MARK: Audio

enum AudioDevices {
    static func defaultDevice(input: Bool) -> AudioDeviceID {
        var id = AudioDeviceID(0), size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var a = addr(input ? kAudioHardwarePropertyDefaultInputDevice : kAudioHardwarePropertyDefaultOutputDevice)
        AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size, &id)
        return id
    }

    static func addr(_ sel: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: sel, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    static func readProp<T: BitwiseCopyable>(_ dev: AudioDeviceID, _ sel: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope, _ initial: T) -> T? {
        var a = addr(sel, scope), v = initial, size = UInt32(MemoryLayout<T>.size)
        guard AudioObjectHasProperty(dev, &a), AudioObjectGetPropertyData(dev, &a, 0, nil, &size, &v) == noErr else { return nil }
        return v
    }

    static func writeProp<T: BitwiseCopyable>(_ dev: AudioDeviceID, _ sel: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope, _ value: T) {
        var a = addr(sel, scope), v = value
        AudioObjectSetPropertyData(dev, &a, 0, nil, UInt32(MemoryLayout<T>.size), &v)
    }

    static let virtualVolume: AudioObjectPropertySelector = 0x766D_7663 // 'vmvc'

    static var micInUse: Bool { (readProp(defaultDevice(input: true), kAudioDevicePropertyDeviceIsRunningSomewhere, kAudioObjectPropertyScopeGlobal, UInt32(0)) ?? 0) != 0 }

    static func isMuted(input: Bool) -> Bool {
        (readProp(defaultDevice(input: input), kAudioDevicePropertyMute, input ? kAudioDevicePropertyScopeInput : kAudioDevicePropertyScopeOutput, UInt32(0)) ?? 0) != 0
    }
    static func setMuted(_ m: Bool, input: Bool) {
        writeProp(defaultDevice(input: input), kAudioDevicePropertyMute, input ? kAudioDevicePropertyScopeInput : kAudioDevicePropertyScopeOutput, UInt32(m ? 1 : 0))
    }
    static var volume: Float { readProp(defaultDevice(input: false), virtualVolume, kAudioDevicePropertyScopeOutput, Float32(0)) ?? 0 }
}

/// Watches volume, brightness, power, microphone and lock state, and posts short notices to the notch.
@MainActor final class HUDService {
    static let shared = HUDService()
    private var watched: AudioDeviceID = 0
    private var watchedMic: AudioDeviceID = 0
    private var lastVolume: Float = -1, lastMuted = false
    private var lastBrightness: Float = -1
    private var lastCharging: Bool?
    private var lastMic: Bool?
    private var timer: Timer?
    private typealias GetBrightness = @convention(c) (UInt32, UnsafeMutablePointer<Float>) -> Int32
    private typealias TellBrightness = @convention(c) (CGDirectDisplayID, CGDirectDisplayID, @convention(c) (CFNotificationCenter?, UnsafeMutableRawPointer?, CFNotificationName?, UnsafeRawPointer?, CFDictionary?) -> Void) -> Int32
    private var tellBrightness: TellBrightness?
    /// The built-in screen, and the one whose changes macOS was asked to report.
    private var builtin: CGDirectDisplayID?, told: CGDirectDisplayID?
    /// The brightness changed without a report, so this Mac does not send them.
    private var missed = false
    private var getBrightness: GetBrightness?
    private lazy var volumeListener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in Task { @MainActor in self?.volumeChanged() } }
    private lazy var micListener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in Task { @MainActor in self?.micChanged() } }

    func start() {
        guard !Demo.active else { return }
        lastVolume = AudioDevices.volume
        lastMuted = AudioDevices.isMuted(input: false)
        attachOutput()
        attachInput()
        let system = AudioObjectID(kAudioObjectSystemObject)
        var a = AudioDevices.addr(kAudioHardwarePropertyDefaultOutputDevice)
        AudioObjectAddPropertyListenerBlock(system, &a, .main) { [weak self] _, _ in Task { @MainActor in self?.attachOutput() } }
        var i = AudioDevices.addr(kAudioHardwarePropertyDefaultInputDevice)
        AudioObjectAddPropertyListenerBlock(system, &i, .main) { [weak self] _, _ in Task { @MainActor in self?.attachInput() } }

        if let h = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_NOW),
           let p = dlsym(h, "DisplayServicesGetBrightness") {
            getBrightness = unsafeBitCast(p, to: GetBrightness.self)
            if let r = dlsym(h, "DisplayServicesRegisterForBrightnessChangeNotifications") { tellBrightness = unsafeBitCast(r, to: TellBrightness.self) }
            findScreen()
            NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.findScreen() } }
            NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.findScreen() } }
        }

        lastCharging = Battery.read()?.onAC
        let src = IOPSNotificationCreateRunLoopSource({ _ in Task { @MainActor in HUDService.shared.powerChanged() } }, nil).takeRetainedValue()
        CFRunLoopAddSource(CFRunLoopGetMain(), src, .commonModes)

        DistributedNotificationCenter.default().addObserver(forName: .init("com.apple.screenIsUnlocked"), object: nil, queue: .main) { _ in
            Task { @MainActor in if Prefs.shared.d.hudLock { LiveCenter.shared.post(icon: "lock.open.fill", text: tr("Unlocked"), seconds: 1.8) } }
        }
    }

    private func attachOutput() {
        let dev = AudioDevices.defaultDevice(input: false)
        guard dev != watched else { return }
        for sel in [AudioDevices.virtualVolume, kAudioDevicePropertyMute] {
            var a = AudioDevices.addr(sel, kAudioDevicePropertyScopeOutput)
            if watched != 0 { AudioObjectRemovePropertyListenerBlock(watched, &a, .main, volumeListener) }
            AudioObjectAddPropertyListenerBlock(dev, &a, .main, volumeListener)
        }
        watched = dev
        lastVolume = AudioDevices.volume
        lastMuted = AudioDevices.isMuted(input: false)
    }

    private func attachInput() {
        let dev = AudioDevices.defaultDevice(input: true)
        guard dev != watchedMic else { return }
        var a = AudioDevices.addr(kAudioDevicePropertyDeviceIsRunningSomewhere)
        if watchedMic != 0 { AudioObjectRemovePropertyListenerBlock(watchedMic, &a, .main, micListener) }
        AudioObjectAddPropertyListenerBlock(dev, &a, .main, micListener)
        watchedMic = dev
        lastMic = AudioDevices.micInUse
    }

    private func volumeChanged() {
        let v = AudioDevices.volume, m = AudioDevices.isMuted(input: false)
        guard abs(v - lastVolume) > 0.004 || m != lastMuted else { return }
        lastVolume = v; lastMuted = m
        guard Prefs.shared.d.hudVolume else { return }
        let icon = m || v == 0 ? "speaker.slash.fill" : v < 0.34 ? "speaker.wave.1.fill" : v < 0.67 ? "speaker.wave.2.fill" : "speaker.wave.3.fill"
        LiveCenter.shared.postLevel(icon: icon, value: m ? 0 : Double(v))
    }

    /// Finds the built-in screen and asks macOS to report changes of its brightness. Until the first report arrives nobody
    /// knows whether this Mac sends them, so Karb also looks by itself, and stops when it is not needed.
    private func findScreen() {
        builtin = NSScreen.screens.first(where: \.isBuiltin)?.displayID
        if let builtin, told != builtin, let tellBrightness,
           tellBrightness(builtin, builtin, { _, _, _, _, _ in DispatchQueue.main.async { MainActor.assumeIsolated { HUDService.shared.brightnessReported() } } }) == 0 { told = builtin }
        lookAtBrightness()
    }
    private func brightnessReported() {
        timer?.invalidate()
        timer = nil
        brightnessTick()
    }
    private func lookAtBrightness() {
        timer?.invalidate()
        timer = nil
        guard builtin != nil else { return }
        // Most Macs do report, so a rare look is enough until a change is missed. Nobody presses a key while nobody is there.
        let away = told != nil && !missed
        timer = Timer.scheduledTimer(withTimeInterval: away ? 2 : 0.4, repeats: false) { [weak self] _ in Task { @MainActor in
            guard let self, self.timer != nil else { return }
            let before = self.lastBrightness
            self.brightnessTick()
            if before >= 0, abs(self.lastBrightness - before) > 0.03 { self.missed = true }
            if Display.shared.awake { self.lookAtBrightness() }
        } }
        timer?.tolerance = away ? 0.5 : 0.15
    }

    private func brightnessTick() {
        guard Prefs.shared.d.hudBrightness, let f = getBrightness, let builtin else { return }
        var b: Float = 0
        guard f(builtin, &b) == 0 else { return }
        defer { lastBrightness = b }
        // Key presses move about 6%; ambient light adjustment drifts in much smaller steps.
        if !ColorScan.shared.active, lastBrightness >= 0, abs(b - lastBrightness) > 0.03 { LiveCenter.shared.postLevel(icon: "sun.max.fill", value: Double(b)) }
    }

    private func powerChanged() {
        guard let b = Battery.read() else { return }
        defer { lastCharging = b.onAC }
        guard Prefs.shared.d.hudPower, let l = lastCharging, l != b.onAC else { return }
        LiveCenter.shared.post(icon: b.onAC ? "bolt.fill" : "battery.50percent", text: "\(b.percent)%", seconds: 3)
    }

    private func micChanged() {
        let on = AudioDevices.micInUse
        guard on != lastMic else { return }
        lastMic = on
        if Prefs.shared.d.hudMic { LiveCenter.shared.post(icon: on ? "mic.fill" : "mic.slash.fill", text: on ? tr("On") : tr("Off"), seconds: 2) }
    }
}

struct Battery {
    var percent: Int
    var onAC: Bool
    var charging: Bool

    static func read() -> Battery? {
        let blob = IOPSCopyPowerSourcesInfo().takeRetainedValue()
        let list = IOPSCopyPowerSourcesList(blob).takeRetainedValue() as [CFTypeRef]
        for ps in list {
            guard let d = IOPSGetPowerSourceDescription(blob, ps)?.takeUnretainedValue() as? [String: Any],
                  d[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let cur = d[kIOPSCurrentCapacityKey] as? Int, let mx = d[kIOPSMaxCapacityKey] as? Int, mx > 0 else { continue }
            return Battery(percent: cur * 100 / mx, onAC: d[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue, charging: d[kIOPSIsChargingKey] as? Bool ?? false)
        }
        return nil
    }
}

// MARK: System monitor

@MainActor final class SystemMonitor: ObservableObject {
    static let shared = SystemMonitor()
    @Published var cpu = 0.0
    @Published var cpuHistory: [Double] = Array(repeating: 0, count: 40)
    @Published var memUsed = 0.0
    @Published var memTotal = Double(ProcessInfo.processInfo.physicalMemory)
    @Published var diskFree = 0.0
    @Published var diskTotal = 1.0
    @Published var netIn = 0.0
    @Published var netOut = 0.0
    @Published var battery: Battery?
    private var prev: (busy: Double, total: Double)?
    private var prevNet: (UInt64, UInt64, Date)?
    private var timer: Timer?
    private var viewers = 0

    /// Samples only while something on screen shows the numbers.
    func retain() {
        viewers += 1
        guard viewers == 1, !Demo.active else { return }
        sample()
        timer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in Task { @MainActor in self?.sample() } }
    }
    func release() { viewers = max(0, viewers - 1); if viewers == 0 { timer?.invalidate(); timer = nil; prev = nil; prevNet = nil } }

    private func sample() {
        var info = host_cpu_load_info(), count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        let ok = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count) } }
        if ok == KERN_SUCCESS {
            let t = info.cpu_ticks
            let busy = Double(t.0) + Double(t.1) + Double(t.3), total = busy + Double(t.2)
            if let p = prev, total > p.total {
                cpu = (busy - p.busy) / (total - p.total)
                cpuHistory.removeFirst(); cpuHistory.append(cpu)
            }
            prev = (busy, total)
        }
        var vm = vm_statistics64(), c2 = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let ok2 = withUnsafeMutablePointer(to: &vm) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(c2)) { host_statistics64(host, HOST_VM_INFO64, $0, &c2) } }
        if ok2 == KERN_SUCCESS {
            // Same definition as Activity Monitor: app memory + wired + compressed.
            let app = Double(vm.internal_page_count) - Double(vm.purgeable_count)
            memUsed = (app + Double(vm.wire_count) + Double(vm.compressor_page_count)) * Double(sysconf(_SC_PAGESIZE))
        }
        if let v = try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey]) {
            diskFree = Double(v.volumeAvailableCapacityForImportantUsage ?? 0)
            diskTotal = Double(v.volumeTotalCapacity ?? 1)
        }
        let (i, o) = Self.netBytes()
        if let p = prevNet {
            let dt = Date.now.timeIntervalSince(p.2)
            netIn = i >= p.0 ? Double(i - p.0) / dt : 0
            netOut = o >= p.1 ? Double(o - p.1) / dt : 0
        }
        prevNet = (i, o, .now)
        battery = Battery.read()
    }

    private static func netBytes() -> (UInt64, UInt64) {
        var ptr: UnsafeMutablePointer<ifaddrs>?, i: UInt64 = 0, o: UInt64 = 0
        guard getifaddrs(&ptr) == 0 else { return (0, 0) }
        defer { freeifaddrs(ptr) }
        var cur = ptr
        while let a = cur {
            if a.pointee.ifa_addr?.pointee.sa_family == UInt8(AF_LINK), String(cString: a.pointee.ifa_name).hasPrefix("en"), let d = a.pointee.ifa_data {
                let s = d.assumingMemoryBound(to: if_data.self).pointee
                i += UInt64(s.ifi_ibytes); o += UInt64(s.ifi_obytes)
            }
            cur = a.pointee.ifa_next
        }
        return (i, o)
    }

    func loadDemo() {
        cpu = 0.27; memUsed = memTotal * 0.58; diskFree = 165e9; diskTotal = 494e9; netIn = 1.8e6; netOut = 2.4e5
        cpuHistory = (0..<40).map { 0.2 + 0.15 * abs(sin(Double($0) * 0.6)) }
        battery = Battery(percent: 82, onAC: false, charging: false)
    }
}

// MARK: Quick toggles

@MainActor final class QuickToggles: ObservableObject {
    static let shared = QuickToggles()
    @Published private(set) var awake = false
    /// When staying awake ends; nil means that it lasts until it is turned off.
    @Published private(set) var awakeUntil: Date?
    @Published var muted = AudioDevices.isMuted(input: false)
    @Published var dark = false
    @Published private(set) var sleepAt: Date?
    private var assertion: IOPMAssertionID = 0
    private var awakeTimer: Timer?, sleepTimer: Timer?
    /// Replaced in tests.
    var sleepNow: () -> Void = { Task { await Shell.run("/usr/bin/pmset", ["sleepnow"]) } }

    init() {
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in Task { @MainActor in self?.woke() } }
    }

    /// Nil seconds means without a limit. The Mac is only allowed to sleep again afterwards, not put to sleep.
    func stayAwake(_ seconds: Double? = nil) {
        if !awake { awake = IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn), "Karb: keep awake" as CFString, &assertion) == kIOReturnSuccess }
        guard awake else { return }
        awakeTimer?.invalidate()
        awakeUntil = seconds.map { .now.addingTimeInterval($0) }
        if let u = awakeUntil { awakeTimer = timer(u) { $0.stopAwake() } }
    }
    func stopAwake() {
        awakeTimer?.invalidate(); awakeUntil = nil
        if awake { IOPMAssertionRelease(assertion); awake = false }
    }

    private func timer(_ at: Date, _ run: @escaping @MainActor (QuickToggles) -> Void) -> Timer {
        Timer.scheduledTimer(withTimeInterval: max(at.timeIntervalSinceNow, 0), repeats: false) { [weak self] _ in Task { @MainActor in if let self { run(self) } } }
    }

    /// Timers stand still while the Mac sleeps. Without this, a sleep timer from the evening would put the Mac to sleep
    /// again in the middle of the next morning.
    func woke(_ now: Date = .now) {
        if let u = awakeUntil { if u <= now { stopAwake() } else { awakeTimer?.invalidate(); awakeTimer = timer(u) { $0.stopAwake() } } }
        if let s = sleepAt { if s <= now { sleep(nil) } else { sleep(s.timeIntervalSince(now)) } }
    }

    /// What is left, short enough for a small button: "54 min", "2 h" or "1:54 h".
    static func left(until: Date, _ now: Date = .now) -> String {
        let m = max(Int((until.timeIntervalSince(now) / 60).rounded(.up)), 1)
        return m < 60 ? "\(m) min" : m % 60 == 0 ? "\(m / 60) h" : String(format: "%d:%02d h", m / 60, m % 60)
    }
    func toggleMute() { AudioDevices.setMuted(!AudioDevices.isMuted(input: false), input: false); muted = AudioDevices.isMuted(input: false) }
    func toggleDark() { Task { await Shell.appleScript("tell application \"System Events\" to tell appearance preferences to set dark mode to not dark mode") } }
    /// Puts the Mac to sleep after this time; nil takes it back.
    func sleep(_ seconds: Double?) {
        sleepTimer?.invalidate()
        sleepAt = seconds.map { .now.addingTimeInterval($0) }
        if let s = sleepAt { sleepTimer = timer(s) { $0.sleepAt = nil; $0.sleepNow() } }
    }
    func refresh() { muted = AudioDevices.isMuted(input: false); dark = !Demo.active && UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark" }
}

@MainActor final class ShortcutsService: ObservableObject {
    static let shared = ShortcutsService()
    @Published var all: [String] = []
    @Published var running: String?
    func load() {
        guard all.isEmpty, !Demo.active else { return }
        Task { all = (await Shell.run("/usr/bin/shortcuts", ["list"])).out.split(separator: "\n").map(String.init) }
    }
    func run(_ name: String) {
        running = name
        Task {
            let r = await Shell.run("/usr/bin/shortcuts", ["run", name])
            running = nil
            LiveCenter.shared.post(icon: r.ok ? "checkmark" : "exclamationmark.triangle.fill", text: "", below: name, seconds: 2)
        }
    }
}
