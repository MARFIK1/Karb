import SwiftUI

/// Small shared building blocks for the dark notch surface.
extension View {
    func card(_ radius: CGFloat = 12, padding: CGFloat = 10) -> some View {
        self.padding(padding).background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
}

private struct Lively: ViewModifier {
    let on: Bool, icon: String, push: CGFloat, clicks: Int
    func body(content: Content) -> some View {
        if on {
            content.contentTransition(.symbolEffect(.replace)).animation(Motion.calm(.spring(response: 0.3, dampingFraction: 0.7)), value: icon)
                .keyframeAnimator(initialValue: CGFloat(0), trigger: clicks) { v, x in v.offset(x: x) } keyframes: { _ in
                    SpringKeyframe(push, duration: 0.13)
                    SpringKeyframe(0, duration: 0.4, spring: .bouncy)
                }
        } else { content }
    }
}

struct IconButton: View {
    let icon: String
    var size: CGFloat = 12
    var box: CGFloat = 24
    var active = false
    var help = ""
    /// Another symbol grows out of the old one, and a click pushes the symbol this many points aside for a moment.
    var lively = false, push: CGFloat = 0
    let action: () -> Void
    @State private var hover = false
    @State private var clicks = 0
    @ObservedObject private var prefs = Prefs.shared

    var body: some View {
        Button { if push != 0, !Motion.shared.reduced { clicks += 1 }; action() } label: {
            Image(systemName: icon)
                .font(.system(size: size, weight: .semibold))
                .modifier(Lively(on: lively, icon: icon, push: push, clicks: clicks))
                .foregroundStyle(active ? prefs.accent : .soft(hover ? 1 : 0.7))
                .frame(width: box, height: box)
                .background(.white.opacity(hover ? 0.14 : 0), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.notch)
        .onHover { hover = $0 }
        .help(help)
        .accessibilityLabel(help.isEmpty ? icon : help)
    }
}

struct PillButton: View {
    let title: String
    var icon: String?
    var prominent = false
    let action: () -> Void
    @State private var hover = false
    @ObservedObject private var prefs = Prefs.shared

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let icon { Image(systemName: icon) }
                Text(title).lineLimit(1)
            }
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(prominent ? .black : .white)
            .padding(.horizontal, 11)
            .padding(.vertical, 5)
            .background(prominent ? AnyShapeStyle(prefs.accent.opacity(hover ? 0.85 : 1)) : AnyShapeStyle(.white.opacity(hover ? 0.2 : 0.12)), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.notch)
        .onHover { hover = $0 }
    }
}

struct Ring: View {
    var value: Double
    var color: Color
    var width: CGFloat = 5

    var body: some View {
        ZStack {
            Circle().stroke(color.opacity(0.2), lineWidth: width)
            Circle().trim(from: 0, to: min(max(value, 0), 1))
                .stroke(color, style: StrokeStyle(lineWidth: width, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .padding(width / 2)
        .animation(.easeOut(duration: 0.4), value: value)
    }
}

struct Bar: View {
    var value: Double
    var color: Color = .white
    var height: CGFloat = 5

    var body: some View {
        GeometryReader { g in
            Capsule().fill(.white.opacity(0.15))
                .overlay(alignment: .leading) {
                    Capsule().fill(color).frame(width: g.size.width * min(max(value, 0), 1))
                }
                .clipShape(Capsule())
        }
        .frame(height: height)
    }
}

struct EmptyState: View {
    let icon: String
    let text: String
    var button: String?
    /// Not a closure of its own, so that a trailing closure always belongs to the main button.
    var second: (title: String, action: () -> Void)?
    var action: () -> Void = {}

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: icon).font(.system(size: 22)).foregroundStyle(.soft(0.35))
            Text(text).font(.system(size: 12)).foregroundStyle(.soft(0.6))
                .multilineTextAlignment(.center).frame(maxWidth: 380)
            HStack(spacing: 8) {
                if let button { PillButton(title: button, prominent: true, action: action) }
                if let second { PillButton(title: second.title, action: second.action) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct DarkField: View {
    let placeholder: String
    @Binding var text: String
    var icon: String?
    var onSubmit: () -> Void = {}

    var body: some View {
        HStack(spacing: 6) {
            if let icon { Image(systemName: icon).font(.system(size: 11)).foregroundStyle(.soft(0.5)) }
            TextField("", text: $text, prompt: Text(placeholder).foregroundStyle(.soft(0.4)))
                .textFieldStyle(.plain).font(.system(size: 12)).foregroundStyle(.white).onSubmit(onSubmit)
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .keyField()
    }
}

extension ShapeStyle where Self == Color {
    /// Grey for text and symbols on black. It gets lighter with larger text.
    @MainActor static func soft(_ o: Double) -> Color { .white.opacity(o + (1 - o) * Prefs.shared.d.textSize.lift) }
}

@MainActor extension Text {
    func dim(_ size: CGFloat = 11) -> some View { font(.system(size: size)).foregroundStyle(.soft(0.55)).lineLimit(1) }
    func strong(_ size: CGFloat = 12) -> some View { font(.system(size: size, weight: .semibold)).foregroundStyle(.white).lineLimit(1) }
}
