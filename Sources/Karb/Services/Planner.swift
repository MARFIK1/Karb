import AppKit
import EventKit
import SwiftUI

struct EventItem: Identifiable, Equatable {
    var id: String
    var title: String
    var start: Date
    var end: Date
    var allDay: Bool
    var color: Color
    var calendar: String
    var location: String
    var notes: String
    var url: URL?
}

/// Calendar events and reminders. Access is requested only from a button the user presses.
@MainActor final class CalendarService: ObservableObject {
    static let shared = CalendarService()
    let store = EKEventStore()
    @Published var events: [EventItem] = []
    @Published var access = false
    @Published var remindersAccess = false
    @Published var denied = false
    @Published var month: Date = .now { didSet { reload() } }
    private var timer: Timer?

    func start() {
        guard !Demo.active else { return }
        updateAccess()
        NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.reload(); TodoStore.shared.sync() }
        }
        timer = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { [weak self] _ in Task { @MainActor in self?.reload() } }
        reload()
    }

    private func updateAccess() {
        let s = EKEventStore.authorizationStatus(for: .event)
        access = s == .fullAccess
        denied = s == .denied || s == .restricted
        remindersAccess = EKEventStore.authorizationStatus(for: .reminder) == .fullAccess
    }

    func requestEvents() {
        if denied { openPrivacyPane("Privacy_Calendars"); return }
        Task { await AfterAsking.run { _ = try? await store.requestFullAccessToEvents() }; updateAccess(); reload() }
    }

    func requestReminders() async -> Bool {
        if EKEventStore.authorizationStatus(for: .reminder) == .denied { openPrivacyPane("Privacy_Reminders"); return false }
        await AfterAsking.run { _ = try? await store.requestFullAccessToReminders() }
        updateAccess()
        return remindersAccess
    }

    func reload() {
        guard access, !Demo.active else { return }
        let cal = Calendar.current
        let monthStart = cal.dateInterval(of: .month, for: month)?.start ?? month
        let from = min(cal.date(byAdding: .day, value: -7, to: monthStart)!, Date.now.startOfDay)
        let to = max(cal.date(byAdding: .day, value: 45, to: monthStart)!, cal.date(byAdding: .day, value: 14, to: .now)!)
        let found = store.events(matching: store.predicateForEvents(withStart: from, end: to, calendars: nil))
        events = found.map { e in
            EventItem(id: (e.eventIdentifier ?? UUID().uuidString) + "\(e.startDate.timeIntervalSince1970)", title: e.title ?? "",
                      start: e.startDate, end: e.endDate, allDay: e.isAllDay, color: Color(nsColor: e.calendar.color),
                      calendar: e.calendar.title, location: e.location ?? "", notes: e.notes ?? "", url: Self.meetingURL(e))
        }.sorted { $0.start < $1.start }
    }

    func events(on day: Date) -> [EventItem] {
        let start = day.startOfDay, end = Calendar.current.date(byAdding: .day, value: 1, to: start)!
        return events.filter { $0.start < end && ($0.end > start || $0.start >= start) }
    }

    var upcoming: [EventItem] { events.filter { !$0.allDay && $0.end > .now } }
    var next: EventItem? { events.first { !$0.allDay && $0.start > .now } }

    /// Finds a video call link so the event can be joined with one click.
    private static func meetingURL(_ e: EKEvent) -> URL? {
        let hosts = ["zoom.us", "meet.google.com", "teams.microsoft.com", "teams.live.com", "webex.com", "whereby.com"]
        func isCall(_ u: URL) -> Bool {
            guard u.scheme == "https", let h = u.host?.lowercased() else { return false }
            return hosts.contains { h == $0 || h.hasSuffix("." + $0) }
        }
        if let u = e.url, isCall(u) { return u }
        let text = [e.location, e.notes].compactMap { $0 }.joined(separator: " ")
        guard let det = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return nil }
        return det.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap(\.url).first(where: isCall)
    }

    func loadDemo() {
        access = true
        let c = Calendar.current, base = c.date(bySettingHour: 9, minute: 30, second: 0, of: .now)!
        func e(_ t: String, _ off: Double, _ len: Double, _ hex: String, _ loc: String = "") -> EventItem {
            let s = base.addingTimeInterval(off * 3600)
            return EventItem(id: t, title: t, start: s, end: s.addingTimeInterval(len * 3600), allDay: false, color: Color(hex: hex), calendar: "Demo", location: loc, notes: "")
        }
        events = [e("Team standup", 0, 0.5, "#4C9BFF"), e("Design review", 2, 1, "#FF8A4C", "Room 4"), e("Lunch with Ada", 4, 1, "#4CD08A"),
                  e("Ship release", 7, 1, "#C77DFF"), e("Gym", 10, 1, "#FF5C7A")]
    }
}

struct TodoItem: Codable, Identifiable, Equatable {
    var id = UUID()
    var title: String
    var done = false
    var created = Date()
    var due: Date?
    var notes = ""
    var deletedAt: Date?
    var reminderID: String?
}

/// Tasks live in Karb's own file. With sync on they are mirrored to the default Reminders list.
@MainActor final class TodoStore: ObservableObject {
    static let shared = TodoStore()
    @Published var items: [TodoItem] = []
    private var store: EKEventStore { CalendarService.shared.store }
    private var syncing = false, syncAgain = false

    var active: [TodoItem] {
        items.filter { $0.deletedAt == nil }.sorted {
            if $0.done != $1.done { return !$0.done }
            return ($0.due ?? .distantFuture, $0.created) < ($1.due ?? .distantFuture, $1.created)
        }
    }
    var open: [TodoItem] { active.filter { !$0.done } }
    var trash: [TodoItem] { items.filter { $0.deletedAt != nil }.sorted { $0.deletedAt! > $1.deletedAt! } }

    func start() {
        items = Store.load("tasks.json") ?? []
        purge()
        sync()
    }

    private func purge() {
        let limit = Date.now.addingTimeInterval(-Double(Prefs.shared.d.trashDays) * 86400)
        items.removeAll { ($0.deletedAt ?? .distantFuture) < limit }
        save()
    }

    private func save() { Store.save(items, "tasks.json") }
    private var syncOn: Bool { Prefs.shared.d.syncReminders && CalendarService.shared.remindersAccess && !Demo.active }

    func add(_ title: String, due: Date? = nil) {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        var item = TodoItem(title: t, due: due)
        if syncOn { item.reminderID = createReminder(item) }
        items.append(item)
        save()
    }

    func update(_ item: TodoItem) {
        guard let i = items.firstIndex(where: { $0.id == item.id }), items[i] != item else { return }
        items[i] = item
        save()
        guard syncOn, let r = reminder(item) else { return }
        r.title = item.title
        r.notes = item.notes.isEmpty ? nil : item.notes
        r.isCompleted = item.done
        r.dueDateComponents = item.due.map { Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: $0) }
        try? store.save(r, commit: true)
    }

    func toggle(_ item: TodoItem) { var c = item; c.done.toggle(); update(c) }

    func remove(_ item: TodoItem) {
        guard let i = items.firstIndex(where: { $0.id == item.id }) else { return }
        items[i].deletedAt = .now
        if syncOn, let r = reminder(item) { try? store.remove(r, commit: true) }
        items[i].reminderID = nil
        save()
    }

    func restore(_ item: TodoItem) {
        guard let i = items.firstIndex(where: { $0.id == item.id }) else { return }
        items[i].deletedAt = nil
        if syncOn { items[i].reminderID = createReminder(items[i]) }
        save()
    }

    func emptyTrash() { items.removeAll { $0.deletedAt != nil }; save() }

    private func reminder(_ item: TodoItem) -> EKReminder? {
        item.reminderID.flatMap { store.calendarItem(withIdentifier: $0) as? EKReminder }
    }

    private func createReminder(_ item: TodoItem) -> String? {
        guard let list = store.defaultCalendarForNewReminders() else { return nil }
        let r = EKReminder(eventStore: store)
        r.calendar = list
        r.title = item.title
        r.isCompleted = item.done
        r.notes = item.notes.isEmpty ? nil : item.notes
        r.dueDateComponents = item.due.map { Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: $0) }
        do { try store.save(r, commit: true); return r.calendarItemIdentifier } catch { return nil }
    }

    func enableSync() {
        Task {
            guard await CalendarService.shared.requestReminders() else { Prefs.shared.d.syncReminders = false; return }
            Prefs.shared.d.syncReminders = true
            sync()
        }
    }

    func sync() {
        guard syncOn else { return }
        if syncing { syncAgain = true; return }
        syncing = true
        struct Remote: Sendable { let id: String, title: String, due: Date?, notes: String }
        let pred = store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: nil)
        store.fetchReminders(matching: pred) { found in
            let open = found.map { $0.map { r in
                Remote(id: r.calendarItemIdentifier, title: r.title ?? "",
                       due: r.dueDateComponents.flatMap { Calendar.current.date(from: $0) }, notes: r.notes ?? "")
            } }
            Task { @MainActor in
                defer {
                    self.syncing = false
                    if self.syncAgain { self.syncAgain = false; self.sync() }
                }
                // nil means the fetch failed; treating it as "no reminders" would tick everything off.
                guard let open else { return }
                let byID = Dictionary(open.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
                var next = self.items
                for i in next.indices where next[i].deletedAt == nil {
                    if let rid = next[i].reminderID {
                        if let r = byID[rid] {
                            next[i].title = r.title; next[i].due = r.due; next[i].notes = r.notes; next[i].done = false
                        } else if !next[i].done {
                            if self.reminder(next[i]) != nil { next[i].done = true } else { next[i].deletedAt = .now; next[i].reminderID = nil }
                        }
                    } else if !next[i].done {
                        next[i].reminderID = self.createReminder(next[i])
                    }
                }
                let known = Set(next.compactMap(\.reminderID))
                for r in open where !known.contains(r.id) {
                    next.append(TodoItem(title: r.title, due: r.due, notes: r.notes, reminderID: r.id))
                }
                if next != self.items { self.items = next; self.save() }
            }
        }
    }

    func loadDemo() {
        items = [TodoItem(title: "Review pull request"), TodoItem(title: "Send invoice", due: .now.addingTimeInterval(7200)),
                 TodoItem(title: "Book train tickets"), TodoItem(title: "Water the plants", done: true)]
    }
}

struct Note: Codable, Identifiable, Equatable {
    var id = UUID()
    var text = ""
    var modified = Date()
    var title: String {
        let first = text.split(separator: "\n").first.map(String.init) ?? ""
        return first.isEmpty ? tr("New note") : first
    }
}

@MainActor final class NotesStore: ObservableObject {
    static let shared = NotesStore()
    @Published var notes: [Note] = []
    @Published var selected: UUID?
    private var saveTask: Task<Void, Never>?

    func start() { notes = Store.load("notes.json") ?? []; selected = notes.first?.id }

    var current: Binding<String> {
        Binding(get: { self.notes.first { $0.id == self.selected }?.text ?? "" },
                set: { new in
                    if let i = self.notes.firstIndex(where: { $0.id == self.selected }) {
                        guard self.notes[i].text != new else { return }
                        self.notes[i].text = new
                        self.notes[i].modified = .now
                    } else {
                        let n = Note(text: new)
                        self.notes.insert(n, at: 0)
                        self.selected = n.id
                    }
                    self.scheduleSave()
                })
    }

    func create() {
        if let empty = notes.first(where: { $0.text.isEmpty }) { selected = empty.id; return }
        let n = Note()
        notes.insert(n, at: 0)
        selected = n.id
    }

    func delete(_ n: Note) {
        notes.removeAll { $0.id == n.id }
        if selected == n.id { selected = notes.first?.id }
        saveNow()
    }

    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { try? await Task.sleep(for: .milliseconds(400)); if !Task.isCancelled { saveNow() } }
    }
    func saveNow() { Store.save(notes, "notes.json") }

    func loadDemo() {
        notes = [Note(text: "Ideas for the release\n\n• Record a short demo\n• Ask for feedback\n• Write the changelog"), Note(text: "Shopping list"), Note(text: "Book recommendations")]
        selected = notes.first?.id
    }
}
