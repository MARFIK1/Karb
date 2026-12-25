import AppKit
import SwiftUI

/// Karb was opened from its disk image or from where downloads land. One click takes it over the pass, into the Applications folder.
@MainActor enum MoveWindow {
    private static var window: NSWindow?
    private static var closing: NSObjectProtocol?

    /// `stay` is called when the user would rather have Karb run from where it is.
    static func show(_ move: Move, stay: @escaping () -> Void) {
        let w = NSWindow(contentRect: NSRect(origin: .zero, size: MoveView.size), styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        w.title = tr("Move Karb to Applications")
        w.titleVisibility = .hidden
        w.titlebarAppearsTransparent = true
        w.isReleasedWhenClosed = false
        w.contentView = FlushHostingView(rootView: MoveView(move: move) { close(); stay() })
        w.center()
        window = w
        // A window without a Dock icon would be hard to find again behind others.
        NSApp.setActivationPolicy(.regular)
        // Nothing else of Karb is there yet, so closing the window quits it.
        closing = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: .main) { _ in MainActor.assumeIsolated { NSApp.terminate(nil) } }
        move.leave = { after in Task { await fly(w); relaunch(after) } }
        front(w)
    }

    static func raise() -> Bool {
        guard let window, window.isVisible else { return false }
        front(window)
        return true
    }
    private static func front(_ w: NSWindow) { NSApp.activate(ignoringOtherApps: true); w.makeKeyAndOrderFront(nil) }
    private static func close() {
        closing.map(NotificationCenter.default.removeObserver); closing = nil
        window?.finish()
        window = nil
        NSApp.setActivationPolicy(.accessory)
    }
    /// The way there is under way, so the window can no longer be closed.
    static func hold(_ on: Bool) { for b in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] { window?.standardWindowButton(b)?.isHidden = on } }

    private static func relaunch(_ after: [String]) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = after
        try? p.run()
        NSApp.terminate(nil)
    }

    /// The window becomes small and goes into the notch, where Karb lives from now on.
    private static func fly(_ w: NSWindow) async {
        closing.map(NotificationCenter.default.removeObserver); closing = nil
        guard !Motion.shared.reduced, let v = w.contentView, let screen = w.screen ?? NSScreen.main, let r = v.bitmapImageRepForCachingDisplay(in: v.bounds) else {
            await NSAnimationContext.runAnimationGroup { $0.duration = 0.2; w.animator().alphaValue = 0 }
            return
        }
        v.cacheDisplay(in: v.bounds, to: r)
        let p = NSPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = false; p.ignoresMouseEvents = true; p.isReleasedWhenClosed = false
        p.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        let all = NSView(frame: CGRect(origin: .zero, size: screen.frame.size)), l = CALayer()
        all.wantsLayer = true
        p.contentView = all
        l.frame = w.frame.offsetBy(dx: -screen.frame.minX, dy: -screen.frame.minY)
        l.contents = r.cgImage; l.cornerRadius = 16; l.masksToBounds = true
        all.layer?.addSublayer(l)
        p.orderFrontRegardless()
        // The picture is on the screen before the window goes.
        try? await Task.sleep(for: .milliseconds(40))
        w.orderOut(nil)
        let notch = NotchVM(screen: screen).housing, to = CGPoint(x: screen.frame.width / 2, y: screen.frame.height - notch.height / 2)
        func change(_ key: String, _ value: Any, _ curve: CAMediaTimingFunction) -> CAAnimation {
            let a = CABasicAnimation(keyPath: key)
            a.toValue = value; a.duration = 0.44; a.timingFunction = curve
            a.fillMode = .forwards; a.isRemovedOnCompletion = false
            return a
        }
        let up = CAMediaTimingFunction(controlPoints: 0.6, 0, 0.85, 0.5)
        l.add(change("position", NSValue(point: to), up), forKey: "a")
        l.add(change("transform.scale.x", notch.width * 0.8 / l.bounds.width, up), forKey: "b")
        l.add(change("transform.scale.y", notch.height * 0.8 / l.bounds.height, up), forKey: "c")
        // The camera hides the end. Screens without one see it fade.
        let fade = CAKeyframeAnimation(keyPath: "opacity")
        fade.values = [1, 1, 0]; fade.keyTimes = [0, 0.8, 1]; fade.duration = 0.44; fade.fillMode = .forwards; fade.isRemovedOnCompletion = false
        l.add(fade, forKey: "d")
        try? await Task.sleep(for: .milliseconds(440))
        p.close()
    }
}

struct MoveView: View {
    static let size = CGSize(width: PassScene.size.width, height: PassScene.size.height + 122)
    @ObservedObject var move: Move
    var stay: () -> Void = {}
    @State private var time = 0.0
    @State private var tick = 0.0
    @State private var light = 0.0
    @State private var held = CGSize.zero
    @State private var near = 0.0

    var body: some View {
        VStack(spacing: 0) {
            PassScene(time: time, tick: tick, light: light, held: held, near: near)
                .frame(height: PassScene.size.height)
                .overlay(alignment: .topLeading) { grip }
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(words.0).font(.system(size: 16, weight: .semibold))
                Text(words.1).font(.system(size: 13)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                HStack(spacing: 8) {
                    Spacer()
                    Button(tr("Not now"), action: stay).buttonStyle(PassButton()).keyboardShortcut(.cancelAction)
                    if move.stage == .failed {
                        Button(tr("Show in Finder")) { NSWorkspace.shared.activateFileViewerSelecting([Mover.origin(of: move.app)]); NSApp.terminate(nil) }.buttonStyle(PassButton(main: true)).keyboardShortcut(.defaultAction)
                    } else {
                        Button(tr("Move to Applications")) { move.start() }.buttonStyle(PassButton(main: true)).keyboardShortcut(.defaultAction)
                    }
                }
                .opacity(waiting ? 1 : 0).disabled(!waiting).accessibilityHidden(!waiting)
            }
            .animation(.easeOut(duration: 0.2), value: move.stage)
            .padding(.horizontal, 22).padding(.top, 16).padding(.bottom, 18)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Color(nsColor: .windowBackgroundColor))
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .task {
            // Shows the way once.
            try? await Task.sleep(for: .milliseconds(450))
            withAnimation(.easeInOut(duration: 1.1)) { light = 1 }
        }
        .onChange(of: move.stage) { _, s in
            MoveWindow.hold(!waiting)
            switch s {
            // Unless the user has already put it into the folder.
            case .moving: if time == 0 { withAnimation(.linear(duration: PassScene.length)) { time = PassScene.length } }
            case .done:
                time = PassScene.length
                withAnimation(.easeOut(duration: 0.32)) { tick = 1 }
            case .failed: withAnimation(.easeInOut(duration: 0.4)) { time = 0 }
            case .asking: break
            }
        }
    }

    private var waiting: Bool { move.stage == .asking || move.stage == .failed }
    private var words: (String, String) {
        switch move.stage {
        case .asking, .moving: (tr("Move Karb to Applications"), move.old.map { tr("It takes the place of version %@. Your settings stay.", $0) } ?? tr("New versions then come with one click."))
        case .done: (tr("Karb is in Applications"), tr("Opening it from there…"))
        case .failed: (tr("Karb could not be moved"), tr("Drag it onto the Applications folder yourself. Finder shows you both."))
        }
    }

    /// Those who drag the picture of Karb onto the folder get the same as with the button.
    private var grip: some View {
        Color.clear.contentShape(Rectangle()).frame(width: PassScene.icon, height: PassScene.icon + 24)
            .gesture(DragGesture(minimumDistance: 3).onChanged { v in
                guard waiting else { return }
                held = v.translation
                let on = Self.isOver(v.translation)
                if on != (near > 0) { withAnimation(.easeOut(duration: 0.15)) { near = on ? 0.35 : 0 } }
            }.onEnded { v in
                guard waiting, held != .zero else { return }
                guard Self.isOver(v.translation) else { withAnimation(.spring(response: 0.35, dampingFraction: 0.75)) { held = .zero; near = 0 }; return }
                Task { await drop() }
            })
            .onTapGesture { if waiting { move.start() } }
            .offset(x: PassScene.start.x - PassScene.icon / 2, y: PassScene.start.y - PassScene.icon / 2)
    }
    static func isOver(_ d: CGSize) -> Bool { abs(PassScene.start.x + d.width - PassScene.end.x) < 66 && abs(PassScene.start.y + d.height - PassScene.end.y) < 66 }
    private func drop() async {
        withAnimation(.easeIn(duration: 0.18)) { held = CGSize(width: PassScene.end.x - PassScene.start.x, height: 14); near = 1 }
        try? await Task.sleep(for: .milliseconds(180))
        time = PassScene.lift + PassScene.flight
        held = .zero
        withAnimation(.linear(duration: PassScene.rest)) { time = PassScene.length; near = 0 }
        move.start(PassScene.rest)
    }
}

private struct PassButton: ButtonStyle {
    var main = false
    @State private var hover = false
    func makeBody(configuration c: Configuration) -> some View {
        c.label.font(.system(size: 13, weight: .medium)).foregroundStyle(main ? Color(hex: "#231007") : .primary)
            .padding(.horizontal, 15).frame(height: 30)
            .background(main ? AnyShapeStyle(Color(hex: "#FF9A5E")) : AnyShapeStyle(.primary.opacity(0.14)), in: Capsule())
            .brightness(c.isPressed ? -0.1 : hover ? 0.06 : 0)
            .contentShape(Capsule())
            .onHover { hover = $0 }
    }
}
