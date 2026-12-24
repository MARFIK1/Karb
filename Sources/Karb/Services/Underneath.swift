import AppKit

/// Finds out whether a window lies where a large closed island would cover it, such as the tabs of a browser.
/// Only the places of windows are read, never their titles or contents, so no permission is needed.
@MainActor enum Underneath {
    /// Frames of the ordinary windows on the screens, from the top left corner of the first screen. Replaced in tests.
    static var windows: () -> [CGRect] = {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return list.compactMap { w in
            guard w[kCGWindowLayer as String] as? Int == 0, (w[kCGWindowAlpha as String] as? Double ?? 1) > 0.05, let b = w[kCGWindowBounds as String] else { return nil }
            return CGRect(dictionaryRepresentation: b as! CFDictionary)
        }
    }

    /// Tiny windows and ones that only touch the edge do not count.
    static func taken(_ area: CGRect, by windows: [CGRect]) -> Bool {
        windows.contains { w in
            let i = w.intersection(area)
            return w.width >= 100 && w.height >= 60 && !i.isNull && i.width >= 6 && i.height >= 4
        }
    }
}
