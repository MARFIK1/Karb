import SwiftUI
import UniformTypeIdentifiers

/// Black shape with small outward curves where it meets the top edge of the screen.
struct NotchShape: Shape {
    var top: CGFloat
    var bottom: CGFloat
    /// Leaves out the line along the top of the screen.
    var open = false
    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { .init(top, bottom) }
        set { top = newValue.first; bottom = newValue.second }
    }

    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.minX - top, y: r.minY))
        p.addQuadCurve(to: CGPoint(x: r.minX, y: r.minY + top), control: CGPoint(x: r.minX, y: r.minY))
        p.addLine(to: CGPoint(x: r.minX, y: r.maxY - bottom))
        p.addArc(center: CGPoint(x: r.minX + bottom, y: r.maxY - bottom), radius: bottom, startAngle: .degrees(180), endAngle: .degrees(90), clockwise: true)
        p.addLine(to: CGPoint(x: r.maxX - bottom, y: r.maxY))
        p.addArc(center: CGPoint(x: r.maxX - bottom, y: r.maxY - bottom), radius: bottom, startAngle: .degrees(90), endAngle: .degrees(0), clockwise: true)
        p.addLine(to: CGPoint(x: r.maxX, y: r.minY + top))
        p.addQuadCurve(to: CGPoint(x: r.maxX + top, y: r.minY), control: CGPoint(x: r.maxX, y: r.minY))
        if !open { p.closeSubpath() }
        return p
    }
}

struct NotchRootView: View {
    @ObservedObject var vm: NotchVM
    @ObservedObject private var prefs = Prefs.shared
    @ObservedObject private var live = LiveCenter.shared
    @ObservedObject private var media = MediaService.shared
    @ObservedObject private var pomo = PomodoroService.shared
    @ObservedObject private var calendar = CalendarService.shared
    @ObservedObject private var permissions = PermissionCenter.shared
    @ObservedObject private var ambient = AmbientColorService.shared
    @ObservedObject private var history = LayoutHistory.shared
    @ObservedObject private var downloads = Downloads.shared
    @ObservedObject private var timer = Countdown.shared
    @ObservedObject private var power = Power.shared
    @ObservedObject private var calls = Calls.shared
    @ObservedObject private var motion = Motion.shared

    private var expanded: Bool { vm.mode != .closed }

    var body: some View {
        // The coordinates called "root" stay the ones the island is laid out in.
        GeometryReader { g in
            let k = vm.scale
            moving.frame(width: g.size.width / k, height: g.size.height / k, alignment: .top)
                .coordinateSpace(name: "root")
                .scaleEffect(k, anchor: .topLeading)
        }
        .environment(\.colorScheme, .dark)
        .environmentObject(vm)
        .environment(\.keyNav, vm.keys)
        .tint(prefs.accent)
    }

    @ViewBuilder private var moving: some View {
        if motion.reduced {
            // Nothing grows: the open notch fades in over the closed island, which stays under it until the end, and fades away from it.
            ZStack(alignment: .top) { island.id(vm.mode).zIndex(expanded ? 1 : 0).transition(expanded ? .opacity.animation(.easeOut(duration: 0.15)) : Self.under) }
        } else { island }
    }
    private static let under = AnyTransition.asymmetric(insertion: .identity, removal: .opacity.animation(.linear(duration: 0.02).delay(0.15)))

    private var island: some View {
        let size = vm.size
        let shape = NotchShape(top: expanded ? 10 : 6, bottom: expanded ? 24 : size.height > vm.notch.height + 20 ? 20 : size.height > vm.notch.height + 6 ? 14 : 10)
        return ZStack(alignment: .top) {
            if let c = ambient.color, prefs.d.frameMode == .live { IslandFrame(color: c, outline: NotchShape(top: shape.top, bottom: shape.bottom, open: true), glows: true).transition(.opacity) }
            shape.fill(.black)
                .shadow(color: .black.opacity(expanded ? 0.45 : 0), radius: 16, y: 6)
            // In a stack of its own, so that what is going away stays inside the island. Without it SwiftUI puts it behind the
            // black shape and leaves it uncut, and icons show below the closing island.
            ZStack(alignment: .top) { content }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                // While the island opens, SwiftUI can cut this a few points beside or below the black shape. Black that is larger than
                // the island is then what shows there, and not widgets on the wallpaper.
                .background { Color.black.padding([.horizontal, .bottom], -40) }
                .clipShape(shape)
            if let c = ambient.color { IslandFrame(color: c, outline: NotchShape(top: shape.top, bottom: shape.bottom, open: true), glows: false).transition(.opacity) }
            if live.light, !expanded { IslandLight(color: prefs.accent, outline: NotchShape(top: shape.top, bottom: shape.bottom, open: true)).transition(.opacity) }
        }
        .modifier(IslandSize(size: size))
        .contentShape(Rectangle())
        .onTapGesture { if vm.mode == .closed { if live.current?.kind == .update, UpdateService.shared.stage != .moved { SettingsWindow.show(.general) } else { vm.open() } } }
        .contextMenu {
            Button(tr("Settings…")) { SettingsWindow.show() }
            Button(tr("Customize the island…")) { SettingsWindow.show(.closed, fold: "closed.layout") }
            Button(tr("Hide the island") + (prefs.d.hotkeys[HotKeyAction.hide.rawValue].map { "  \($0.label)" } ?? "")) { NotchManager.shared.toggleHidden() }
            Button(tr("Snooze for %d min", prefs.d.snoozeMinutes)) { NotchManager.shared.snooze() }
            if ambient.available != false { Button(tr("Scan a color")) { ColorScan.shared.start() } }
            if ambient.color != nil { Button(tr("Back to black")) { ambient.clear() } }
            Divider()
            Button(tr("Quit Karb")) { NSApp.terminate(nil) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(Motion.calm(.spring(response: 0.38, dampingFraction: 0.82)), value: size)
    }

    @ViewBuilder private var content: some View {
        switch vm.mode {
        // Waits until the icons are nearly gone, so the song's title does not lie on top of them.
        case .closed: ZStack(alignment: .top) { CollapsedView(vm: vm) }.transition(.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.18).delay(0.07)), removal: Self.leaving))
        // Each is as large as it will be in the end: laid out to the changing width, the icons would run to the middle and back.
        case .open: ExpandedView(vm: vm).frame(width: vm.openWidth, height: vm.size(.open).height, alignment: .top).transition(.asymmetric(insertion: .opacity.combined(with: .scale(scale: 0.94, anchor: .top)), removal: Self.leaving))
        case .drop: DropView(vm: vm).frame(width: vm.size(.drop).width, height: vm.size(.drop).height, alignment: .top).transition(.asymmetric(insertion: .opacity, removal: Self.leaving))
        case .snap: SnapView(vm: vm).frame(width: vm.size(.snap).width, height: vm.size(.snap).height, alignment: .top).transition(.asymmetric(insertion: .opacity, removal: Self.leaving))
        }
    }
    /// Gone before the island has become much smaller.
    private static let leaving = AnyTransition.opacity.animation(.easeOut(duration: 0.12))
}

// MARK: Collapsed strip

struct CollapsedView: View {
    @ObservedObject var vm: NotchVM
    @ObservedObject private var live = LiveCenter.shared
    @ObservedObject private var media = MediaService.shared
    @ObservedObject private var prefs = Prefs.shared
    @ObservedObject private var permissions = PermissionCenter.shared
    @ObservedObject private var downloads = Downloads.shared
    @ObservedObject private var timer = Countdown.shared
    @ObservedObject private var power = Power.shared
    @ObservedObject private var calls = Calls.shared

    var body: some View {
        if let item = live.current, let layout = vm.layout(item) {
            IslandView(layout: layout, notch: vm.notch, screen: vm.screenWidth, time: vm.barsWidth, joins: live.joinsMusic).id(item.id).transition(.swap)
        } else if let item = live.current, vm.isLarge(item) {
            VStack(spacing: 0) {
                Color.clear.frame(height: vm.notch.height)
                Group { if item.kind == .update { UpdateIsland(small: false) } else if item.kind == .download { DownloadIsland() } else if item.kind == .power { PowerIsland() } else if item.kind == .call { CallIsland() } else { TimerIsland() } }.frame(height: NotchVM.largeSize.height)
            }
            .frame(maxWidth: .infinity)
            .id(item.id + " large")
            .transition(.asymmetric(insertion: .opacity.combined(with: .scale(scale: 0.8, anchor: .top)), removal: .opacity.animation(.easeOut(duration: 0.12))))
        } else if let item = live.current {
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    left(item).frame(width: item.wing)
                    Spacer(minLength: 0)
                    right(item).frame(width: item.wing)
                }
                .frame(height: vm.notch.height)
                if let b = vm.below(item) {
                    Text(b).font(.system(size: 11, weight: .medium)).foregroundStyle(.soft(0.85)).lineLimit(1).truncationMode(item.kind == .download ? .middle : .tail)
                        .padding(.horizontal, 14).frame(height: 20)
                }
            }
            .atEdges(vm.notch.width + item.wing * 2)
            .id(item.id)
            .transition(.swap)
        }
    }

    @ViewBuilder private func left(_ i: LiveItem) -> some View {
        switch i.kind {
        case .media, .idle: EmptyView()
        case .update: UpdateIsland(small: true)
        case .download: DownloadSide(left: true)
        case .timer: TimerRing()
        case .bell: TimerDot()
        case .power, .low: PowerSide(left: true, stays: i.kind == .low)
        case .call: CallSide(left: true)
        case .permission: Image(systemName: "hand.raised.fill").glyph(prefs.accent)
        case .pomodoro: Image(systemName: PomodoroService.shared.phase.icon).glyph(prefs.accent)
        case .event(let e): RoundedRectangle(cornerRadius: 2).fill(e.color).frame(width: 4, height: 16)
        case .notice(let icon, let image, _):
            if let image { Image(nsImage: image).resizable().frame(width: 20, height: 20) } else { Image(systemName: icon).glyph(.white) }
        case .level(let icon, _): Image(systemName: icon).glyph(.white)
        }
    }

    @ViewBuilder private func right(_ i: LiveItem) -> some View {
        switch i.kind {
        case .media, .idle: EmptyView()
        case .update: UpdateLabel(small: true)
        case .download: DownloadSide(left: false)
        case .timer: TimerTime()
        case .bell: TimerLength()
        case .power, .low: PowerSide(left: false, stays: i.kind == .low)
        case .call: CallSide(left: false)
        case .permission(let n): Text("\(n)").small()
        case .pomodoro: TimelineView(.periodic(from: .now, by: 1)) { t in Text(mmss(PomodoroService.shared.left(at: t.date))).small() }
        case .event(let e): TimelineView(.periodic(from: .now, by: 15)) { t in Text("\(max(0, Int((e.start.timeIntervalSince(t.date) / 60).rounded(.up)))) min").small() }
        case .notice(_, _, let text): Text(text).small()
        case .level(_, let v): Bar(value: v, color: .white, height: 5).frame(width: 58).animation(.easeOut(duration: 0.15), value: v)
        }
    }
}

private extension Image { func glyph(_ c: Color) -> some View { font(.system(size: 13, weight: .semibold)).foregroundStyle(c) } }
private extension Text { func small() -> some View { font(.system(size: 11, weight: .semibold, design: .rounded)).monospacedDigit().foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.7) } }

/// Decorative bars; Karb does not listen to the audio itself.
/// Bars that move while music plays. Core Animation runs them outside Karb, so they cost it nothing per frame.
struct MusicBars: NSViewRepresentable {
    var color: Color
    var playing: Bool
    @ObservedObject private var motion = Motion.shared

    init(color: Color, playing: Bool) { self.color = color; self.playing = playing }

    func makeNSView(context: Context) -> BarsView { BarsView() }
    func updateNSView(_ v: BarsView, context: Context) { v.update(NSColor(color).cgColor, playing, still: motion.reduced) }

    final class BarsView: NSView {
        private let bars = (0..<4).map { _ in CALayer() }
        private(set) var playing = false
        private var still = false

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            for b in bars { layer?.addSublayer(b) }
        }
        required init?(coder: NSCoder) { nil }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        func update(_ color: CGColor, _ on: Bool, still: Bool = false) {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for b in bars where b.backgroundColor != color { b.backgroundColor = color }
            CATransaction.commit()
            if on != playing || still != self.still { playing = on; self.still = still; animate() }
        }

        override func layout() {
            super.layout()
            let w = (bounds.width - 6) / 4
            guard w > 0, bars[0].position.y != bounds.midY || bars[0].bounds.width != w else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for (i, b) in bars.enumerated() {
                b.bounds = CGRect(x: 0, y: 0, width: w, height: bounds.height * 0.25)
                b.position = CGPoint(x: CGFloat(i) * (w + 2) + w / 2, y: bounds.midY)
                b.cornerRadius = w / 2
            }
            CATransaction.commit()
            animate()
        }

        // Layers lose their animations when the view leaves its window.
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); if window != nil { animate() } }

        private func animate() {
            for (i, b) in bars.enumerated() {
                b.removeAllAnimations()
                // With Reduce motion they stand at different heights while music plays and are dots while it does not.
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                b.bounds.size.height = bounds.height * (playing && still ? [0.5, 0.95, 0.7, 0.4][i] : 0.25)
                CATransaction.commit()
                guard playing, !still, bounds.height > 0 else { continue }
                let a = CAKeyframeAnimation(keyPath: "bounds.size.height")
                a.values = [[0.35, 0.9, 0.5, 1, 0.35], [0.8, 0.4, 1, 0.55, 0.8], [0.5, 1, 0.35, 0.75, 0.5], [0.95, 0.45, 0.7, 0.35, 0.95]][i].map { bounds.height * $0 }
                a.timingFunctions = Array(repeating: CAMediaTimingFunction(name: .easeInEaseOut), count: 4)
                a.duration = [1.5, 1.25, 1.7, 1.1][i]
                a.repeatCount = .infinity
                a.isRemovedOnCompletion = false
                a.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 24)
                b.add(a, forKey: "bars")
            }
        }
        var moving: Bool { bars.allSatisfy { $0.animation(forKey: "bars") != nil } }
    }
}

// MARK: Expanded

struct ExpandedView: View {
    @ObservedObject var vm: NotchVM
    @ObservedObject private var history = LayoutHistory.shared
    @ObservedObject private var downloads = Downloads.shared
    @ObservedObject private var timer = Countdown.shared
    @ObservedObject private var calls = Calls.shared
    @ObservedObject private var prefs = Prefs.shared

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                if let picking = vm.picking { HStack(spacing: 6) {
                    IconButton(icon: "chevron.left", help: tr("Back")) { vm.stopPicking() }
                    switch picking {
                    case .widget(let pick):
                        Text(pick.title).strong(12.5).lineLimit(1)
                        if !pick.adding { PillButton(title: WidgetID.empty.title, icon: WidgetID.empty.icon) { withAnimation { pick.apply(.empty); vm.picking = nil } }.fixedSize() }
                        Spacer(minLength: 0)
                    case .app:
                        Text(tr("Add an app")).strong(12.5).lineLimit(1).fixedSize()
                        AppSearchField(search: vm.search)
                    case .action:
                        Text(tr("Add an action")).strong(12.5).lineLimit(1)
                        Spacer(minLength: 0)
                    }
                }.frame(maxWidth: .infinity) } else { HStack(spacing: 6) {
                    Image(systemName: vm.module.icon).symbolRenderingMode(.monochrome).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white).colorMultiply(prefs.accent)
                    Text(vm.module.title).strong(12.5)
                    if vm.module == .dashboard { ProfilePicker() }
                    if !prefs.isOn(vm.module) { PillButton(title: tr("Add to the bar"), icon: "plus") { withAnimation { prefs.setModule(vm.module, on: true) } }.fixedSize() }
                    Spacer(minLength: 0)
                }.frame(maxWidth: .infinity) }
                Color.clear.frame(width: vm.physical ? vm.notch.width + 12 : 20)
                HStack(spacing: 2) {
                    Spacer(minLength: 0)
                    if vm.picking == .app { PillButton(title: tr("Other…")) { if Launcher.pick() { vm.stopPicking() } }.fixedSize().padding(.trailing, 4) }
                    if vm.module != .dashboard { IconButton(icon: "macwindow", help: tr("Open in a window")) { ModuleWindow.toggle(vm.module) } }
                    if vm.arranging, vm.picking == nil, let s = history.steps.last { IconButton(icon: "arrow.uturn.backward", help: tr("Undo") + " – " + s.what) { history.undo() } }
                    IconButton(icon: "slider.horizontal.3", active: vm.arranging, help: vm.arranging ? tr("Done") : tr("Customize")) {
                        if !vm.arranging, vm.module != .dashboard, prefs.isOn(.dashboard) { vm.select(.dashboard) }
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { vm.arranging.toggle() }
                    }
                    IconButton(icon: vm.pinned ? "pin.fill" : "pin", active: vm.pinned, help: tr("Keep open")) { vm.pinned.toggle() }
                    IconButton(icon: "gearshape.fill", help: tr("Settings…")) { SettingsWindow.show() }
                }
                .frame(maxWidth: .infinity)
            }
            .padding(.horizontal, 18)
            .frame(height: max(vm.notch.height, 34))

            ModuleView(module: vm.module)
                .environment(\.keyModule, vm.module)
                .padding(.horizontal, 16)
                // The player's title and controls belong together; only lyrics need the extra room.
                .frame(maxHeight: vm.module == .media && !prefs.d.showLyrics ? vm.module.contentHeight : .infinity)
                .frame(height: vm.contentHeight)
                .id(vm.module)
                .transition(.opacity)

            TabStrip(vm: vm).frame(height: NotchVM.tabBar).padding(.top, 4)
            if vm.noticeHeight > 0 { ZStack {
                if vm.asking == .timer || vm.asking == .minutes { TimerChoice(vm: vm).transition(.opacity) } else if vm.asking == .awake { AwakeChoice(vm: vm).transition(.opacity) } else if let what = history.notice { UndoNotice(what: what).transition(.opacity) } else if vm.arranging { if vm.picking == nil { Text(tr("Drag to reorder · Right-click an icon to hide it")).dim(11).transition(.opacity) } } else if vm.strips {
                    HStack(spacing: 4) {
                        let parts = (calls.waiting ? 1 : 0) + (timer.stage != .off ? 1 : 0) + (downloads.strip ? 1 : 0)
                        if calls.waiting { CallStrip(tight: parts > 1) { vm.pinned = false; vm.close() }.transition(.opacity) }
                        if timer.stage != .off { TimerStrip(tight: parts > 1).transition(.opacity) }
                        // There is no room for three, and a download needs nobody.
                        if downloads.strip, parts < 3 { DownloadStrip(tight: parts > 1) { vm.pinned = false; vm.close() }.transition(.opacity) }
                    }.transition(.opacity)
                }
                if vm.arranging { HStack { Spacer(); PillButton(title: vm.picking == nil ? tr("Done") : tr("Cancel")) { if vm.picking != nil { vm.stopPicking() } else { withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { vm.arranging = false } } }.fixedSize() }.padding(.trailing, 16).transition(.opacity) }
            }.frame(height: vm.noticeHeight) }
        }
    }
}

struct ProfilePicker: View {
    @ObservedObject private var prefs = Prefs.shared
    var body: some View {
        Menu {
            ForEach(prefs.d.profiles) { p in Button { prefs.d.activeProfile = p.id } label: { Label(p.name, systemImage: p.icon) } }
        } label: {
            Label(prefs.currentProfile.name, systemImage: prefs.currentProfile.icon).font(.system(size: 10.5, weight: .medium))
        }
        .menuStyle(.button).buttonStyle(.plain)
        .foregroundStyle(.soft(0.8))
        .padding(.horizontal, 8).padding(.vertical, 3)
        .background(.white.opacity(0.1), in: Capsule())
        .fixedSize()
    }
}

struct TabStrip: View {
    @ObservedObject var vm: NotchVM
    @ObservedObject private var prefs = Prefs.shared
    @ObservedObject private var notes = NotificationsService.shared
    @Namespace private var ns
    @State private var drag: RowDrag?

    var body: some View {
        let shown = prefs.enabledModules, hidden = prefs.hiddenModules
        HStack(spacing: 3) {
            ForEach(Array(shown.enumerated()), id: \.element) { i, m in
                tab(m)
                    .reorderable(vm.arranging, i, shown.count, step: 35, $drag, reaches: vm.reaches) { prefs.moveModule($0, $1) }
                    .contextMenu { Button(tr("Hide %@", m.title)) { prefs.setModule(m, on: false); if vm.module == m, let f = prefs.enabledModules.first { vm.select(f) } } }
            }
            if vm.arranging, !hidden.isEmpty {
                Menu { ForEach(hidden) { m in Button { prefs.setModule(m, on: true) } label: { Label(m.title, systemImage: m.icon) } } } label: { Image(systemName: "plus") }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width: 28, height: 24).accessibilityLabel(tr("Add a module"))
            } else if !hidden.isEmpty {
                // The open module always has its icon, also when it is only visiting.
                ForEach(hidden.filter { vm.showingAll || $0 == vm.module }) { m in
                    tab(m).contextMenu { Button(tr("Add to the bar")) { prefs.setModule(m, on: true) } }
                }
                Button { withAnimation(.spring(response: 0.32, dampingFraction: 0.85)) { vm.showingAll.toggle() } } label: {
                    Image(systemName: vm.showingAll ? "chevron.left" : "ellipsis").font(.system(size: 12, weight: .medium)).foregroundStyle(.soft(0.6))
                        .frame(width: 32, height: 24).contentShape(Rectangle())
                }
                .buttonStyle(.notch)
                .help(vm.showingAll ? tr("Show less") : tr("More modules"))
                .accessibilityLabel(vm.showingAll ? tr("Show less") : tr("More modules"))
            }
        }
        .padding(3)
        .background(.white.opacity(0.06), in: Capsule())
        .overlay { if vm.arranging { Capsule().strokeBorder(prefs.accent.opacity(0.7), style: StrokeStyle(lineWidth: 1, dash: [4, 3])) } }
    }

    private func tab(_ m: ModuleID) -> some View {
        let on = vm.module == m
        return Button { vm.select(m) } label: {
            Image(systemName: m.icon)
                .symbolRenderingMode(.monochrome)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white).colorMultiply(on ? .black : .white).opacity(on ? 1 : 0.6)
                .frame(width: 32, height: 24)
                .background { if on { Capsule().fill(prefs.accent).matchedGeometryEffect(id: "tab", in: ns) } }
                .overlay(alignment: .topTrailing) {
                    if m == .notifications, notes.unread > 0, !on { Circle().fill(.red).frame(width: 6, height: 6).offset(x: -5, y: 2) }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.notch)
        .help(m.title)
        .accessibilityLabel(m.title)
    }
}

// MARK: Drop and snap overlays

struct DropView: View {
    @ObservedObject var vm: NotchVM
    @ObservedObject private var prefs = Prefs.shared

    var body: some View {
        let tiles = DropRunner.tiles
        VStack(spacing: 8) {
            Color.clear.frame(height: vm.notch.height - 4)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: max(1, min(tiles.count, 7))), spacing: 8) {
                ForEach(tiles) { t in
                    let on = vm.dropHover == t.id
                    VStack(spacing: 6) {
                        Image(systemName: t.action.icon).font(.system(size: 20, weight: .medium)).frame(height: 24)
                        Text(t.title).font(.system(size: 10.5, weight: .medium)).lineLimit(1).minimumScaleFactor(0.8).padding(.horizontal, 5)
                    }
                    .foregroundStyle(on ? .black : .white)
                    .frame(maxWidth: .infinity).frame(height: 80)
                    .background(on ? AnyShapeStyle(prefs.accent) : AnyShapeStyle(.white.opacity(0.08)), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .scaleEffect(on && !Motion.shared.reduced ? 1.04 : 1)
                    .animation(Motion.calm(.spring(response: 0.25, dampingFraction: 0.7)), value: on)
                    .onDrop(of: [.fileURL], isTargeted: Binding(get: { on }, set: { vm.dropHover = $0 ? t.id : (vm.dropHover == t.id ? nil : vm.dropHover) })) { providers in
                        loadURLs(providers) { DropRunner.run(t, $0) }
                        vm.close()
                        return true
                    }
                }
            }
            .padding(.horizontal, 16)
        }
    }
}

@MainActor func loadURLs(_ providers: [NSItemProvider], _ done: @escaping @MainActor ([URL]) -> Void) {
    Task { @MainActor in
        var out: [URL] = []
        for p in providers {
            let url: URL? = await withCheckedContinuation { c in _ = p.loadObject(ofClass: URL.self) { u, _ in c.resume(returning: u) } }
            if let url, url.isFileURL { out.append(url) }
        }
        done(out)
    }
}

struct SnapFrames: PreferenceKey {
    static let defaultValue: [SnapLayout: CGRect] = [:]
    static func reduce(value: inout [SnapLayout: CGRect], nextValue: () -> [SnapLayout: CGRect]) { value.merge(nextValue()) { $1 } }
}

struct SnapView: View {
    @ObservedObject var vm: NotchVM
    @ObservedObject private var prefs = Prefs.shared

    var body: some View {
        let layouts = prefs.d.snapLayouts
        VStack(spacing: 6) {
            Color.clear.frame(height: vm.notch.height - 2)
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(66), spacing: 8), count: layouts.count > 8 ? (layouts.count + 1) / 2 : max(1, layouts.count)), spacing: 8) {
                ForEach(layouts) { l in
                    let on = vm.snapHover == l
                    GeometryReader { g in
                        let i = CGRect(x: 4, y: 4, width: g.size.width - 8, height: g.size.height - 8)
                        RoundedRectangle(cornerRadius: 8).fill(.white.opacity(on ? 0.2 : 0.08))
                        RoundedRectangle(cornerRadius: 4).fill(on ? prefs.accent : .white.opacity(0.55))
                            .frame(width: i.width * l.unit.width - 1, height: i.height * l.unit.height - 1)
                            .offset(x: i.minX + i.width * l.unit.minX, y: i.minY + i.height * l.unit.minY)
                    }
                    .frame(width: 66, height: 52)
                    .scaleEffect(on && !Motion.shared.reduced ? 1.06 : 1)
                    .animation(Motion.calm(.spring(response: 0.22, dampingFraction: 0.7)), value: on)
                    .background(GeometryReader { g in Color.clear.preference(key: SnapFrames.self, value: [l: g.frame(in: .named("root")).insetBy(dx: -4, dy: -4)]) })
                    .accessibilityLabel(l.title)
                }
            }
        }
        .onPreferenceChange(SnapFrames.self) { f in MainActor.assumeIsolated { vm.snapFrames = f } }
    }
}

/// A crisp coloured line around the black island. The live mode adds a soft light, drawn behind the island
/// so the inside stays black.
struct IslandFrame: View {
    static let width: CGFloat = 2.5
    let color: Color
    let outline: NotchShape
    let glows: Bool
    var body: some View {
        outline.stroke(color, style: StrokeStyle(lineWidth: Self.width, lineCap: .round, lineJoin: .round))
            .shadow(color: glows ? color.opacity(0.9) : .clear, radius: 6, y: 1)
            .shadow(color: glows ? color.opacity(0.55) : .clear, radius: 14, y: 3)
            .allowsHitTesting(false)
    }
}

