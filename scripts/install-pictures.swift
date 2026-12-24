// Draws the pictures for docs/install.md. Run it from the repository after scripts/build.sh:
//   swift scripts/install-pictures.swift docs
// The words are the ones macOS 26 uses. Nothing here is a photo of somebody's screen.
import AppKit
import SwiftUI

let accent = Color(red: 1, green: 0.48, blue: 0.2)
let blue = Color(red: 0, green: 0.48, blue: 1)
let text = Color(white: 0.13), soft = Color(white: 0.42)
let karb = NSImage(contentsOfFile: "build/AppIcon.icns")!
func icon(_ path: String) -> NSImage { NSWorkspace.shared.icon(forFile: path) }

struct Icon: View {
    let image: NSImage, size: CGFloat
    var body: some View { Image(nsImage: image).resizable().interpolation(.high).frame(width: size, height: size) }
}

/// Marks what to click.
struct Here: ViewModifier {
    func body(content: Content) -> some View {
        content.overlay { Capsule().stroke(accent, lineWidth: 3.5).padding(-6) }
            .overlay(alignment: .bottomTrailing) { Pointer().offset(x: 14, y: 22) }
    }
}
struct Pointer: View {
    var body: some View {
        Image(nsImage: NSCursor.arrow.image).resizable().scaledToFit().frame(height: 34).shadow(color: .black.opacity(0.35), radius: 2, y: 1)
    }
}
struct Push: View {
    let title: String
    var main = false, wide = false
    var body: some View {
        Text(title).font(.system(size: 14, weight: .medium)).foregroundStyle(main ? .white : text)
            .frame(maxWidth: wide ? .infinity : nil).padding(.horizontal, 18).frame(height: 32)
            .background(main ? blue : Color(white: 0.9), in: Capsule())
    }
}
struct Lights: View {
    var body: some View {
        HStack(spacing: 8) {
            ForEach([Color(red: 1, green: 0.37, blue: 0.34), Color(red: 1, green: 0.74, blue: 0.18), Color(red: 0.16, green: 0.79, blue: 0.25)], id: \.self) { Circle().fill($0).frame(width: 12, height: 12) }
        }
    }
}
extension View {
    func here() -> some View { modifier(Here()) }
    func window() -> some View { clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous)).compositingGroup().shadow(color: .black.opacity(0.35), radius: 18, y: 8) }
}

struct Warning: View {
    let title: String, words: String, buttons: AnyView
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Icon(image: NSImage(named: NSImage.cautionName)!, size: 62).overlay(alignment: .bottomTrailing) { Icon(image: karb, size: 31).offset(x: 3, y: 3) }
            Text(title).font(.system(size: 16, weight: .bold)).foregroundStyle(text)
            Text(words).font(.system(size: 13.5)).foregroundStyle(text).fixedSize(horizontal: false, vertical: true)
            buttons.padding(.top, 6)
        }
        .padding(20).frame(width: 290).background(Color(white: 0.98)).window()
    }
}

let drag = VStack(spacing: 0) {
    ZStack { Text("Karb").font(.system(size: 13.5, weight: .semibold)).foregroundStyle(text); HStack { Lights(); Spacer() }.padding(.leading, 16) }.frame(height: 42).background(Color(white: 0.95))
    HStack(spacing: 26) {
        VStack(spacing: 8) { Icon(image: karb, size: 100); Text("Karb").font(.system(size: 14)).foregroundStyle(text) }.frame(width: 130)
        Image(systemName: "arrow.right").font(.system(size: 54, weight: .bold)).foregroundStyle(accent).padding(.bottom, 24)
        VStack(spacing: 8) { Icon(image: icon("/Applications"), size: 100); Text("Applications").font(.system(size: 14)).foregroundStyle(text) }.frame(width: 130)
    }
    .frame(maxWidth: .infinity).padding(.vertical, 30).background(.white)
}.frame(width: 500).window()

let blocked = Warning(title: "“Karb” Not Opened", words: "Apple could not verify “Karb” is free of malware that may harm your Mac or compromise your privacy.",
    buttons: AnyView(VStack(spacing: 10) { Push(title: "Done", main: true, wide: true).here().zIndex(1); Push(title: "Move to Trash", wide: true) }))

let confirm = Warning(title: "Open “Karb”?", words: "Apple is not able to verify that it is free from malware that could harm your Mac or compromise your privacy. Don’t open this unless you are certain it is from a trustworthy source.",
    buttons: AnyView(VStack(spacing: 10) { Push(title: "Done", main: true, wide: true); Push(title: "Open Anyway", wide: true).here().zIndex(1); Push(title: "Move to Trash", wide: true) }))

struct Side: View {
    let symbol: String, color: Color, name: String
    var on = false
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white).frame(width: 21, height: 21).background(color, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            Text(name).font(.system(size: 13.5)).foregroundStyle(on ? .white : text)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 9).frame(height: 32).background(on ? blue : .clear, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }
}
let settings = HStack(spacing: 0) {
    VStack(alignment: .leading, spacing: 3) {
        Lights().padding(.leading, 6).padding(.bottom, 14)
        Side(symbol: "bell.badge.fill", color: .red, name: "Notifications")
        Side(symbol: "speaker.wave.3.fill", color: .pink, name: "Sound")
        Side(symbol: "moon.fill", color: .indigo, name: "Focus")
        Side(symbol: "lock.fill", color: Color(white: 0.55), name: "Lock Screen")
        Side(symbol: "hand.raised.fill", color: blue, name: "Privacy & Security", on: true)
    }
    .padding(14).frame(width: 214).frame(maxHeight: .infinity, alignment: .top).background(Color(white: 0.93))
    VStack(alignment: .leading, spacing: 12) {
        Text("Privacy & Security").font(.system(size: 15, weight: .bold)).foregroundStyle(text)
        Label("Scroll down", systemImage: "arrow.down").font(.system(size: 14, weight: .semibold)).foregroundStyle(accent).frame(maxWidth: .infinity).padding(.vertical, 8)
        Text("Security").font(.system(size: 14, weight: .bold)).foregroundStyle(text)
        VStack(alignment: .leading, spacing: 0) {
            HStack { Text("Allow applications from"); Spacer(); Text("App Store & Known Developers").foregroundStyle(soft) }.padding(.vertical, 13)
            Divider()
            HStack { Text("“Karb” was blocked to protect your Mac."); Spacer(); Push(title: "Open Anyway").here() }.padding(.vertical, 15)
        }
        .font(.system(size: 13)).foregroundStyle(text).padding(.horizontal, 14).background(Color(white: 0.955), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        Spacer(minLength: 0)
    }
    .padding(18).background(.white)
}.frame(width: 680, height: 296).environment(\.colorScheme, .light).window()

/// The upper edge of a screen, first with the notch as it is and then open.
struct Screen<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        ZStack(alignment: .top) {
            LinearGradient(colors: [Color(red: 0.2, green: 0.27, blue: 0.47), Color(red: 0.72, green: 0.5, blue: 0.45)], startPoint: .top, endPoint: .bottom)
            content
        }
        .clipShape(UnevenRoundedRectangle(topLeadingRadius: 16, bottomLeadingRadius: 6, bottomTrailingRadius: 6, topTrailingRadius: 16, style: .continuous))
        .padding([.horizontal, .top], 7).background(.black, in: UnevenRoundedRectangle(topLeadingRadius: 22, bottomLeadingRadius: 6, bottomTrailingRadius: 6, topTrailingRadius: 22, style: .continuous))
        .frame(height: 157)
    }
}
let opening = HStack(spacing: 12) {
    Screen {
        UnevenRoundedRectangle(bottomLeadingRadius: 9, bottomTrailingRadius: 9, style: .continuous).fill(.black).frame(width: 96, height: 20)
            .overlay(alignment: .bottom) { Pointer().offset(x: 6, y: 25) }
        Image(systemName: "arrow.up").font(.system(size: 34, weight: .bold)).foregroundStyle(accent).padding(.top, 62)
    }.frame(width: 180)
    Image(systemName: "arrow.right").font(.system(size: 28, weight: .bold)).foregroundStyle(accent)
    Screen { Image(nsImage: NSImage(contentsOfFile: "docs/dashboard.png")!).resizable().interpolation(.high).frame(width: 510, height: 150) }.frame(width: 524)
}

@MainActor func save(_ name: String, _ height: CGFloat, _ v: some View) {
    let r = ImageRenderer(content: v.frame(width: 780, height: height).background(LinearGradient(colors: [Color(red: 0.23, green: 0.29, blue: 0.48), Color(red: 0.79, green: 0.55, blue: 0.42)], startPoint: .top, endPoint: .bottom)).environment(\.colorScheme, .light))
    r.scale = 2
    let i = NSBitmapImageRep(cgImage: r.cgImage!)
    try! i.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent("install-\(name).png"))
}
MainActor.assumeIsolated {
    _ = NSApplication.shared
    NSApp.appearance = NSAppearance(named: .aqua)
    save("1-drag", 320, drag); save("2-blocked", 380, blocked); save("3-settings", 360, settings); save("4-confirm", 490, confirm); save("5-open", 220, opening)
}
