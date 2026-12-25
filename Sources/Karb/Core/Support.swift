import AppKit
import Security
import SwiftUI

/// JSON files in ~/Library/Application Support/Karb.
enum Store {
    static let dir: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        // Tests point this at a temporary folder.
        let url = ProcessInfo.processInfo.environment["KARB_DATA_DIR"].map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? base.appendingPathComponent("Karb", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    static func load<T: Decodable>(_ name: String, as type: T.Type = T.self) -> T? {
        guard !Demo.active, let raw = try? Data(contentsOf: dir.appendingPathComponent(name)) else { return nil }
        return try? JSONDecoder().decode(T.self, from: raw)
    }

    static func save<T: Encodable>(_ value: T, _ name: String) {
        guard !Demo.active, let raw = try? JSONEncoder().encode(value) else { return }
        try? raw.write(to: dir.appendingPathComponent(name), options: .atomic)
    }
}

enum Shell {
    struct Result { var status: Int32; var out: String; var err: String; var ok: Bool { status == 0 } }

    /// Runs a tool off the main thread. Arguments are passed as an array, never through a shell.
    @discardableResult
    static func run(_ tool: String, _ args: [String], cwd: URL? = nil) async -> Result {
        await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: tool)
                p.arguments = args
                if let cwd { p.currentDirectoryURL = cwd }
                let out = Pipe(), err = Pipe()
                p.standardOutput = out
                p.standardError = err
                p.standardInput = FileHandle.nullDevice
                do { try p.run() } catch {
                    cont.resume(returning: Result(status: -1, out: "", err: error.localizedDescription))
                    return
                }
                var errData = Data()
                let group = DispatchGroup()
                DispatchQueue.global().async(group: group) { errData = err.fileHandleForReading.readDataToEndOfFile() }
                let outData = out.fileHandleForReading.readDataToEndOfFile()
                group.wait()
                p.waitUntilExit()
                cont.resume(returning: Result(status: p.terminationStatus,
                                              out: String(decoding: outData, as: UTF8.self),
                                              err: String(decoding: errData, as: UTF8.self)))
            }
        }
    }

    static func appleScript(_ source: String) async -> Result {
        await run("/usr/bin/osascript", ["-e", source])
    }
}

enum Keychain {
    private static let service = "app.karb.Karb"

    static func get(_ account: String) -> String? {
        let q: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: service,
                                  kSecAttrAccount: account, kSecReturnData: true]
        var item: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &item) == errSecSuccess, let d = item as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }

    static func set(_ value: String, _ account: String) {
        let q: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: account]
        SecItemDelete(q as CFDictionary)
        guard !value.isEmpty else { return }
        var add = q
        add[kSecValueData] = Data(value.utf8)
        SecItemAdd(add as CFDictionary, nil)
    }
}

extension Color {
    init(hex: String) {
        let v = UInt64(hex.trimmingCharacters(in: CharacterSet(charactersIn: "#")), radix: 16) ?? 0xFF8A4C
        self.init(.sRGB, red: Double((v >> 16) & 255) / 255, green: Double((v >> 8) & 255) / 255, blue: Double(v & 255) / 255)
    }

    /// Lightened as little as needed to be readable on black and under black symbols, which is where the accent goes.
    var readableOnBlack: Color {
        guard let c = NSColor(self).usingColorSpace(.sRGB) else { return self }
        func light(_ v: CGFloat) -> CGFloat { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        for step in 0...20 {
            let k = CGFloat(step) / 20, p = [c.redComponent, c.greenComponent, c.blueComponent].map { $0 + (1 - $0) * k }
            if 0.2126 * light(p[0]) + 0.7152 * light(p[1]) + 0.0722 * light(p[2]) >= 0.18 { return Color(.sRGB, red: p[0], green: p[1], blue: p[2]) }
        }
        return .white
    }

    var hexString: String {
        guard let c = NSColor(self).usingColorSpace(.sRGB) else { return "#FF8A4C" }
        return String(format: "#%02X%02X%02X", Int(round(c.redComponent * 255)), Int(round(c.greenComponent * 255)), Int(round(c.blueComponent * 255)))
    }
}

extension Date {
    var isToday: Bool { Calendar.current.isDateInToday(self) }
    var startOfDay: Date { Calendar.current.startOfDay(for: self) }
    var dayKey: String {
        let c = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: self)
        return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }
    var clock: String { formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(appLocale)) }
    func day(_ style: Date.FormatStyle) -> String { formatted(style.locale(appLocale)) }
}

func durationText(_ seconds: Double) -> String {
    let m = Int(seconds / 60)
    if m < 1 { return "\(Int(seconds)) s" }
    return m < 60 ? "\(m) min" : "\(m / 60) h \(m % 60) min"
}

func mmss(_ seconds: Double) -> String {
    let s = max(0, Int(seconds.rounded()))
    func two(_ n: Int) -> String { n < 10 ? "0\(n)" : "\(n)" }
    return s >= 3600 ? "\(s / 3600):\(two(s / 60 % 60)):\(two(s % 60))" : "\(s / 60):\(two(s % 60))"
}

extension NSScreen {
    var displayID: CGDirectDisplayID { deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID ?? 0 }
    var isBuiltin: Bool { CGDisplayIsBuiltin(displayID) != 0 }
}

@MainActor func openPrivacyPane(_ anchor: String) {
    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") { NSWorkspace.shared.open(url) }
}

/// After a permission question macOS hands the screen back to the app that was in front before, which buries the Karb
/// window the question came from. This puts that window on top again.
@MainActor enum AfterAsking {
    /// The Karb window the user is working in, if any.
    static var window: NSWindow? { NSApp.keyWindow.flatMap { $0.styleMask.contains(.titled) ? $0 : nil } }

    static func run<T: Sendable>(_ ask: () async -> T) async -> T { await run(window, ask) }
    static func run<T: Sendable>(_ w: NSWindow?, _ ask: () async -> T) async -> T {
        let start = Date.now
        let answer = await ask()
        // A reply this quick means that macOS had nothing to ask.
        if let w, Date.now.timeIntervalSince(start) > 0.5 { Task { await bringBack(w) } }
        return answer
    }

    static func bringBack(_ w: NSWindow) async {
        guard w.isVisible, w.level == .normal else { return }
        // The other app may come forward a moment later, so stay above it until that has passed.
        w.level = .floating
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
        try? await Task.sleep(for: .seconds(1))
        w.level = .normal
        if w.isVisible { w.orderFrontRegardless() }
    }
}
