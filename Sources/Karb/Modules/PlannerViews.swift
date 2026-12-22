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
            if let u = e.url { IconButton(icon: "video.fill", size: 11, help: tr("Join the call")) { NSWorkspace.shared.open(u) } }
        }
        .opacity(e.end < .now ? 0.45 : 1)
    }
}

struct CalendarModule: View {
    @ObservedObject private var c = CalendarService.shared
    @State private var day = Date.now.startOfDay
    @State private var query = ""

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
                        }.buttonStyle(.plain)
                    }
                }
            }
        }
    }
    private func move(_ n: Int) { c.month = cal.date(byAdding: .month, value: n, to: c.month)! }
}

struct TodoRow: View {
    let item: TodoItem
    var compact = false
    @ObservedObject private var prefs = Prefs.shared
    @State private var hover = false
    @State private var editing = false
    @State private var draft = ""
    var body: some View {
        HStack(spacing: 8) {
            Button { withAnimation { TodoStore.shared.toggle(item) } } label: {
                Image(systemName: item.done ? "checkmark.circle.fill" : "circle").font(.system(size: compact ? 12 : 14)).foregroundStyle(item.done ? prefs.accent : .white.opacity(0.5))
            }.buttonStyle(.plain).accessibilityLabel(item.done ? tr("Mark as not done") : tr("Mark as done"))
            if editing {
                TextField("", text: $draft).textFieldStyle(.plain).font(.system(size: 12)).foregroundStyle(.white)
                    .onSubmit { var c = item; let t = draft.trimmingCharacters(in: .whitespaces); if !t.isEmpty { c.title = t; TodoStore.shared.update(c) }; editing = false }
            } else {
                Text(item.title).font(.system(size: compact ? 11 : 12)).foregroundStyle(.white.opacity(item.done ? 0.4 : 1)).strikethrough(item.done).lineLimit(1)
                    .onTapGesture(count: 2) { if !compact { draft = item.title; editing = true } }
            }
            Spacer(minLength: 0)
            if let d = item.due { Text(d.isToday ? d.clock : d.day(.dateTime.day().month())).font(.system(size: 10)).foregroundStyle(d < .now && !item.done ? .red : .white.opacity(0.5)) }
            if hover, !compact {
                Menu {
                    Button(tr("Today")) { setDue(Calendar.current.date(bySettingHour: 18, minute: 0, second: 0, of: .now)) }
                    Button(tr("Tomorrow")) { setDue(Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: .now.addingTimeInterval(86400))) }
                    Button(tr("In a week")) { setDue(Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: .now.addingTimeInterval(7 * 86400))) }
                    Button(tr("No date")) { setDue(nil) }
                } label: { Image(systemName: "calendar.badge.clock").font(.system(size: 11)) }.menuStyle(.button).buttonStyle(.plain).foregroundStyle(.white.opacity(0.7)).fixedSize()
                IconButton(icon: "trash", size: 10, box: 20, help: tr("Delete")) { withAnimation { TodoStore.shared.remove(item) } }
            }
        }
        .frame(height: compact ? 19 : 24).contentShape(Rectangle()).onHover { hover = $0 }
    }
    private func setDue(_ d: Date?) { var c = item; c.due = d; TodoStore.shared.update(c) }
}

struct TodoModule: View {
    @ObservedObject private var s = TodoStore.shared
    @ObservedObject private var prefs = Prefs.shared
    @State private var text = ""
    @State private var trash = false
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
                        HStack { Text(t.title).font(.system(size: 12)).foregroundStyle(.white.opacity(0.6)); Spacer(); IconButton(icon: "arrow.uturn.backward", size: 11, help: tr("Restore")) { withAnimation { s.restore(t) } } }
                    } } }
                    PillButton(title: tr("Empty trash")) { s.emptyTrash() }
                }
            } else if s.active.isEmpty { EmptyState(icon: "checkmark.circle", text: tr("All clear.")) } else {
                ScrollView { VStack(spacing: 2) { ForEach(s.active) { TodoRow(item: $0) } } }
            }
        }.padding(.vertical, 6)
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
                    .onTapGesture { s.selected = n.id }
                } } }
            }.frame(width: 180)
            TextEditor(text: s.current).font(.system(size: 13)).foregroundStyle(.white).scrollContentBackground(.hidden).focused($focus).card(12, padding: 8)
        }.padding(.vertical, 6)
    }
}

struct DayModule: View {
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
                HStack { Text(String(format: "%d:00", prefs.d.dayStart)).dim(10); Spacer(); Text(tr("%d events, %d tasks today", events.count, tasks.count)).dim(10.5); Spacer(); Text(String(format: "%d:00", prefs.d.dayEnd)).dim(10) }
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
                }.font(.system(size: 11)).foregroundStyle(.white.opacity(0.7)).controlSize(.small)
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
