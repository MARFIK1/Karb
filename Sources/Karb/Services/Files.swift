import AppKit
import ImageIO
import QuickLookThumbnailing
import SwiftUI
import UniformTypeIdentifiers

/// Files parked in the notch. Only references are kept; originals stay where they are.
@MainActor final class ShelfStore: ObservableObject {
    static let shared = ShelfStore()
    @Published var files: [URL] = []
    @Published var thumbs: [URL: NSImage] = [:]

    func start() {
        files = (Store.load("shelf.json", as: [Data].self) ?? []).compactMap { d in var stale = false; return try? URL(resolvingBookmarkData: d, bookmarkDataIsStale: &stale) }
        files.forEach(thumb)
    }
    private func save() { Store.save(files.compactMap { try? $0.bookmarkData() }, "shelf.json") }
    func add(_ urls: [URL]) { for u in urls where !files.contains(u) { files.append(u); thumb(u) }; save() }
    func remove(_ u: URL) { files.removeAll { $0 == u }; thumbs[u] = nil; save() }
    func clear() { files = []; thumbs = [:]; save() }
    func prune() { let alive = files.filter { FileManager.default.fileExists(atPath: $0.path) }; if alive != files { files = alive; save() } }

    private func thumb(_ u: URL) {
        let r = QLThumbnailGenerator.Request(fileAt: u, size: CGSize(width: 64, height: 64), scale: 2, representationTypes: .all)
        QLThumbnailGenerator.shared.generateBestRepresentation(for: r) { rep, _ in
            guard let img = rep?.nsImage else { return }
            Task { @MainActor in self.thumbs[u] = img }
        }
    }
    func loadDemo() { files = ["Report.pdf", "Photo.jpg", "Budget.numbers", "Logo.svg"].map { URL(fileURLWithPath: "/demo/\($0)") } }
}

struct DropTile: Identifiable, Equatable { var action: DropAction; var folder: URL?
    var id: String { action.rawValue + (folder?.path ?? "") }
    var title: String { folder?.lastPathComponent ?? action.title }
}

@MainActor enum DropRunner {
    static var tiles: [DropTile] {
        let p = Prefs.shared.d
        return p.dropActions.flatMap { a -> [DropTile] in
            let folders = a == .copyTo ? p.copyFolders : a == .moveTo ? p.moveFolders : []
            return folders.isEmpty ? [DropTile(action: a)] : folders.map { DropTile(action: a, folder: URL(fileURLWithPath: $0)) }
        }
    }

    static func run(_ tile: DropTile, _ files: [URL]) {
        guard !files.isEmpty else { return }
        Task {
            do {
                if let msg = try await perform(tile, files) { LiveCenter.shared.post(icon: "checkmark", text: "", below: msg, seconds: 2) }
            } catch { LiveCenter.shared.post(icon: "exclamationmark.triangle.fill", text: "", below: error.localizedDescription, seconds: 4) }
        }
    }

    static func perform(_ tile: DropTile, _ files: [URL]) async throws -> String? {
        switch tile.action {
        case .shelf:
            ShelfStore.shared.add(files)
            return tr("Added to the shelf")
        case .airdrop:
            guard let s = NSSharingService(named: .sendViaAirDrop), s.canPerform(withItems: files) else { throw Failure(tr("AirDrop is not available.")) }
            NSApp.activate(ignoringOtherApps: true)
            s.perform(withItems: files)
            return nil
        case .zip:
            let dir = files[0].deletingLastPathComponent()
            let name = files.count == 1 ? files[0].lastPathComponent : tr("Archive")
            let dest = unique(dir.appendingPathComponent(name + ".zip"))
            let r: Shell.Result
            if files.count == 1 {
                r = await Shell.run("/usr/bin/ditto", ["-c", "-k", "--sequesterRsrc", "--keepParent", files[0].path, dest.path])
            } else {
                // Gather everything in a temporary folder so files from different places share one archive.
                let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
                defer { try? FileManager.default.removeItem(at: tmp) }
                for f in files { try await copy(f, unique(tmp.appendingPathComponent(f.lastPathComponent))) }
                r = await Shell.run("/usr/bin/ditto", ["-c", "-k", "--sequesterRsrc", tmp.path, dest.path])
            }
            guard r.ok else { throw Failure(r.err) }
            return dest.lastPathComponent
        case .unzip:
            let zips = files.filter { $0.pathExtension.lowercased() == "zip" }
            guard !zips.isEmpty else { throw Failure(tr("Drop a .zip file to unzip it.")) }
            for z in zips {
                let r = await Shell.run("/usr/bin/ditto", ["-x", "-k", z.path, unique(z.deletingPathExtension()).path])
                guard r.ok else { throw Failure(r.err) }
            }
            return tr("Unzipped")
        case .convert:
            let type: UTType = Prefs.shared.d.convertFormat == "png" ? .png : Prefs.shared.d.convertFormat == "heic" ? .heic : .jpeg
            let n = await Task.detached { files.filter { convert($0, to: type) }.count }.value
            guard n > 0 else { throw Failure(tr("No images to convert.")) }
            return tr("Converted: %d", n)
        case .open:
            files.forEach { NSWorkspace.shared.open($0) }
            return nil
        case .icloud:
            let drive = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs")
            guard FileManager.default.fileExists(atPath: drive.path) else { throw Failure(tr("iCloud Drive is turned off.")) }
            for f in files { try await copy(f, unique(drive.appendingPathComponent(f.lastPathComponent))) }
            return "iCloud Drive"
        case .copyTo, .moveTo:
            guard let dir = tile.folder ?? pickFolder() else { return nil }
            for f in files {
                if tile.action == .moveTo {
                    guard f.deletingLastPathComponent().standardizedFileURL != dir.standardizedFileURL else { continue }
                    let dest = unique(dir.appendingPathComponent(f.lastPathComponent))
                    try await Task.detached { try FileManager.default.moveItem(at: f, to: dest) }.value
                } else { try await copy(f, unique(dir.appendingPathComponent(f.lastPathComponent))) }
            }
            return dir.lastPathComponent
        case .trash:
            for f in files { try FileManager.default.trashItem(at: f, resultingItemURL: nil) }
            return tr("Moved to Trash")
        }
    }

    struct Failure: LocalizedError { let m: String; init(_ m: String) { self.m = m }; var errorDescription: String? { m } }

    private static func copy(_ a: URL, _ b: URL) async throws { try await Task.detached { try FileManager.default.copyItem(at: a, to: b) }.value }

    /// Never overwrites: "File.txt" becomes "File 2.txt" when taken.
    nonisolated static func unique(_ u: URL) -> URL {
        guard FileManager.default.fileExists(atPath: u.path) else { return u }
        let ext = u.pathExtension, base = u.deletingPathExtension().lastPathComponent, dir = u.deletingLastPathComponent()
        var n = 2
        while true {
            let c = dir.appendingPathComponent("\(base) \(n)" + (ext.isEmpty ? "" : ".\(ext)"))
            if !FileManager.default.fileExists(atPath: c.path) { return c }
            n += 1
        }
    }

    nonisolated static func convert(_ u: URL, to type: UTType) -> Bool {
        guard let src = CGImageSourceCreateWithURL(u as CFURL, nil), CGImageSourceGetCount(src) > 0, let ext = type.preferredFilenameExtension else { return false }
        let dest = unique(u.deletingPathExtension().appendingPathExtension(ext))
        guard let d = CGImageDestinationCreateWithURL(dest as CFURL, type.identifier as CFString, 1, nil) else { return false }
        CGImageDestinationAddImageFromSource(d, src, 0, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        return CGImageDestinationFinalize(d)
    }

    static func pickFolder() -> URL? {
        let p = NSOpenPanel()
        p.canChooseDirectories = true; p.canChooseFiles = false; p.canCreateDirectories = true
        NSApp.activate(ignoringOtherApps: true)
        return p.runModal() == .OK ? p.url : nil
    }
}
