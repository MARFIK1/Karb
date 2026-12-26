import AVFoundation
import Charts
import SwiftUI
import Translation

struct ModuleView: View {
    let module: ModuleID
    var body: some View {
        switch module {
        case .dashboard: DashboardModule()
        case .media: MediaModule()
        case .calendar: CalendarModule()
        case .todo: TodoModule()
        case .notes: NotesModule()
        case .pomodoro: PomodoroModule()
        case .dayProgress: DayModule()
        case .screenTime: ScreenTimeModule()
        case .health: HealthModule()
        case .weather: WeatherModule()
        case .notifications: NotificationsModule()
        case .aiCoding: AICodingModule()
        case .codeHosting: CodeHostingModule()
        case .translation: TranslationModule()
        case .shelf: ShelfModule()
        case .bluetooth: BluetoothModule()
        case .system: SystemModule()
        }
    }
}

let palette: [Color] = [Color(hex: "#FF8A4C"), Color(hex: "#4C9BFF"), Color(hex: "#4CD08A"), Color(hex: "#C77DFF"), Color(hex: "#FFD24C"), Color(hex: "#FF5C7A"), Color(hex: "#5CE1E6"), .gray]

/// Some modules collect nothing while they are out of the bar, so opening one from "…" says so.
struct AsleepState: View {
    let module: ModuleID
    var body: some View {
        EmptyState(icon: module.icon, text: tr("%@ works only while it is in the bar.", module.title), button: tr("Add to the bar")) { Prefs.shared.setModule(module, on: true) }
    }
}

struct ScreenTimeModule: View {
    @ObservedObject private var s = ScreenTimeService.shared
    @ObservedObject private var prefs = Prefs.shared
    var body: some View {
        if prefs.d.screenTimeOn, !prefs.countsScreenTime { AsleepState(module: .screenTime) }
        else if s.apps.isEmpty { EmptyState(icon: "hourglass", text: prefs.d.screenTimeOn ? tr("Counting has started. Come back in a minute.") : tr("Screen Time is turned off in Settings.")) } else {
            let cats = Array(s.categories.prefix(8))
            HStack(alignment: .top, spacing: 20) {
                VStack(spacing: 8) {
                    UsageDonut(line: 20).frame(width: 130, height: 130)
                    Text(tr("%d app switches", s.today.switches)).dim(11)
                }
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(cats.enumerated()), id: \.offset) { i, c in
                        HStack(spacing: 6) { Circle().fill(palette[i % palette.count]).frame(width: 7, height: 7); Text(c.name).font(.system(size: 11)).foregroundStyle(.white).lineLimit(1); Spacer(minLength: 4); Text(durationText(c.seconds)).dim(10.5) }
                    }
                    Spacer(minLength: 0)
                    Chart(Array(s.today.hours.enumerated()), id: \.offset) { h, v in BarMark(x: .value("h", h), y: .value("m", v / 60)).foregroundStyle(prefs.accent) }
                        .chartYAxis(.hidden).chartXScale(domain: -0.5...23.5)
                        .chartXAxis { AxisMarks(values: [0, 6, 12, 18]) { v in AxisValueLabel { Text("\(v.as(Int.self) ?? 0)").dim(9) } } }
                        .frame(height: 56)
                }.frame(width: 190)
                ScrollView(showsIndicators: false) { VStack(spacing: 7) { ForEach(s.apps.prefix(20)) { a in
                    HStack(spacing: 8) {
                        AppIcon(id: a.id, size: 20)
                        VStack(alignment: .leading, spacing: 3) {
                            HStack { Text(a.name).strong(11.5); Spacer(); Text(durationText(a.seconds)).dim(10.5) }
                            Bar(value: a.seconds / max(s.apps[0].seconds, 1), color: prefs.accent, height: 3)
                        }
                    }
                } }.keepsScroll("apps") }
            }.padding(.vertical, 8)
        }
    }
}

struct UsageDonut: View {
    var line: CGFloat = 14
    @ObservedObject private var s = ScreenTimeService.shared
    var body: some View {
        Chart(Array(s.categories.prefix(8).enumerated()), id: \.offset) { i, c in
            SectorMark(angle: .value("t", c.seconds), innerRadius: .ratio(0.72), angularInset: 1.5).cornerRadius(3).foregroundStyle(palette[i % palette.count])
        }
        .chartLegend(.hidden)
        .overlay(Text(durationText(s.total)).font(.system(size: line * 0.75, weight: .semibold, design: .rounded)).foregroundStyle(.white).minimumScaleFactor(0.6).lineLimit(1).padding(line))
    }
}

struct AppIcon: View {
    let id: String
    var size: CGFloat
    var body: some View {
        if let u = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) { Image(nsImage: NSWorkspace.shared.icon(forFile: u.path)).resizable().frame(width: size, height: size) } else {
            RoundedRectangle(cornerRadius: size * 0.25).fill(.white.opacity(0.15)).frame(width: size, height: size).overlay(Text(String(id.prefix(1))).font(.system(size: size * 0.5, weight: .bold)).foregroundStyle(.white))
        }
    }
}

struct HealthRings: View {
    @ObservedObject private var h = HealthService.shared
    @ObservedObject private var prefs = Prefs.shared
    var size: CGFloat
    var body: some View {
        let t = h.today, w = size * 0.1
        ZStack {
            Ring(value: Double(t.breaks) / Double(max(1, prefs.d.breakGoal)), color: Color(hex: "#4CD08A"), width: w)
            Ring(value: Double(t.water) / Double(max(1, prefs.d.waterGoal)), color: Color(hex: "#4C9BFF"), width: w).padding(w * 1.35)
            Ring(value: t.mindful / Double(max(1, prefs.d.mindfulGoal)), color: Color(hex: "#C77DFF"), width: w).padding(w * 2.7)
        }.frame(width: size, height: size)
    }
}

struct HealthModule: View {
    @ObservedObject private var h = HealthService.shared
    @ObservedObject private var prefs = Prefs.shared
    @Kept("health.chart") private var chart = false
    var body: some View {
        if let s = h.session { SessionView(session: s) } else {
            HStack(spacing: 24) {
                HealthRings(size: 140)
                if chart {
                    Chart {
                        ForEach(0..<7, id: \.self) { i in
                            let d = Calendar.current.date(byAdding: .day, value: i - 6, to: .now)!, x = h.days[d.dayKey] ?? HealthDay(), l = d.day(.dateTime.weekday(.abbreviated))
                            BarMark(x: .value("d", l), y: .value("n", x.breaks)).position(by: .value("k", "b")).foregroundStyle(Color(hex: "#4CD08A"))
                            BarMark(x: .value("d", l), y: .value("n", x.water)).position(by: .value("k", "w")).foregroundStyle(Color(hex: "#4C9BFF"))
                            BarMark(x: .value("d", l), y: .value("n", x.mindful)).position(by: .value("k", "m")).foregroundStyle(Color(hex: "#C77DFF"))
                        }
                    }.chartLegend(.hidden).padding(.vertical, 12)
                } else {
                    VStack(alignment: .leading, spacing: 9) {
                        row("figure.walk", "#4CD08A", tr("Breaks"), "\(h.today.breaks) / \(prefs.d.breakGoal)")
                        HStack { row("drop.fill", "#4C9BFF", tr("Water"), "\(h.today.water) / \(prefs.d.waterGoal)"); IconButton(icon: "minus", size: 10, box: 20, help: tr("Remove a glass")) { h.today.water = max(0, h.today.water - 1) }; IconButton(icon: "plus", size: 10, box: 20, help: tr("Add a glass")) { h.today.water += 1 } }
                        row("wind", "#C77DFF", tr("Mindful minutes"), "\(Int(h.today.mindful)) / \(prefs.d.mindfulGoal)")
                        Text(tr("%@ since your last break", durationText(h.activeSinceBreak)) + " · " + tr("Streak: %d days", h.streak)).dim(10.5).padding(.top, 2)
                    }.frame(maxWidth: .infinity)
                    VStack(alignment: .leading, spacing: 8) {
                        PillButton(title: tr("Movement break"), icon: "figure.walk") { h.begin(.movement) }
                        PillButton(title: tr("Breathing"), icon: "wind") { h.begin(.breathing) }
                        PillButton(title: tr("Stretch"), icon: "figure.flexibility") { h.begin(.stretch) }
                        PillButton(title: tr("Rest your eyes"), icon: "eye") { EyeBreak.show() }
                    }
                }
                IconButton(icon: "chart.bar.fill", active: chart, help: tr("Last 7 days")) { withAnimation { chart.toggle() } }.frame(maxHeight: .infinity, alignment: .top).padding(.top, 8)
            }.frame(maxHeight: .infinity)
        }
    }
    private func row(_ i: String, _ c: String, _ t: String, _ v: String) -> some View {
        HStack(spacing: 8) { Image(systemName: i).font(.system(size: 12)).foregroundStyle(Color(hex: c)).frame(width: 16); Text(t).font(.system(size: 12)).foregroundStyle(.white); Spacer(); Text(v).strong(12).monospacedDigit() }
    }
}

struct SessionView: View {
    let session: HealthService.Session
    @ObservedObject private var h = HealthService.shared
    @ObservedObject private var prefs = Prefs.shared
    @ObservedObject private var motion = Motion.shared
    private var stretches: [String] { [tr("Roll your shoulders slowly"), tr("Tilt your head left, then right"), tr("Reach both arms overhead"), tr("Twist gently to each side"), tr("Stretch your wrists")] }
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30)) { t in
            let e = t.date.timeIntervalSince(h.sessionStart)
            HStack(spacing: 40) {
                if session == .breathing {
                    let c = e.truncatingRemainder(dividingBy: 12), s = c < 4 ? c / 4 : c < 6 ? 1 : 1 - (c - 6) / 6
                    // With Reduce motion the circle gets brighter and darker instead of growing.
                    let d = motion.reduced ? 110 : 60 + 70 * s
                    Circle().fill(Color(hex: "#C77DFF").opacity(motion.reduced ? 0.1 + 0.5 * s : 0.35)).overlay(Circle().stroke(Color(hex: "#C77DFF"), lineWidth: 2)).frame(width: d, height: d).frame(width: 140, height: 140)
                    label(c < 4 ? tr("Breathe in") : c < 6 ? tr("Hold") : tr("Breathe out"), e)
                } else {
                    let total = session == .movement ? 180.0 : 100.0
                    Ring(value: 1 - e / total, color: Color(hex: "#4CD08A"), width: 9).overlay(Text(mmss(total - e)).font(.system(size: 24, weight: .semibold, design: .rounded)).foregroundStyle(.white)).frame(width: 130, height: 130)
                    label(session == .movement ? tr("Stand up and walk around") : stretches[min(4, max(0, Int(e / 20)))], e)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .task(id: session) {
            guard session != .breathing else { return }
            try? await Task.sleep(for: .seconds(session == .movement ? 180 : 100))
            if !Task.isCancelled { h.end() }
        }
    }
    private func label(_ s: String, _ e: Double) -> some View {
        VStack(alignment: .leading, spacing: 10) { Text(s).strong(20); Text(mmss(e)).dim(12).monospacedDigit(); PillButton(title: tr("Finish"), prominent: true) { h.end() } }.frame(width: 300, alignment: .leading)
    }
}

struct WeatherModule: View {
    @ObservedObject private var w = WeatherService.shared
    @ObservedObject private var prefs = Prefs.shared
    @Kept("weather.search") private var query = ""
    @Kept("weather.places") private var places: [Place] = []
    @Kept("weather.searching") private var searching = false
    var body: some View {
        if !w.configured || searching {
            VStack(spacing: 8) {
                HStack {
                    DarkField(placeholder: tr("Type a city"), text: $query, icon: "magnifyingglass") { Task { places = await WeatherService.search(query) } }
                    PillButton(title: tr("Use my location"), icon: "location.fill") { w.useLocation(); searching = false }
                    if w.configured { IconButton(icon: "xmark", help: tr("Close")) { searching = false } }
                }
                ScrollView { VStack(spacing: 3) { ForEach(places) { p in
                    Button { w.choose(p); searching = false; places = [] } label: { HStack { Text(p.name).strong(); Text(p.detail).dim(); Spacer() }.padding(6).contentShape(Rectangle()) }.buttonStyle(.notch)
                } } }
                if let e = w.error { Text(e).dim() }
            }.padding(.vertical, 8)
        } else if let f = w.forecast {
            VStack(spacing: 10) {
                HStack(spacing: 14) {
                    Image(systemName: Forecast.symbol(f.code, day: f.isDay)).symbolRenderingMode(.multicolor).font(.system(size: 34))
                    Text("\(Int(f.temp.rounded()))°").font(.system(size: 38, weight: .medium, design: .rounded)).foregroundStyle(.white)
                    VStack(alignment: .leading, spacing: 1) {
                        Button { searching = true } label: { HStack(spacing: 4) { Text(prefs.d.weatherCity).strong(13); Image(systemName: "chevron.down").font(.system(size: 8)).foregroundStyle(.soft(0.7)) } }.buttonStyle(.notch)
                        Text(Forecast.text(f.code) + " · " + tr("feels like %d°", Int(f.feels.rounded()))).font(.system(size: 11)).foregroundStyle(.soft(0.85)).lineLimit(1)
                    }
                    Spacer()
                    VStack(alignment: .leading, spacing: 3) { chip("humidity.fill", "\(f.humidity)%"); chip("wind", "\(Int(f.wind)) km/h") }
                    VStack(alignment: .leading, spacing: 3) { chip("sun.max.fill", "UV \(Int(f.uv.rounded()))"); chip("gauge.medium", "\(Int(f.pressure)) hPa") }
                    VStack(alignment: .leading, spacing: 3) { chip("sunrise.fill", f.sunrise.clock); chip("sunset.fill", f.sunset.clock) }
                }
                HStack(spacing: 0) {
                    ForEach(f.hours.prefix(8)) { h in cell(h.time.day(.dateTime.hour()), Forecast.symbol(h.code, day: h.day), "\(Int(h.temp.rounded()))°", h.rain >= 20 ? "\(h.rain)%" : " ") }
                    Rectangle().fill(.white.opacity(0.25)).frame(width: 1, height: 50).padding(.horizontal, 6)
                    ForEach(f.days.prefix(7)) { d in cell(d.date.day(.dateTime.weekday(.abbreviated)), Forecast.symbol(d.code), "\(Int(d.hi.rounded()))°", "\(Int(d.lo.rounded()))°") }
                }
            }
            .padding(14).frame(maxHeight: .infinity)
            .background(LinearGradient(colors: Forecast.sky(f.code, day: f.isDay), startPoint: .top, endPoint: .bottom), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .padding(.vertical, 4)
        } else { EmptyState(icon: "cloud", text: w.error ?? tr("Loading the forecast…"), button: w.error == nil ? nil : tr("Try again")) { Task { await w.refresh() } } }
    }
    private func chip(_ i: String, _ t: String) -> some View { HStack(spacing: 4) { Image(systemName: i).font(.system(size: 9.5)).frame(width: 13); Text(t).font(.system(size: 10.5, weight: .medium)).monospacedDigit() }.foregroundStyle(.soft(0.9)) }
    private func cell(_ a: String, _ s: String, _ b: String, _ c: String) -> some View {
        VStack(spacing: 3) { Text(a).font(.system(size: 9.5)).opacity(0.8).lineLimit(1); Image(systemName: s).symbolRenderingMode(.multicolor).font(.system(size: 14)).frame(height: 17); Text(b).font(.system(size: 11, weight: .semibold)); Text(c).font(.system(size: 9)).opacity(0.7) }.foregroundStyle(.white).frame(maxWidth: .infinity)
    }
}

struct NotificationsModule: View {
    @ObservedObject private var n = NotificationsService.shared
    @ObservedObject private var prefs = Prefs.shared
    @State private var trusted = AX.trusted || Demo.active
    var body: some View {
        Group {
            if !prefs.isOn(.notifications) { AsleepState(module: .notifications) }
            else if !trusted { EmptyState(icon: "bell.badge", text: tr("To collect notifications here, Karb needs Accessibility access. It reads banners only while they are on screen."), button: tr("Allow in System Settings")) { AX.ask() } }
            else if n.items.isEmpty { EmptyState(icon: "bell", text: tr("No notifications yet. New ones will appear here.")) }
            else {
                VStack(spacing: 6) {
                    HStack { Text(tr("%d notifications", n.items.count)).dim(); Spacer(); PillButton(title: tr("Clear all")) { withAnimation { n.items = []; n.unread = 0 } } }
                    ScrollView(showsIndicators: false) { VStack(spacing: 6) { ForEach(n.items) { i in
                        HStack(spacing: 10) {
                            if let img = i.icon { Image(nsImage: img).resizable().frame(width: 28, height: 28) } else { Image(systemName: "app.badge").font(.system(size: 18)).foregroundStyle(.soft(0.6)).frame(width: 28) }
                            VStack(alignment: .leading, spacing: 1) { Text(i.title).strong(); Text(i.body).font(.system(size: 11)).foregroundStyle(.soft(0.7)).lineLimit(2) }
                            Spacer(minLength: 0)
                            Text(i.date.clock).dim(10)
                            IconButton(icon: "xmark", size: 9, box: 20, help: tr("Dismiss")) { withAnimation { n.items.removeAll { $0.id == i.id } } }
                        }.card(12, padding: 8).onTapGesture { n.open(i) }.keyTarget { n.open(i) }
                    } }.keepsScroll("notifications") }
                }.padding(.vertical, 6)
            }
        }
        .task { while !trusted, !Task.isCancelled { try? await Task.sleep(for: .seconds(1)); trusted = AX.trusted } }
    }
}

struct AICodingModule: View {
    private static let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.anthropic.claudefordesktop")
    @ObservedObject private var permissions = PermissionCenter.shared
    @ObservedObject private var s = AISessions.shared
    @ObservedObject private var prefs = Prefs.shared
    @Kept("session") private var selected: String? = nil
    var body: some View {
        Group {
            if let ask = permissions.pending.first { PermissionCard(ask: ask, waiting: permissions.pending.count - 1).id(ask.id) }
            else if s.sessions.isEmpty { EmptyState(icon: "terminal", text: tr("Claude Code sessions from the last 3 days will appear here.")) } else {
                let cur = s.sessions.first { $0.id == selected } ?? s.sessions[0]
                HStack(spacing: 14) {
                    ScrollView(showsIndicators: false) { VStack(spacing: 4) { ForEach(s.sessions) { x in
                        HStack(spacing: 8) {
                            Circle().fill(x.status.color).frame(width: 8, height: 8)
                            VStack(alignment: .leading, spacing: 1) { Text(x.title).strong(11.5); Text("\(x.project) · \(x.status.text)").dim(10) }
                            Spacer(minLength: 0)
                        }.padding(8).background(.white.opacity(x.id == cur.id ? 0.13 : 0.001), in: RoundedRectangle(cornerRadius: 9)).onTapGesture { selected = x.id }.keyTarget { selected = x.id }
                    } }.keepsScroll("sessions") }.frame(width: 250)
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(cur.project).strong(); if !cur.branch.isEmpty, cur.branch != "HEAD" { Label(cur.branch, systemImage: "arrow.triangle.branch").font(.system(size: 10)).foregroundStyle(.soft(0.55)).lineLimit(1) }
                            Spacer()
                            // This is a view of the sessions; writing happens in Claude itself.
                            if let app = Self.app { PillButton(title: tr("Open Claude"), icon: "arrow.up.forward.app") { NSWorkspace.shared.openApplication(at: app, configuration: .init()) } }
                            IconButton(icon: "folder", help: tr("Show in Finder")) { NSWorkspace.shared.open(URL(fileURLWithPath: cur.cwd)) }
                        }
                        ScrollView(showsIndicators: false) { VStack(spacing: 6) { ForEach(cur.messages) { m in
                            Text(m.text).font(.system(size: 11)).foregroundStyle(.soft(0.92)).textSelection(.enabled).lineLimit(12)
                                .padding(8).background(m.fromUser ? prefs.accent.opacity(0.25) : .white.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
                                .frame(maxWidth: .infinity, alignment: m.fromUser ? .trailing : .leading)
                        } } }.defaultScrollAnchor(.bottom)
                    }
                }.padding(.vertical, 6)
            }
        }.onAppear { s.retain() }.onDisappear { s.release() }
    }
}

struct CodeHostingModule: View {
    @ObservedObject private var c = CodeHosting.shared
    @ObservedObject private var prefs = Prefs.shared
    var body: some View {
        if !prefs.isOn(.codeHosting) { AsleepState(module: .codeHosting) }
        else if !c.configured { EmptyState(icon: "arrow.triangle.pull", text: tr("See pull requests that wait for your review. Add a GitHub or GitLab token in Settings."), button: tr("Open Settings")) { SettingsWindow.show(.tools, fold: SettingsTool.code.fold) } } else {
            VStack(spacing: 6) {
                HStack { Text(tr("%d waiting for you", c.items.filter { !$0.mine }.count)).dim(); if let e = c.error { Text(e).font(.system(size: 10)).foregroundStyle(.orange).lineLimit(1) }; Spacer(); IconButton(icon: "arrow.clockwise", active: c.loading, help: tr("Refresh")) { Task { await c.refresh() } } }
                if c.items.isEmpty { EmptyState(icon: "checkmark.seal", text: tr("Nothing to review.")) } else {
                    ScrollView(showsIndicators: false) { VStack(spacing: 5) { ForEach(c.items) { i in
                        HStack(spacing: 10) {
                            Image(systemName: i.mine ? "person.fill" : "eye.fill").font(.system(size: 11)).foregroundStyle(i.mine ? .soft(0.5) : .green).frame(width: 16)
                            VStack(alignment: .leading, spacing: 1) { Text(i.title).strong(); Text("\(i.repo) #\(i.number) · \(i.author)").dim(10.5) }
                            Spacer()
                            if i.draft { Text(tr("Draft")).dim(10) }
                            Text(i.updated, format: .relative(presentation: .numeric, unitsStyle: .narrow)).dim(10)
                        }.card(11, padding: 8).onTapGesture { NSWorkspace.shared.open(i.url) }.keyTarget { NSWorkspace.shared.open(i.url) }
                    } }.keepsScroll("reviews") }
                }
            }.padding(.vertical, 6)
        }
    }
}

let languages = ["en", "pl", "de", "fr", "es", "it", "pt", "nl", "uk", "cs", "ja", "ko", "zh", "tr", "ar"]
func languageName(_ c: String) -> String { c == "auto" ? tr("Detect") : (appLocale.localizedString(forLanguageCode: c) ?? c).capitalized }

struct TranslationModule: View {
    @ObservedObject private var prefs = Prefs.shared
    @Kept("translate.from", .text) private var input = Demo.active ? "Good morning! The meeting moved to 3 pm." : ""
    @Kept("translate.to", .text) private var output = Demo.active ? "Dzień dobry! Spotkanie przesunięto na 15:00." : ""
    @State private var busy = false
    @State private var error: String?
    @State private var request = 0
    var body: some View {
        VStack(spacing: 8) {
            HStack {
                Picker("", selection: $prefs.d.translateFrom) { ForEach(["auto"] + languages, id: \.self) { Text(languageName($0)).tag($0) } }.labelsHidden().frame(width: 150)
                IconButton(icon: "arrow.left.arrow.right", help: tr("Swap languages")) {
                    if prefs.d.translateFrom != "auto" { swap(&prefs.d.translateFrom, &prefs.d.translateTo) }
                    if !output.isEmpty { (input, output) = (output, input) }
                }
                Picker("", selection: $prefs.d.translateTo) { ForEach(languages, id: \.self) { Text(languageName($0)).tag($0) } }.labelsHidden().frame(width: 150)
                Spacer()
                if let error { Text(error).font(.system(size: 10)).foregroundStyle(.orange).lineLimit(1) }
                PillButton(title: busy ? tr("Translating…") : tr("Translate"), prominent: true, action: go)
            }.controlSize(.small)
            HStack(spacing: 10) {
                TextEditor(text: $input).font(.system(size: 13)).foregroundStyle(.white).scrollContentBackground(.hidden).card(padding: 8).keyField()
                ZStack(alignment: .bottomTrailing) {
                    ScrollView { Text(output).font(.system(size: 13)).foregroundStyle(.white).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }.card(padding: 10)
                    if !output.isEmpty { IconButton(icon: "doc.on.doc", help: tr("Copy")) { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(output, forType: .string) }.padding(6) }
                }
            }
        }
        .padding(.vertical, 6)
        .background {
            if #available(macOS 15, *) {
                AppleTranslator(request: request, text: input, from: prefs.d.translateFrom, to: prefs.d.translateTo) { r in
                    busy = false
                    switch r { case .success(let t): output = t; case .failure(let e): error = e.localizedDescription }
                }
            }
        }
    }
    private func go() {
        guard !busy, !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        error = nil
        busy = true
        if prefs.d.translateProvider == .apple {
            if #available(macOS 15, *) { request += 1 } else { busy = false; error = tr("Apple translation needs macOS 15. Choose Ollama or OpenAI in Settings.") }
        } else {
            Task {
                do { output = try await LLMTranslator.translate(input, from: prefs.d.translateFrom, to: prefs.d.translateTo) } catch { self.error = error.localizedDescription }
                busy = false
            }
        }
    }
}

/// On-device translation. The framework only hands out sessions through a view modifier.
@available(macOS 15, *) struct AppleTranslator: View {
    let request: Int
    let text: String, from: String, to: String
    let done: @MainActor (Result<String, Error>) -> Void
    @State private var config: TranslationSession.Configuration?
    var body: some View {
        Color.clear
            .onChange(of: request) {
                let s = from == "auto" ? nil : Locale.Language(identifier: from), t = Locale.Language(identifier: to)
                if config?.source == s, config?.target == t { config?.invalidate() } else { config = .init(source: s, target: t) }
            }
            .translationTask(config) { session in
                do { let r = try await session.translate(text); done(.success(r.targetText)) } catch { done(.failure(error)) }
            }
    }
}

struct ShelfModule: View {
    @ObservedObject private var s = ShelfStore.shared
    var body: some View {
        HStack(spacing: 10) {
            if s.files.isEmpty { EmptyState(icon: "tray.and.arrow.down", text: tr("Drag files onto the notch and pick Shelf. Drag them out when you need them.")) } else {
                ScrollView(.horizontal, showsIndicators: false) { HStack(spacing: 10) { ForEach(s.files, id: \.self) { ShelfItem(url: $0) } } }
                VStack(spacing: 8) {
                    IconButton(icon: "dot.radiowaves.left.and.right", help: "AirDrop") { DropRunner.run(DropTile(action: .airdrop), s.files) }
                    IconButton(icon: "doc.zipper", help: tr("Zip")) { DropRunner.run(DropTile(action: .zip), s.files) }
                    IconButton(icon: "xmark.circle", help: tr("Clear the shelf")) { withAnimation { s.clear() } }
                }
            }
        }
        .frame(maxHeight: .infinity)
        .onDrop(of: [.fileURL], isTargeted: nil) { p in loadURLs(p) { s.add($0) }; return true }
        .onAppear { if !Demo.active { s.prune() } }
    }
}

struct ShelfItem: View {
    let url: URL
    @ObservedObject private var s = ShelfStore.shared
    @State private var hover = false
    var body: some View {
        VStack(spacing: 6) {
            Image(nsImage: s.thumbs[url] ?? NSWorkspace.shared.icon(for: .init(filenameExtension: url.pathExtension) ?? .data)).resizable().aspectRatio(contentMode: .fit).frame(width: 62, height: 62)
            Text(url.lastPathComponent).font(.system(size: 10.5)).foregroundStyle(.soft(0.85)).lineLimit(2).multilineTextAlignment(.center).frame(width: 88, height: 28, alignment: .top)
        }
        .padding(8).background(.white.opacity(hover ? 0.12 : 0.05), in: RoundedRectangle(cornerRadius: 14))
        .overlay(alignment: .topTrailing) { if hover { IconButton(icon: "xmark.circle.fill", size: 13, box: 22, help: tr("Remove from the shelf")) { withAnimation { s.remove(url) } } } }
        .onHover { hover = $0 }
        .onDrag { NSItemProvider(contentsOf: url) ?? NSItemProvider() }
        .onTapGesture(count: 2) { NSWorkspace.shared.open(url) }.keyTarget { NSWorkspace.shared.open(url) }
        .help(url.path)
    }
}

struct BluetoothModule: View {
    @ObservedObject private var b = BluetoothService.shared
    var body: some View {
        Group {
            if !b.allowed { EmptyState(icon: "headphones", text: tr("Connect your headphones and see battery levels."), button: tr("Allow Bluetooth")) { b.enable() } }
            else if !b.on { EmptyState(icon: "headphones", text: tr("Bluetooth is off."), button: tr("Turn on")) { Task { await b.setPower(true) } } }
            else if b.devices.isEmpty { EmptyState(icon: "headphones", text: tr("No devices yet. Add one in Bluetooth settings."), button: tr("Open Bluetooth settings")) { b.openSettings() } }
            else {
                let list = LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: b.devices.count > 3 ? 2 : 1), spacing: 6) { ForEach(b.devices) { row($0) } }
                ViewThatFits(in: .vertical) { list; ScrollView(showsIndicators: false) { list } }.frame(maxHeight: .infinity)
            }
        }
        .task { if b.allowed, !Demo.active { await b.refresh() } }
    }

    private func row(_ d: BTDevice) -> some View {
        let busy = b.busy.contains(d.id)
        return HStack(spacing: 10) {
            Image(systemName: d.icon).font(.system(size: 17)).foregroundStyle(.soft(d.connected ? 1 : 0.6)).frame(width: 26)
            VStack(alignment: .leading, spacing: 1) { Text(d.name).strong(12).lineLimit(1); status(d, busy).font(.system(size: 10.5)).lineLimit(1) }
            Spacer(minLength: 4)
            if !d.connected || !d.isInput {
                PillButton(title: d.connected ? tr("Disconnect") : tr("Connect")) { Task { await b.toggle(d) } }.fixedSize().disabled(busy).opacity(busy ? 0.4 : 1)
                    .accessibilityLabel(d.connected ? tr("Disconnect %@", d.name) : tr("Connect %@", d.name))
            }
        }
        .padding(.horizontal, 12).frame(height: 44)
        .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func status(_ d: BTDevice, _ busy: Bool) -> Text {
        if busy { return Text(tr("Connecting…")).foregroundStyle(.soft(0.55)) }
        if b.failed == d.id { return Text(tr("No answer. Is it on and nearby?")).foregroundStyle(.orange) }
        if !d.connected { return Text(tr("Not connected")).foregroundStyle(.soft(0.55)) }
        // A battery level already says that it is connected.
        return d.levels.isEmpty ? Text(tr("Connected")).foregroundStyle(.soft(0.55)) : d.levels.enumerated().reduce(Text("")) { t, e in
            let l = e.element
            return t + Text(e.offset == 0 ? "" : "  ·  ").foregroundStyle(.soft(0.35)) + Text((l.0.isEmpty ? "" : (l.0 == BTDevice.box ? tr("Case") : l.0) + " ") + "\(l.1)%").foregroundStyle(l.1 <= 20 ? .red : .soft(0.85))
        }
    }
}

struct SystemModule: View {
    @ObservedObject private var s = SystemMonitor.shared
    @ObservedObject private var prefs = Prefs.shared
    var body: some View {
        HStack(spacing: 10) {
            tile("cpu", "CPU", "\(Int(s.cpu * 100))%") {
                Chart(Array(s.cpuHistory.enumerated()), id: \.offset) { i, v in AreaMark(x: .value("t", i), y: .value("v", v)).foregroundStyle(prefs.accent.opacity(0.3)); LineMark(x: .value("t", i), y: .value("v", v)).foregroundStyle(prefs.accent) }
                    .chartXAxis(.hidden).chartYAxis(.hidden).chartYScale(domain: 0...1)
            }
            tile("memorychip", tr("Memory"), "\(Int(s.memUsed / s.memTotal * 100))%") { gauge(s.memUsed / s.memTotal, "\(gb(s.memUsed)) / \(gb(s.memTotal)) GB") }
            tile("internaldrive", tr("Storage"), "\(gb(s.diskFree)) GB") { gauge(1 - s.diskFree / s.diskTotal, tr("free of %@ GB", gb(s.diskTotal))) }
            tile("network", tr("Network"), "") { VStack(alignment: .leading, spacing: 6) { Label(rate(s.netIn), systemImage: "arrow.down").foregroundStyle(.green); Label(rate(s.netOut), systemImage: "arrow.up").foregroundStyle(prefs.accent) }.font(.system(size: 12, weight: .semibold)).frame(maxWidth: .infinity, alignment: .leading) }
            if let b = s.battery { tile(b.charging ? "battery.100percent.bolt" : "battery.75percent", tr("Battery"), "\(b.percent)%") { gauge(Double(b.percent) / 100, b.charging ? tr("Charging") : b.onAC ? tr("Plugged in") : tr("On battery")) } }
        }
        .padding(.vertical, 10).onAppear { s.retain() }.onDisappear { s.release() }
    }
    private func gauge(_ v: Double, _ t: String) -> some View { VStack(alignment: .leading, spacing: 6) { Bar(value: v, color: prefs.accent, height: 6); Text(t).dim(10) } }
    private func gb(_ b: Double) -> String { String(format: b < 100e9 ? "%.1f" : "%.0f", b / 1e9) }
    private func rate(_ b: Double) -> String { b > 1e6 ? String(format: "%.1f MB/s", b / 1e6) : String(format: "%.0f KB/s", b / 1e3) }
    private func tile<C: View>(_ i: String, _ t: String, _ v: String, @ViewBuilder _ c: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) { HStack(spacing: 5) { Image(systemName: i).font(.system(size: 11)).foregroundStyle(.soft(0.6)); Text(t).dim(11) }; if !v.isEmpty { Text(v).font(.system(size: 20, weight: .semibold, design: .rounded)).monospacedDigit().foregroundStyle(.white) }; Spacer(minLength: 0); c() }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading).card(14, padding: 11)
    }
}
