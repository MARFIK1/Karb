import SwiftUI

/// Shows one item at a time. When `key` changes, the old one slides away to one side while the new one comes from the other.
/// Each layer keeps its own item, so what is leaving does not suddenly show the new content.
struct Sliding<Item: Equatable, Content: View>: View {
    private struct Layer: Identifiable { let id: Int, key: String; var item: Item; let from: CGFloat; var to: CGFloat? }

    private let item: Item, key: String, way: CGFloat, distance: CGFloat, shrink: CGFloat, delay: Double, alignment: Alignment
    /// The second value says that the item is leaving.
    private let content: (Item, Bool) -> Content
    @State private var layers: [Layer]

    /// `way` is 1 for forwards (to the left) and -1 for backwards.
    init(_ item: Item, key: String, way: CGFloat, distance: CGFloat, shrink: CGFloat = 0, delay: Double = 0, alignment: Alignment = .center, @ViewBuilder content: @escaping (Item, Bool) -> Content) {
        self.item = item; self.key = key; self.way = way; self.distance = distance; self.shrink = shrink; self.delay = delay; self.alignment = alignment; self.content = content
        _layers = State(initialValue: [Layer(id: 0, key: key, item: item, from: 0)])
    }

    var body: some View {
        ZStack(alignment: alignment) {
            ForEach(layers) { l in SlidingLayer(from: l.from, to: l.to, distance: distance, shrink: shrink, delay: delay) { content(l.item, l.to != nil) } }
        }
        .onChange(of: key) { turn() }
        .onChange(of: item) { if let i = layers.indices.last, layers[i].key == key { layers[i].item = item } }
    }

    private func turn() {
        for i in layers.indices where layers[i].to == nil { layers[i].to = way }
        let new = (layers.last?.id ?? 0) + 1
        layers.append(Layer(id: new, key: key, item: item, from: way))
        Task { try? await Task.sleep(for: .milliseconds(450)); layers.removeAll { $0.id < new } }
    }
}

private struct SlidingLayer<Content: View>: View {
    let from: CGFloat, to: CGFloat?, distance: CGFloat, shrink: CGFloat, delay: Double
    @ViewBuilder let content: () -> Content
    /// 1 before it comes, 0 in its place, -1 when it has gone.
    @State private var at: CGFloat?
    @ObservedObject private var motion = Motion.shared

    var body: some View {
        let calm = motion.reduced
        content()
            .modifier(Slide(at: at ?? (from == 0 ? 0 : 1), from: from, to: to ?? from, distance: calm ? 0 : distance, shrink: calm ? 0 : shrink, blur: calm ? 0 : 3))
            .allowsHitTesting(to == nil).accessibilityHidden(to != nil)
            // Without movement it still fades, so these do not go through Karb's own withAnimation.
            .onAppear { if at == nil { SwiftUI.withAnimation(calm ? .easeInOut(duration: 0.3) : .spring(response: 0.42, dampingFraction: 0.78).delay(0.07 + delay)) { at = 0 } } }
            .onChange(of: to == nil) { SwiftUI.withAnimation(calm ? .easeInOut(duration: 0.3) : .easeIn(duration: 0.22)) { at = -1 } }
    }
}

private struct Slide: ViewModifier, Animatable {
    var at: CGFloat
    let from: CGFloat, to: CGFloat, distance: CGFloat, shrink: CGFloat, blur: CGFloat
    var animatableData: CGFloat { get { at } set { at = newValue } }
    func body(content: Content) -> some View {
        let far = min(abs(at), 1)
        // The spring goes a little too far and comes back, which should not blur or fade anything.
        let seen = max(far - 0.12, 0) / 0.88
        content.blur(radius: seen * blur).opacity(1 - seen).scaleEffect(1 - shrink * far).offset(x: (at > 0 ? from : to) * distance * at)
    }
}
