// Draws the pictures for docs/install.md, and those of the README that show the dashboard and what the island says by itself. Run it from the repository after scripts/build.sh, with a folder of Karb's own sample pictures:
//   build/Karb.app/Contents/MacOS/Karb --snapshot shots -AppleLanguages "(en)"
//   swift scripts/install-pictures.swift docs shots
//   build/Karb.app/Contents/MacOS/Karb --snapshot shots-pl -AppleLanguages "(pl)"
//   swift scripts/install-pictures.swift docs/pl shots-pl pl
// The words are the ones macOS 26 uses. Nothing here is a photo of somebody's screen.
import AppKit
import SwiftUI

let polish = CommandLine.arguments.dropFirst(3).first == "pl"
func shot(_ name: String) -> NSImage { NSImage(contentsOfFile: "\(CommandLine.arguments[2])/\(name).png")! }
func t(_ english: String, _ inPolish: String) -> String { polish ? inPolish : english }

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

/// The window of Karb.dmg, with the picture and the places from Resources/disk. The folder there is a link, which keeps its English name everywhere.
struct Standing: View {
    let image: NSImage, name: String, x: CGFloat
    var body: some View {
        Icon(image: image, size: 112).position(x: x, y: 214)
        Text(name).font(.system(size: 13)).foregroundStyle(text).position(x: x, y: 281)
    }
}
let drag = VStack(spacing: 0) {
    HStack(spacing: 14) { Lights(); Text("Karb").font(.system(size: 13.5, weight: .semibold)).foregroundStyle(text); Spacer() }.padding(.leading, 12).frame(height: 32).background(Color(white: 0.95))
    ZStack {
        Image(nsImage: shot("disk-window")).resizable().frame(width: 560, height: 400).frame(width: 560, height: 336, alignment: .top).clipped()
        Standing(image: icon("/Applications"), name: "Applications", x: 438)
        Standing(image: karb, name: "Karb", x: 122)
        Pointer().position(x: 146, y: 250)
    }
    .frame(width: 560, height: 336)
}.frame(width: 560).window()

let blocked = Warning(title: t("“Karb” Not Opened", "Rzecz „Karb” nie została otwarta"), words: t("Apple could not verify “Karb” is free of malware that may harm your Mac or compromise your privacy.", "Apple nie może zweryfikować, czy „Karb” nie zawiera szkodliwego oprogramowania, które może uszkodzić Maca lub naruszyć Twoją prywatność."),
    buttons: AnyView(VStack(spacing: 10) { Push(title: t("Done", "Gotowe"), main: true, wide: true).here().zIndex(1); Push(title: t("Move to Trash", "Przenieś do Kosza"), wide: true) }))

let confirm = Warning(title: t("Open “Karb”?", "Otworzyć „Karb”?"), words: t("Apple is not able to verify that it is free from malware that could harm your Mac or compromise your privacy. Don’t open this unless you are certain it is from a trustworthy source.", "Apple nie może zweryfikować, czy ta rzecz nie zawiera szkodliwego oprogramowania, które może uszkodzić Maca lub naruszyć Twoją prywatność. Nie otwieraj jej, jeśli nie masz pewności, że pochodzi z wiarygodnego źródła."),
    buttons: AnyView(VStack(spacing: 10) { Push(title: t("Done", "Gotowe"), main: true, wide: true); Push(title: t("Open Anyway", "Otwórz mimo to"), wide: true).here().zIndex(1); Push(title: t("Move to Trash", "Przenieś do Kosza"), wide: true) }))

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
        Side(symbol: "bell.badge.fill", color: .red, name: t("Notifications", "Powiadomienia"))
        Side(symbol: "speaker.wave.3.fill", color: .pink, name: t("Sound", "Dźwięk"))
        Side(symbol: "moon.fill", color: .indigo, name: t("Focus", "Tryb skupienia"))
        Side(symbol: "lock.fill", color: Color(white: 0.55), name: t("Lock Screen", "Ekran blokady"))
        Side(symbol: "hand.raised.fill", color: blue, name: t("Privacy & Security", "Prywatność i ochrona"), on: true)
    }
    .padding(14).frame(width: polish ? 228 : 214).frame(maxHeight: .infinity, alignment: .top).background(Color(white: 0.93))
    VStack(alignment: .leading, spacing: 12) {
        Text(t("Privacy & Security", "Prywatność i ochrona")).font(.system(size: 15, weight: .bold)).foregroundStyle(text)
        Label(t("Scroll down", "Przewiń w dół"), systemImage: "arrow.down").font(.system(size: 14, weight: .semibold)).foregroundStyle(accent).frame(maxWidth: .infinity).padding(.vertical, 8)
        Text(t("Security", "Ochrona")).font(.system(size: 14, weight: .bold)).foregroundStyle(text)
        VStack(alignment: .leading, spacing: 0) {
            HStack { Text(t("Allow applications from", "Dozwolone źródła aplikacji")); Spacer(); Text(t("App Store & Known Developers", "App Store i znani deweloperzy")).foregroundStyle(soft) }.padding(.vertical, 13)
            Divider()
            HStack { Text(t("“Karb” was blocked to protect your Mac.", "Rzecz „Karb” została zablokowana, aby chronić Maca.")).fixedSize(horizontal: false, vertical: true); Spacer(); Push(title: t("Open Anyway", "Otwórz mimo to")).here() }.padding(.vertical, 15)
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
    Screen { Image(nsImage: shot("everyday")).resizable().interpolation(.high).frame(width: 510, height: 150) }.frame(width: 524)
}

/// A picture of Karb itself, half as large as its dots.
struct Shot: View {
    let name: String
    var body: some View { let i = shot(name), r = i.representations[0]; Image(nsImage: i).resizable().interpolation(.high).frame(width: CGFloat(r.pixelsWide) / 2, height: CGFloat(r.pixelsHigh) / 2) }
}
extension View {
    /// Marks a place in a picture, given in points from its upper left corner.
    func mark(_ r: CGRect, click: Bool = true) -> some View {
        overlay(alignment: .topLeading) {
            Group { if click { Color.clear.frame(width: r.width, height: r.height).here() } else { Color.clear.frame(width: r.width, height: r.height).overlay { Capsule().stroke(accent, lineWidth: 3.5).padding(-6) } } }.offset(x: r.minX, y: r.minY)
        }
    }
}
let hello = Shot(name: "welcome-1-music").overlay(alignment: .topLeading) { Lights().padding(14) }
    .mark(CGRect(x: 462, y: 168, width: 128, height: 24), click: false).mark(polish ? CGRect(x: 528, y: 468, width: 62, height: 28) : CGRect(x: 508, y: 468, width: 82, height: 28))
    .window()

/// Karb's settings: its own picture with a list of the sections beside it.
struct Section: View {
    let symbol: String, name: String
    var on = false
    var body: some View {
        HStack(spacing: 9) { Image(systemName: symbol).font(.system(size: 14)).frame(width: 20); Text(name).font(.system(size: 13.5)); Spacer(minLength: 0) }
            .foregroundStyle(.white.opacity(0.92)).padding(.horizontal, 8).frame(height: 32).background(.white.opacity(on ? 0.16 : 0), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}
let dark = Color(red: 30 / 255, green: 30 / 255, blue: 30 / 255)
let update = VStack(spacing: 0) {
    HStack(spacing: 22) { Lights(); Text(t("General", "Ogólne")).font(.system(size: 15, weight: .bold)).foregroundStyle(.white.opacity(0.92)); Spacer() }.padding(.leading, 18).frame(height: 50)
    HStack(alignment: .top, spacing: 0) {
        VStack(alignment: .leading, spacing: 0) {
            Section(symbol: "gearshape", name: t("General", "Ogólne"), on: true)
            Section(symbol: "paintpalette", name: t("Appearance", "Wygląd"))
            Section(symbol: "music.note", name: t("Music", "Muzyka"))
            Section(symbol: "capsule.inset.filled", name: t("Closed island", "Zamknięta wyspa"))
            Section(symbol: "rectangle.topthird.inset.filled", name: t("Open island", "Otwarta wyspa"))
            Section(symbol: "macwindow", name: t("Files and windows", "Pliki i okna"))
            Section(symbol: "wrench.and.screwdriver", name: t("Tools", "Narzędzia"))
            Section(symbol: "keyboard", name: t("Keyboard shortcuts", "Skróty klawiszowe"))
            Section(symbol: "lock.shield", name: t("Permissions", "Uprawnienia"))
            Spacer(minLength: 0)
        }
        .padding(10).frame(width: 208).background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 14, style: .continuous)).padding([.leading, .bottom], 8)
        // The list begins at the height of the sections beside it.
        Shot(name: "settings-update-available").frame(height: 326, alignment: .top).clipped().mark(polish ? CGRect(x: 465, y: 66, width: 85, height: 19) : CGRect(x: 484, y: 66, width: 66, height: 19)).padding(.top, -20)
    }
    .frame(height: 326, alignment: .top).clipped()
}
.frame(width: 796).background(dark).window()

/// What the island says by itself, for the README.
struct Says: View {
    let name: String
    var body: some View { Shot(name: name).frame(width: 374, height: 112, alignment: .top).clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous)) }
}
let live = VStack(spacing: 10) {
    HStack(spacing: 10) { Says(name: "download-began"); Says(name: "timer-over") }
    HStack(spacing: 10) { Says(name: "power-charging"); Says(name: "call-soon") }
}

@MainActor func save(_ name: String, _ height: CGFloat, _ v: some View) {
    let r = ImageRenderer(content: v.frame(width: 780, height: height).background(LinearGradient(colors: [Color(red: 0.23, green: 0.29, blue: 0.48), Color(red: 0.79, green: 0.55, blue: 0.42)], startPoint: .top, endPoint: .bottom)).environment(\.colorScheme, .light))
    r.scale = 2
    let i = NSBitmapImageRep(cgImage: r.cgImage!)
    try! i.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent("\(name).png"))
}
MainActor.assumeIsolated {
    _ = NSApplication.shared
    NSApp.appearance = NSAppearance(named: .aqua)
    save("install-1-drag", 440, drag); save("install-2-blocked", 380, blocked); save("install-3-settings", 360, settings); save("install-4-confirm", polish ? 520 : 490, confirm)
    save("install-5-hello", 480, hello.scaleEffect(0.82)); save("install-6-open", 220, opening); save("update", 380, update.scaleEffect(0.87))
    save("live", 256, live)
    for (from, to) in [("everyday", "dashboard"), ("everyday-arranging", "customize")] {
        let shot = URL(fileURLWithPath: CommandLine.arguments[2]).appendingPathComponent(from + ".png"), place = URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent(to + ".png")
        try! Data(contentsOf: shot).write(to: place)
    }
}
