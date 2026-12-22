import AppKit
import CoreAudio
import CoreBluetooth
import IOBluetooth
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
           let p = dlsym(h, "DisplayServicesGetBrightness") { getBrightness = unsafeBitCast(p, to: GetBrightness.self) }
        timer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: true) { [weak self] _ in Task { @MainActor in self?.brightnessTick() } }
        timer?.tolerance = 0.15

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

    private func brightnessTick() {
        guard Prefs.shared.d.hudBrightness, let f = getBrightness,
              let screen = NSScreen.screens.first(where: \.isBuiltin) else { return }
        var b: Float = 0
        guard f(screen.displayID, &b) == 0 else { return }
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

// MARK: Bluetooth

struct BTDevice: Identifiable, Equatable {
    var id: String
    var name: String
    var kind: String
    var levels: [(String, Int)]
    static func == (a: BTDevice, b: BTDevice) -> Bool { a.id == b.id && a.name == b.name && a.levels.map(\.1) == b.levels.map(\.1) }

    var icon: String {
        let n = (name + kind).lowercased()
        if n.contains("airpods max") { return "airpodsmax" }
        if n.contains("airpods pro") { return "airpodspro" }
        if n.contains("airpods") { return "airpods" }
        if n.contains("mouse") { return "magicmouse.fill" }
        if n.contains("keyboard") { return "keyboard.fill" }
        if n.contains("trackpad") { return "rectangle.fill" }
        if n.contains("gamepad") || n.contains("controller") { return "gamecontroller.fill" }
        if n.contains("phone") && !n.contains("head") { return "iphone" }
        if n.contains("speaker") { return "hifispeaker.fill" }
        if n.contains("watch") { return "applewatch" }
        return "headphones"
    }
}

@MainActor final class BluetoothService: NSObject, ObservableObject {
    static let shared = BluetoothService()
    @Published var devices: [BTDevice] = []
    @Published var allowed = false
    private var token: IOBluetoothUserNotification?
    private var timer: Timer?
    private var startedAt = Date.distantPast
    private var warned: Set<String> = []

    func start() {
        guard !Demo.active, CBCentralManager.authorization == .allowedAlways else { return }
        enable()
    }

    /// Shows the Bluetooth prompt the first time.
    func enable() {
        if CBCentralManager.authorization == .denied { openPrivacyPane("Privacy_Bluetooth"); return }
        guard token == nil else { return }
        startedAt = .now
        token = IOBluetoothDevice.register(forConnectNotifications: self, selector: #selector(connected(_:device:)))
        timer = Timer.scheduledTimer(withTimeInterval: 90, repeats: true) { [weak self] _ in Task { @MainActor in await self?.refresh() } }
        allowed = true
        Task { await refresh() }
    }

    @objc private func connected(_ n: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        device.register(forDisconnectNotification: self, selector: #selector(disconnected(_:device:)))
        let name = device.name ?? tr("Device")
        // Registration replays devices that are already connected.
        let fresh = Date.now.timeIntervalSince(startedAt) > 3
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            await refresh()
            guard fresh, Prefs.shared.d.liveBluetooth, Prefs.shared.isOn(.bluetooth) else { return }
            let d = devices.first { $0.name == name }
            let level = d?.levels.map(\.1).min()
            LiveCenter.shared.post(icon: d?.icon ?? "headphones", text: level.map { "\($0)%" } ?? tr("On"), below: name, seconds: 3.5)
        }
    }

    @objc private func disconnected(_ n: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        n.unregister()
        let name = device.name ?? tr("Device")
        let icon = devices.first { $0.name == name }?.icon ?? "headphones"
        if Prefs.shared.d.liveBluetooth, Prefs.shared.isOn(.bluetooth) { LiveCenter.shared.post(icon: icon, text: tr("Off"), below: name, seconds: 2.5) }
        Task { await refresh() }
    }

    func refresh() async {
        let r = await Shell.run("/usr/sbin/system_profiler", ["SPBluetoothDataType", "-json"])
        guard r.ok else { return }
        devices = Self.parse(Data(r.out.utf8))
        for d in devices {
            guard let low = d.levels.map(\.1).min() else { continue }
            if low <= 15, !warned.contains(d.id) {
                warned.insert(d.id)
                if Prefs.shared.d.liveBluetooth { LiveCenter.shared.post(icon: d.icon, text: "\(low)%", below: tr("%@: low battery", d.name), seconds: 5) }
            } else if low > 25 { warned.remove(d.id) }
        }
    }

    nonisolated static func parse(_ data: Data) -> [BTDevice] {
        guard let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let root = (j["SPBluetoothDataType"] as? [[String: Any]])?.first,
              let list = root["device_connected"] as? [[String: Any]] else { return [] }
        return list.compactMap { entry in
            guard let (name, v) = entry.first, let p = v as? [String: Any] else { return nil }
            func lvl(_ k: String) -> Int? { (p[k] as? String).flatMap { Int($0.trimmingCharacters(in: CharacterSet(charactersIn: "% "))) } }
            let levels = [("", "device_batteryLevelMain"), ("L", "device_batteryLevelLeft"), ("R", "device_batteryLevelRight"), (tr("Case"), "device_batteryLevelCase")]
                .compactMap { l, k in lvl(k).map { (l, $0) } }
            return BTDevice(id: p["device_address"] as? String ?? name, name: name, kind: p["device_minorType"] as? String ?? "", levels: levels)
        }
    }

    func loadDemo() {
        allowed = true
        devices = [BTDevice(id: "1", name: "AirPods Pro", kind: "Headphones", levels: [("L", 86), ("R", 84), (tr("Case"), 60)]),
                   BTDevice(id: "2", name: "Magic Keyboard", kind: "Keyboard", levels: [("", 72)]),
                   BTDevice(id: "3", name: "MX Mouse", kind: "Mouse", levels: [("", 18)])]
    }
}

// MARK: Quick toggles

@MainActor final class QuickToggles: ObservableObject {
    static let shared = QuickToggles()
    @Published var awake = false
    @Published var muted = AudioDevices.isMuted(input: false)
    @Published var micMuted = AudioDevices.isMuted(input: true)
    @Published var sleepAt: Date?
    private var assertion: IOPMAssertionID = 0
    private var sleepTimer: Timer?

    func toggleAwake() {
        if awake { IOPMAssertionRelease(assertion); awake = false } else {
            awake = IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn), "Karb: keep awake" as CFString, &assertion) == kIOReturnSuccess
        }
    }
    func toggleMute() { AudioDevices.setMuted(!AudioDevices.isMuted(input: false), input: false); muted = AudioDevices.isMuted(input: false) }
    func toggleMic() { AudioDevices.setMuted(!AudioDevices.isMuted(input: true), input: true); micMuted = AudioDevices.isMuted(input: true) }
    func toggleDark() { Task { await Shell.appleScript("tell application \"System Events\" to tell appearance preferences to set dark mode to not dark mode") } }
    func displaySleep() { Task { await Shell.run("/usr/bin/pmset", ["displaysleepnow"]) } }
    func setSleep(minutes: Int?) {
        sleepTimer?.invalidate()
        guard let minutes else { sleepAt = nil; return }
        sleepAt = .now.addingTimeInterval(Double(minutes) * 60)
        sleepTimer = Timer.scheduledTimer(withTimeInterval: Double(minutes) * 60, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.sleepAt = nil; await Shell.run("/usr/bin/pmset", ["sleepnow"]) }
        }
    }
    func refresh() { muted = AudioDevices.isMuted(input: false); micMuted = AudioDevices.isMuted(input: true) }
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
