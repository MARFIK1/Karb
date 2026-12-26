import SwiftUI

/// What the island says when a video call from the calendar is about to begin, with the way into it.
struct CallIsland: View {
    @ObservedObject private var calls = Calls.shared
    /// Stays while the island closes over it.
    @State private var last: EventItem?

    var body: some View {
        HStack(spacing: 13) {
            if let e = calls.call ?? last {
                CallRing(event: e, size: 42, line: 2.6)
                VStack(alignment: .leading, spacing: 1) {
                    Text(Calls.title(e)).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                    CallTime(event: e).font(.system(size: 11.5)).foregroundStyle(.soft(0.7))
                }
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                if !calls.joined { JoinButton(place: "large").transition(.scale(scale: 0.6).combined(with: .opacity)) }
            }
        }
        .padding(.leading, 20).padding(.trailing, 18).padding(.bottom, 6)
        .onAppear { last = calls.call }
        .onChange(of: calls.call) { _, new in if let new { last = new } }
    }
    /// As wide as what the island says about batteries.
    static let extra = PowerIsland.extra
}

/// Both sides of the camera: the ring, and the button.
struct CallSide: View {
    let left: Bool
    @ObservedObject private var calls = Calls.shared
    @State private var last: EventItem?
    var body: some View {
        ZStack {
            if left { if let e = calls.call ?? last { CallRing(event: e, size: 17, line: 2.2) } } else if calls.joined {
                Text(tr("Opening…")).font(.system(size: 11, weight: .semibold, design: .rounded)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.7).padding(.horizontal, 5).transition(.swap)
            } else { JoinButton(small: true, place: "side").transition(.swap) }
        }
        .onAppear { last = calls.call }
    }
}

/// At the bottom of the open notch.
struct CallStrip: View {
    /// Shares the place with a timer or downloads.
    var tight = false
    var close: () -> Void
    @ObservedObject private var calls = Calls.shared
    var body: some View {
        if let e = calls.call {
            HStack(spacing: 8) {
                CallRing(event: e, size: 17, line: 2.2)
                Text(Calls.title(e)).strong(11.5).truncationMode(.tail)
                if !tight { CallTime(event: e).font(.system(size: 11)).foregroundStyle(.soft(0.55)).lineLimit(1).fixedSize() }
                // The call opens under the island, which would only be in the way.
                PillButton(title: tr("Join"), prominent: true) { close(); calls.join() }.fixedSize()
                PillButton(title: tr("Not now")) { calls.dismiss() }.fixedSize()
            }
            .padding(.horizontal, 18)
        }
    }
}

/// Wakes up every second before the start and every minute after it.
struct CallClock: TimelineSchedule {
    let start: Date
    var on = true
    func entries(from first: Date, mode: TimelineScheduleMode) -> AnyIterator<Date> {
        var next: Date? = first
        return AnyIterator {
            guard let now = next else { return nil }
            next = nil
            if on {
                let left = start.timeIntervalSince(now)
                if left > 0.001 { next = start.addingTimeInterval(-(left - 0.001).rounded(.down)) } else { next = start.addingTimeInterval(((-left + 0.001) / 60).rounded(.down) * 60 + 60) }
            }
            return now
        }
    }
}

private struct CallTime: View {
    let event: EventItem
    @ObservedObject private var calls = Calls.shared
    @ObservedObject private var display = Display.shared
    var body: some View {
        TimelineView(CallClock(start: event.start, on: display.seen)) { t in
            ZStack(alignment: .leading) {
                if calls.joined { Text(tr("Opening %@…", Calls.service(event))).transition(.swap) } else { Text(Calls.detail(event, at: max(t.date, .now))).monospacedDigit().transition(.swap) }
            }
        }
    }
}

/// Empties until the start, and is full again when the call begins.
private struct CallRing: View {
    let event: EventItem, size: CGFloat, line: CGFloat
    @ObservedObject private var calls = Calls.shared
    @ObservedObject private var display = Display.shared
    @ObservedObject private var prefs = Prefs.shared
    var body: some View {
        TimelineView(CallClock(start: event.start, on: display.seen)) { t in
            let left = event.start.timeIntervalSince(max(t.date, .now)), begun = left <= 0, done = calls.joined
            // Already on its way to where it is a second later.
            UpdateRing(value: begun || done ? 1 : max(0, min(1, (left - 1) / Calls.before)), size: size, line: line, color: prefs.accent, pace: begun || done ? 0.5 : 1, back: !done) {
                Image(systemName: done ? "checkmark" : "video.fill").font(.system(size: size * (size > 20 ? 0.4 : 0.42), weight: .semibold)).foregroundStyle(.white)
                    .contentTransition(.symbolEffect(.replace))
            }
            .background { if begun, !done { Wave(color: prefs.accent, times: 3) } }
        }
        .accessibilityHidden(true)
    }
}

/// Opens the call. The notch stays as it is while the pointer rests here, or the button would be gone before the click.
struct JoinButton: View {
    var small = false
    /// Where it is, because one can still be on its way out while the next one comes.
    let place: String
    @EnvironmentObject private var vm: NotchVM
    @ObservedObject private var calls = Calls.shared
    @ObservedObject private var prefs = Prefs.shared
    @State private var hover = false

    /// The word has another length in every language.
    nonisolated static func width(small: Bool) -> CGFloat {
        let font = NSFont.systemFont(ofSize: small ? 11 : 12.5, weight: .semibold), around: CGFloat = small ? 20 : 28
        let word: CGFloat = (tr("Join") as NSString).size(withAttributes: [.font: font]).width
        return (word + around).rounded(.up)
    }

    var body: some View {
        Button { calls.join() } label: {
            Text(tr("Join")).font(.system(size: small ? 11 : 12.5, weight: .semibold)).foregroundStyle(.black).lineLimit(1).fixedSize()
                .frame(width: Self.width(small: small), height: small ? 20 : 27)
                .background(prefs.accent.opacity(hover ? 0.85 : 1), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.notch)
        .scaleEffect(hover ? 1.05 : 1)
        .animation(Motion.calm(.spring(response: 0.25, dampingFraction: 0.6)), value: hover)
        .onHover { hover = $0 }
        .accessibilityLabel(calls.call.map { "\(tr("Join the call")): \(Calls.title($0))" } ?? tr("Join the call"))
        .background { GeometryReader { g in Color.clear.onAppear { vm.joins[place] = g.frame(in: .named("root")) }.onChange(of: g.frame(in: .named("root"))) { _, f in vm.joins[place] = f } } }
        .onDisappear { vm.joins[place] = nil }
    }
}
