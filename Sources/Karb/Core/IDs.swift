import SwiftUI

/// Localized string lookup. Keys are the English text; translations live in Resources/<lang>.lproj.
func tr(_ key: String) -> String { NSLocalizedString(key, comment: "") }
func tr(_ key: String, _ args: CVarArg...) -> String { String(format: NSLocalizedString(key, comment: ""), arguments: args) }

/// Locale that matches the app's chosen language, not necessarily the system one.
let appLocale = Locale(identifier: Bundle.main.preferredLocalizations.first ?? "en")

enum ModuleID: String, Codable, CaseIterable, Identifiable {
    case dashboard, media, bluetooth, calendar, todo, notes, pomodoro, dayProgress, screenTime, health
    case weather, notifications, aiCoding, codeHosting, translation, shelf, system

    var id: String { rawValue }

    var title: String {
        switch self {
        case .dashboard: tr("Dashboard")
        case .media: tr("Media")
        case .calendar: tr("Calendar")
        case .todo: tr("Tasks")
        case .notes: tr("Notes")
        case .pomodoro: tr("Pomodoro")
        case .dayProgress: tr("Day Progress")
        case .screenTime: tr("Screen Time")
        case .health: tr("Health")
        case .weather: tr("Weather")
        case .notifications: tr("Notifications")
        case .aiCoding: "Claude Code"
        case .codeHosting: tr("Code Reviews")
        case .translation: tr("Translation")
        case .shelf: tr("Shelf")
        case .bluetooth: tr("Bluetooth")
        case .system: tr("System Monitor")
        }
    }

    var icon: String {
        switch self {
        case .dashboard: "square.grid.2x2.fill"
        case .media: "music.note"
        case .calendar: "calendar"
        case .todo: "checklist"
        case .notes: "note.text"
        case .pomodoro: "timer"
        case .dayProgress: "sun.horizon.fill"
        case .screenTime: "hourglass"
        case .health: "heart.fill"
        case .weather: "cloud.sun.fill"
        case .notifications: "bell.fill"
        case .aiCoding: "terminal.fill"
        case .codeHosting: "arrow.triangle.pull"
        case .translation: "character.bubble.fill"
        case .shelf: "tray.full.fill"
        case .bluetooth: "headphones"
        case .system: "cpu"
        }
    }

    /// Shown only with the programming tools turned on.
    var forDevelopers: Bool { self == .aiCoding || self == .codeHosting }

    /// Height of the module's content area inside the expanded notch.
    var contentHeight: CGFloat {
        switch self {
        case .dashboard, .media, .pomodoro, .dayProgress, .shelf, .bluetooth, .system: 150
        case .health, .weather: 176
        case .calendar, .todo, .notes, .screenTime, .notifications, .aiCoding, .codeHosting, .translation: 236
        }
    }
}

enum WidgetID: String, Codable, CaseIterable, Identifiable {
    case media, weather, events, tasks, note, launcher, toggles, shortcuts, dayProgress
    case screenTime, pomodoro, system, health, quote, mirror, empty

    var id: String { rawValue }

    var title: String {
        switch self {
        case .media: tr("Media")
        case .weather: tr("Weather")
        case .events: tr("Events")
        case .tasks: tr("Tasks")
        case .note: tr("Quick note")
        case .launcher: tr("Apps")
        case .toggles: tr("Quick actions")
        case .shortcuts: tr("Shortcuts")
        case .dayProgress: tr("Day Progress")
        case .screenTime: tr("Screen Time")
        case .pomodoro: tr("Pomodoro")
        case .system: tr("System Monitor")
        case .health: tr("Health")
        case .quote: tr("Quote")
        case .mirror: tr("Mirror")
        case .empty: tr("Empty")
        }
    }

    var icon: String {
        switch self {
        case .media: "music.note"
        case .weather: "cloud.sun.fill"
        case .events: "calendar"
        case .tasks: "checklist"
        case .note: "square.and.pencil"
        case .launcher: "square.grid.3x3.fill"
        case .toggles: "switch.2"
        case .shortcuts: "square.stack.3d.up.fill"
        case .dayProgress: "sun.horizon.fill"
        case .screenTime: "hourglass"
        case .pomodoro: "timer"
        case .system: "cpu"
        case .health: "heart.fill"
        case .quote: "quote.opening"
        case .mirror: "web.camera"
        case .empty: "square.dashed"
        }
    }

    /// Its contents can be changed while customizing.
    var editsInside: Bool { self == .launcher || self == .toggles }

    /// Module opened when the widget header is clicked.
    var module: ModuleID? {
        switch self {
        case .media: .media
        case .weather: .weather
        case .events: .calendar
        case .tasks: .todo
        case .note: .notes
        case .dayProgress: .dayProgress
        case .screenTime: .screenTime
        case .pomodoro: .pomodoro
        case .system: .system
        case .health: .health
        default: nil
        }
    }
}

enum SnapLayout: String, Codable, CaseIterable, Identifiable {
    case maximize, leftHalf, rightHalf, topHalf, bottomHalf
    case leftThird, centerThird, rightThird, leftTwoThirds, rightTwoThirds
    case topLeft, topRight, bottomLeft, bottomRight, center

    var id: String { rawValue }

    /// Unit rectangle with a top-left origin.
    var unit: CGRect {
        let t = 1.0 / 3.0
        return switch self {
        case .maximize: CGRect(x: 0, y: 0, width: 1, height: 1)
        case .leftHalf: CGRect(x: 0, y: 0, width: 0.5, height: 1)
        case .rightHalf: CGRect(x: 0.5, y: 0, width: 0.5, height: 1)
        case .topHalf: CGRect(x: 0, y: 0, width: 1, height: 0.5)
        case .bottomHalf: CGRect(x: 0, y: 0.5, width: 1, height: 0.5)
        case .leftThird: CGRect(x: 0, y: 0, width: t, height: 1)
        case .centerThird: CGRect(x: t, y: 0, width: t, height: 1)
        case .rightThird: CGRect(x: 2 * t, y: 0, width: t, height: 1)
        case .leftTwoThirds: CGRect(x: 0, y: 0, width: 2 * t, height: 1)
        case .rightTwoThirds: CGRect(x: t, y: 0, width: 2 * t, height: 1)
        case .topLeft: CGRect(x: 0, y: 0, width: 0.5, height: 0.5)
        case .topRight: CGRect(x: 0.5, y: 0, width: 0.5, height: 0.5)
        case .bottomLeft: CGRect(x: 0, y: 0.5, width: 0.5, height: 0.5)
        case .bottomRight: CGRect(x: 0.5, y: 0.5, width: 0.5, height: 0.5)
        case .center: CGRect(x: 0.15, y: 0.1, width: 0.7, height: 0.8)
        }
    }

    var title: String {
        switch self {
        case .maximize: tr("Maximize")
        case .leftHalf: tr("Left half")
        case .rightHalf: tr("Right half")
        case .topHalf: tr("Top half")
        case .bottomHalf: tr("Bottom half")
        case .leftThird: tr("Left third")
        case .centerThird: tr("Center third")
        case .rightThird: tr("Right third")
        case .leftTwoThirds: tr("Left two thirds")
        case .rightTwoThirds: tr("Right two thirds")
        case .topLeft: tr("Top left")
        case .topRight: tr("Top right")
        case .bottomLeft: tr("Bottom left")
        case .bottomRight: tr("Bottom right")
        case .center: tr("Center")
        }
    }
}

enum DropAction: String, Codable, CaseIterable, Identifiable {
    case shelf, airdrop, zip, unzip, convert, open, icloud, copyTo, moveTo, trash

    var id: String { rawValue }

    var title: String {
        switch self {
        case .shelf: tr("Shelf")
        case .airdrop: "AirDrop"
        case .zip: tr("Zip")
        case .unzip: tr("Unzip")
        case .convert: tr("Convert image")
        case .open: tr("Open")
        case .icloud: "iCloud Drive"
        case .copyTo: tr("Copy to…")
        case .moveTo: tr("Move to…")
        case .trash: tr("Trash")
        }
    }

    var icon: String {
        switch self {
        case .shelf: "tray.and.arrow.down.fill"
        case .airdrop: "dot.radiowaves.left.and.right"
        case .zip: "doc.zipper"
        case .unzip: "archivebox"
        case .convert: "photo.badge.arrow.down"
        case .open: "arrow.up.forward.app"
        case .icloud: "icloud.and.arrow.up"
        case .copyTo: "doc.on.doc"
        case .moveTo: "folder"
        case .trash: "trash"
        }
    }
}

enum HotKeyAction: String, CaseIterable, Identifiable {
    case toggle, hide, snooze, next, previous, quickNote, playPause, pomodoro, scanColor

    var id: String { rawValue }

    var title: String {
        switch self {
        case .toggle: tr("Open or close the notch")
        case .hide: tr("Hide or show the island")
        case .snooze: tr("Snooze the notch")
        case .next: tr("Next module")
        case .previous: tr("Previous module")
        case .quickNote: tr("New note")
        case .playPause: tr("Play or pause")
        case .pomodoro: tr("Start or pause Pomodoro")
        case .scanColor: tr("Scan a color")
        }
    }
}
