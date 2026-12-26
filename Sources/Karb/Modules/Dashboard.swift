import AVFoundation
import SwiftUI

struct DashboardModule: View {
    @EnvironmentObject private var vm: NotchVM
    @ObservedObject private var prefs = Prefs.shared
    @State private var drag: RowDrag?
    static let most = 5

    var body: some View {
        ZStack {
            switch vm.picking {
            case .widget(let pick): WidgetPicker(pick: pick).transition(.opacity)
            case .app: AppPicker(search: vm.search).transition(.opacity)
            case .action: ActionPicker().transition(.opacity)
            case nil: cards.transition(.opacity)
            }
        }.padding(.vertical, 6)
    }

    private var cards: some View {
        let slots = prefs.currentProfile.slots
        return GeometryReader { g in
            let step = (g.size.width + 10) / CGFloat(max(slots.count, 1))
            HStack(spacing: 10) {
                ForEach(Array(slots.enumerated()), id: \.offset) { i, w in
                    WidgetCard(widget: w).allowsHitTesting(!vm.arranging)
                        .overlay { if vm.arranging { tools(i, w, slots.count, step) } }
                        .frame(width: max(step - 10, 0), height: g.size.height)
                        // Some widgets have things to drag inside, so only their top row moves them.
                        .reorderable(vm.arranging && !w.editsInside, i, slots.count, step: step, $drag, reaches: vm.reaches, move: move)
                }
            }
        }
    }

    private func move(_ from: Int, _ to: Int) {
        prefs.editSlots(tr("Moved: %@", prefs.currentProfile.slots[from].title)) { $0.insert($0.remove(at: from), at: to) }
    }

    private func tools(_ i: Int, _ w: WidgetID, _ count: Int, _ step: CGFloat) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 16, style: .continuous).fill(.black.opacity(w.editsInside ? 1 : 0.96))
            RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(prefs.accent.opacity(0.8), style: StrokeStyle(lineWidth: 1.2, dash: [5, 4]))
            if w.editsInside {
                VStack(spacing: 7) {
                    // With four widgets there is not enough room for all of it.
                    ViewThatFits(in: .horizontal) {
                        if w == .launcher {
                            HStack(spacing: 6) { grip; picker(i, w); FillFromDock(); Spacer(minLength: 0); buttons(i, w, count) }
                            HStack(spacing: 4) { picker(i, w); FillFromDock(); Spacer(minLength: 0); buttons(i, w, count) }
                            HStack(spacing: 4) { picker(i, w); FillFromDock(room: .word); Spacer(minLength: 0); buttons(i, w, count) }
                            HStack(spacing: 2) { picker(i, w, tight: true); FillFromDock(room: .symbol); Spacer(minLength: 0); buttons(i, w, count) }
                        }
                        HStack(spacing: 6) { grip; picker(i, w); Spacer(minLength: 0); buttons(i, w, count) }
                        HStack(spacing: 0) { picker(i, w, tight: true); Spacer(minLength: 0); buttons(i, w, count) }
                    }.frame(height: 18).contentShape(Rectangle())
                        .highPriorityGesture(rowDrag(i, count, step: step, $drag, reaches: vm.reaches, move: move))
                    if w == .launcher { LauncherWidget(editing: true) } else { TogglesWidget(editing: true) }
                }.padding(11)
            } else { VStack(spacing: 9) { grip; picker(i, w); HStack(spacing: 8) { buttons(i, w, count) } } }
        }.contentShape(Rectangle())
    }
    private var grip: some View { Image(systemName: "line.3.horizontal").font(.system(size: 13, weight: .semibold)).foregroundStyle(.soft(0.7)) }
    private func picker(_ i: Int, _ w: WidgetID, tight: Bool = false) -> some View {
        Button { vm.pick(.widget(WidgetPick(slot: i, adding: false))) } label: {
            HStack(spacing: 4) { Text(w.title).font(.system(size: tight ? 11 : 12, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8); Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)) }
                .foregroundStyle(prefs.accent).padding(.vertical, 3).contentShape(Rectangle())
        }.buttonStyle(.notch).fixedSize(horizontal: !tight, vertical: true).accessibilityLabel(tr("Change %@", w.title))
    }
    @ViewBuilder private func buttons(_ i: Int, _ w: WidgetID, _ count: Int) -> some View {
        if count > 1 { IconButton(icon: "minus", help: tr("Remove")) { withAnimation { prefs.editSlots(tr("Removed: %@", w.title)) { _ = $0.remove(at: i) } } } }
        if count < Self.most {
            IconButton(icon: "plus", help: tr("Add a widget")) { vm.pick(.widget(WidgetPick(slot: i, adding: true))) }
        }
    }
}

/// What the list of widgets was opened for: a new widget after this one, or another one in its place.
struct WidgetPick: Equatable {
    var slot: Int
    var adding: Bool

    @MainActor var title: String {
        let slots = Prefs.shared.currentProfile.slots
        return adding || !slots.indices.contains(slot) ? tr("Add a widget") : tr("Change %@", slots[slot].title)
    }

    @MainActor func apply(_ w: WidgetID) {
        Prefs.shared.editSlots(adding ? tr("Added: %@", w.title) : tr("Changed to: %@", w.title)) { s in
            if adding { s.insert(w, at: min(slot + 1, s.count)) } else if s.indices.contains(slot) { s[slot] = w }
        }
    }
}

/// All widgets at once, in place of the dashboard. It is not a menu: in a menu opened from the notch macOS moves the
/// highlight only now and then, so it trails far behind the pointer.
struct WidgetPicker: View {
    let pick: WidgetPick
    @EnvironmentObject private var vm: NotchVM
    @ObservedObject private var prefs = Prefs.shared
    static let all = WidgetID.allCases.filter { $0 != .empty }
    static let columns = 5
    static var rows: Int { (all.count + columns - 1) / columns }

    static func index(at p: CGPoint, in size: CGSize) -> Int? { gridIndex(at: p, in: size, columns: columns, rows: rows, count: all.count) }

    var body: some View {
        let used = Set(prefs.currentProfile.slots)
        PickGrid(items: Self.all, columns: Self.columns, rows: Self.rows, icon: \.icon, title: \.title, used: used.contains) { w in
            withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { pick.apply(w); vm.picking = nil }
        }
    }
}

/// The cells touch each other, so the highlight never goes out between two of them.
func gridIndex(at p: CGPoint, in size: CGSize, columns: Int, rows: Int, count: Int) -> Int? {
    guard size.width > 0, size.height > 0, CGRect(origin: .zero, size: size).contains(p) else { return nil }
    let i = Int(p.y / size.height * CGFloat(rows)) * columns + Int(p.x / size.width * CGFloat(columns))
    return i < count ? i : nil
}

/// Tiles to choose one from, filling the space of the dashboard.
struct PickGrid<Item: Hashable>: View {
    let items: [Item], columns: Int, rows: Int
    let icon: (Item) -> String, title: (Item) -> String, used: (Item) -> Bool
    let choose: (Item) -> Void
    @ObservedObject private var prefs = Prefs.shared
    @State private var over: Int?

    var body: some View {
        GeometryReader { g in
            VStack(spacing: 0) {
                ForEach(0..<rows, id: \.self) { r in
                    HStack(spacing: 0) {
                        ForEach(0..<columns, id: \.self) { c in
                            let i = r * columns + c
                            if i < items.count { tile(items[i], on: over == i) } else { Color.clear }
                        }
                    }
                }
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                let i: Int? = if case .active(let p) = phase { gridIndex(at: p, in: g.size, columns: columns, rows: rows, count: items.count) } else { nil }
                if i != over { over = i }
            }
        }
    }

    private func tile(_ item: Item, on: Bool) -> some View {
        let used = used(item)
        return Button { choose(item) } label: {
            HStack(spacing: 7) {
                (on ? Color.black : prefs.accent).frame(width: 22, height: 20).mask { Glyph(name: icon(item)) }
                Text(title(item)).font(.system(size: 11.5, weight: .medium)).foregroundStyle(on ? .black : .white).lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 0)
                if used { Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)).foregroundStyle(on ? .black.opacity(0.7) : .soft(0.5)) }
            }
            .padding(.horizontal, 9)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(on ? prefs.accent : .white.opacity(0.09), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .padding(3)
            .contentShape(Rectangle())
        }
        .buttonStyle(.notch)
        .accessibilityLabel(title(item)).accessibilityAddTraits(used ? .isSelected : [])
    }
}

/// An item being dragged along a row of equally wide items.
struct RowDrag: Equatable {
    var from: Int
    var dx: CGFloat
    /// Away from the island: letting go there changes nothing.
    var away = false
    func target(_ count: Int, _ step: CGFloat) -> Int { step > 0 && !away ? min(max(from + Int((dx / step).rounded()), 0), count - 1) : from }
}

extension View {
    /// Lets items in a row be dragged to a new place; the others make room while dragging.
    func reorderable(_ on: Bool, _ i: Int, _ count: Int, step: CGFloat, _ drag: Binding<RowDrag?>, reaches: @escaping (CGPoint) -> Bool, move: @escaping (Int, Int) -> Void) -> some View {
        let d = drag.wrappedValue, to = d?.target(count, step) ?? i
        let x: CGFloat = if let d { i == d.from ? d.dx : i > d.from && i <= to ? -step : i < d.from && i >= to ? step : 0 } else { 0 }
        return offset(x: x)
            .zIndex(d?.from == i ? 1 : 0)
            .animation(d == nil || d?.from == i ? nil : Motion.calm(.spring(response: 0.28, dampingFraction: 0.85)), value: x)
            // A higher priority than the button underneath, so letting go of a dragged icon does not click it.
            .highPriorityGesture(rowDrag(i, count, step: step, drag, reaches: reaches, move: move), including: on ? .all : .subviews)
    }
}

@MainActor func rowDrag(_ i: Int, _ count: Int, step: CGFloat, _ drag: Binding<RowDrag?>, reaches: @escaping (CGPoint) -> Bool, move: @escaping (Int, Int) -> Void) -> some Gesture {
    DragGesture(minimumDistance: 4, coordinateSpace: .named("root"))
        .onChanged { drag.wrappedValue = RowDrag(from: i, dx: $0.translation.width, away: !reaches($0.location)) }
        .onEnded { v in
            let to = RowDrag(from: i, dx: v.translation.width, away: !reaches(v.location)).target(count, step)
            drag.wrappedValue = nil
            if to != i { move(i, to) }
        }
}

struct WidgetCard: View {
    let widget: WidgetID
    @EnvironmentObject private var vm: NotchVM
    @ObservedObject private var prefs = Prefs.shared
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            if !prefs.d.hideWidgetHeaders, widget != .mirror, widget != .empty {
                Button { if let m = widget.module, prefs.isOn(m) { vm.select(m) } } label: {
                    HStack(spacing: 5) { Image(systemName: widget.icon).font(.system(size: 9.5, weight: .semibold)); Text(widget.title).font(.system(size: 10.5, weight: .semibold)).lineLimit(1); Spacer(minLength: 0) }.foregroundStyle(.soft(0.55)).contentShape(Rectangle())
                // Not a stop for the arrow keys: the bar below leads to the same modules.
                }.buttonStyle(.plain)
            }
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .card(16, padding: widget == .mirror ? 0 : 11)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    @ViewBuilder private var content: some View {
        switch widget {
        case .media: MediaWidget()
        case .weather: WeatherWidget()
        case .events: EventsWidget()
        case .tasks: TasksWidget()
        case .note: NoteWidget()
        case .launcher: LauncherWidget()
        case .toggles: TogglesWidget()
        case .shortcuts: ShortcutsWidget()
        case .dayProgress: DayWidget()
        case .screenTime: if ScreenTimeService.shared.apps.isEmpty { Text(tr("Counting…")).dim() } else { UsageDonut(line: 16) }
        case .pomodoro: PomodoroWidget()
        case .system: SystemWidget()
        case .health: HealthWidget()
        case .quote: QuoteWidget()
        case .mirror: MirrorWidget()
        case .empty: Color.clear
        }
    }
}

struct MediaWidget: View {
    @ObservedObject private var m = MediaService.shared
    var body: some View {
        if let t = m.track {
            VStack(spacing: 8) {
                HStack(spacing: 9) { ArtworkView(size: 40, radius: 8); VStack(alignment: .leading, spacing: 2) { Text(t.title).strong(11.5); Text(t.artist).dim(10.5) } }.frame(maxWidth: .infinity)
                TransportView(size: 12)
            }
        } else {
            VStack(spacing: 8) {
                Text(tr("Nothing is playing.")).dim()
                if !Prefs.shared.d.mediaConnected { PillButton(title: tr("Connect")) { m.connect() } } else { PillButton(title: tr("Play"), icon: "play.fill") { m.playPause() } }
            }
        }
    }
}

struct WeatherWidget: View {
    @ObservedObject private var w = WeatherService.shared
    @ObservedObject private var prefs = Prefs.shared
    @EnvironmentObject private var vm: NotchVM
    var body: some View {
        if let f = w.forecast {
            HStack(spacing: 10) {
                Image(systemName: Forecast.symbol(f.code, day: f.isDay)).symbolRenderingMode(.multicolor).font(.system(size: 28))
                VStack(alignment: .leading, spacing: 1) {
                    Text("\(Int(f.temp.rounded()))°").font(.system(size: 24, weight: .semibold, design: .rounded)).foregroundStyle(.white)
                    Text(prefs.d.weatherCity).dim(10.5)
                    if let d = f.days.first { Text("↑\(Int(d.hi.rounded()))°  ↓\(Int(d.lo.rounded()))°").dim(10) }
                }
            }
        } else { PillButton(title: tr("Choose a city")) { vm.select(.weather) } }
    }
}

struct EventsWidget: View {
    @ObservedObject private var c = CalendarService.shared
    var body: some View {
        if !c.access {
            VStack(spacing: 7) {
                Text(tr("Your next events, kept on this Mac.")).font(.system(size: 10.5)).foregroundStyle(.soft(0.55)).multilineTextAlignment(.center)
                PillButton(title: tr("Allow access")) { c.requestEvents() }
            }
        } else {
            let e = Array(c.upcoming.prefix(3))
            if e.isEmpty { Text(tr("Nothing planned.")).dim() } else { ViewThatFits(in: .vertical) {
                // As many as fit whole; the rest are in the calendar.
                ForEach([3, 2, 1], id: \.self) { n in VStack(spacing: 6) { ForEach(e.prefix(n)) { EventRow(e: $0, compact: true) } } }
            }.frame(maxHeight: .infinity, alignment: .top) }
        }
    }
}

struct TasksWidget: View {
    @ObservedObject private var s = TodoStore.shared
    @Kept("task", .text) private var text = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(s.open.prefix(3)) { TodoRow(item: $0) }
            Spacer(minLength: 0)
            TextField("", text: $text, prompt: Text(tr("Add a task")).foregroundStyle(.soft(0.35))).textFieldStyle(.plain).font(.system(size: 11)).foregroundStyle(.white).onSubmit { s.add(text); text = "" }.keyField()
        }
    }
}

struct NoteWidget: View {
    @ObservedObject private var s = NotesStore.shared
    var body: some View { TextEditor(text: s.current).font(.system(size: 11.5)).foregroundStyle(.white).scrollContentBackground(.hidden).padding(.horizontal, -5).keyField() }
}

struct ShortcutsWidget: View {
    @ObservedObject private var s = ShortcutsService.shared
    @ObservedObject private var prefs = Prefs.shared
    var body: some View {
        let list = prefs.d.shortcutItems.isEmpty ? Array(s.all.prefix(6)) : prefs.d.shortcutItems
        ScrollView(showsIndicators: false) { VStack(alignment: .leading, spacing: 5) {
            if list.isEmpty { Text(tr("No shortcuts found.")).dim() }
            ForEach(list, id: \.self) { n in
                Button { s.run(n) } label: { HStack(spacing: 6) { Image(systemName: s.running == n ? "hourglass" : "play.fill").font(.system(size: 8)).foregroundStyle(prefs.accent); Text(n).font(.system(size: 11)).foregroundStyle(.white).lineLimit(1); Spacer(minLength: 0) }.contentShape(Rectangle()) }.buttonStyle(.notch)
            }
        }.keepsScroll("shortcuts") }.onAppear { s.load() }
    }
}

struct DayWidget: View {
    @ObservedObject private var prefs = Prefs.shared
    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { t in
            let s = DaySpan(t.date)
            VStack(alignment: .leading, spacing: 8) { Text("\(Int(s.progress * 100))%").font(.system(size: 26, weight: .semibold, design: .rounded)).foregroundStyle(.white); Bar(value: s.progress, color: prefs.accent, height: 7); Text(s.left > 0 ? tr("%@ left", durationText(s.left)) : tr("The day is done")).dim(10.5) }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct PomodoroWidget: View {
    @ObservedObject private var p = PomodoroService.shared
    var body: some View { HStack(spacing: 10) { PomodoroDial(size: 72); VStack(spacing: 2) { IconButton(icon: p.running ? "pause.fill" : "play.fill", size: 14, box: 30, help: tr("Start or pause")) { p.toggle() }; IconButton(icon: "forward.end.fill", size: 11, box: 26, help: tr("Skip")) { p.skip() } } } }
}

struct SystemWidget: View {
    @ObservedObject private var s = SystemMonitor.shared
    @ObservedObject private var prefs = Prefs.shared
    var body: some View {
        VStack(spacing: 9) { row("CPU", s.cpu); row(tr("Memory"), s.memUsed / s.memTotal); row(tr("Storage"), 1 - s.diskFree / s.diskTotal) }.onAppear { s.retain() }.onDisappear { s.release() }
    }
    private func row(_ t: String, _ v: Double) -> some View { VStack(spacing: 3) { HStack { Text(t).dim(10); Spacer(); Text("\(Int(min(max(v, 0), 1) * 100))%").strong(10).monospacedDigit() }; Bar(value: v, color: prefs.accent, height: 4) } }
}

struct HealthWidget: View {
    @ObservedObject private var h = HealthService.shared
    var body: some View { HStack(spacing: 12) { HealthRings(size: 76); VStack(alignment: .leading, spacing: 5) { Label("\(h.today.breaks)", systemImage: "figure.walk").foregroundStyle(Color(hex: "#4CD08A")); Button { h.today.water += 1 } label: { Label("\(h.today.water) +", systemImage: "drop.fill") }.buttonStyle(.notch).foregroundStyle(Color(hex: "#4C9BFF")).help(tr("Add a glass")); Label("\(Int(h.today.mindful))", systemImage: "wind").foregroundStyle(Color(hex: "#C77DFF")) }.font(.system(size: 11, weight: .semibold)) } }
}

struct QuoteWidget: View {
    private var quotes: [(String, String)] { [(tr("The obstacle is the way."), tr("Stoic saying")), (tr("Well begun is half done."), tr("Greek proverb")), (tr("Fall seven times, stand up eight."), tr("Japanese proverb")), (tr("Slow is smooth, smooth is fast."), tr("Saying")), (tr("Little by little, one travels far."), tr("Saying"))] }
    var body: some View {
        let q = quotes[(Calendar.current.ordinality(of: .day, in: .era, for: .now) ?? 0) % quotes.count]
        VStack(alignment: .leading, spacing: 6) { Text(q.0).font(.system(size: 13, weight: .medium, design: .serif)).foregroundStyle(.white).lineLimit(4).minimumScaleFactor(0.8); Text("— " + q.1).dim(10) }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Camera preview. The camera runs only while the mirror is turned on and visible.
struct MirrorWidget: View {
    /// The camera is off while the notch is closed, and on again for whoever only slipped off it.
    @Kept("mirror") private var on = false
    var body: some View {
        ZStack {
            if on { CameraPreview() } else { VStack(spacing: 6) { Image(systemName: "web.camera").font(.system(size: 22)).foregroundStyle(.soft(0.6)); Text(tr("Mirror")).dim(); Text(tr("Click to use the camera. Nothing is recorded.")).font(.system(size: 10)).foregroundStyle(.soft(0.55)).multilineTextAlignment(.center) }.padding(.horizontal, 10) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle())
        .onTapGesture(perform: turn).keyTarget(turn)
    }
    private func turn() {
        if on { on = false; return }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: on = true
        case .notDetermined: Task { on = await AVCaptureDevice.requestAccess(for: .video) }
        default: openPrivacyPane("Privacy_Camera")
        }
    }
}

struct CameraPreview: NSViewRepresentable {
    final class Holder: NSView {
        let session = AVCaptureSession()
        private let queue = DispatchQueue(label: "app.karb.camera")
        func begin() {
            wantsLayer = true
            let l = AVCaptureVideoPreviewLayer(session: session)
            l.videoGravity = .resizeAspectFill
            layer = l
            let s = session
            queue.async {
                guard let d = AVCaptureDevice.default(for: .video), let i = try? AVCaptureDeviceInput(device: d), s.canAddInput(i) else { return }
                s.addInput(i)
                s.startRunning()
                DispatchQueue.main.async { if let c = l.connection, c.isVideoMirroringSupported { c.automaticallyAdjustsVideoMirroring = false; c.isVideoMirrored = true } }
            }
        }
        func end() { let s = session; queue.async { s.stopRunning() } }
    }
    func makeNSView(context: Context) -> Holder { let h = Holder(); h.begin(); return h }
    func updateNSView(_ v: Holder, context: Context) {}
    static func dismantleNSView(_ v: Holder, coordinator: ()) { v.end() }
}
