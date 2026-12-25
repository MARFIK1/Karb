// Makes the window that opens with Karb.dmg: the picture behind the icons, and the hidden file in which macOS keeps where they stand.
// Run it from the repository when Sources/Karb/Settings/PassScene.swift has changed:
//   build/Karb.app/Contents/MacOS/Karb --snapshot shots --only move
//   swift scripts/disk-window.swift shots/disk-window.png Resources/disk
// scripts/package.sh puts both files on the disk image. Nothing has to be clicked together in Finder.
import AppKit

let picture = CommandLine.arguments[1], out = URL(fileURLWithPath: CommandLine.arguments[2])
/// Names on the disk image. Finder leaves out what begins with a dot.
let folder = ".background", file = "karb.tiff"
/// The same as in PassScene, and the title bar above.
let window = CGSize(width: 560, height: 340), bar: CGFloat = 28, icon = 112
let places = ["Karb.app": CGPoint(x: 122, y: 214), "Applications": CGPoint(x: 438, y: 214)]

func fail(_ s: String) -> Never { print("error: \(s)"); exit(1) }

// MARK: The picture, for sharp and for ordinary screens

try! FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
guard let full = NSImage(contentsOfFile: picture)?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { fail("there is no picture at \(picture)") }
let points = CGSize(width: full.width / 2, height: full.height / 2)
guard points.width == window.width, points.height > window.height else { fail("the picture has another size") }
let sizes = [1, 2].map { k in
    let w = full.width * k / 2, h = full.height * k / 2
    let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    c.interpolationQuality = .high
    c.draw(full, in: CGRect(x: 0, y: 0, width: w, height: h))
    let r = NSBitmapImageRep(cgImage: c.makeImage()!)
    r.size = points
    return r
}
let tiff = NSBitmapImageRep.tiffRepresentationOfImageReps(in: sizes, using: .lzw, factor: 0)!
try! tiff.write(to: out.appendingPathComponent(file))

// MARK: Where macOS finds the picture

func number(_ n: Int) -> Data { withUnsafeBytes(of: UInt32(truncatingIfNeeded: n).bigEndian) { Data($0) } }
func half(_ n: Int) -> Data { withUnsafeBytes(of: UInt16(truncatingIfNeeded: n).bigEndian) { Data($0) } }
func wide(_ s: String) -> Data { s.data(using: .utf16BigEndian)! }

/// Finder still wants an alias of the old kind. It finds the picture by the name of the disk and the place on it, so everything else
/// stays empty: the dates and numbers differ in every disk image, and nothing about the Mac that made this file belongs in it.
func alias(volume: String, folder: String, file: String) -> Data {
    func short(_ s: String, _ n: Int) -> Data { var d = Data([UInt8(s.utf8.count)]) + Data(s.utf8); d.append(Data(count: n - d.count)); return d }
    var d = half(2) + half(0) + short(volume, 28) + number(0) + Data("H+".utf8) + half(5)
    d += number(-1) + short(file, 64) + number(-1) + number(0) + Data(count: 8) + half(-1) + half(-1) + Data(count: 16)
    func add(_ tag: Int, _ v: Data) { d += half(tag) + half(v.count) + v + Data(count: v.count % 2) }
    add(0, Data(folder.utf8))
    add(2, Data("\(volume):\(folder):\(file)".utf8))
    add(14, half(file.utf16.count) + wide(file))
    add(15, half(volume.utf16.count) + wide(volume))
    add(18, Data("/\(folder)/\(file)".utf8))
    add(19, Data("/Volumes/\(volume)".utf8))
    d += half(-1) + half(0)
    return Data(count: 4) + half(d.count + 6) + d
}

// MARK: The hidden file

/// Finder keeps these in a small tree of records. One page is enough here.
struct Record { let name: String, id: String, type: String, value: Data }
func blob(_ d: Data) -> Data { number(d.count) + d }
func list(_ d: [String: Any]) -> Data { blob(try! PropertyListSerialization.data(fromPropertyList: d, format: .binary, options: 0)) }
func place(_ p: CGPoint) -> Data { blob(number(Int(p.x)) + number(Int(p.y)) + Data([255, 255, 255, 255, 255, 255, 0, 0])) }

var records = [
    Record(name: ".", id: "bwsp", type: "blob", value: list([
        "WindowBounds": "{{480, 320}, {\(Int(window.width)), \(Int(window.height + bar))}}", "ShowSidebar": false, "ContainerShowSidebar": false,
        "ShowToolbar": false, "ShowStatusBar": false, "ShowPathbar": false, "ShowTabView": false, "SidebarWidth": 0,
    ])),
    Record(name: ".", id: "icvl", type: "type", value: Data("icnv".utf8)),
    Record(name: ".", id: "icvp", type: "blob", value: list([
        "viewOptionsVersion": 1, "arrangeBy": "none", "backgroundType": 2, "backgroundImageAlias": alias(volume: "Karb", folder: folder, file: file),
        "backgroundColorRed": 1.0, "backgroundColorGreen": 1.0, "backgroundColorBlue": 1.0,
        "iconSize": Double(icon), "textSize": 13.0, "labelOnBottom": true, "showItemInfo": false, "showIconPreview": false,
        "gridSpacing": 100.0, "gridOffsetX": 0.0, "gridOffsetY": 0.0, "scrollPositionX": 0.0, "scrollPositionY": 0.0,
    ])),
    Record(name: ".", id: "vSrn", type: "long", value: number(1)),
    // Out of sight for those who let Finder show hidden files.
    Record(name: folder, id: "Iloc", type: "blob", value: place(CGPoint(x: 122, y: 900))),
]
records += places.map { Record(name: $0.key, id: "Iloc", type: "blob", value: place($0.value)) }
records.sort { ($0.name.lowercased(), $0.id) < ($1.name.lowercased(), $1.id) }

var page = number(0) + number(records.count)
for r in records {
    page += number(r.name.utf16.count)
    page += wide(r.name)
    page += Data((r.id + r.type).utf8)
    page += r.value
}
guard page.count <= 4096 else { fail("too much for one page: \(page.count)") }

/// Blocks lie at multiples of their size, a power of two. The last five bits of an address say which.
let tree = (at: 32, bits: 5), table = (at: 2048, bits: 11), leaf = (at: 4096, bits: 12)
var index = number(3) + number(0)
for b in [table, tree, leaf] { index += number(b.at | b.bits) }
index += Data(count: 253 * 4)
index += number(1) + Data([4]) + Data("DSDB".utf8) + number(1)
// What is free, by size: everything between and behind the three blocks.
for bits in 0..<32 {
    let free = (6...10).contains(bits) || (13...30).contains(bits)
    index += number(free ? 1 : 0)
    if free { index += number(1 << bits) }
}

var store = Data(count: 4 + leaf.at + 4096)
func put(_ d: Data, at: Int) { store.replaceSubrange(at..<at + d.count, with: d) }
put(number(1) + Data("Bud1".utf8), at: 0)
put([table.at, 1 << table.bits, table.at, 0x100C, 0x87, 0x200B, 0].map(number).reduce(Data(), +), at: 8)
put([2, 0, records.count, 1, 4096].map(number).reduce(Data(), +), at: 4 + tree.at)
put(index, at: 4 + table.at)
put(page, at: 4 + leaf.at)
try! store.write(to: out.appendingPathComponent("DS_Store"))
print("Wrote \(file) (\(tiff.count / 1024) KB) and DS_Store (\(page.count) of 4096 bytes) to \(out.path)")
