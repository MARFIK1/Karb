import SwiftUI

/// What the island says about files on their way: that one has started, and that it is here.
struct DownloadIsland: View {
    @ObservedObject private var d = Downloads.shared
    @ObservedObject private var meter = Downloads.shared.meter
    @ObservedObject private var prefs = Prefs.shared

    /// The ring was small for most of the time, so the large one comes back whole and only then turns into a check mark.
    @State private var ticked = false

    private var here: Bool { d.news == .done }
    var body: some View {
        HStack(spacing: 13) {
            DoneRing(value: here ? 1 : meter.now.part ?? 0, done: here && ticked, color: prefs.accent, pace: 0.5) { FallingArrow() }
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white).truncationMode(.middle)
                Text(detail).font(.system(size: 11.5)).monospacedDigit().foregroundStyle(.soft(0.7))
            }
            .lineLimit(1)
            .frame(minWidth: 128, alignment: .leading)
        }
        .padding(.horizontal, 22).padding(.bottom, 6)
        .accessibilityElement(children: .combine)
        .task(id: here) {
            guard here else { ticked = false; return }
            if !Motion.shared.reduced { try? await Task.sleep(for: .milliseconds(280)) }
            if !Task.isCancelled { ticked = true }
        }
    }
    private var title: String { here ? d.done?.title ?? "" : meter.now.name ?? DownloadStrip.heading(d.count) }
    private var detail: String {
        if here { return d.done?.bytes.map { "\(tr("Done")) · \(Downloads.size($0))" } ?? tr("Done") }
        let size = meter.now.total.map { Downloads.size($0) } ?? meter.now.amount
        return meter.now.remaining.map { "\(size) · \($0)" } ?? size
    }
}

/// Falls into the ring again and again. With Reduce motion it stands still.
private struct FallingArrow: View {
    @ObservedObject private var motion = Motion.shared
    var body: some View {
        if motion.reduced || Demo.active { arrow } else {
            arrow.phaseAnimator([0, 1, 2]) { v, p in v.offset(y: CGFloat(p - 1) * 8).opacity(p == 1 ? 1 : 0) } animation: { p in
                switch p { case 1: .easeOut(duration: 0.4); case 2: .easeIn(duration: 0.35).delay(0.25); default: nil }
            }
            // Its own pace is only for the fall, and not for the way to its place.
            .geometryGroup()
        }
    }
    private var arrow: some View { Image(systemName: "arrow.down").font(.system(size: 18, weight: .semibold)).foregroundStyle(.white) }
}

/// Beside the camera, in place of the music bars, and in the strip of the open notch.
struct DownloadRing: View {
    var size: CGFloat = 16
    @ObservedObject private var d = Downloads.shared
    @ObservedObject private var meter = Downloads.shared.meter
    @ObservedObject private var prefs = Prefs.shared
    var body: some View {
        UpdateRing(value: meter.now.part ?? 0, size: size, line: 2.2, color: prefs.accent, pace: 0.5) {
            Image(systemName: "arrow.down").font(.system(size: size * 0.48, weight: .heavy)).foregroundStyle(.white)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(meter.now.name ?? DownloadStrip.heading(d.count)) \(meter.now.percent)")
    }
}

/// The two sides of the camera when nothing else is going on, and when a window leaves no room below it.
struct DownloadSide: View {
    let left: Bool
    @ObservedObject private var d = Downloads.shared
    @ObservedObject private var meter = Downloads.shared.meter
    @ObservedObject private var prefs = Prefs.shared
    var body: some View {
        if d.news == .done {
            if left {
                Image(systemName: "checkmark").font(.system(size: 9, weight: .heavy)).foregroundStyle(.black).frame(width: 17, height: 17).background(prefs.accent, in: Circle())
                    .transition(.scale(scale: 0.4).combined(with: .opacity))
            } else { label(d.done?.bytes.map { Downloads.size($0) } ?? tr("Done")) }
        } else if left { DownloadRing() } else { label(meter.now.percent) }
    }
    private func label(_ s: String) -> some View {
        Text(s).font(.system(size: 11, weight: .semibold, design: .rounded)).monospacedDigit().foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.7).padding(.horizontal, 6)
    }
}

/// At the bottom of the open notch: what is on its way, and the file that has just arrived.
struct DownloadStrip: View {
    /// Shares the place with a timer.
    var tight = false
    var close: () -> Void
    @ObservedObject private var d = Downloads.shared
    @ObservedObject private var meter = Downloads.shared.meter
    @ObservedObject private var prefs = Prefs.shared

    static func heading(_ n: Int) -> String { n > 1 ? tr("Downloading %d files", n) : tr("Downloading") }

    var body: some View {
        HStack(spacing: 22) {
            if d.count > 0 {
                HStack(spacing: 8) {
                    DownloadRing()
                    if !tight { name(meter.now.name ?? Self.heading(d.count)) }
                    // Next to a file that is already here there is room for less.
                    Text(d.done == nil && !tight ? [meter.now.amount, meter.now.remaining].compactMap { $0 }.joined(separator: " · ") : meter.now.percent).monospacedDigit().dim(11).fixedSize()
                    if d.canCancel { PillButton(title: tr("Cancel")) { d.cancel() }.fixedSize() }
                }.transition(.opacity)
            }
            if let done = d.done {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill").font(.system(size: 14)).foregroundStyle(.black, prefs.accent)
                    name(done.title)
                    if let b = done.bytes { Text(Downloads.size(b)).monospacedDigit().dim(11).fixedSize() }
                    // The file opens under the island, which would only be in the way.
                    if done.files.count == 1 { PillButton(title: tr("Open"), prominent: true) { d.open(); close() }.fixedSize() }
                    if !tight || d.count == 0 { PillButton(title: tr("Show in Finder")) { d.reveal(); close() }.fixedSize() }
                }.transition(.opacity)
            }
        }
        .padding(.horizontal, 18)
    }
    private func name(_ s: String) -> some View { Text(s).strong(11.5).truncationMode(.middle) }
}
