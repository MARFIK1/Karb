import SwiftUI

/// One question at a time. The buttons wake up a moment after a question appears, so a click
/// meant for the previous one cannot answer it.
struct PermissionCard: View {
    let ask: PermissionAsk
    let waiting: Int
    @ObservedObject private var prefs = Prefs.shared
    @State private var ready = Demo.active
    @Kept private var reason: String

    init(ask: PermissionAsk, waiting: Int) {
        self.ask = ask
        self.waiting = waiting
        _reason = Kept(wrappedValue: "", "reason \(ask.id)", .text)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
                Image(systemName: "hand.raised.fill").foregroundStyle(prefs.accent)
                Text(tr("Claude Code wants to use %@", ask.tool)).strong(13)
                Text(ask.cwd).dim(10.5).truncationMode(.head).help(ask.cwd)
                Spacer(minLength: 4)
                if waiting > 0 { Text(tr("%d more waiting", waiting)).dim(10.5) }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 7) {
                    if ask.fields.isEmpty { Text(tr("No details were sent.")).dim() }
                    ForEach(ask.fields) { f in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(f.name).font(.system(size: 9.5, weight: .semibold)).foregroundStyle(.soft(0.45))
                            Text(f.value).font(.system(size: 11.5, design: .monospaced)).foregroundStyle(.white).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .scrollIndicators(.visible)
            .card(12, padding: 9)
            HStack(spacing: 8) {
                DarkField(placeholder: tr("Reason for denying (optional)"), text: $reason)
                PillButton(title: tr("Answer in Claude Code")) { PermissionCenter.shared.answer(ask.id, .pass) }.help(tr("Hands the question back without an answer"))
                PillButton(title: tr("Deny"), icon: "xmark") { PermissionCenter.shared.answer(ask.id, .deny(reason.trimmingCharacters(in: .whitespacesAndNewlines))) }
                PillButton(title: tr("Allow once"), icon: "checkmark", prominent: true) { PermissionCenter.shared.answer(ask.id, .allow) }
            }
            .disabled(!ready).opacity(ready ? 1 : 0.45)
        }
        .padding(.vertical, 6)
        .task { try? await Task.sleep(for: .milliseconds(700)); if !Task.isCancelled { ready = true } }
    }
}

struct AIRows: View {
    @ObservedObject private var prefs = Prefs.shared
    @ObservedObject private var center = PermissionCenter.shared
    @State private var state = HookInstaller.State.off
    @State private var error: String?

    var body: some View {
        Group {
            LabeledContent(tr("Answer permission questions in the notch")) {
                switch state {
                case .off: Button(tr("Turn on")) { change { try HookInstaller().install() } }
                case .on: Button(tr("Turn off")) { change { try HookInstaller().remove() } }
                case .moved: Button(tr("Repair")) { change { try HookInstaller().install() } }
                case .unreadable: Text(tr("Unavailable")).foregroundStyle(.secondary)
                }
            }
            if state == .moved { Text(tr("Karb was moved, so Claude Code cannot find it.")).font(.caption).foregroundStyle(.orange) }
            if state == .on, !center.listening { Text(tr("Karb is not listening. Restart it.")).font(.caption).foregroundStyle(.orange) }
            if let error { Text(error).font(.caption).foregroundStyle(.orange) }
            Toggle(tr("Play a sound when Claude Code asks"), isOn: $prefs.d.aiSound)
            Caption(tr("Turning this on adds a PermissionRequest hook to ~/.claude/settings.json and keeps a copy next to it. Karb never answers by itself: without a click, after 5 minutes, or when Karb is closed, Claude Code asks as usual."))
        }.onAppear { if !Demo.active { state = HookInstaller().state } }
    }

    private func change(_ f: () throws -> Void) {
        do { try f(); error = nil } catch { self.error = error.localizedDescription }
        state = HookInstaller().state
    }
}
