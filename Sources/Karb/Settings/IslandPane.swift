import SwiftUI

/// Drag-and-drop editor for the closed island. The boxes are arranged like the island itself.
struct IslandPane: View {
    @ObservedObject private var prefs = Prefs.shared
    @State private var music = true
    @State private var full: IslandZone?
    /// Boxes and items with something dragged over them.
    @State private var over: Set<String> = []

    private var layout: IslandLayout { music ? prefs.d.musicIsland : prefs.d.idleIsland }
    private func update(_ f: (inout IslandLayout) -> Void) {
        withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { prefs.change(tr("Island changed")) { if music { f(&$0.musicIsland) } else { f(&$0.idleIsland) } } }
    }
    private func place(_ i: IslandItem, _ z: IslandZone?, before o: IslandItem? = nil) {
        var fits = true
        update { fits = $0.move(i, to: z, before: o) }
        full = fits ? nil : z
        over = []
    }

    private static var forMusic: [(String, IslandLayout)] { [(tr("Large"), .large), (tr("With progress"), .slim), (tr("Small"), .small)] }
    private static var otherwise: [(String, IslandLayout)] { [(tr("Nothing"), IslandLayout()), (tr("Clock and battery"), IslandLayout(left: [.clock], right: [.battery])), (tr("Date and weather"), IslandLayout(left: [.date], right: [.weather]))] }

    private func ready(_ title: String, _ forMusic: Bool) -> some View {
        let all = forMusic ? Self.forMusic : Self.otherwise
        return Picker(title, selection: Binding(get: { all.firstIndex { $0.1 == (forMusic ? prefs.d.musicIsland : prefs.d.idleIsland) } ?? -1 }, set: { i in
            music = forMusic
            if i < 0 { withAnimation { _ = SettingsState.shared.open.insert("closed.layout") } } else { update { $0 = all[i].1 } }
        })) {
            ForEach(all.indices, id: \.self) { Text(all[$0].0).tag($0) }
            Divider()
            Text(tr("My own layout")).tag(-1)
        }
    }

    var body: some View {
        Section(tr("What it shows")) {
            preview
            ready(tr("While music plays"), true)
            ready(tr("The rest of the time"), false)
            Picker(tr("When a window is under the island"), selection: $prefs.d.makeRoom) {
                Text(tr("Make it small")).tag(true)
                Text(tr("Leave it as it is")).tag(false)
            }
            Fold(id: "closed.layout", title: tr("Arrange it yourself")) {
                Picker(tr("Edit"), selection: $music) { Text(tr("While music plays")).tag(true); Text(tr("The rest of the time")).tag(false) }.pickerStyle(.segmented).labelsHidden()
                VStack(spacing: 8) {
                    HStack(alignment: .top, spacing: 8) {
                        zone(.left, tr("Left"))
                        VStack(spacing: 3) { Image(systemName: "web.camera").font(.system(size: 13)); Text(tr("Camera")).font(.system(size: 10)) }
                            .foregroundStyle(.white.opacity(0.6)).frame(width: 74, height: 62).background(.black, in: UnevenRoundedRectangle(bottomLeadingRadius: 12, bottomTrailingRadius: 12))
                        zone(.right, tr("Right"))
                    }
                    zone(.below, tr("Under the camera"))
                    zone(nil, tr("Not used"))
                }
                if let full { Text(tr("There is room for %d items here.", IslandLayout.limit(full))).font(.caption).foregroundStyle(.orange) }
                Caption(tr("Drag items between the boxes. You can also right-click an item to move it."))
            }
        }
    }

    private var preview: some View {
        let vm = NotchManager.shared.notches.first?.vm, notch = vm?.notch ?? CGSize(width: 185, height: 32), screen = vm?.screenWidth ?? 1470
        let s = layout.size(notch: notch, screen: screen), shape = NotchShape(top: 6, bottom: layout.extra > 20 ? 20 : 10)
        return ZStack(alignment: .top) {
            shape.fill(.black).frame(width: s.width, height: s.height)
            IslandView(layout: layout, notch: notch, screen: screen).clipShape(shape).environment(\.colorScheme, .dark).allowsHitTesting(false)
        }
        .scaleEffect(prefs.d.textSize.scale, anchor: .top)
        .frame(maxWidth: .infinity, alignment: .top).frame(height: 120, alignment: .top)
        .background(LinearGradient(colors: [Color(hex: "#3B4A7A"), Color(hex: "#C98B6B")], startPoint: .top, endPoint: .bottom)).clipShape(RoundedRectangle(cornerRadius: 10))
        .accessibilityLabel(tr("Preview"))
    }

    private func items(_ z: IslandZone?) -> [IslandItem] { z.map { layout[$0] } ?? IslandItem.allCases.filter { !layout.all.contains($0) && (music || !$0.isMusic) } }

    private static func key(_ z: IslandZone?) -> String { "box " + (z?.rawValue ?? "unused") }
    private func track(_ k: String, _ on: Bool) { if on { over.insert(k) } else { over.remove(k) } }

    private func zone(_ z: IslandZone?, _ title: String) -> some View {
        let lit = over.contains(Self.key(z)) || items(z).contains { over.contains($0.rawValue) }
        return VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            FlowLayout(spacing: 5) { ForEach(items(z)) { chip($0, z) } }.frame(maxWidth: .infinity, minHeight: 24, alignment: .topLeading)
        }
        .padding(8).frame(maxWidth: .infinity, alignment: .topLeading)
        .background(.quaternary.opacity(z == nil ? 0.35 : 0.7), in: RoundedRectangle(cornerRadius: 9))
        .overlay {
            if lit { RoundedRectangle(cornerRadius: 9).fill(prefs.chosenAccent.opacity(0.16)).strokeBorder(prefs.chosenAccent, lineWidth: 2).allowsHitTesting(false) }
            else if z != nil { RoundedRectangle(cornerRadius: 9).strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [4, 3])).foregroundStyle(.tertiary) }
        }
        .animation(.easeOut(duration: 0.12), value: lit)
        .contentShape(Rectangle())
        .dropDestination(for: String.self) { s, _ in
            guard let i = s.first.flatMap(IslandItem.init) else { return false }
            place(i, z); return true
        } isTargeted: { track(Self.key(z), $0) }
    }

    private func chip(_ i: IslandItem, _ z: IslandZone?) -> some View {
        Label(i.name, systemImage: i.icon).font(.system(size: 11)).lineLimit(1).padding(.horizontal, 8).padding(.vertical, 4)
            .background(prefs.chosenAccent.opacity(z == nil ? 0.15 : 0.35), in: Capsule())
            .contentShape(Capsule())
            .draggable(i.rawValue)
            .dropDestination(for: String.self) { s, _ in
                guard let d = s.first.flatMap(IslandItem.init) else { return false }
                place(d, z, before: z == nil ? nil : i); return true
            } isTargeted: { track(i.rawValue, $0) }
            .contextMenu {
                Button(tr("Left")) { place(i, .left) }
                Button(tr("Right")) { place(i, .right) }
                Button(tr("Under the camera")) { place(i, .below) }
                if z != nil { Divider(); Button(tr("Remove")) { place(i, nil) } }
            }
    }
}

/// Lays chips out in lines, starting a new one when the width runs out.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6
    private func arrange(_ width: CGFloat, _ subs: Subviews) -> (CGSize, [CGPoint]) {
        var p = CGPoint.zero, line: CGFloat = 0, widest: CGFloat = 0, out: [CGPoint] = []
        for s in subs {
            let z = s.sizeThatFits(.unspecified)
            if p.x > 0, p.x + z.width > width { p = CGPoint(x: 0, y: p.y + line + spacing); line = 0 }
            out.append(p)
            p.x += z.width + spacing
            line = max(line, z.height)
            widest = max(widest, p.x - spacing)
        }
        return (CGSize(width: widest, height: p.y + line), out)
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let r = arrange(proposal.width ?? .infinity, subviews).0
        return CGSize(width: proposal.width ?? r.width, height: r.height)
    }
    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (s, p) in zip(subviews, arrange(b.width, subviews).1) { s.place(at: CGPoint(x: b.minX + p.x, y: b.minY + p.y), proposal: .unspecified) }
    }
}
