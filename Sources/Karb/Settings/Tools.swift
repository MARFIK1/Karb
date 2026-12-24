import SwiftUI

/// The modules that have settings of their own, each folded into one row.
enum SettingsTool: String, CaseIterable, Identifiable {
    case weather, pomodoro, health, day, screenTime, tasks, translation, ai, code
    var id: String { rawValue }
    var module: ModuleID {
        switch self {
        case .weather: .weather
        case .pomodoro: .pomodoro
        case .health: .health
        case .day: .dayProgress
        case .screenTime: .screenTime
        case .tasks: .todo
        case .translation: .translation
        case .ai: .aiCoding
        case .code: .codeHosting
        }
    }
    var forDevelopers: Bool { module.forDevelopers }
    var fold: String { "tools." + rawValue }
}

struct ToolsPane: View {
    @ObservedObject private var prefs = Prefs.shared
    var body: some View {
        Section { ForEach(SettingsTool.allCases.filter { !$0.forDevelopers }, content: fold) }
        if prefs.d.developerMode { Section(tr("Programming tools")) { ForEach(SettingsTool.allCases.filter(\.forDevelopers), content: fold) } }
    }

    private func fold(_ t: SettingsTool) -> some View {
        Fold(id: t.fold, title: t.module.title, icon: t.module.icon, value: t == .weather ? prefs.d.weatherCity : "") {
            switch t {
            case .weather: WeatherRows()
            case .pomodoro: pomodoro
            case .health: health
            case .day: day
            case .screenTime:
                Toggle(tr("Count time spent in apps"), isOn: $prefs.d.screenTimeOn)
                Caption(tr("Usage stays in a file on this Mac."))
            case .tasks: Stepper(tr("Keep deleted tasks for %d days", prefs.d.trashDays), value: $prefs.d.trashDays, in: 1...365)
            case .translation: TranslationRows()
            case .ai: AIRows()
            case .code: CodeRows()
            }
        }
    }

    @ViewBuilder private var pomodoro: some View {
        Stepper(tr("Focus: %d min", prefs.d.pomoWork), value: $prefs.d.pomoWork, in: 1...120)
        Stepper(tr("Short break: %d min", prefs.d.pomoShort), value: $prefs.d.pomoShort, in: 1...60)
        Stepper(tr("Long break: %d min", prefs.d.pomoLong), value: $prefs.d.pomoLong, in: 1...90)
        Stepper(tr("Long break after %d sessions", prefs.d.pomoCycles), value: $prefs.d.pomoCycles, in: 1...10)
        Toggle(tr("Start the next phase automatically"), isOn: $prefs.d.pomoAutoStart)
        Toggle(tr("Play a sound"), isOn: $prefs.d.pomoSound)
    }
    @ViewBuilder private var day: some View {
        Stepper(tr("Day starts at %d:00", prefs.d.dayStart), value: $prefs.d.dayStart, in: 0...22)
        Stepper(tr("Day ends at %d:00", prefs.d.dayEnd), value: $prefs.d.dayEnd, in: 1...24)
        Toggle(tr("Show events"), isOn: $prefs.d.dayShowEvents)
        Toggle(tr("Show tasks"), isOn: $prefs.d.dayShowTasks)
    }
    @ViewBuilder private var health: some View {
        Toggle(tr("Remind me to take breaks"), isOn: $prefs.d.healthReminders)
        Stepper(tr("Every %d min of work", prefs.d.breakEvery), value: $prefs.d.breakEvery, in: 10...180, step: 5)
        Toggle(tr("Eye breaks (20-20-20, full screen)"), isOn: $prefs.d.eyeBreaks)
        Stepper(tr("Eye break every %d min", prefs.d.eyeEvery), value: $prefs.d.eyeEvery, in: 10...120, step: 5)
        Stepper(tr("Goal: %d breaks", prefs.d.breakGoal), value: $prefs.d.breakGoal, in: 1...20)
        Stepper(tr("Goal: %d glasses of water", prefs.d.waterGoal), value: $prefs.d.waterGoal, in: 1...20)
        Stepper(tr("Goal: %d mindful minutes", prefs.d.mindfulGoal), value: $prefs.d.mindfulGoal, in: 1...60)
    }
}

struct WeatherRows: View {
    @ObservedObject private var prefs = Prefs.shared
    @State private var q = ""
    @State private var found: [Place] = []
    var body: some View {
        LabeledContent(tr("City"), value: prefs.d.weatherCity.isEmpty ? "–" : prefs.d.weatherCity)
        HStack { TextField(tr("Type a city"), text: $q).onSubmit(search); Button(tr("Search"), action: search) }
        ForEach(found) { p in Button("\(p.name), \(p.detail)") { WeatherService.shared.choose(p); found = []; q = "" }.buttonStyle(.link) }
        Button(tr("Use my location")) { WeatherService.shared.useLocation() }
        Picker(tr("Units"), selection: Binding(get: { prefs.d.fahrenheit }, set: { prefs.d.fahrenheit = $0; Task { await WeatherService.shared.refresh() } })) { Text("°C").tag(false); Text("°F").tag(true) }
        Caption(tr("Forecasts come from Open-Meteo. Only the approximate coordinates are sent."))
    }
    private func search() { Task { found = await WeatherService.search(q) } }
}

struct TokenField: View {
    let title: String, account: String
    var changed: () -> Void = {}
    @State private var value = ""
    @State private var saved = false
    var body: some View {
        LabeledContent(title) { HStack {
            SecureField("", text: $value, prompt: Text(saved ? tr("Saved in Keychain") : tr("Paste a token"))).labelsHidden().frame(width: 200)
            Button(tr("Save")) { Keychain.set(value, account); value = ""; saved = Keychain.get(account) != nil; changed() }.disabled(value.isEmpty)
            if saved { Button(tr("Remove")) { Keychain.set("", account); saved = false; changed() } }
        } }.onAppear { if !Demo.active { saved = Keychain.get(account) != nil } }
    }
}

struct CodeRows: View {
    @ObservedObject private var prefs = Prefs.shared
    private func changed() { CodeHosting.shared.updateTokens(); Task { await CodeHosting.shared.refresh() } }
    var body: some View {
        Toggle(tr("Show GitHub pull requests"), isOn: $prefs.d.githubOn)
        TokenField(title: tr("%@ token", "GitHub"), account: "github", changed: changed)
        Toggle(tr("Show GitLab merge requests"), isOn: $prefs.d.gitlabOn)
        TextField(tr("GitLab address"), text: $prefs.d.gitlabURL)
        TokenField(title: tr("%@ token", "GitLab"), account: "gitlab", changed: changed)
        Toggle(tr("Include the ones I opened"), isOn: $prefs.d.includeMyPRs)
        Caption(tr("A read-only token is enough. Tokens are kept in the macOS Keychain."))
    }
}

struct TranslationRows: View {
    @ObservedObject private var prefs = Prefs.shared
    var body: some View {
        Picker(tr("Translate with"), selection: $prefs.d.translateProvider) { Text(tr("Apple (on this Mac, free)")).tag(TranslateProvider.apple); Text(tr("Ollama (on this Mac, free)")).tag(TranslateProvider.ollama); Text(tr("OpenAI or compatible")).tag(TranslateProvider.openai) }
        if prefs.d.translateProvider == .ollama { TextField(tr("Address"), text: $prefs.d.ollamaURL); TextField(tr("Model"), text: $prefs.d.ollamaModel) }
        if prefs.d.translateProvider == .openai { TextField(tr("Address"), text: $prefs.d.openaiURL); TextField(tr("Model"), text: $prefs.d.openaiModel); TokenField(title: tr("API key"), account: "openai") }
    }
}
