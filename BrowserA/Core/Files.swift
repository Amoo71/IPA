import Foundation
import Observation
import UIKit
import UniformTypeIdentifiers

/// Sorting for downloads: every kind has its folder.
enum FileKind: String, CaseIterable, Identifiable {
    case video, music, image, document, archive, app, torrent, other
    var id: String { rawValue }
    var folder: String {
        switch self {
        case .video: return "Videos"
        case .music: return "Music"
        case .image: return "Images"
        case .document: return "Documents"
        case .archive: return "Archives"
        case .app: return "Apps"
        case .torrent: return "Torrents"
        case .other: return "Other"
        }
    }
    var title: String {
        switch self {
        case .video: return "Videos"
        case .music: return L("Music", "Musik")
        case .image: return L("Images", "Bilder")
        case .document: return L("Documents", "Dokumente")
        case .archive: return L("Archives", "Archive")
        case .app: return "Apps"
        case .torrent: return "Torrents"
        case .other: return L("Other", "Sonstiges")
        }
    }
    var icon: String {
        switch self {
        case .video: return "film.fill"
        case .music: return "music.note"
        case .image: return "photo.fill"
        case .document: return "doc.text.fill"
        case .archive: return "doc.zipper"
        case .app: return "app.fill"
        case .torrent: return "point.3.connected.trianglepath.dotted"
        case .other: return "doc.fill"
        }
    }

    static func of(_ name: String) -> FileKind {
        switch (name as NSString).pathExtension.lowercased() {
        case "mp4", "mkv", "mov", "m4v", "webm", "avi", "ts", "flv", "wmv", "mpg", "mpeg", "3gp", "m2ts": return .video
        case "mp3", "m4a", "aac", "flac", "wav", "ogg", "opus", "aiff", "alac", "m4b": return .music
        case "jpg", "jpeg", "png", "gif", "webp", "heic", "avif", "svg", "bmp", "tiff", "ico": return .image
        case "pdf", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "txt", "md", "rtf", "epub", "csv", "pages", "numbers", "key", "json", "xml", "srt", "vtt": return .document
        case "zip", "rar", "7z", "tar", "gz", "bz2", "xz", "zst", "iso", "cbz", "tendies": return .archive
        case "ipa", "apk", "dmg", "exe", "msi", "deb", "tipa", "pkg", "appimage": return .app
        case "torrent": return .torrent
        default: return .other
        }
    }
}

struct FileItem: Identifiable, Hashable {
    let url: URL
    let folder: Bool
    let size: Int64
    let date: Date
    var id: String { url.path }
    var name: String { url.lastPathComponent }
    var kind: FileKind { .of(name) }
}

/// The app's Documents folder (also visible in the Files app).
@MainActor
@Observable
final class FileStore {
    static let shared = FileStore()
    /// Goes up when something changed on disk.
    private(set) var version = 0
    private(set) var unpacking: String?

    nonisolated static var root: URL { FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0] }
    func changed() { version += 1 }

    nonisolated static func list(_ dir: URL) -> [FileItem] {
        let keys: [URLResourceKey] = [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey]
        return ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: keys, options: .skipsHiddenFiles)) ?? []).compactMap { u in
            guard u.pathExtension != "part", let v = try? u.resourceValues(forKeys: Set(keys)) else { return nil }
            let d = v.isDirectory ?? false
            return FileItem(url: u, folder: d, size: d ? 0 : Int64(v.fileSize ?? 0), date: v.contentModificationDate ?? .distantPast)
        }
    }
    /// All files below a folder.
    nonisolated static func all(_ dir: URL) -> [FileItem] {
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
        guard let e = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: keys, options: .skipsHiddenFiles) else { return [] }
        var out: [FileItem] = []
        for case let u as URL in e {
            guard u.pathExtension != "part", let v = try? u.resourceValues(forKeys: Set(keys)), v.isRegularFile == true else { continue }
            out.append(FileItem(url: u, folder: false, size: Int64(v.fileSize ?? 0), date: v.contentModificationDate ?? .distantPast))
        }
        return out
    }
    nonisolated static func size(_ dir: URL) -> Int64 {
        guard let e = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: [.totalFileAllocatedSizeKey]) else { return 0 }
        var n: Int64 = 0
        for case let u as URL in e { n += Int64((try? u.resourceValues(forKeys: [.totalFileAllocatedSizeKey]).totalFileAllocatedSize) ?? 0) }
        return n
    }

    /// A free name in the right folder: "a.zip", "a 2.zip" …
    nonisolated static func place(_ name: String, in folder: URL? = nil) -> URL {
        var clean = name.components(separatedBy: CharacterSet(charactersIn: "/\\:\0\n\r")).joined(separator: "_").trimmingCharacters(in: CharacterSet(charactersIn: " ."))
        if clean.isEmpty { clean = "download" }
        if clean.count > 160 { let e = (clean as NSString).pathExtension; clean = String(clean.prefix(150)) + (e.isEmpty ? "" : "." + e.prefix(8)) }
        let dir = folder ?? root.appendingPathComponent(FileKind.of(clean).folder)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let base = (clean as NSString).deletingPathExtension, ext = (clean as NSString).pathExtension
        var u = dir.appendingPathComponent(clean), n = 2
        while FileManager.default.fileExists(atPath: u.path) || FileManager.default.fileExists(atPath: u.path + ".part") {
            u = dir.appendingPathComponent("\(base) \(n)" + (ext.isEmpty ? "" : "." + ext)); n += 1
        }
        return u
    }

    func delete(_ l: [URL]) { for u in l { try? FileManager.default.removeItem(at: u) }; changed() }
    func rename(_ u: URL, _ name: String) {
        let n = name.replacingOccurrences(of: "/", with: "_").trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty, n != u.lastPathComponent else { return }
        try? FileManager.default.moveItem(at: u, to: Self.place(n, in: u.deletingLastPathComponent()))
        changed()
    }
    func move(_ l: [URL], to dir: URL) {
        for u in l where u.deletingLastPathComponent().path != dir.path && !dir.path.hasPrefix(u.path + "/") && u.path != dir.path { try? FileManager.default.moveItem(at: u, to: Self.place(u.lastPathComponent, in: dir)) }
        changed()
    }
    func folder(_ name: String, in dir: URL) { try? FileManager.default.createDirectory(at: dir.appendingPathComponent(name.replacingOccurrences(of: "/", with: "_")), withIntermediateDirectories: true); changed() }

    /// Loose files in the main folder go to their kind's folder.
    func tidy() -> Int {
        let l = Self.list(Self.root).filter { !$0.folder }
        for f in l { try? FileManager.default.moveItem(at: f.url, to: Self.place(f.name)) }
        if !l.isEmpty { changed() }
        return l.count
    }

    func unzip(_ u: URL) async {
        guard unpacking == nil else { return }
        unpacking = u.lastPathComponent
        defer { unpacking = nil; changed() }
        let to = Self.place((u.lastPathComponent as NSString).deletingPathExtension, in: u.deletingLastPathComponent())
        do {
            let n = try await Task.detached(priority: .userInitiated) { try Unzip.run(u, to: to) }.value
            Toast.show(L("\(n) files unpacked", "\(n) Dateien entpackt"), icon: "doc.zipper")
        } catch {
            try? FileManager.default.removeItem(at: to)
            Toast.show(L("Can't unpack this archive", "Archiv lässt sich nicht entpacken"), icon: "exclamationmark.triangle.fill")
        }
    }
}
