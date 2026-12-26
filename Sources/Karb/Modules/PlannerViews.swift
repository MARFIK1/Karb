import SwiftUI

struct EventRow: View {
    let e: EventItem
    var compact = false
    var body: some View {
        HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 2).fill(e.color).frame(width: 3, height: compact ? 22 : 28)
            VStack(alignment: .leading, spacing: 1) {
                Text(e.title).strong(compact ? 11 : 12)
                Text(e.allDay ? tr("All day") : "\(e.start.clock) – \(e.end.clock)" + (compact || e.location.isEmpty ? "" : " · \(e.location)")).dim(compact ? 10 : 10.5)
            }
            Spacer(minLength: 0)
            if e.url != nil { IconButton(icon: "video.fill", size: 11, help: tr("Join the call")) { Calls.shared.join(e) } }
        }
        .opacity(e.end < .now ? 0.45 : 1)
    }
}

struct CalendarModule: View {
    @ObservedObject private var c = CalendarService.shared
    @Kept("calendar.day") private var day = Date.now.startOfDay
    @Kept("calendar.search") private var query = ""

    var body: some View {
        if !c.access {
            EmptyState(icon: "calendar", text: tr("Show your events in the notch. They stay on this Mac."), button: c.denied ? tr("Open System Settings") : tr("Allow calendar access")) { c.requestEvents() }
        } else {
            HStack(alignment: .top, spacing: 18) {
                MonthGrid(day: $day).frame(width: 250)
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(day.day(.dateTime.weekday(.wide).day().month(.wide))).strong(13)
                        Spacer()
                        DarkField(placeholder: tr("Search"), text: $query, icon: "magnifyingglass").frame(width: 160)
                    }
                    let list = query.isEmpty ? c.events(on: day) : c.events.filter { "\($0.title) \($0.location) \($0.notes) \($0.calendar)".localizedCaseInsensitiveContains(query) }
                    if list.isEmpty { EmptyState(icon: "sparkles", text: query.isEmpty ? tr("Nothing planned.") : tr("No matches.")) } else {
                        ScrollView { VStack(spacing: 8) { ForEach(list) { e in
                            VStack(alignment: .leading, spacing: 2) {
                                if !query.isEmpty { Text(e.start.day(.dateTime.day().month().weekday())).dim(10) }
                                EventRow(e: e)
                            }
                        } } }
                    }
                }
            }
            .padding(.vertical, 6)
        }
    }
}

struct MonthGrid: View {
    @Binding var day: Date
    @ObservedObject private var c = CalendarService.shared
    @ObservedObject private var prefs = Prefs.shared
    private var cal: Calendar { var x = Calendar.current; x.locale = appLocale; return x }

    var body: some View {
        let start = cal.dateInterval(of: .month, for: c.month)!.start
        let lead = (cal.component(.weekday, from: start) - cal.firstWeekday + 7) % 7
        let count = cal.range(of: .day, in: .month, for: start)!.count
        let busy = Set(c.events.map { $0.start.dayKey })
        VStack(spacing: 5) {
            HStack {
                Text(start.day(.dateTime.month(.wide).year()).capitalized).strong(12.5)
                Spacer()
                IconButton(icon: "chevron.left", size: 10, box: 20, help: tr("Previous month")) { move(-1) }
                IconButton(icon: "circle.fill", size: 5, box: 20, help: tr("Today")) { c.month = .now; day = Date.now.startOfDay }
                IconButton(icon: "chevron.right", size: 10, box: 20, help: tr("Next month")) { move(1) }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 7), spacing: 2) {
                ForEach(0..<7, id: \.self) { i in Text(cal.veryShortStandaloneWeekdaySymbols[(i + cal.firstWeekday - 1) % 7]).dim(9.5) }
                ForEach(0..<(lead + count), id: \.self) { i in
                    if i < lead { Color.clear.frame(height: 27) } else {
                        let d = cal.date(byAdding: .day, value: i - lead, to: start)!
                        let sel = cal.isDate(d, inSameDayAs: day)
                        Button { day = d } label: {
                            VStack(spacing: 1) {
                                Text("\(i - lead + 1)").font(.system(size: 11, weight: d.isToday ? .bold : .regular)).foregroundStyle(sel ? .black : d.isToday ? prefs.accent : .white)
                                Circle().fill(sel ? .black : prefs.accent).frame(width: 3, height: 3).opacity(busy.contains(d.dayKey) ? 1 : 0)
                            }
                            .frame(width: 27, height: 27)
                            .background(sel ? prefs.accent : .clear, in: Circle())
                            .contentShape(Rectangle())
                        }.buttonStyle(.notch)
                    }
                }
            }
        }
    }
    private func move(_ n: Int) { c.month = cal.date(byAdding: .month, value: n, to: c.month)! }
}

/// The round mark that a click ticks.
private struct TaskMark: View {
    let item: TodoItem, size: CGFloat
    @ObservedObject private var prefs = Prefs.shared
    var body: some View {
        Button { withAnimation { TodoStore.shared.toggle(item) } } label: {
            Image(systemName: item.done ? "checkmark.circle.fill" : "circle").font(.system(size: size)).foregroundStyle(item.done ? prefs.accent : .soft(0.5))
        }.buttonStyle(.notch).accessibilityLabel(item.done ? tr("Mark as not done") : tr("Mark as done"))
    }
}

private struct TaskDue: View {
    let item: TodoItem
    var body: some View {
        if let d = item.due { Text(d.isToday ? d.clock : d.day(.dateTime.day().month())).font(.system(size: 10)).foregroundStyle(d < .now && !item.done ? .red : .soft(0.5)).fixedSize() }
    }
}

/// A task in the dashboard's widget.
struct TodoRow: View {
    let item: TodoItem
    var body: some View {
        HStack(spacing: 8) {
            TaskMark(item: item, size: 12)
            Text(item.title).font(.system(size: 11)).foregroundStyle(.soft(item.done ? 0.4 : 1)).strikethrough(item.done).lineLimit(1)
            Spacer(minLength: 0)
            TaskDue(item: item)
        }
        .frame(height: 19)
    }
}

/// What is being done with the tasks on one list: only one is edited, dated or shown whole at a time.
@MainActor final class TaskEdit: ObservableObject {
    /// The list on the screen, so that Esc in the notch first ends the editing.
    private(set) static weak var latest: TaskEdit?
    @Published private(set) var editing: UUID?
    @Published var dating: UUID?
    @Published var whole: UUID?
    @Published private(set) var deleted: TodoItem?
    @Published var draft = ""
    private var hiding: Task<Void, Never>?

    func appear() { Self.latest = self }
    /// Leaving keeps what was typed.
    func disappear() { save(); dating = nil; forget() }

    func edit(_ t: TodoItem) { save(); dating = nil; draft = t.title; editing = t.id }
    /// An empty name keeps the old one.
    func save() {
        guard let id = editing else { return }
        editing = nil
        let t = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, var c = TodoStore.shared.items.first(where: { $0.id == id }), c.deletedAt == nil else { return }
        c.title = t
        TodoStore.shared.update(c)
    }
    func cancel() { editing = nil }

    func delete(_ t: TodoItem) {
        if editing == t.id { editing = nil }
        dating = nil
        TodoStore.shared.remove(t)
        deleted = t
        AccessibilityNotification.Announcement(tr("Task deleted")).post()
        hiding?.cancel()
        hiding = Task { [weak self] in
            try? await Task.sleep(for: .seconds(8))
            if !Task.isCancelled { withAnimation { self?.deleted = nil } }
        }
    }
    func undo() { if let t = deleted { TodoStore.shared.restore(t) }; forget() }
    func forget() { hiding?.cancel(); deleted = nil }

    enum When: CaseIterable {
        case today, tomorrow, week, never
        var title: String {
            switch self {
            case .today: tr("Today")
            case .tomorrow: tr("Tomorrow")
            case .week: tr("In a week")
            case .never: tr("No date")
            }
        }
        /// Today means the evening, and late in the evening the end of the day, so that a new date is never in the past.
        func date(_ now: Date = .now) -> Date? {
            let c = Calendar.current
            func at(_ days: Int, _ h: Int, _ m: Int = 0) -> Date? { c.date(byAdding: .day, value: days, to: now).flatMap { c.date(bySettingHour: h, minute: m, second: 0, of: $0) } }
            switch self {
            case .today: return at(0, 18).flatMap { $0 > now ? $0 : at(0, 23, 59) }
            case .tomorrow: return at(1, 9)
            case .week: return at(7, 9)
            case .never: return nil
            }
        }
        func isDay(of due: Date?, _ now: Date = .now) -> Bool {
            guard let due, let d = date(now) else { return due == nil && self == .never }
            return Calendar.current.isDate(due, inSameDayAs: d)
        }
    }
    func setDue(_ t: TodoItem, _ w: When) { var c = t; c.due = w.date(); TodoStore.shared.update(c); dating = nil }
}

/// A task with everything that can be done with it. No system menus, because those stutter in the notch.
struct TaskRow: View {
    let item: TodoItem
    @ObservedObject var edit: TaskEdit
    @State private var hover = false
    @FocusState private var focus: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            TaskMark(item: item, size: 14).frame(height: 24)
            if edit.editing == item.id {
                TextField("", text: $edit.draft).textFieldStyle(.plain).font(.system(size: 12)).foregroundStyle(.white).focused($focus)
                    .padding(.horizontal, 8).frame(height: 22).background(.white.opacity(0.13), in: RoundedRectangle(cornerRadius: 7)).background(KeyWindow())
                    .accessibilityLabel(tr("Edit"))
                    .onSubmit { edit.save() }
                    .onExitCommand { edit.cancel() }
                    .onAppear { focus = true }
                    .onChange(of: focus) { was, now in if was, !now { edit.save() } }
                PillButton(title: tr("Save"), prominent: true) { edit.save() }.fixedSize()
            } else {
                Text(item.title).font(.system(size: 12)).foregroundStyle(.soft(item.done ? 0.4 : 1)).strikethrough(item.done)
                    .lineLimit(edit.whole == item.id ? nil : 1).fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, 4).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                    .onTapGesture(count: 2) { edit.edit(item) }.keyTarget { edit.edit(item) }
                    .onTapGesture { withAnimation(.easeOut(duration: 0.15)) { edit.whole = edit.whole == item.id ? nil : item.id } }
                if edit.dating == item.id {
                    HStack(spacing: 5) { ForEach(TaskEdit.When.allCases, id: \.self) { w in PillButton(title: w.title, prominent: w.isDay(of: item.due)) { withAnimation { edit.setDue(item, w) } } } }.fixedSize().frame(height: 24)
                } else { TaskDue(item: item).frame(height: 24) }
                HStack(spacing: 2) {
                    IconButton(icon: "pencil", size: 11, box: 22, help: tr("Edit")) { edit.edit(item) }
                    IconButton(icon: "calendar", size: 11, box: 22, active: edit.dating == item.id, help: tr("Date")) { withAnimation(.easeOut(duration: 0.15)) { edit.dating = edit.dating == item.id ? nil : item.id } }
                    IconButton(icon: "trash", size: 11, box: 22, help: tr("Delete")) { withAnimation { edit.delete(item) } }
                }.frame(height: 24).opacity(hover || edit.dating == item.id ? 1 : 0.6)
            }
        }
        .padding(.horizontal, 6)
        .background(.white.opacity(hover ? 0.07 : 0), in: RoundedRectangle(cornerRadius: 8))
        .contentShape(Rectangle()).onHover { hover = $0 }
    }
}

/// Typing goes only to the key window, and a click on a button in the notch does not make it one.
private struct KeyWindow: NSViewRepresentable {
    final class V: NSView {
        override func viewDidMoveToWindow() {
            window?.makeKey()
            guard window != nil else { return }
            // macOS 15 can forget the request to focus a field that has only just appeared.
            Task { @MainActor [weak self] in
                for _ in 0..<20 {
                    try? await Task.sleep(for: .milliseconds(50))
                    guard let self, let w = self.window, !(w.firstResponder is NSText) else { return }
                    if let f = self.fieldHere { w.makeKey(); w.makeFirstResponder(f); return }
                }
            }
        }
    }
    func makeNSView(context: Context) -> V { V() }
    func updateNSView(_ v: V, context: Context) {}
}

struct TodoModule: View {
    @ObservedObject private var s = TodoStore.shared
    @ObservedObject private var prefs = Prefs.shared
    @Kept("task", .text) private var text = ""
    @Kept("tasks.trash") private var trash = false
    @StateObject private var edit = TaskEdit()
    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                DarkField(placeholder: tr("Add a task and press Return"), text: $text, icon: "plus") { withAnimation { s.add(text) }; text = "" }
                PillButton(title: prefs.d.syncReminders ? tr("Synced") : tr("Sync with Reminders"), icon: "arrow.triangle.2.circlepath") { if prefs.d.syncReminders { s.sync() } else { s.enableSync() } }
                IconButton(icon: trash ? "trash.fill" : "trash", active: trash, help: tr("Trash")) { trash.toggle() }
            }
            if trash {
                if s.trash.isEmpty { EmptyState(icon: "trash", text: tr("The trash is empty.")) } else {
                    ScrollView { VStack(spacing: 2) { ForEach(s.trash) { t in
                        HStack { Text(t.title).font(.system(size: 12)).foregroundStyle(.soft(0.6)); Spacer(); IconButton(icon: "arrow.uturn.backward", size: 11, help: tr("Restore")) { withAnimation { s.restore(t) } } }
                    } } }
                    PillButton(title: tr("Empty trash")) { s.emptyTrash(); edit.forget() }
                }
            } else if s.active.isEmpty { EmptyState(icon: "checkmark.circle", text: tr("All clear.")) } else {
                ScrollView { VStack(spacing: 2) { ForEach(s.active) { TaskRow(item: $0, edit: edit) } }.padding(.bottom, edit.deleted == nil ? 0 : 28).keepsScroll("tasks") }
            }
        }.padding(.vertical, 6)
        .overlay(alignment: .bottom) { if edit.deleted != nil { UndoNotice(what: tr("Task deleted")) { withAnimation { edit.undo() } }.background(.black, in: Capsule()).padding(.bottom, 4).transition(.opacity) } }
        .onAppear { edit.appear() }.onDisappear { edit.disappear() }
    }
}

struct NotesModule: View {
    @ObservedObject private var s = NotesStore.shared
    @ObservedObject private var prefs = Prefs.shared
    @FocusState private var focus: Bool
    var body: some View {
        HStack(spacing: 12) {
            VStack(spacing: 6) {
                PillButton(title: tr("New note"), icon: "plus", prominent: true) { s.create(); focus = true }.frame(maxWidth: .infinity, alignment: .leading)
                ScrollView(showsIndicators: false) { VStack(spacing: 3) { ForEach(s.notes) { n in
                    HStack {
                        VStack(alignment: .leading, spacing: 1) { Text(n.title).strong(11.5); Text(n.modified.isToday ? n.modified.clock : n.modified.day(.dateTime.day().month())).dim(9.5) }
                        Spacer(minLength: 0)
                        if s.selected == n.id { IconButton(icon: "trash", size: 10, box: 20, help: tr("Delete")) { s.delete(n) } }
                    }
                    .padding(.horizontal, 9).padding(.vertical, 5)
                    .background(.white.opacity(s.selected == n.id ? 0.14 : 0.001), in: RoundedRectangle(cornerRadius: 8))
                    .onTapGesture { s.selected = n.id }.keyTarget { s.selected = n.id }
                } }.keepsScroll("notes") }
            }.frame(width: 180)
            TextEditor(text: s.current).font(.system(size: 13)).foregroundStyle(.white).scrollContentBackground(.hidden).focused($focus).card(12, padding: 8).keyField()
        }.padding(.vertical, 6)
    }
}

struct DayModule: View {
    /// Nil is for what is turned off or what Karb may not read, which is not the same as none.
    static func summary(events: Int?, tasks: Int?) -> String {
        switch (events, tasks) {
        case let (e?, t?): tr("%d events, %d tasks today", e, t)
        case let (e?, nil): tr("%d events today", e)
        case let (nil, t?): tr("%d tasks today", t)
        case (nil, nil): ""
        }
    }
    @ObservedObject private var c = CalendarService.shared
    @ObservedObject private var t = TodoStore.shared
    @ObservedObject private var prefs = Prefs.shared
    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { tl in
            let s = DaySpan(tl.date), events = prefs.d.dayShowEvents ? c.events(on: tl.date).filter { !$0.allDay } : []
            let tasks = prefs.d.dayShowTasks ? t.open.filter { $0.due?.isToday ?? false } : []
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    Text(s.left > 0 ? tr("%@ left", durationText(s.left)) : tr("The day is done")).font(.system(size: 20, weight: .semibold, design: .rounded)).foregroundStyle(.white)
                    Spacer()
                    Text("\(Int(s.progress * 100))%").font(.system(size: 20, weight: .semibold, design: .rounded)).foregroundStyle(prefs.accent)
                }
                GeometryReader { g in
                    let w = g.size.width
                    ZStack(alignment: .topLeading) {
                        RoundedRectangle(cornerRadius: 9).fill(.white.opacity(0.07)).frame(height: 40)
                        RoundedRectangle(cornerRadius: 9).fill(prefs.accent.opacity(0.22)).frame(width: max(0, w * s.progress), height: 40)
                        ForEach(events) { e in
                            let a = s.x(e.start), b = s.x(e.end)
                            if b > a { RoundedRectangle(cornerRadius: 5).fill(e.color.opacity(0.85)).frame(width: max(5, w * (b - a) - 2), height: 26)
                                .overlay(alignment: .leading) { Text(e.title).font(.system(size: 9.5, weight: .semibold)).foregroundStyle(.black.opacity(0.8)).lineLimit(1).padding(.horizontal, 4) }
                                .clipped().offset(x: w * a, y: 7).help("\(e.title) · \(e.start.clock)") }
                        }
                        ForEach(tasks) { k in Image(systemName: "checkmark.circle.fill").font(.system(size: 11)).foregroundStyle(.white).offset(x: w * s.x(k.due!) - 6, y: 44).help(k.title) }
                        Rectangle().fill(.white).frame(width: 2, height: 48).offset(x: w * s.progress - 1, y: -4)
                    }
                }.frame(height: 58)
                HStack { Text(String(format: "%d:00", prefs.d.dayStart)).dim(10); Spacer(); Text(Self.summary(events: prefs.d.dayShowEvents && c.access ? events.count : nil, tasks: prefs.d.dayShowTasks ? tasks.count : nil)).dim(10.5); Spacer(); Text(String(format: "%d:00", prefs.d.dayEnd)).dim(10) }
            }
            .frame(maxHeight: .infinity)
        }
    }
}

@MainActor struct DaySpan {
    let start: Date, end: Date, now: Date
    init(_ now: Date) {
        let p = Prefs.shared.d, b = now.startOfDay
        self.now = now
        start = b.addingTimeInterval(Double(p.dayStart) * 3600)
        end = b.addingTimeInterval(Double(max(p.dayEnd, p.dayStart + 1)) * 3600)
    }
    func x(_ d: Date) -> Double { min(max(d.timeIntervalSince(start) / end.timeIntervalSince(start), 0), 1) }
    var progress: Double { x(now) }
    var left: Double { max(0, end.timeIntervalSince(max(now, start))) }
}

struct PomodoroModule: View {
    @ObservedObject private var p = PomodoroService.shared
    @ObservedObject private var prefs = Prefs.shared
    var body: some View {
        HStack(spacing: 34) {
            PomodoroDial(size: 128)
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(p.phase.title).strong(17)
                    HStack(spacing: 5) {
                        ForEach(0..<max(1, prefs.d.pomoCycles), id: \.self) { i in Capsule().fill(i < p.completed % max(1, prefs.d.pomoCycles) ? prefs.accent : .white.opacity(0.18)).frame(width: 22, height: 4) }
                        Text(tr("%d done today", p.completed)).dim(10.5).padding(.leading, 4)
                    }
                }
                HStack(spacing: 8) {
                    PillButton(title: p.running ? tr("Pause") : p.started ? tr("Resume") : tr("Start"), icon: p.running ? "pause.fill" : "play.fill", prominent: true) { p.toggle() }
                    PillButton(title: tr("Skip"), icon: "forward.end.fill") { p.skip() }
                    PillButton(title: "+5 min") { p.add(minutes: 5) }
                    IconButton(icon: "arrow.counterclockwise", help: tr("Reset")) { p.reset() }
                }
                HStack(spacing: 14) {
                    Stepper(tr("Focus: %d min", prefs.d.pomoWork), value: $prefs.d.pomoWork, in: 1...120, step: 5)
                    Stepper(tr("Break: %d min", prefs.d.pomoShort), value: $prefs.d.pomoShort, in: 1...60)
                }.font(.system(size: 11)).foregroundStyle(.soft(0.7)).controlSize(.small)
            }
            Spacer()
        }.padding(.leading, 20).frame(maxHeight: .infinity)
    }
}

struct PomodoroDial: View {
    var size: CGFloat
    @ObservedObject private var p = PomodoroService.shared
    @ObservedObject private var prefs = Prefs.shared
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { t in
            let left = p.left(at: t.date)
            Ring(value: left / max(p.total, left, 1), color: p.phase == .work ? prefs.accent : .mint, width: size * 0.07)
                .overlay(Text(mmss(left)).font(.system(size: size * 0.22, weight: .semibold, design: .rounded)).monospacedDigit().foregroundStyle(.white))
        }.frame(width: size, height: size)
    }
}
