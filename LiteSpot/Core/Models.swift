import Foundation

// MARK: - Track source

enum TrackSource: String, Codable, Hashable {
    case local      // eigene Dateien
    case audius      // Audius streaming
    case spotify     // Spotify remote control
}

// MARK: - Unified now-playing track (used by the player regardless of source)

struct NowTrack: Equatable {
    let uri: String
    let name: String
    let artists: [String]
    let album: String
    let coverURL: URL?
    let durationMs: Int
    let source: TrackSource

    var artistLine: String { artists.joined(separator: ", ") }

    /// Audius track ID, if this is an Audius track.
    var audiusID: String? {
        uri.hasPrefix("audius:track:") ? String(uri.dropFirst("audius:track:".count)) : nil
    }

    /// Spotify track ID, if this is a Spotify track.
    var trackID: String? {
        uri.hasPrefix("spotify:track:") ? String(uri.dropFirst("spotify:track:".count)) : nil
    }

    /// Local file name, if this is a local track.
    var localFileName: String? {
        uri.hasPrefix("local:") ? String(uri.dropFirst("local:".count)) : nil
    }

    // Legacy init from Spotify STrack
    init(track t: STrack) {
        uri = t.uri
        name = t.name
        artists = t.artists.map(\.name)
        album = t.album?.name ?? ""
        coverURL = art(t.album?.images)
        durationMs = t.durationMs
        source = .spotify
    }

    // Legacy init from engine JSON
    init?(json: String) {
        guard let data = json.data(using: .utf8),
              let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let uri = o["uri"] as? String else { return nil }
        self.uri = uri
        name = o["name"] as? String ?? ""
        artists = o["artists"] as? [String] ?? []
        album = o["album"] as? String ?? ""
        coverURL = (o["cover"] as? String).flatMap { $0.isEmpty ? nil : URL(string: $0) }
        durationMs = (o["duration_ms"] as? NSNumber)?.intValue ?? 0
        source = .spotify
    }

    // Full init
    init(uri: String, name: String, artists: [String], album: String, coverURL: URL?, durationMs: Int, source: TrackSource) {
        self.uri = uri
        self.name = name
        self.artists = artists
        self.album = album
        self.coverURL = coverURL
        self.durationMs = durationMs
        self.source = source
    }
}

// MARK: - Spotify API objects (kept for playlist import & remote mode)

struct SImage: Decodable, Hashable {
    let url: String
    let width: Int?
    let height: Int?
}

func art(_ images: [SImage]?, small: Bool = false) -> URL? {
    guard let images, !images.isEmpty else { return nil }
    if small, let mid = images.last(where: { ($0.width ?? 0) >= 250 }) {
        return URL(string: mid.url)
    }
    return URL(string: images[0].url)
}

struct SArtist: Decodable, Hashable {
    let id: String?
    let name: String
    let uri: String?
    let images: [SImage]?
    let genres: [String]?
}

struct SAlbum: Decodable, Hashable {
    let id: String
    let name: String
    let uri: String
    let images: [SImage]?
    let artists: [SArtist]?
    let releaseDate: String?
    let albumType: String?
    let totalTracks: Int?

    var year: String { String((releaseDate ?? "").prefix(4)) }
}

struct STrack: Decodable, Hashable {
    let id: String?
    let name: String
    let uri: String
    let durationMs: Int
    let artists: [SArtist]
    let album: SAlbum?
    let explicit: Bool?

    var artistLine: String { artists.map(\.name).joined(separator: ", ") }
}

struct SOwner: Decodable, Hashable {
    let id: String
    let displayName: String?
}

struct SPlaylist: Decodable, Hashable {
    let id: String
    let name: String
    let uri: String
    let images: [SImage]?
    let owner: SOwner?
    let description: String?
}

struct SUser: Decodable {
    let id: String
    let displayName: String?
    let images: [SImage]?
}

// MARK: - Paging

private struct Skip: Decodable { init(from decoder: Decoder) throws {} }

struct Paging<T: Decodable>: Decodable {
    let items: [T]
    let next: String?
    let total: Int?

    enum CodingKeys: String, CodingKey { case items, next, total }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        var out: [T] = []
        if var arr = try? c.nestedUnkeyedContainer(forKey: .items) {
            while !arr.isAtEnd {
                if (try? arr.decodeNil()) == true { continue }
                if let v = try? arr.decode(T.self) {
                    out.append(v)
                } else {
                    _ = try? arr.decode(Skip.self)
                }
            }
        }
        items = out
        next = try? c.decodeIfPresent(String.self, forKey: .next)
        total = try? c.decodeIfPresent(Int.self, forKey: .total)
    }
}

// MARK: - Wrappers

struct SavedTrack: Decodable { let track: STrack }
struct SavedAlbum: Decodable { let album: SAlbum }
struct PlayHistory: Decodable { let track: STrack }

struct PlaylistEntry: Decodable {
    let track: STrack?
    enum CodingKeys: String, CodingKey { case item, track }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        track = (try? c.decodeIfPresent(STrack.self, forKey: .item)) ?? (try? c.decodeIfPresent(STrack.self, forKey: .track)) ?? nil
    }
}

struct FullAlbum: Decodable {
    let id: String; let name: String; let uri: String
    let images: [SImage]?; let artists: [SArtist]?
    let releaseDate: String?; let totalTracks: Int?
    let tracks: Paging<STrack>?
}

struct SearchResults: Decodable {
    let tracks: Paging<STrack>?; let artists: Paging<SArtist>?
    let albums: Paging<SAlbum>?; let playlists: Paging<SPlaylist>?
}

// MARK: - Player state (Spotify remote)

struct SDevice: Decodable, Hashable {
    let id: String?; let name: String; let type: String
    let isActive: Bool; let volumePercent: Int?; let supportsVolume: Bool?

    var icon: String {
        switch type.lowercased() {
        case "smartphone": return "iphone"
        case "computer": return "laptopcomputer"
        case "speaker": return "hifispeaker.fill"
        case "tv": return "tv"
        case "tablet": return "ipad"
        case "car", "automobile": return "car.fill"
        case "game_console": return "gamecontroller.fill"
        default: return "speaker.wave.2.fill"
        }
    }
}

struct DevicesResponse: Decodable { let devices: [SDevice] }
struct PlaybackContext: Decodable { let uri: String? }

struct PlaybackState: Decodable {
    var device: SDevice?; var shuffleState: Bool; var repeatState: String
    var progressMs: Int; var isPlaying: Bool; var item: STrack?; var context: PlaybackContext?

    enum CodingKeys: String, CodingKey {
        case device, shuffleState, repeatState, progressMs, isPlaying, item, context
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        device = try? c.decodeIfPresent(SDevice.self, forKey: .device)
        shuffleState = (try? c.decodeIfPresent(Bool.self, forKey: .shuffleState)) ?? false
        repeatState = (try? c.decodeIfPresent(String.self, forKey: .repeatState)) ?? "off"
        progressMs = (try? c.decodeIfPresent(Int.self, forKey: .progressMs)) ?? 0
        isPlaying = (try? c.decodeIfPresent(Bool.self, forKey: .isPlaying)) ?? false
        item = try? c.decodeIfPresent(STrack.self, forKey: .item)
        context = try? c.decodeIfPresent(PlaybackContext.self, forKey: .context)
    }
}

// MARK: - Helpers

extension Int {
    var mmss: String {
        let s = Swift.max(self, 0) / 1000
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

extension Array {
    func uniqued<K: Hashable>(by key: (Element) -> K) -> [Element] {
        var seen = Set<K>()
        return filter { seen.insert(key($0)).inserted }
    }
}
