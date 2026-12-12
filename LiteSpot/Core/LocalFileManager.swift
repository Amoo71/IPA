import Foundation
import AVFoundation
import UIKit
import UniformTypeIdentifiers

// MARK: - Local file library: imports audio from the Files app / iCloud.

@MainActor
@Observable
final class LocalFileManager {
    static let shared = LocalFileManager()

    var tracks: [LocalTrack] = []
    var playlists: [LocalPlaylist] = []

    private let fm = FileManager.default
    private let root: URL

    private init() {
        let docs = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
        root = docs.appendingPathComponent("Music", isDirectory: true)
        try? fm.createDirectory(at: root, withIntermediateDirectories: true)
        load()
    }

    // MARK: Import

    /// Import files chosen via UIDocumentPickerViewController. Returns count imported.
    @discardableResult
    func importFiles(_ urls: [URL]) -> Int {
        var count = 0
        for src in urls {
            guard src.startAccessingSecurityScopedResource() else { continue }
            defer { src.stopAccessingSecurityScopedResource() }

            let name = src.lastPathComponent
            let dest = root.appendingPathComponent(name)
            if fm.fileExists(atPath: dest.path) { continue }
            do {
                try fm.copyItem(at: src, to: dest)
                if let t = scanFile(dest) {
                    tracks.append(t)
                    count += 1
                }
            } catch {
                print("Import error: \(error.localizedDescription)")
            }
        }
        save()
        return count
    }

    /// Remove a local track (deletes the file).
    func remove(_ track: LocalTrack) {
        try? fm.removeItem(at: track.fileURL)
        tracks.removeAll { $0.id == track.id }
        for i in playlists.indices {
            playlists[i].trackIDs.removeAll { $0 == track.id }
        }
        save()
    }

    // MARK: Playlists

    func createPlaylist(name: String, trackIDs: [String] = []) {
        let p = LocalPlaylist(id: UUID().uuidString, name: name, trackIDs: trackIDs)
        playlists.append(p)
        save()
    }

    func addToPlaylist(_ playlistID: String, trackID: String) {
        guard let i = playlists.firstIndex(where: { $0.id == playlistID }) else { return }
        if !playlists[i].trackIDs.contains(trackID) {
            playlists[i].trackIDs.append(trackID)
            save()
        }
    }

    func removeFromPlaylist(_ playlistID: String, trackID: String) {
        guard let i = playlists.firstIndex(where: { $0.id == playlistID }) else { return }
        playlists[i].trackIDs.removeAll { $0 == trackID }
        save()
    }

    func deletePlaylist(_ id: String) {
        playlists.removeAll { $0.id == id }
        save()
    }

    func tracksFor(playlist: LocalPlaylist) -> [LocalTrack] {
        playlist.trackIDs.compactMap { id in tracks.first { $0.id == id } }
    }

    // MARK: Scan / persistence

    private func scanFile(_ url: URL) -> LocalTrack? {
        let asset = AVURLAsset(url: url)
        let meta = asset.commonMetadata

        func string(_ key: AVMetadataKey) -> String? {
            AVMetadataItem.metadataItems(from: meta, filteredByIdentifier: .init(rawValue: "common/\(key.rawValue)")).first?.stringValue
        }

        let title = string(.commonKeyTitle) ?? url.deletingPathExtension().lastPathComponent
        let artist = string(.commonKeyArtist) ?? "Unbekannt"
        let album = string(.commonKeyAlbumName) ?? ""
        let duration = CMTimeGetSeconds(asset.duration)

        // Extract artwork
        var artworkData: Data?
        if let artItem = AVMetadataItem.metadataItems(from: meta, filteredByIdentifier: .commonIdentifierArtwork).first {
            artworkData = artItem.dataValue
        }

        // Save artwork to cache
        var artworkPath: String?
        if let data = artworkData {
            let artDir = root.appendingPathComponent(".artwork", isDirectory: true)
            try? fm.createDirectory(at: artDir, withIntermediateDirectories: true)
            let artFile = artDir.appendingPathComponent(url.deletingPathExtension().lastPathComponent + ".jpg")
            if let img = UIImage(data: data)?.jpegData(compressionQuality: 0.7) {
                try? img.write(to: artFile)
                artworkPath = artFile.lastPathComponent
            }
        }

        return LocalTrack(
            id: url.lastPathComponent,
            title: title,
            artist: artist,
            album: album,
            durationMs: Int(duration * 1000),
            fileName: url.lastPathComponent,
            artworkFile: artworkPath
        )
    }

    func artworkURL(for track: LocalTrack) -> URL? {
        guard let f = track.artworkFile else { return nil }
        return root.appendingPathComponent(".artwork/\(f)")
    }

    func fileURL(for track: LocalTrack) -> URL {
        root.appendingPathComponent(track.fileName)
    }

    private func load() {
        let store = storeURL
        guard fm.fileExists(atPath: store.path),
              let data = try? Data(contentsOf: store),
              let lib = try? JSONDecoder().decode(LocalLibrary.self, from: data) else {
            // Scan existing files
            rescan()
            return
        }
        tracks = lib.tracks
        playlists = lib.playlists

        // Also pick up any new files not yet in the library
        rescan()
    }

    private func rescan() {
        guard let files = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else { return }
        let audioExts: Set<String> = ["mp3", "m4a", "aac", "flac", "wav", "aiff", "ogg", "opus", "alac"]
        let known = Set(tracks.map(\.fileName))
        for file in files where audioExts.contains(file.pathExtension.lowercased()) && !known.contains(file.lastPathComponent) {
            if let t = scanFile(file) { tracks.append(t) }
        }
    }

    private var storeURL: URL { root.appendingPathComponent(".library.json") }

    private func save() {
        let lib = LocalLibrary(tracks: tracks, playlists: playlists)
        if let data = try? JSONEncoder().encode(lib) {
            try? data.write(to: storeURL)
        }
    }
}

// MARK: - Models

struct LocalTrack: Codable, Hashable, Identifiable {
    let id: String           // == fileName
    let title: String
    let artist: String
    let album: String
    let durationMs: Int
    let fileName: String
    let artworkFile: String?

    var artistLine: String { artist }
    var fileURL: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return docs.appendingPathComponent("Music/\(fileName)")
    }

    /// Convert to the unified NowTrack used by the player.
    func toNowTrack() -> NowTrack {
        let artURL = artworkFile.map { f -> URL in
            let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            return docs.appendingPathComponent("Music/.artwork/\(f)")
        }
        return NowTrack(
            uri: "local:\(id)",
            name: title,
            artists: [artist],
            album: album,
            coverURL: artURL,
            durationMs: durationMs,
            source: .local
        )
    }
}

struct LocalPlaylist: Codable, Hashable, Identifiable {
    let id: String
    var name: String
    var trackIDs: [String]
}

private struct LocalLibrary: Codable {
    let tracks: [LocalTrack]
    let playlists: [LocalPlaylist]
}
