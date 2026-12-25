import AppKit
import ApplicationServices
import Carbon.HIToolbox
import Combine
import SwiftUI

enum AX {
    static var trusted: Bool { AXIsProcessTrusted() }
    static func prompt() { _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary) }
    /// Asks for the permission. After an update macOS keeps showing the old one as given although it no longer counts,
    /// so Karb first takes its own entry off the list.
    static func ask() {
        guard !Demo.active, !trusted, let id = Bundle.main.bundleIdentifier else { return }
        Task { @MainActor in await Shell.run("/usr/bin/tccutil", ["reset", "Accessibility", id]); prompt() }
    }

    static func attr(_ e: AXUIElement, _ k: String) -> CFTypeRef? {
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(e, k as CFString, &v) == .success ? v : nil
    }
    static func string(_ e: AXUIElement, _ k: String) -> String? { attr(e, k) as? String }
    static func children(_ e: AXUIElement) -> [AXUIElement] { attr(e, kAXChildrenAttribute) as? [AXUIElement] ?? [] }
    static func element(_ e: AXUIElement, _ k: String) -> AXUIElement? {
        guard let v = attr(e, k), CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
        return (v as! AXUIElement)
    }
    static func frame(_ e: AXUIElement) -> CGRect? {
        guard let p = attr(e, kAXPositionAttribute), let s = attr(e, kAXSizeAttribute),
              CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID() else { return nil }
        var pt = CGPoint.zero, sz = CGSize.zero
        AXValueGetValue(p as! AXValue, .cgPoint, &pt)
        AXValueGetValue(s as! AXValue, .cgSize, &sz)
        return CGRect(origin: pt, size: sz)
    }
    static func setFrame(_ e: AXUIElement, _ r: CGRect) {
        var p = r.origin, s = r.size
        guard let pv = AXValueCreate(.cgPoint, &p), let sv = AXValueCreate(.cgSize, &s) else { return }
        // Size, position, size: windows clamp their size to the screen they are currently on.
        AXUIElementSetAttributeValue(e, kAXSizeAttribute as CFString, sv)
        AXUIElementSetAttributeValue(e, kAXPositionAttribute as CFString, pv)
        AXUIElementSetAttributeValue(e, kAXSizeAttribute as CFString, sv)
    }
}

/// Detects that a window (not text or a slider) is being dragged.
@MainActor final class SnapService {
    static let shared = SnapService()
    private var window: AXUIElement?
    private var origin: CGRect?
    private(set) var dragging = false
    private var generation = 0

    func mouseDown(at p: NSPoint) {
        end()
        guard Prefs.shared.d.snapOn, AX.trusted, let primary = NSScreen.screens.first else { return }
        let gen = generation, pt = CGPoint(x: p.x, y: primary.frame.maxY - p.y)
        // Accessibility calls can block on a busy app, so they stay off the main thread.
        DispatchQueue.global(qos: .userInitiated).async {
            let sys = AXUIElementCreateSystemWide()
            AXUIElementSetMessagingTimeout(sys, 0.5)
            var hit: AXUIElement?
            guard AXUIElementCopyElementAtPosition(sys, Float(pt.x), Float(pt.y), &hit) == .success, let e = hit else { return }
            let w = AX.string(e, kAXRoleAttribute) == kAXWindowRole ? e : AX.element(e, kAXWindowAttribute)
            guard let w, let f = AX.frame(w) else { return }
            DispatchQueue.main.async {
                guard self.generation == gen else { return }
                self.window = w
                self.origin = f
            }
        }
    }

    private var checking = false
    func mouseDragged() {
        guard !dragging, !checking, let w = window, let o = origin else { return }
        checking = true
        let gen = generation
        DispatchQueue.global(qos: .userInitiated).async {
            let f = AX.frame(w)
            DispatchQueue.main.async {
                self.checking = false
                guard self.generation == gen, let f else { return }
                // Moved but not resized means a title bar drag.
                if hypot(f.minX - o.minX, f.minY - o.minY) > 4, abs(f.width - o.width) < 2, abs(f.height - o.height) < 2 { self.dragging = true }
            }
        }
    }

    func drop(_ layout: SnapLayout, on screen: NSScreen) {
        guard let w = window, let primary = NSScreen.screens.first else { return }
        let v = screen.visibleFrame, u = layout.unit
        let r = CGRect(x: v.minX + u.minX * v.width, y: primary.frame.maxY - v.maxY + u.minY * v.height, width: u.width * v.width, height: u.height * v.height).integral
        // Let the app finish its own drag handling first.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { AX.setFrame(w, r) }
    }

    func end() { generation += 1; window = nil; origin = nil; dragging = false }
}

struct NotificationItem: Identifiable, Equatable { let id = UUID(); var bundle: String?; var app: String; var title: String; var body: String; var date = Date()
    var icon: NSImage? { bundle.flatMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }.map { NSWorkspace.shared.icon(forFile: $0.path) } }
}

/// macOS has no API for other apps' notifications, so this reads banners as they appear via Accessibility.
@MainActor final class NotificationsService: ObservableObject {
    static let shared = NotificationsService()
    @Published var items: [NotificationItem] = []
    @Published var unread = 0
    private var timer: Timer?
    private var bag: Set<AnyCancellable> = []
    private var visible: Set<String> = []
    private var busy = false
    private var centre: NSRunningApplication?

    func start() {
        guard !Demo.active else { return }
        look()
        Display.shared.$seen.dropFirst().receive(on: RunLoop.main).sink { [weak self] _ in MainActor.assumeIsolated { self?.look() } }.store(in: &bag)
    }
    /// A banner stays for about five seconds. While nobody can see the island, it is enough not to miss any.
    private func look() {
        timer?.invalidate()
        let soon = Display.shared.seen
        timer = Timer.scheduledTimer(withTimeInterval: soon ? 0.8 : 4, repeats: true) { [weak self] _ in Task { @MainActor in self?.poll() } }
        timer?.tolerance = soon ? 0.3 : 0.5
    }

    private func poll() {
        guard !busy, Display.shared.awake, Prefs.shared.isOn(.notifications), AX.trusted else { return }
        // Looking for it among all apps every time would cost more than reading the banners.
        if centre == nil || centre!.isTerminated { centre = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.notificationcenterui").first }
        guard let pid = centre?.processIdentifier else { return }
        busy = true
        DispatchQueue.global(qos: .utility).async {
            let found = Self.banners(pid)
            DispatchQueue.main.async { self.busy = false; self.handle(found) }
        }
    }

    private func handle(_ found: [(key: String, item: NotificationItem)]) {
        for f in found where !visible.contains(f.key) {
            items.insert(f.item, at: 0)
            unread += 1
            if Prefs.shared.d.liveNotifications {
                LiveCenter.shared.post(icon: "bell.fill", image: f.item.icon, text: "\(unread)", below: [f.item.title, f.item.body].filter { !$0.isEmpty }.joined(separator: ": "), seconds: Prefs.shared.d.notificationGlance)
            }
        }
        if items.count > 100 { items.removeLast(items.count - 100) }
        visible = Set(found.map(\.key))
    }

    nonisolated private static func banners(_ pid: pid_t) -> [(key: String, item: NotificationItem)] {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.5)
        var out: [(String, NotificationItem)] = []
        var queue = AX.attr(app, kAXWindowsAttribute) as? [AXUIElement] ?? [], seen = 0
        while !queue.isEmpty, seen < 400 {
            let e = queue.removeFirst()
            seen += 1
            let sub = AX.string(e, kAXSubroleAttribute) ?? ""
            guard sub == "AXNotificationCenterBanner" || sub == "AXNotificationCenterAlert" else { queue += AX.children(e); continue }
            var texts: [String: String] = [:], order: [String] = [], stack = [e]
            while let x = stack.popLast() {
                if AX.string(x, kAXRoleAttribute) == kAXStaticTextRole, let v = AX.string(x, kAXValueAttribute), !v.isEmpty {
                    if let id = AX.string(x, "AXIdentifier") { texts[id] = v }
                    order.append(v)
                }
                stack += AX.children(x).reversed()
            }
            let title = texts["title"] ?? order.first ?? "", body = texts["body"] ?? order.dropFirst().last ?? ""
            guard !title.isEmpty || !body.isEmpty else { continue }
            // e.g. "bundleIdentifier=com.apple.MobileSMS,threadIdentifier=…"
            let stackID = AX.string(e, "AXStackingIdentifier") ?? ""
            let bundle = stackID.components(separatedBy: "bundleIdentifier=").dropFirst().first?.components(separatedBy: ",").first
            let desc = AX.string(e, kAXDescriptionAttribute)?.components(separatedBy: ",").first ?? ""
            out.append(("\(stackID)|\(title)|\(body)", NotificationItem(bundle: bundle, app: desc, title: title, body: body)))
        }
        return out
    }

    func open(_ n: NotificationItem) {
        if let b = n.bundle, let u = NSWorkspace.shared.urlForApplication(withBundleIdentifier: b) { NSWorkspace.shared.openApplication(at: u, configuration: .init()) }
        items.removeAll { $0.id == n.id }
    }

    func loadDemo() {
        items = [NotificationItem(bundle: "com.apple.MobileSMS", app: "Messages", title: "Ada", body: "Lunch at 13:30?"),
                 NotificationItem(bundle: "com.apple.mail", app: "Mail", title: "Release checklist", body: "Everything is ready for Friday.", date: .now.addingTimeInterval(-1500))]
    }
}

// MARK: Global hot keys (Carbon; needs no permission)

@MainActor final class HotKeys {
    static let shared = HotKeys()
    private var refs: [EventHotKeyRef] = []
    private var installed = false
    var handler: ((HotKeyAction) -> Void)?

    func reload() {
        guard !Demo.active else { return }
        refs.forEach { UnregisterEventHotKey($0) }
        refs = []
        if !installed {
            installed = true
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetEventDispatcherTarget(), { _, e, _ in
                var id = EventHotKeyID()
                GetEventParameter(e, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
                let i = Int(id.id)
                Task { @MainActor in if HotKeyAction.allCases.indices.contains(i) { HotKeys.shared.handler?(HotKeyAction.allCases[i]) } }
                return noErr
            }, 1, &spec, nil, nil)
        }
        for (i, a) in HotKeyAction.allCases.enumerated() {
            guard let k = Prefs.shared.d.hotkeys[a.rawValue] else { continue }
            var ref: EventHotKeyRef?
            if RegisterEventHotKey(k.keyCode, k.modifiers, EventHotKeyID(signature: 0x4B415242, id: UInt32(i)), GetEventDispatcherTarget(), 0, &ref) == noErr, let ref { refs.append(ref) }
        }
    }
    /// Hiding the island is the one shortcut that works from the start: ⌃⌥H.
    static func offerHideKey(_ d: inout PrefsData) {
        guard !d.hideKeyOffered else { return }
        d.hideKeyOffered = true
        let k = KeyCombo(keyCode: UInt32(kVK_ANSI_H), modifiers: UInt32(controlKey | optionKey), label: "⌃⌥H")
        if d.hotkeys[HotKeyAction.hide.rawValue] == nil, !d.hotkeys.values.contains(where: { $0.keyCode == k.keyCode && $0.modifiers == k.modifiers }) { d.hotkeys[HotKeyAction.hide.rawValue] = k }
    }
    func suspend() { refs.forEach { UnregisterEventHotKey($0) }; refs = [] }

    static func combo(from e: NSEvent) -> KeyCombo? {
        let f = e.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard !f.isDisjoint(with: [.command, .control, .option]) else { return nil }
        var m = 0, s = ""
        if f.contains(.control) { m |= controlKey; s += "⌃" }
        if f.contains(.option) { m |= optionKey; s += "⌥" }
        if f.contains(.shift) { m |= shiftKey; s += "⇧" }
        if f.contains(.command) { m |= cmdKey; s += "⌘" }
        let special: [Int: String] = [kVK_Space: "␣", kVK_Return: "↩", kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓", kVK_Tab: "⇥", kVK_Delete: "⌫"]
        s += special[Int(e.keyCode)] ?? (e.charactersIgnoringModifiers ?? "").uppercased()
        return KeyCombo(keyCode: UInt32(e.keyCode), modifiers: UInt32(m), label: s)
    }
}
