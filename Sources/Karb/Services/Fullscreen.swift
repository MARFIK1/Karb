import AppKit
import IOKit.pwr_mgt

/// Tells whether a screen shows a full-screen app and whether that app plays a video. An app playing video keeps
/// the display awake, which one that only plays music does not. Nothing on the screen is read, only window sizes.
@MainActor enum Fullscreen {
    struct State: Equatable {
        /// Changes when another full-screen app takes over the screen.
        var key: String
        var video: Bool
    }
    /// Replaced in tests.
    static var probe: (NSScreen) -> State? = state

    static func state(_ screen: NSScreen) -> State? {
        let space = fullscreenSpace(screen), windows = windows(on: screen)
        let pids: Set<pid_t>
        if space != nil { pids = Set(windows.map(\.pid)) } else {
            // Some players cover the screen with an ordinary window instead of using a space of their own.
            pids = Set(windows.filter { $0.frame.width >= screen.frame.width && $0.frame.height >= screen.frame.height }.map(\.pid))
            if pids.isEmpty { return nil }
        }
        return State(key: space.map { "space \($0)" } ?? "window \(pids.sorted())", video: keepsDisplayAwake(pids, assertions()))
    }

    // MARK: Spaces

    private static let skyLight = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)
    private static func fullscreenSpace(_ screen: NSScreen) -> Int? {
        typealias Connection = @convention(c) () -> Int32
        typealias Spaces = @convention(c) (Int32) -> Unmanaged<CFArray>?
        guard let skyLight, let c = dlsym(skyLight, "SLSMainConnectionID"), let s = dlsym(skyLight, "SLSCopyManagedDisplaySpaces"),
              let all = unsafeBitCast(s, to: Spaces.self)(unsafeBitCast(c, to: Connection.self)())?.takeRetainedValue() as? [[String: Any]] else { return nil }
        let id = (CGDisplayCreateUUIDFromDisplayID(screen.displayID)?.takeRetainedValue()).map { CFUUIDCreateString(nil, $0) as String }
        // With one space across all displays, the only entry is called "Main".
        guard let d = all.first(where: { $0["Display Identifier"] as? String == id }) ?? all.first(where: { $0["Display Identifier"] as? String == "Main" }),
              let now = d["Current Space"] as? [String: Any], now["type"] as? Int == 4 else { return nil }
        return now["ManagedSpaceID"] as? Int ?? now["id64"] as? Int ?? 0
    }

    // MARK: Windows

    private static func windows(on screen: NSScreen) -> [(pid: pid_t, frame: CGRect)] {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return [] }
        let bounds = CGDisplayBounds(screen.displayID)
        return list.compactMap { w in
            guard w[kCGWindowLayer as String] as? Int == 0, let pid = w[kCGWindowOwnerPID as String] as? pid_t, pid != getpid(),
                  let d = w[kCGWindowBounds as String] as? NSDictionary, let r = CGRect(dictionaryRepresentation: d), r.intersects(bounds) else { return nil }
            return (pid, r)
        }
    }

    // MARK: Video

    struct Holder { var pid: pid_t; var behalf: pid_t?; var type: String }

    private static func assertions() -> [Holder] {
        var u: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&u) == kIOReturnSuccess, let all = u?.takeRetainedValue() as? [NSNumber: [[String: Any]]] else { return [] }
        return all.flatMap { pid, list in list.map { Holder(pid: pid.int32Value, behalf: ($0["AssertionOnBehalfOfPID"] as? NSNumber)?.int32Value, type: $0["AssertType"] as? String ?? "") } }
    }

    static func keepsDisplayAwake(_ apps: Set<pid_t>, _ holders: [Holder], path: (pid_t) -> String = path) -> Bool {
        let awake = holders.filter { ["PreventUserIdleDisplaySleep", "NoDisplaySleepAssertion"].contains($0.type) }
        guard !awake.isEmpty else { return false }
        if awake.contains(where: { apps.contains($0.pid) || $0.behalf.map(apps.contains) == true }) { return true }
        // The player may be a helper: inside the app's own bundle, or WebKit's for Safari.
        let bundles = apps.compactMap { p in path(p).range(of: ".app/").map { path(p)[..<$0.upperBound] } }
        return awake.contains { h in
            let p = path(h.pid)
            return bundles.contains { p.hasPrefix($0) || ($0.hasSuffix("/Safari.app/") && p.contains("/WebKit.framework/")) }
        }
    }
    nonisolated static func path(_ pid: pid_t) -> String {
        var b = [CChar](repeating: 0, count: 4096)
        return proc_pidpath(pid, &b, 4096) > 0 ? String(cString: b) : ""
    }
}
