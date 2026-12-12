import Foundation

// MARK: - Audius REST API (v1) — completely free, no API key required for reads.
// Credit artists as required by Audius guidelines.

@MainActor
final class AudiusAPI {
    static let shared = AudiusAPI()

    private let base = "https://api.audius.co/v1"
    private let appName = "LiteSpot"
    private let session = URLSession.shared
    private let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        return d
    }()

    private init() {}

    // MARK: Generic request

    private func get<T: Decodable>(_ path: String, query: [String: String] = [:], type: T.Type) async throws -> T {
        var comps = URLComponents(string: "\(base)\(path)")!
        var items = query.map { URLQueryItem(name: $0.key, value: $0.value) }
        items.append(URLQueryItem(name: "app_name", value: appName))
        comps.queryItems = items
        let (data, resp) = try await session.data(from: comps.url!)
        guard let http = resp as? HTTPURLResponse, 200..<300 ~= http.statusCode else {
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            throw AudiusError.http(code)
        }
        return try decoder.decode(T.self, from: data)
    }

    // MARK: Tracks

    func trending(genre: String? = nil, time: String = "week") async throws -> [ATrack] {
        var q: [String: String] = ["time": time]
        if let g = genre { q["genre"] = g }
        let r: AResponse<[ATrack]> = try await get("/tracks/trending", query: q, type: AResponse<[ATrack]>.self)
        return r.data ?? []
    }

    func searchTracks(_ query: String, limit: Int = 20) async throws -> [ATrack] {
        let r: AResponse<[ATrack]> = try await get("/tracks/search", query: ["query": query, "limit": "\(limit)"], type: AResponse<[ATrack]>.self)
        return r.data ?? []
    }

    func track(id: String) async throws -> ATrack? {
        let r: AResponse<ATrack> = try await get("/tracks/\(id)", type: AResponse<ATrack>.self)
        return r.data
    }

    func streamURL(trackID: String) -> URL? {
        URL(string: "\(base)/tracks/\(trackID)/stream?app_name=\(appName)")
    }

    // MARK: Users

    func searchUsers(_ query: String, limit: Int = 10) async throws -> [AUser] {
        let r: AResponse<[AUser]> = try await get("/users/search", query: ["query": query, "limit": "\(limit)"], type: AResponse<[AUser]>.self)
        return r.data ?? []
    }

    func user(id: String) async throws -> AUser? {
        let r: AResponse<AUser> = try await get("/users/\(id)", type: AResponse<AUser>.self)
        return r.data
    }

    func userTracks(id: String, limit: Int = 20) async throws -> [ATrack] {
        let r: AResponse<[ATrack]> = try await get("/users/\(id)/tracks", query: ["limit": "\(limit)", "sort": "plays"], type: AResponse<[ATrack]>.self)
        return r.data ?? []
    }

    // MARK: Playlists

    func searchPlaylists(_ query: String, limit: Int = 10) async throws -> [APlaylist] {
        let r: AResponse<[APlaylist]> = try await get("/playlists/search", query: ["query": query, "limit": "\(limit)"], type: AResponse<[APlaylist]>.self)
        return r.data ?? []
    }

    func playlistTracks(id: String) async throws -> [ATrack] {
        let r: AResponse<[ATrack]> = try await get("/playlists/\(id)/tracks", type: AResponse<[ATrack]>.self)
        return r.data ?? []
    }

    func trendingPlaylists() async throws -> [APlaylist] {
        let r: AResponse<[APlaylist]> = try await get("/playlists/trending", type: AResponse<[APlaylist]>.self)
        return r.data ?? []
    }
}

// MARK: - Models

struct AResponse<T: Decodable>: Decodable {
    let data: T?
}

struct AArtwork: Decodable, Hashable {
    let the150X150: String?
    let the480X480: String?
    let the1000X1000: String?

    enum CodingKeys: String, CodingKey {
        case the150X150 = "150x150"
        case the480X480 = "480x480"
        case the1000X1000 = "1000x1000"
    }

    var small: URL? { (the150X150 ?? the480X480).flatMap(URL.init(string:)) }
    var medium: URL? { (the480X480 ?? the1000X1000).flatMap(URL.init(string:)) }
    var large: URL? { (the1000X1000 ?? the480X480).flatMap(URL.init(string:)) }
}

struct AUser: Decodable, Hashable, Identifiable {
    let id: String
    let name: String
    let handle: String
    let bio: String?
    let profilePicture: AArtwork?
    let coverPhoto: AArtwork?
    let trackCount: Int?
    let followerCount: Int?
    let isVerified: Bool?
}

struct ATrack: Decodable, Hashable, Identifiable {
    let id: String
    let title: String
    let duration: Int          // seconds
    let artwork: AArtwork?
    let user: AUser
    let playCount: Int?
    let favoriteCount: Int?
    let repostCount: Int?
    let genre: String?
    let mood: String?
    let description: String?
    let permalink: String?
    let isStreamable: Bool?

    var durationMs: Int { duration * 1000 }
    var artistLine: String { user.name }

    /// Convert to the unified NowTrack used by the player.
    func toNowTrack() -> NowTrack {
        NowTrack(
            uri: "audius:track:\(id)",
            name: title,
            artists: [user.name],
            album: "",
            coverURL: artwork?.large,
            durationMs: durationMs,
            source: .audius
        )
    }
}

struct APlaylist: Decodable, Hashable, Identifiable {
    let id: String
    let playlistName: String
    let description: String?
    let artwork: AArtwork?
    let user: AUser
    let trackCount: Int?
    let totalPlayCount: Int?
    let isAlbum: Bool?
    let repostCount: Int?
    let favoriteCount: Int?
}

enum AudiusError: LocalizedError {
    case http(Int)

    var errorDescription: String? {
        switch self {
        case .http(let code): return "Audius API Fehler (\(code))"
        }
    }
}

// MARK: - Genres list (for browsing)

extension AudiusAPI {
    static let genres = [
        "Electronic", "Hip-Hop/Rap", "Pop", "Rock", "R&B/Soul",
        "Alternative", "Latin", "Metal", "Ambient", "Classical",
        "Country", "Deep House", "Disco", "Drum & Bass", "Dubstep",
        "EDM", "Folk", "Funk", "Future Bass", "House",
        "Indie", "Jazz", "Lo-Fi", "Reggae", "Techno",
        "Trap", "World"
    ]
}
