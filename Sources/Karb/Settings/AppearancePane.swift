import SwiftUI

/// Colours in one place, with a preview that follows every change.
struct AppearancePane: View {
    /// All of them are readable on black and under black symbols.
    static let accents: [(name: String, hex: String)] = [
        ("Orange", "#FF8A4C"), ("Yellow", "#FFD24C"), ("Green", "#4CD08A"), ("Blue", "#4C9BFF"), ("Purple", "#C77DFF"), ("Pink", "#FF5C7A"), ("White", "#F2F2F2"),
    ]
    @ObservedObject private var prefs = Prefs.shared
    @ObservedObject private var ambient = AmbientColorService.shared
    @ObservedObject private var media = MediaService.shared
    @State private var sample = 0

    var body: some View {
        Section { preview.listRowInsets(EdgeInsets()) }
        Section {
            HStack(spacing: 12) {
                ForEach(Self.accents, id: \.hex) { a in swatch(tr(a.name), a.hex) }
                Spacer(minLength: 0)
                Text(tr("Custom")).accessibilityHidden(true)
                ColorPicker(tr("Custom"), selection: Binding(get: { prefs.chosenAccent }, set: { prefs.d.accentHex = $0.readableOnBlack.hexString }), supportsOpacity: false).labelsHidden()
            }
            .padding(.vertical, 4)
        } header: { Text(tr("Color")) } footer: {
            if prefs.d.frameMode == .cover, prefs.d.coverButtons { Text(tr("Right now the cover's color comes first. You will see this one when nothing plays, or after choosing Frame only below.")) }
        }
        Section {
            HStack(alignment: .top, spacing: 8) { ForEach(FrameMode.allCases, id: \.self, content: option) }.fixedSize(horizontal: false, vertical: true).padding(.vertical, 4)
            details
        } header: { Text(tr("Frame around the notch")) } footer: {
            if prefs.d.frameMode == .live { Text(tr("Hold a phone or anything colorful at the camera for a second. Karb reads the True Tone light sensor, not the camera. When it is dark, scan instead: the screen lights the object for up to 10 seconds.")) }
        }
        Section {
            Picker(tr("Text size"), selection: $prefs.d.textSize) { ForEach(TextSize.allCases, id: \.self) { Text($0.title).tag($0) } }.pickerStyle(.segmented)
        } footer: { Text(tr("Covers, icons and buttons on the island grow with the text. It takes a little more of the screen.")) }
        Section {
            Fold(id: "appearance.size", title: tr("More: size"), value: "2") {
                LabeledContent(tr("Width")) { Slider(value: $prefs.d.widthScale, in: 0.95...1.3); Text("\(Int((prefs.d.widthScale * 100).rounded()))%").monospacedDigit().frame(width: 40) }
                LabeledContent(tr("Move down")) { Slider(value: $prefs.d.verticalNudge, in: -5...10, step: 1); Text("\(Int(prefs.d.verticalNudge)) pt").monospacedDigit().frame(width: 40) }
            }
        }
    }

    // MARK: Choices

    private func swatch(_ name: String, _ hex: String) -> some View {
        let on = prefs.d.accentHex.caseInsensitiveCompare(hex) == .orderedSame
        return Button { prefs.d.accentHex = hex } label: {
            Circle().fill(Color(hex: hex)).overlay(Circle().strokeBorder(.primary.opacity(0.15)))
                .frame(width: 24, height: 24)
                .padding(4)
                .overlay { if on { Circle().strokeBorder(.primary, lineWidth: 2) } }
                .contentShape(Circle())
        }
        .buttonStyle(.plain).help(name).accessibilityLabel(name).accessibilityAddTraits(on ? .isSelected : [])
    }

    private func title(_ m: FrameMode) -> String {
        switch m {
        case .off: tr("None")
        case .accent: tr("Same color")
        case .cover: tr("From the cover")
        case .saved: tr("My own")
        case .live: tr("Held at the notch")
        }
    }
    private func icon(_ m: FrameMode) -> String {
        switch m {
        case .off: "circle.slash"
        case .accent: "paintpalette"
        case .cover: "opticaldisc"
        case .saved: "eyedropper"
        case .live: "iphone"
        }
    }

    private func option(_ m: FrameMode) -> some View {
        let on = prefs.d.frameMode == m
        return Button {
            // Black would look as if the choice did nothing.
            if m == .saved, prefs.d.frameColor.isEmpty { prefs.d.frameColor = prefs.d.accentHex }
            prefs.d.frameMode = m
        } label: {
            VStack(spacing: 5) {
                Image(systemName: icon(m)).font(.system(size: 16)).frame(height: 20)
                Text(title(m)).font(.callout).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(on ? .primary : .secondary)
            .padding(.vertical, 10).padding(.horizontal, 4)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(on ? Color.accentColor : .primary.opacity(0.1), lineWidth: on ? 2 : 1) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }

    @ViewBuilder private var details: some View {
        switch prefs.d.frameMode {
        case .off: note(tr("All black, like the notch itself."))
        case .accent: note(tr("The frame uses the color chosen above."))
        case .cover:
            Picker(tr("Use the cover's color for"), selection: $prefs.d.coverButtons) {
                Text(tr("Frame only")).tag(false)
                Text(tr("Frame and buttons")).tag(true)
            }.pickerStyle(.segmented)
            note(prefs.d.coverButtons ? tr("Changes with every song. When nothing plays, the frame is black and buttons use the color chosen above.") : tr("Changes with every song. Black when nothing plays."))
        case .saved:
            ColorPicker(tr("Frame color"), selection: Binding(get: { prefs.d.frameColor.isEmpty ? .black : Color(hex: prefs.d.frameColor) }, set: { ambient.pick($0) }), supportsOpacity: false)
            scan
        case .live:
            note(tr("Reads the light sensor. Less accurate, and depends on the light in the room."))
            if ambient.available == false { Text(tr("This Mac has no color sensor that Karb can read.")).font(.caption).foregroundStyle(.orange) }
            Picker(tr("Keep the color"), selection: $prefs.d.liveKeep) {
                Text(tr("10 seconds")).tag(10)
                Text(tr("1 minute")).tag(60)
                Text(tr("10 minutes")).tag(600)
                Text(tr("Until the next one")).tag(0)
            }
            Toggle(tr("Light things up with the screen when needed"), isOn: $prefs.d.ambientLight)
            scan
        }
    }
    private func note(_ t: String) -> some View { Text(t).foregroundStyle(.secondary) }
    private var scan: some View {
        LabeledContent(tr("Read a color with the sensor")) { Button(tr("Scan a color")) { ColorScan.shared.start() }.disabled(ambient.available == false) }
    }

    // MARK: Preview

    private static let samples: [(title: String, hex: String)] = [("Midnight Harbor", "#3BB8A6"), ("Red Letter", "#E0564A"), ("Violet Hour", "#9A7BF5")]
    /// The song that plays, or an invented one.
    private var real: Bool { media.playing && media.track != nil }
    private var tint: Color { real ? media.tint : Color(hex: Self.samples[sample].hex) }
    private var frame: Color? {
        switch prefs.d.frameMode {
        case .off: nil
        case .accent: prefs.chosenAccent
        case .cover: tint
        case .saved: prefs.d.frameColor.isEmpty ? nil : Color(hex: prefs.d.frameColor)
        case .live: ambient.color
        }
    }

    private var preview: some View {
        HStack(alignment: .top, spacing: 20) {
            VStack(spacing: 10) {
                island
                if !real { Button(tr("Next song")) { withAnimation { sample = (sample + 1) % Self.samples.count } }.controlSize(.small) }
            }
            NotchPreview(d: prefs.d, frame: frame, accent: prefs.d.frameMode == .cover && prefs.d.coverButtons ? tint.readableOnBlack : nil, compact: true)
        }
        .padding(.horizontal, 18).padding(.bottom, 16)
        .frame(maxWidth: .infinity)
        .animation(.easeInOut(duration: 0.3), value: prefs.d.accentHex)
        .animation(.easeInOut(duration: 0.3), value: prefs.d.frameMode)
        .animation(.easeInOut(duration: 0.3), value: prefs.d.coverButtons)
    }

    private var island: some View {
        let shape = UnevenRoundedRectangle(bottomLeadingRadius: 18, bottomTrailingRadius: 18, style: .continuous)
        return VStack(spacing: 7) {
            HStack {
                if real, let a = media.artwork { CoverImage(image: a, side: 22).clipShape(RoundedRectangle(cornerRadius: 5)) } else {
                    RoundedRectangle(cornerRadius: 5).fill(tint).frame(width: 22, height: 22).overlay { Image(systemName: "music.note").font(.system(size: 11)).foregroundStyle(.black) }
                }
                Spacer()
                Image(systemName: "waveform").font(.system(size: 13, weight: .semibold)).foregroundStyle(tint)
            }
            Text(real ? media.track?.title ?? "" : Self.samples[sample].title).font(.system(size: 11, weight: .medium)).foregroundStyle(.white).lineLimit(1)
            Bar(value: 0.45, color: tint, height: 3)
        }
        .padding(.horizontal, 14).padding(.top, 7).padding(.bottom, 11)
        .frame(width: 190)
        .background(.black, in: shape)
        .overlay { if let frame { shape.stroke(frame, lineWidth: 2).padding(.top, -3).clipped() } }
        .accessibilityHidden(true)
    }
}
