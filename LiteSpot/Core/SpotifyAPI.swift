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

    /// Small response cache (60 s) + request de-duplication: fewer requests, less radio time, no 429 bursts.
    @ObservationIgnored private var cache: [URL: (at: Date, data: Data)] = [:]
    @ObservationIgnored private var inflight: [URL: Task<Data, Error>] = [:]

    init(auth: AuthManager) { self.auth = auth }

    func clearCache() { cache.removeAll() }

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
        if status == 429 {
            let wait = Int((resp as? HTTPURLResponse)?.value(forHTTPHeaderField: "Retry-After") ?? "") ?? 2
            let env = try? JSONDecoder().decode(ErrorEnvelope.self, from: data)
            if !retried && wait <= 6 {
                try await Task.sleep(for: .seconds(Double(max(wait, 1))))
                return try await raw(method, url, body: body, retried: true)
            }
            let msg: String
            if env?.error.reason != nil {
                msg = "Kontingent deiner Developer-App ist erreicht. Versuch es später nochmal."
            } else if auth.usingSharedWebClient {
                msg = "Spotify drosselt die gemeinsame Kennung (429). Richte in den Einstellungen deine eigene Client ID ein."
            } else {
                msg = "Spotify drosselt gerade (429). In \(wait) s nochmal versuchen."
            }
            throw APIError(status: 429, message: msg, reason: env?.error.reason)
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
        if let hit = cache[url], Date().timeIntervalSince(hit.at) < 60 {
            return try decoder.decode(T.self, from: hit.data)
        }
        if let running = inflight[url] {
            return try decoder.decode(T.self, from: try await running.value)
        }
        let task = Task { try await self.raw("GET", url).0 }
        inflight[url] = task
        defer { inflight[url] = nil }
        let data = try await task.value
        cache[url] = (Date(), data)
        if cache.count > 200 { cache = cache.filter { Date().timeIntervalSince($0.value.at) < 60 } }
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

    // MARK: Endpoints (browsing only – playback is handled by the engine)

    func me() async throws -> SUser { try await get("me") }
    func myPlaylists() async throws -> Paging<SPlaylist> { try await get("me/playlists", ["limit": "50"]) }
    func savedTracks() async throws -> Paging<SavedTrack> { try await get("me/tracks", ["limit": "50"]) }
    func savedAlbums() async throws -> Paging<SavedAlbum> { try await get("me/albums", ["limit": "50"]) }
    func recentlyPlayed() async throws -> Paging<PlayHistory> { try await get("me/player/recently-played", ["limit": "30"]) }
    func topTracks() async throws -> Paging<STrack> { try await get("me/top/tracks", ["limit": "20", "time_range": "short_term"]) }
    func topArtists() async throws -> Paging<SArtist> { try await get("me/top/artists", ["limit": "12", "time_range": "medium_term"]) }
    func playlist(_ id: String) async throws -> SPlaylist { try await get("playlists/\(id)") }

    func playlistItems(_ id: String) async throws -> Paging<PlaylistEntry> {
        do {
            return try await get("playlists/\(id)/items", ["limit": "50"])
        } catch let e as APIError where e.status == 404 || e.status == 403 || e.status == 400 {
            return try await get("playlists/\(id)/tracks", ["limit": "50"])
        }
    }

    func album(_ id: String) async throws -> FullAlbum { try await get("albums/\(id)") }
    func artist(_ id: String) async throws -> SArtist { try await get("artists/\(id)") }
    func artistAlbums(_ id: String) async throws -> Paging<SAlbum> {
        try await get("artists/\(id)/albums", ["include_groups": "album,single", "limit": "20"])
    }

    private struct TopTracks: Decodable { let tracks: [STrack] }
    func artistTopTracks(_ id: String) async throws -> [STrack] {
        (try await get("artists/\(id)/top-tracks", ["market": "from_token"]) as TopTracks).tracks
    }

    private struct NewReleases: Decodable { let albums: Paging<SAlbum> }
    func newReleases() async throws -> [SAlbum] {
        (try await get("browse/new-releases", ["limit": "12"]) as NewReleases).albums.items
    }

    func search(_ q: String) async throws -> SearchResults {
        do {
            return try await get("search", ["q": q, "type": "track,artist,album,playlist", "limit": "20"])
        } catch let e as APIError where e.status == 400 {
            return try await get("search", ["q": q, "type": "track,artist,album,playlist", "limit": "10"])
        }
    }

    // MARK: Remote control of the official Spotify app (fallback when the engine can't play)

    func playbackState() async throws -> PlaybackState? { try await getOptional("me/player") }
    func devices() async throws -> [SDevice] { (try await getOptional("me/player/devices") as DevicesResponse?)?.devices ?? [] }

    func remotePlay(context: String?, uris: [String]?, offsetURI: String?, deviceID: String?) async throws {
        var body: [String: Any] = [:]
        if let context { body["context_uri"] = context }
        if let uris { body["uris"] = uris }
        if let offsetURI { body["offset"] = ["uri": offsetURI] }
        try await send("PUT", "me/player/play", deviceID.map { ["device_id": $0] } ?? [:], body: body.isEmpty ? nil : body)
    }
    func remotePause() async throws { try await send("PUT", "me/player/pause") }
    func remoteResume() async throws { try await send("PUT", "me/player/play") }
    func remoteNext() async throws { try await send("POST", "me/player/next") }
    func remotePrevious() async throws { try await send("POST", "me/player/previous") }
    func remoteSeek(_ ms: Int) async throws { try await send("PUT", "me/player/seek", ["position_ms": String(ms)]) }
    func remoteShuffle(_ on: Bool) async throws { try await send("PUT", "me/player/shuffle", ["state": on ? "true" : "false"]) }
    func remoteRepeat(_ mode: Int) async throws {
        try await send("PUT", "me/player/repeat", ["state": mode == 2 ? "track" : (mode == 1 ? "context" : "off")])
    }
    func transfer(to id: String, play: Bool) async throws {
        try await send("PUT", "me/player", body: ["device_ids": [id], "play": play])
    }

    // MARK: Liked songs

    func isSaved(trackID: String) async throws -> Bool {
        do {
            let r: [Bool] = try await get("me/tracks/contains", ["ids": trackID])
            return r.first ?? false
        } catch let e as APIError where [400, 403, 404, 410].contains(e.status) {
            let r: [Bool] = try await get("me/library/contains", ["uris": "spotify:track:\(trackID)"])
            return r.first ?? false
        }
    }

    func setSaved(trackID: String, _ saved: Bool) async throws {
        defer { clearCache() }
        do {
            try await send(saved ? "PUT" : "DELETE", "me/tracks", ["ids": trackID])
        } catch let e as APIError where [400, 403, 404, 410].contains(e.status) {
            try await send(saved ? "PUT" : "DELETE", "me/library", ["uris": "spotify:track:\(trackID)"])
        }
    }
}
