import AppKit
import CoreAudio
import CoreBluetooth
import IOBluetooth
import SwiftUI

struct BTDevice: Identifiable, Equatable {
    var id: String
    var name: String
    var kind: String
    var levels: [(String, Int)]
    /// Marks the level of the charging case, whose name depends on the language.
    static let box = "case"
    var connected = true
    /// Something to listen with: headphones, a headset or a speaker.
    var audio = false
    var used: Date?
    static func == (a: BTDevice, b: BTDevice) -> Bool {
        a.id == b.id && a.name == b.name && a.connected == b.connected && a.audio == b.audio && a.levels.map(\.1) == b.levels.map(\.1)
    }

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
        return audio || !kind.isEmpty ? "headphones" : "dot.radiowaves.right"
    }
    /// Pointing and typing would stop with these, so the notch does not offer to disconnect them.
    var isInput: Bool { ["mouse", "keyboard", "trackpad"].contains { kind.lowercased().contains($0) } }
    /// Of the device itself, or of its weaker side. The case does not play music.
    var charge: Int? { levels.filter { $0.0 != BTDevice.box }.map(\.1).min() }
}

/// What macOS knows about a paired device, also while it is not connected.
struct PairedDevice { var id: String; var major: UInt32; var used: Date? }

@MainActor final class BluetoothService: NSObject, ObservableObject {
    static let shared = BluetoothService()
    /// Connected devices first, then what was used to listen last.
    @Published var devices: [BTDevice] = []
    @Published var allowed = false
    @Published var on = true
    /// Devices that are being connected.
    @Published private(set) var busy: Set<String> = []
    /// The device that could not be connected a moment ago.
    @Published private(set) var failed: String?
    private var token: IOBluetoothUserNotification?
    private var asker: CBCentralManager?
    private var timer: Timer?
    private var startedAt = Date.distantPast
    private var warned: Set<String> = []
    private var forgetting: Task<Void, Never>?

    /// The ways out of the app, replaced in tests.
    var report: () async -> Data? = { let r = await Shell.run("/usr/sbin/system_profiler", ["SPBluetoothDataType", "-json"]); return r.ok ? Data(r.out.utf8) : nil }
    /// Every battery that macOS follows. Headphones of many makers are only here, while the report above has nothing about theirs.
    var batteries: () async -> String = { await Shell.run("/usr/bin/pmset", ["-g", "accps"]).out }
    /// Between two looks at headphones that have not yet said how full they are.
    var patience = Duration.seconds(1.2)
    var paired: () -> [PairedDevice] = { (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] ?? []).map { PairedDevice(id: $0.addressString ?? "", major: UInt32($0.deviceClassMajor), used: $0.recentAccessDate()) } }
    var open: (String) async -> Bool = { await Connection.open($0) }
    var shut: (String) -> Void = { IOBluetoothDevice(addressString: $0)?.closeConnection() }
    var listen: (String) async -> Void = { await AudioDevices.play(through: $0) }
    var openSettings: () -> Void = { if let u = URL(string: "x-apple.systempreferences:com.apple.BluetoothSettings") { NSWorkspace.shared.open(u) } }

    func start() {
        guard !Demo.active, CBCentralManager.authorization == .allowedAlways else { return }
        enable()
    }

    /// Shows the Bluetooth prompt the first time.
    func enable() {
        switch CBCentralManager.authorization {
        case .allowedAlways: begin()
        // IOBluetooth would ask too, but it holds up the whole app until there is an answer.
        case .notDetermined: if asker == nil { asker = CBCentralManager(delegate: self, queue: .main, options: [CBCentralManagerOptionShowPowerAlertKey: false]) }
        default: openPrivacyPane("Privacy_Bluetooth")
        }
    }

    private func begin() {
        asker = nil
        guard token == nil else { return }
        startedAt = .now
        token = IOBluetoothDevice.register(forConnectNotifications: self, selector: #selector(connected(_:device:)))
        timer = Timer.scheduledTimer(withTimeInterval: 90, repeats: true) { [weak self] _ in Task { @MainActor in await self?.refresh() } }
        allowed = true
        Task { await refresh() }
    }

    @objc private func connected(_ n: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        device.register(forDisconnectNotification: self, selector: #selector(disconnected(_:device:)))
        let name = device.name ?? tr("Device"), id = device.addressString ?? ""
        // Registration replays devices that are already connected.
        let fresh = Date.now.timeIntervalSince(startedAt) > 3
        if fresh, UInt32(device.deviceClassMajor) == Self.audioMajor { remember(id) }
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            if fresh { await welcome(id, name) } else { await refresh() }
        }
    }
    /// Says on the island what has connected, and adds how full it is as soon as macOS knows, which can take a few seconds.
    func welcome(_ id: String, _ name: String) async {
        await refresh()
        guard Prefs.shared.d.liveBluetooth, Prefs.shared.isOn(.bluetooth) else { return }
        func now() -> BTDevice { devices.first { Self.same($0.id, id) } ?? BTDevice(id: id, name: name, kind: "", levels: [], audio: true) }
        var d = now()
        Power.shared.show(.gear(d, warned.contains(d.id) ? .weak : .connected))
        for _ in 0..<3 where d.levels.isEmpty {
            try? await Task.sleep(for: patience)
            await refresh()
            // Something else may be there by now, such as a warning or that it is gone again.
            guard Power.shared.news == .gear(d, .connected) else { return }
            d = now()
            if !d.levels.isEmpty { Power.shared.show(.gear(d, .connected)) }
        }
    }

    @objc private func disconnected(_ n: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        n.unregister()
        let name = device.name ?? tr("Device"), id = device.addressString ?? ""
        let d = devices.first { Self.same($0.id, id) } ?? BTDevice(id: id, name: name, kind: "", levels: [], audio: true)
        if Prefs.shared.d.liveBluetooth, Prefs.shared.isOn(.bluetooth) { Power.shared.show(.gear(d, .gone)) }
        Task { await refresh() }
    }

    func refresh() async {
        guard let data = await report(), var r = Self.parse(data) else { return }
        if r.devices.contains(where: { $0.connected && $0.levels.isEmpty }) {
            let known = Self.levels(await batteries())
            for i in r.devices.indices where r.devices[i].connected && r.devices[i].levels.isEmpty {
                if let l = known[r.devices[i].name] { r.devices[i].levels = [("", l)] }
            }
        }
        let found = Self.sort(r.devices, paired: paired(), last: Prefs.shared.d.lastAudioDevice)
        if on != r.on { on = r.on }
        if devices != found { devices = found }
        // Known from now on, also after it is disconnected.
        if let h = headphones, h.connected { remember(h.id) }
        for d in devices where d.connected {
            guard let low = d.levels.map(\.1).min() else { continue }
            if low <= 15, !warned.contains(d.id) {
                warned.insert(d.id)
                if Prefs.shared.d.liveBluetooth { Power.shared.show(.gear(d, .weak)) }
            } else if low > 25 { warned.remove(d.id) }
        }
    }

    // MARK: Connecting

    /// What the Headphones button is about.
    var headphones: BTDevice? { Self.headphones(devices, last: Prefs.shared.d.lastAudioDevice) }

    func toggleHeadphones() async {
        guard await ready() else { return }
        if !on { await setPower(true) }
        guard on else { return }
        guard let d = headphones else { openSettings(); return }
        await toggle(d)
    }

    func toggle(_ d: BTDevice) async {
        guard !busy.contains(d.id) else { return }
        if d.connected {
            shut(d.id)
            if let i = devices.firstIndex(where: { $0.id == d.id }) { devices[i].connected = false; devices[i].levels = [] }
            try? await Task.sleep(for: pause)
            await refresh()
            return
        }
        busy.insert(d.id)
        failed = nil
        var ok = await open(d.id)
        if ok {
            // The report is a little behind.
            ok = false
            for _ in 0..<6 {
                await refresh()
                if devices.contains(where: { $0.id == d.id && $0.connected }) { ok = true; break }
                try? await Task.sleep(for: pause)
            }
        }
        busy.remove(d.id)
        if ok {
            if d.audio { remember(d.id); await listen(d.id) }
        } else {
            failed = d.id
            forgetting?.cancel()
            forgetting = Task { [weak self] in try? await Task.sleep(for: .seconds(6)); if !Task.isCancelled { self?.failed = nil } }
        }
    }

    func setPower(_ want: Bool) async {
        guard await ready() else { return }
        power(want)
        for _ in 0..<5 where on != want { try? await Task.sleep(for: pause); await refresh() }
        // There is no public way to do it, so a future macOS may refuse.
        if on != want { openSettings() }
    }
    var power: (Bool) -> Void = { on in
        guard let p = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "IOBluetoothPreferenceSetControllerPowerState") else { return }
        unsafeBitCast(p, to: (@convention(c) (Int32) -> Void).self)(on ? 1 : 0)
    }
    var pause = Duration.milliseconds(700)

    /// Asks for the permission first if needed, and then goes on by itself.
    private func ready() async -> Bool {
        if allowed { return true }
        if Demo.active { return false }
        enable()
        for _ in 0..<300 where CBCentralManager.authorization == .notDetermined { try? await Task.sleep(for: .milliseconds(200)) }
        guard CBCentralManager.authorization == .allowedAlways else { return false }
        begin()
        await refresh()
        return true
    }

    private func remember(_ id: String) { if !id.isEmpty, !Self.same(id, Prefs.shared.d.lastAudioDevice) { Prefs.shared.d.lastAudioDevice = id } }

    // MARK: Reading

    nonisolated static let audioMajor: UInt32 = 4
    /// macOS writes the same address with colons in one place and with hyphens in another.
    nonisolated static func same(_ a: String, _ b: String) -> Bool { plain(a) == plain(b) }
    nonisolated private static func plain(_ a: String) -> String { a.lowercased().filter(\.isHexDigit) }

    nonisolated static func headphones(_ all: [BTDevice], last: String) -> BTDevice? {
        let audio = all.filter(\.audio), known = audio.first { same($0.id, last) }
        if let c = audio.first(where: \.connected) { return known?.connected == true ? known : c }
        return known ?? audio.max { ($0.used ?? .distantPast) < ($1.used ?? .distantPast) }
    }

    nonisolated static func sort(_ all: [BTDevice], paired: [PairedDevice], last: String) -> [BTDevice] {
        let sound = ["headphone", "headset", "speaker", "handsfree", "audio"]
        let known: [BTDevice] = all.compactMap { d in
            let p = paired.first { same($0.id, d.id) }
            // Phones and computers connect to a Mac only by themselves.
            if !d.connected, let p, p.major == 1 || p.major == 2 { return nil }
            var d = d
            d.audio = sound.contains { d.kind.lowercased().contains($0) } || p?.major == audioMajor || d.name.lowercased().contains("airpods") || same(d.id, last)
            d.used = p?.used
            return d
        }
        func rank(_ d: BTDevice) -> Int { (d.connected ? 0 : 4) + (d.audio ? 0 : 2) + (same(d.id, last) ? 0 : 1) }
        return known.sorted { a, b in rank(a) != rank(b) ? rank(a) < rank(b) : a.used != b.used ? (a.used ?? .distantPast) > (b.used ?? .distantPast) : a.name < b.name }
    }

    /// By name, out of lines like " -Buds (id=4711)	30%; discharging present: true".
    nonisolated static func levels(_ text: String) -> [String: Int] {
        var out: [String: Int] = [:]
        for l in text.split(separator: "\n") where l.hasPrefix(" -") && !l.hasSuffix("present: false") {
            guard let id = l.range(of: " (id=", options: .backwards), let tab = l.range(of: "\t", range: id.upperBound..<l.endIndex),
                  let end = l.range(of: "%", range: tab.upperBound..<l.endIndex), let n = Int(l[tab.upperBound..<end.lowerBound]), (0...100).contains(n) else { continue }
            let name = String(l[l.index(l.startIndex, offsetBy: 2)..<id.lowerBound])
            // Two parts under one name: the weaker one decides how long the music plays.
            out[name] = min(n, out[name] ?? 100)
        }
        return out
    }

    nonisolated static func parse(_ data: Data) -> (on: Bool, devices: [BTDevice])? {
        guard let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let root = (j["SPBluetoothDataType"] as? [[String: Any]])?.first else { return nil }
        func list(_ key: String, _ connected: Bool) -> [BTDevice] {
            (root[key] as? [[String: Any]] ?? []).compactMap { entry in
                guard let (name, v) = entry.first, let p = v as? [String: Any] else { return nil }
                func lvl(_ k: String) -> Int? { (p[k] as? String).flatMap { Int($0.trimmingCharacters(in: CharacterSet(charactersIn: "% "))) } }
                let levels = !connected ? [] : [("", "device_batteryLevelMain"), ("L", "device_batteryLevelLeft"), ("R", "device_batteryLevelRight"), (BTDevice.box, "device_batteryLevelCase")]
                    .compactMap { l, k in lvl(k).map { (l, $0) } }
                return BTDevice(id: p["device_address"] as? String ?? name, name: name, kind: p["device_minorType"] as? String ?? "", levels: levels, connected: connected)
            }
        }
        let state = (root["controller_properties"] as? [String: Any])?["controller_state"] as? String
        return (state != "attrib_off", list("device_connected", true) + list("device_not_connected", false))
    }

    func loadDemo() {
        allowed = true
        devices = [BTDevice(id: "1", name: "AirPods Pro", kind: "Headphones", levels: [("L", 86), ("R", 84), (BTDevice.box, 60)], audio: true),
                   BTDevice(id: "2", name: "Magic Keyboard", kind: "Keyboard", levels: [("", 72)]),
                   BTDevice(id: "3", name: "MX Mouse", kind: "Mouse", levels: [("", 18)]),
                   BTDevice(id: "4", name: "Kitchen Speaker", kind: "Speaker", levels: [], connected: false, audio: true)]
    }

    /// One attempt to connect. macOS answers through a callback, or not at all when nothing is in range.
    private final class Connection: NSObject {
        private var answer: CheckedContinuation<Bool, Never>?

        static func open(_ id: String) async -> Bool {
            guard let d = IOBluetoothDevice(addressString: id) else { return false }
            if d.isConnected() { return true }
            let c = Connection()
            return await withCheckedContinuation { k in
                c.answer = k
                guard d.openConnection(c) == kIOReturnSuccess else { c.finish(false); return }
                Task { @MainActor in try? await Task.sleep(for: .seconds(15)); c.finish(d.isConnected()) }
            }
        }
        @objc func connectionComplete(_ d: IOBluetoothDevice, status: IOReturn) { finish(status == kIOReturnSuccess) }
        private func finish(_ ok: Bool) { answer?.resume(returning: ok); answer = nil }
    }
}

extension BluetoothService: CBCentralManagerDelegate {
    /// The user has answered the prompt.
    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        MainActor.assumeIsolated { if CBCentralManager.authorization == .allowedAlways { begin() } }
    }
}

extension AudioDevices {
    /// Sends the sound to a Bluetooth device that has just been connected. It takes a moment to appear.
    static func play(through address: String) async {
        for _ in 0..<12 {
            if let d = output(address) { if defaultDevice(input: false) != d { writeProp(AudioDeviceID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal, d) }; return }
            try? await Task.sleep(for: .milliseconds(500))
        }
    }

    private static func output(_ address: String) -> AudioDeviceID? {
        var a = addr(kAudioHardwarePropertyDevices), size = UInt32(0)
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(system, &a, 0, nil, &size) == noErr else { return nil }
        var all = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(system, &a, 0, nil, &size, &all) == noErr else { return nil }
        return all.first { d in
            var u = addr(kAudioDevicePropertyDeviceUID), s = addr(kAudioDevicePropertyStreams, kAudioDevicePropertyScopeOutput), name: Unmanaged<CFString>?, n = UInt32(MemoryLayout<CFString?>.size), streams = UInt32(0)
            guard AudioObjectGetPropertyData(d, &u, 0, nil, &n, &name) == noErr, let uid = name?.takeRetainedValue() as String?,
                  AudioObjectGetPropertyDataSize(d, &s, 0, nil, &streams) == noErr, streams > 0 else { return false }
            // Such as "AA-BB-CC-DD-EE-FF:output".
            return uid.count >= 17 && BluetoothService.same(String(uid.prefix(17)), address)
        }
    }
}
