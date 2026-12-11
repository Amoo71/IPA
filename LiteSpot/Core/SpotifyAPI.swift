import Foundation
import Observation

struct APIError: LocalizedError {
    let status: Int
    let message: String
    let reason: String?

    var errorDescription: String? { message }
    var isNoDevice: Bool {
        reason == "NO_ACTIVE_DEVICE" || (status == 404 && message.localizedCaseInsensitiveContains("device"))
    }
}

private struct ErrorEnvelope: Decodable {
    struct Inner: Decodable { let status: Int?; let message: String?; let reason: String? }
    let error: Inner
}

/// Thin Web API client. One shared URLSession, no background work, no prefetching.
@MainActor
@Observable
final class SpotifyAPI {
    @ObservationIgnored let auth: AuthManager
    @ObservationIgnored private let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        return d
    }()
    @ObservationIgnored private let session: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.waitsForConnectivity = false
        cfg.timeoutIntervalForRequest = 15
        cfg.urlCache = URLCache(memoryCapacity: 8 << 20, diskCapacity: 64 << 20)
        return URLSession(configuration: cfg)
    }()

    init(auth: AuthManager) { self.auth = auth }

    // MARK: Core

    func url(_ path: String, _ query: [String: String] = [:]) -> URL {
        var c = URLComponents(string: "https://api.spotify.com/v1/" + path)!
        if !query.isEmpty { c.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) } }
        return c.url!
    }

    @discardableResult
    private func raw(_ method: String, _ url: URL, body: [String: Any]? = nil, retried: Bool = false) async throws -> (Data, Int) {
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.setValue("Bearer \(try await auth.validToken())", forHTTPHeaderField: "Authorization")
        if let body {
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        } else if method != "GET" {
            req.httpBody = Data() // Spotify wants Content-Length on PUT/POST
        }
        let (data, resp) = try await session.data(for: req)
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0

        if status == 401 && !retried {
            auth.invalidateAccessToken()
            return try await raw(method, url, body: body, retried: true)
        }
        if status == 429 && !retried {
            let wait = Double((resp as? HTTPURLResponse)?.value(forHTTPHeaderField: "Retry-After") ?? "1") ?? 1
            try await Task.sleep(for: .seconds(min(wait, 5)))
            return try await raw(method, url, body: body, retried: true)
        }
        if status >= 400 {
            let env = try? JSONDecoder().decode(ErrorEnvelope.self, from: data)
            var msg = env?.error.message ?? String(data: data.prefix(300), encoding: .utf8) ?? ""
            if msg.isEmpty { msg = "HTTP \(status)" }
            if status == 403 && (msg.localizedCaseInsensitiveContains("not be registered") || msg.localizedCaseInsensitiveContains("dashboard")) {
                msg = "Dein Spotify-Account ist nicht für diese Developer-App freigeschaltet. Im Dashboard → deine App → Settings → User Management deine Spotify-E-Mail hinzufügen. (\(msg))"
            } else if status == 403 && msg.localizedCaseInsensitiveContains("premium") {
                msg = "Spotify verlangt für Developer-Apps einen Premium-Account. (\(msg))"
            }
            throw APIError(status: status, message: "\(msg) [HTTP \(status)]", reason: env?.error.reason)
        }
        return (data, status)
    }

    func get<T: Decodable>(_ path: String, _ query: [String: String] = [:]) async throws -> T {
        try await get(url: url(path, query))
    }

    func get<T: Decodable>(url: URL) async throws -> T {
        let (data, _) = try await raw("GET", url)
        return try decoder.decode(T.self, from: data)
    }

    func getOptional<T: Decodable>(_ path: String, _ query: [String: String] = [:]) async throws -> T? {
        let (data, status) = try await raw("GET", url(path, query))
        if status == 204 || data.isEmpty { return nil }
        return try decoder.decode(T.self, from: data)
    }

    func send(_ method: String, _ path: String, _ query: [String: String] = [:], body: [String: Any]? = nil) async throws {
        try await raw(method, url(path, query), body: body)
    }

    // MARK: Endpoints

    func me() async throws -> SUser { try await get("me") }
    func myPlaylists() async throws -> Paging<SPlaylist> { try await get("me/playlists", ["limit": "50"]) }
    func savedTracks() async throws -> Paging<SavedTrack> { try await get("me/tracks", ["limit": "50"]) }
    func savedAlbums() async throws -> Paging<SavedAlbum> { try await get("me/albums", ["limit": "50"]) }
    func recentlyPlayed() async throws -> Paging<PlayHistory> { try await get("me/player/recently-played", ["limit": "30"]) }
    func topTracks() async throws -> Paging<STrack> { try await get("me/top/tracks", ["limit": "20", "time_range": "short_term"]) }
    func topArtists() async throws -> Paging<SArtist> { try await get("me/top/artists", ["limit": "12", "time_range": "medium_term"]) }
    func playlist(_ id: String) async throws -> SPlaylist { try await get("playlists/\(id)") }
    func playlistItems(_ id: String) async throws -> Paging<PlaylistEntry> { try await get("playlists/\(id)/items", ["limit": "50"]) }
    func album(_ id: String) async throws -> FullAlbum { try await get("albums/\(id)") }
    func artist(_ id: String) async throws -> SArtist { try await get("artists/\(id)") }
    func artistAlbums(_ id: String) async throws -> Paging<SAlbum> {
        try await get("artists/\(id)/albums", ["include_groups": "album,single", "limit": "10"])
    }
    func search(_ q: String) async throws -> SearchResults {
        try await get("search", ["q": q, "type": "track,artist,album,playlist", "limit": "10"])
    }

    // MARK: Player

    func playbackState() async throws -> PlaybackState? { try await getOptional("me/player") }
    func devices() async throws -> [SDevice] { (try await get("me/player/devices") as DevicesResponse).devices }

    func play(context: String? = nil, uris: [String]? = nil, offsetURI: String? = nil, deviceID: String? = nil) async throws {
        var body: [String: Any] = [:]
        if let context { body["context_uri"] = context }
        if let uris { body["uris"] = uris }
        if let offsetURI { body["offset"] = ["uri": offsetURI] }
        try await send("PUT", "me/player/play", deviceID.map { ["device_id": $0] } ?? [:], body: body.isEmpty ? nil : body)
    }
    func pause() async throws { try await send("PUT", "me/player/pause") }
    func resume(deviceID: String? = nil) async throws { try await send("PUT", "me/player/play", deviceID.map { ["device_id": $0] } ?? [:]) }
    func next() async throws { try await send("POST", "me/player/next") }
    func previous() async throws { try await send("POST", "me/player/previous") }
    func seek(_ ms: Int) async throws { try await send("PUT", "me/player/seek", ["position_ms": String(ms)]) }
    func shuffle(_ on: Bool) async throws { try await send("PUT", "me/player/shuffle", ["state": on ? "true" : "false"]) }
    func repeatMode(_ mode: String) async throws { try await send("PUT", "me/player/repeat", ["state": mode]) }
    func volume(_ percent: Int) async throws { try await send("PUT", "me/player/volume", ["volume_percent": String(percent)]) }
    func transfer(to id: String, play: Bool) async throws {
        try await send("PUT", "me/player", body: ["device_ids": [id], "play": play])
    }
}
