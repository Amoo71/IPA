import Foundation
import AVFoundation
import UIKit
import Observation

// MARK: - Own music files (Files tab)

struct LocalTrack: Codable, Identifiable, Hashable {
    let id: String
    var file: String              // name inside Music/
    var title: String
    var artist: String
    var album: String
    var artwork: String?          // name inside Music/Artwork/
    var durationMs: Int
    var added: Date
}

struct LocalPlaylist: Codable, Identifiable, Hashable {
    let id: String
    var name: String
    var trackIDs: [String]
    var artwork: String?
}

/// Imported audio files with editable title/artist/album/cover, plus own playlists.
/// Everything lives in Documents/Music (kept through updates and in the settings-independent backup of the app's data).
@MainActor
@Observable
final class LocalLibrary {
    static let shared = LocalLibrary()

    private(set) var tracks: [LocalTrack] = []
    private(set) var playlists: [LocalPlaylist] = []

    let dir: URL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Music", isDirectory: true)
    private var artDir: URL { dir.appendingPathComponent("Artwork", isDirectory: true) }
    private var index: URL { dir.appendingPathComponent("library.json") }

    private struct Index: Codable { var tracks: [LocalTrack]; var playlists: [LocalPlaylist] }

    private init() {
        try? FileManager.default.createDirectory(at: artDir, withIntermediateDirectories: true)
        if let d = try? Data(contentsOf: index), let i = try? JSONDecoder().decode(Index.self, from: d) {
            tracks = i.tracks
            playlists = i.playlists
        }
    }

    private func save() {
        if let d = try? JSONEncoder().encode(Index(tracks: tracks, playlists: playlists)) { try? d.write(to: index, options: .atomic) }
    }

    func url(_ t: LocalTrack) -> URL { dir.appendingPathComponent(t.file) }
    func artworkURL(_ name: String?) -> URL? { name.map { artDir.appendingPathComponent($0) } }
    func track(_ id: String) -> LocalTrack? { tracks.first { $0.id == id } }
    func tracks(of p: LocalPlaylist) -> [LocalTrack] { p.trackIDs.compactMap(track) }

    // MARK: Import

    /// Copies the files in and reads title/artist/album/cover. Returns names that iOS can't play.
    func importFiles(_ urls: [URL]) async -> [String] {
        var failed: [String] = []
        for src in urls {
            let access = src.startAccessingSecurityScopedResource()
            defer { if access { src.stopAccessingSecurityScopedResource() } }
            let id = UUID().uuidString.lowercased()
            let ext = src.pathExtension.isEmpty ? "m4a" : src.pathExtension.lowercased()
            let file = "\(id).\(ext)"
            let dest = dir.appendingPathComponent(file)
            let copied = await Task.detached(priority: .userInitiated) { () -> Bool in
                (try? FileManager.default.copyItem(at: src, to: dest)) != nil
            }.value
            guard copied else { failed.append(src.lastPathComponent); continue }

            let asset = AVURLAsset(url: dest)
            let playable = (try? await asset.load(.isPlayable)) ?? false
            guard playable else {
                try? FileManager.default.removeItem(at: dest)
                failed.append(src.lastPathComponent)
                continue
            }
            let duration = (try? await asset.load(.duration)).map { Int(CMTimeGetSeconds($0) * 1000) } ?? 0
            let meta = (try? await asset.load(.commonMetadata)) ?? []
            func text(_ key: AVMetadataKey) async -> String? {
                guard let item = AVMetadataItem.metadataItems(from: meta, withKey: key, keySpace: .common).first else { return nil }
                return try? await item.load(.stringValue)
            }
            let title = await text(.commonKeyTitle) ?? src.deletingPathExtension().lastPathComponent
            let artist = await text(.commonKeyArtist) ?? ""
            let album = await text(.commonKeyAlbumName) ?? ""
            var art: String?
            if let item = AVMetadataItem.metadataItems(from: meta, filteredByIdentifier: .commonIdentifierArtwork).first,
               let data = try? await item.load(.dataValue), let img = UIImage(data: data) {
                art = saveArtwork(img)
            }
            tracks.insert(LocalTrack(id: id, file: file, title: title, artist: artist, album: album,
                                     artwork: art, durationMs: max(0, duration), added: Date()), at: 0)
        }
        save()
        return failed
    }

    private func saveArtwork(_ img: UIImage) -> String? {
        let side: CGFloat = 600
        let scale = min(1, side / max(img.size.width, img.size.height))
        let size = CGSize(width: img.size.width * scale, height: img.size.height * scale)
        let small = UIGraphicsImageRenderer(size: size).image { _ in img.draw(in: CGRect(origin: .zero, size: size)) }
        guard let data = small.jpegData(compressionQuality: 0.85) else { return nil }
        let name = UUID().uuidString.lowercased() + ".jpg"
        try? data.write(to: artDir.appendingPathComponent(name))
        return name
    }

    // MARK: Edit

    func update(_ t: LocalTrack, title: String, artist: String, album: String, artwork: UIImage?) {
        guard let i = tracks.firstIndex(where: { $0.id == t.id }) else { return }
        tracks[i].title = title.isEmpty ? tracks[i].title : title
        tracks[i].artist = artist
        tracks[i].album = album
        if let artwork, let name = saveArtwork(artwork) {
            if let old = tracks[i].artwork { try? FileManager.default.removeItem(at: artDir.appendingPathComponent(old)) }
            tracks[i].artwork = name
        }
        save()
        LocalPlayer.shared.refreshMetadata()
    }

    func delete(_ t: LocalTrack) {
        try? FileManager.default.removeItem(at: url(t))
        if let a = t.artwork { try? FileManager.default.removeItem(at: artDir.appendingPathComponent(a)) }
        tracks.removeAll { $0.id == t.id }
        for i in playlists.indices { playlists[i].trackIDs.removeAll { $0 == t.id } }
        save()
    }

    func moveTracks(from: IndexSet, to: Int) {
        tracks.move(fromOffsets: from, toOffset: to)
        save()
    }

    // MARK: Playlists

    @discardableResult
    func createPlaylist(_ name: String, with ids: [String] = []) -> LocalPlaylist {
        let p = LocalPlaylist(id: UUID().uuidString.lowercased(), name: name.isEmpty ? L("New playlist", "Neue Playlist") : name, trackIDs: ids, artwork: nil)
        playlists.insert(p, at: 0)
        save()
        return p
    }

    func rename(_ p: LocalPlaylist, _ name: String, artwork: UIImage? = nil) {
        guard let i = playlists.firstIndex(where: { $0.id == p.id }) else { return }
        if !name.isEmpty { playlists[i].name = name }
        if let artwork, let n = saveArtwork(artwork) {
            if let old = playlists[i].artwork { try? FileManager.default.removeItem(at: artDir.appendingPathComponent(old)) }
            playlists[i].artwork = n
        }
        save()
    }

    func delete(_ p: LocalPlaylist) {
        if let a = p.artwork { try? FileManager.default.removeItem(at: artDir.appendingPathComponent(a)) }
        playlists.removeAll { $0.id == p.id }
        save()
    }

    func add(_ t: LocalTrack, to p: LocalPlaylist) {
        guard let i = playlists.firstIndex(where: { $0.id == p.id }), !playlists[i].trackIDs.contains(t.id) else { return }
        playlists[i].trackIDs.append(t.id)
        save()
    }

    func remove(at offsets: IndexSet, from p: LocalPlaylist) {
        guard let i = playlists.firstIndex(where: { $0.id == p.id }) else { return }
        playlists[i].trackIDs.remove(atOffsets: offsets)
        save()
    }

    func move(in p: LocalPlaylist, from: IndexSet, to: Int) {
        guard let i = playlists.firstIndex(where: { $0.id == p.id }) else { return }
        playlists[i].trackIDs.move(fromOffsets: from, toOffset: to)
        save()
    }

    func movePlaylists(from: IndexSet, to: Int) {
        playlists.move(fromOffsets: from, toOffset: to)
        save()
    }
}

// MARK: - Player for own files

/// Plays local files natively. Only one source plays at a time: starting here pauses Spotify,
/// and Spotify starting again stops this.
@MainActor
@Observable
final class LocalPlayer {
    static let shared = LocalPlayer()

    private(set) var active = false
    private(set) var queue: [LocalTrack] = []
    private(set) var index = 0
    private(set) var state: WebPlayer.State?
    private(set) var shuffle = false
    private(set) var repeatMode = "false"          // "false" | "true" (queue) | "mixed" (one song)

    @ObservationIgnored private let player = AVPlayer()
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var endObserver: NSObjectProtocol?
    @ObservationIgnored private var startedAt = Date.distantPast

    private init() {
        player.automaticallyWaitsToMinimizeStalling = false
        // a few updates are enough – the screens move the position on by themselves
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 5, preferredTimescale: 1), queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.publish() }
        }
        endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: nil, queue: .main) { [weak self] n in
            MainActor.assumeIsolated {
                guard let self, (n.object as? AVPlayerItem) === self.player.currentItem else { return }
                self.finished()
            }
        }
    }

    /// Call, Siri, headphones out: iOS paused the player – show it.
    @ObservationIgnored private lazy var watcher = player.observe(\.timeControlStatus) { [weak self] _, _ in
        Task { @MainActor in self?.publish() }
    }

    var current: LocalTrack? { queue.indices.contains(index) ? queue[index] : nil }

    func play(_ tracks: [LocalTrack], start: Int = 0) {
        guard !tracks.isEmpty else { return }
        queue = tracks
        index = max(0, min(start, tracks.count - 1))
        if shuffle { shuffleQueue(keepCurrent: true) }
        active = true
        _ = watcher
        startedAt = Date()
        WebPlayer.shared.command("pause")
        try? AVAudioSession.sharedInstance().setActive(true)
        load()
    }

    /// Spotify started playing again → step aside.
    func yield() {
        guard active, Date().timeIntervalSince(startedAt) > 2.5 else { return }
        player.pause()
        active = false
        state = nil
    }

    func command(_ c: String, _ arg: Int = 0) {
        switch c {
        case "play": startedAt = Date(); WebPlayer.shared.command("pause"); player.play()
        case "pause": player.pause()
        case "toggle":
            if player.timeControlStatus == .paused { startedAt = Date(); WebPlayer.shared.command("pause"); player.play() } else { player.pause() }
        case "next": step(+1, user: true)
        case "prev":
            if CMTimeGetSeconds(player.currentTime()) > 3 { player.seek(to: .zero) } else { step(-1, user: true) }
        case "seek": player.seek(to: CMTime(value: CMTimeValue(arg), timescale: 1000))
        case "shuffle": shuffle.toggle(); if shuffle { shuffleQueue(keepCurrent: true) }
        case "repeat": repeatMode = repeatMode == "false" ? "true" : (repeatMode == "true" ? "mixed" : "false")
        default: break
        }
        // let the player settle, then report
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in self?.publish() }
    }

    func refreshMetadata() {
        guard let cur = current, let fresh = LocalLibrary.shared.track(cur.id) else { return }
        queue[index] = fresh
        publish()
    }

    private func load() {
        guard let t = current else { return }
        player.replaceCurrentItem(with: AVPlayerItem(url: LocalLibrary.shared.url(t)))
        player.play()
        publish()
    }

    private func step(_ d: Int, user: Bool) {
        guard !queue.isEmpty else { return }
        var i = index + d
        if i >= queue.count { i = (repeatMode == "true" || user) ? 0 : -1 }
        if i < 0 { if d < 0 { i = 0 } else { player.pause(); publish(); return } }
        index = i
        load()
    }

    private func finished() {
        if repeatMode == "mixed" { player.seek(to: .zero); player.play(); publish() } else { step(+1, user: false) }
    }

    private func shuffleQueue(keepCurrent: Bool) {
        guard let cur = current else { return }
        var rest = queue.enumerated().filter { $0.offset != index }.map(\.element)
        rest.shuffle()
        queue = keepCurrent ? [cur] + rest : rest
        index = 0
    }

    private func publish() {
        guard active, let t = current else { return }
        let pos = Int(max(0, CMTimeGetSeconds(player.currentTime())) * 1000)
        var dur = t.durationMs
        if dur <= 0, let d = player.currentItem?.duration, d.isNumeric { dur = Int(CMTimeGetSeconds(d) * 1000) }
        state = WebPlayer.State(title: t.title, artist: t.artist.isEmpty ? L("Own file", "Eigene Datei") : t.artist, album: t.album,
                                artwork: LocalLibrary.shared.artworkURL(t.artwork),
                                playing: player.timeControlStatus != .paused, positionMs: pos, durationMs: dur,
                                liked: nil, shuffle: shuffle, repeatMode: repeatMode)
        NowPlayingBridge.shared.update(Playback.state)
    }
}

// MARK: - One facade for "what is playing" (Spotify or own file)

@MainActor
enum Playback {
    static var local: Bool { LocalPlayer.shared.active }
    static var state: WebPlayer.State? { local ? LocalPlayer.shared.state : WebPlayer.shared.state }
    static func command(_ c: String, _ arg: Int = 0) {
        if local { LocalPlayer.shared.command(c, arg) } else { WebPlayer.shared.command(c, arg) }
    }
}
