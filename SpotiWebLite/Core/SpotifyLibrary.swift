import Foundation
import AuthenticationServices
import CryptoKit
import Security
import UIKit
import Observation

// MARK: - Web session (the token Spotify Web itself uses – no extra login needed)

/// Spotify Web sends its own access token with every API request; the page script passes it on.
/// Kept in memory only and used only for read requests to api.spotify.com.
@MainActor
@Observable
final class WebSession {
    static let shared = WebSession()
    private(set) var token: String?
    @ObservationIgnored private var receivedAt = Date.distantPast

    func set(_ t: String) {
        if t != token { token = t }
        receivedAt = Date()
    }

    /// Spotify's web tokens live about an hour; the page hands over fresh ones as it renews them.
    var fresh: String? {
        guard let token, Date().timeIntervalSince(receivedAt) < 55 * 60 else { return nil }
        return token
    }

    func invalidate() { token = nil }
}

// MARK: - Spotify account (official Web API, the user's own developer client ID, PKCE)

/// Read-only access to the user's library. Playback still happens in the web player.
@MainActor
@Observable
final class SpotifyAccount {
    static let shared = SpotifyAccount()

    static let redirect = "litespot://callback"
    static let scopes = "playlist-read-private playlist-read-collaborative user-library-read user-follow-read "
        + "playlist-modify-private playlist-modify-public user-library-modify user-follow-modify"

    /// Also kept in the Keychain, so it survives reinstalls.
    var clientID: String = UserDefaults.standard.string(forKey: "sp.clientID") ?? Keychain.get("sp.clientID") ?? ""
    private(set) var connected = false
    private(set) var busy = false
    var error: String?

    @ObservationIgnored private var accessToken: String?
    @ObservationIgnored private var expiry = Date.distantPast
    @ObservationIgnored private let anchor = AnchorProvider()
    @ObservationIgnored private var session: ASWebAuthenticationSession?
    @ObservationIgnored private var usedWeb = false

    /// Client ID + sign-in kept in a file in Documents too: it survives updates and reinstalls even where
    /// the Keychain / UserDefaults of the sideload container are wiped.
    private static var keyFile: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent(".spotiweblite-spotify.json")
    }

    private static func saveKeyFile() {
        let id = UserDefaults.standard.string(forKey: "sp.clientID") ?? Keychain.get("sp.clientID") ?? ""
        let refresh = Keychain.get("sp.refresh") ?? ""
        if id.isEmpty && refresh.isEmpty { try? FileManager.default.removeItem(at: keyFile); return }
        if let d = try? JSONSerialization.data(withJSONObject: ["clientID": id, "refresh": refresh]) { try? d.write(to: keyFile, options: .atomic) }
    }

    private static func restoreKeyFile() {
        guard let d = try? Data(contentsOf: keyFile), let o = try? JSONSerialization.jsonObject(with: d) as? [String: String] else { return }
        if let id = o["clientID"], !id.isEmpty, (UserDefaults.standard.string(forKey: "sp.clientID") ?? Keychain.get("sp.clientID") ?? "").isEmpty {
            UserDefaults.standard.set(id, forKey: "sp.clientID")
            Keychain.set(id, for: "sp.clientID")
        }
        if let r = o["refresh"], !r.isEmpty, Keychain.get("sp.refresh") == nil { Keychain.set(r, for: "sp.refresh") }
    }

    /// Saves the current key state (also after a settings import).
    func backupKey() { Self.saveKeyFile() }

    private init() {
        Self.restoreKeyFile()
        clientID = UserDefaults.standard.string(forKey: "sp.clientID") ?? Keychain.get("sp.clientID") ?? ""
        if UserDefaults.standard.string(forKey: "sp.clientID") == nil, !clientID.isEmpty {
            UserDefaults.standard.set(clientID, forKey: "sp.clientID")      // restored from the Keychain
        }
        connected = Keychain.get("sp.refresh") != nil && !clientID.isEmpty
    }

    /// After importing settings.
    func reloadClientID() {
        Self.restoreKeyFile()
        let id = UserDefaults.standard.string(forKey: "sp.clientID") ?? Keychain.get("sp.clientID") ?? ""
        if id != clientID { clientID = id }
        connected = Keychain.get("sp.refresh") != nil && !clientID.isEmpty
    }

    /// Library can load: own developer app connected, or Spotify Web is logged in.
    var canLoad: Bool { connected || WebSession.shared.token != nil || WebPlayer.shared.loggedIn }
    var viaWeb: Bool { !connected && WebSession.shared.token != nil }

    func connect() async {
        let id = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard id.count >= 20 else { error = L("Please enter your Client ID from the Spotify dashboard.", "Bitte deine Client ID aus dem Spotify-Dashboard eintragen."); return }
        busy = true
        error = nil
        defer { busy = false }
        let verifier = Self.randomVerifier()
        let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64URL
        var comps = URLComponents(string: "https://accounts.spotify.com/authorize")!
        comps.queryItems = [
            .init(name: "client_id", value: id),
            .init(name: "response_type", value: "code"),
            .init(name: "redirect_uri", value: Self.redirect),
            .init(name: "code_challenge_method", value: "S256"),
            .init(name: "code_challenge", value: challenge),
            .init(name: "scope", value: Self.scopes),
        ]
        do {
            let callback: URL = try await withCheckedThrowingContinuation { cont in
                let s = ASWebAuthenticationSession(url: comps.url!, callbackURLScheme: "litespot") { url, err in
                    if let url { cont.resume(returning: url) } else { cont.resume(throwing: err ?? URLError(.cancelled)) }
                }
                s.presentationContextProvider = anchor
                session = s
                s.start()
            }
            let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
            if let e = items.first(where: { $0.name == "error" })?.value { throw LibraryError.message("Spotify meldet: \(e)") }
            guard let code = items.first(where: { $0.name == "code" })?.value else { throw LibraryError.message(L("No sign-in code received.", "Kein Anmeldecode erhalten.")) }
            try await tokenRequest([
                "grant_type": "authorization_code", "code": code, "redirect_uri": Self.redirect,
                "client_id": id, "code_verifier": verifier,
            ])
            UserDefaults.standard.set(id, forKey: "sp.clientID")
            Keychain.set(id, for: "sp.clientID")
            clientID = id
            connected = true
            Self.saveKeyFile()
        } catch let e as ASWebAuthenticationSessionError where e.code == .canceledLogin {
            // user closed the sheet
        } catch {
            let msg = error.localizedDescription
            self.error = msg.lowercased().contains("redirect")
                ? L("Redirect URI doesn't match. Enter exactly \(Self.redirect) in the Spotify dashboard.", "Redirect URI passt nicht. Trag im Spotify-Dashboard genau \(Self.redirect) ein.")
                : msg
        }
    }

    func disconnect() {
        Keychain.set(nil, for: "sp.refresh")
        Self.saveKeyFile()
        accessToken = nil
        expiry = .distantPast
        connected = false
    }

    func token() async throws -> String {
        usedWeb = false
        if connected {
            if let t = accessToken, Date() < expiry { return t }
            if let refresh = Keychain.get("sp.refresh") {
                do {
                    try await tokenRequest(["grant_type": "refresh_token", "refresh_token": refresh, "client_id": clientID])
                    if let t = accessToken { return t }
                } catch {
                    if WebSession.shared.fresh == nil { throw error }
                }
            } else {
                connected = false
            }
        }
        // no own app (or it failed): the login of Spotify Web
        if let t = WebSession.shared.fresh { usedWeb = true; return t }
        throw LibraryError.notConnected
    }

    func invalidate() {
        accessToken = nil
        if usedWeb { WebSession.shared.invalidate() }
    }

    /// Token of the user's own developer app only (the optional backup path).
    func ownToken() async throws -> String {
        guard connected else { throw LibraryError.notConnected }
        if let t = accessToken, Date() < expiry { return t }
        guard let refresh = Keychain.get("sp.refresh") else { connected = false; throw LibraryError.notConnected }
        try await tokenRequest(["grant_type": "refresh_token", "refresh_token": refresh, "client_id": clientID])
        if let t = accessToken { return t }
        throw LibraryError.notConnected
    }

    private func tokenRequest(_ form: [String: String]) async throws {
        var req = URLRequest(url: URL(string: "https://accounts.spotify.com/api/token")!)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        req.httpBody = form.map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: allowed) ?? $0.value)" }
            .joined(separator: "&").data(using: .utf8)
        let (data, resp) = try await URLSession.shared.data(for: req)
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        guard (resp as? HTTPURLResponse)?.statusCode == 200, let access = json["access_token"] as? String else {
            if form["grant_type"] == "refresh_token" { disconnect() }
            let msg = (json["error_description"] as? String) ?? (json["error"] as? String) ?? L("Sign-in failed.", "Anmeldung fehlgeschlagen.")
            throw LibraryError.message(msg)
        }
        accessToken = access
        expiry = Date().addingTimeInterval(Double((json["expires_in"] as? Int) ?? 3600) - 60)
        if let r = json["refresh_token"] as? String { Keychain.set(r, for: "sp.refresh"); Self.saveKeyFile() }
    }

    private static func randomVerifier() -> String {
        let chars = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return String((0..<64).map { _ in chars.randomElement()! })
    }
}

enum LibraryError: LocalizedError {
    case notConnected, message(String)
    var errorDescription: String? {
        switch self {
        case .notConnected: return L("Not connected to Spotify.", "Nicht mit Spotify verbunden.")
        case .message(let m): return m
        }
    }
}

private final class AnchorProvider: NSObject, ASWebAuthenticationPresentationContextProviding {
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.compactMap(\.keyWindow).first ?? scenes.first?.windows.first ?? ASPresentationAnchor()
    }
}

private extension Data {
    var base64URL: String {
        base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
}

/// Keychain with a UserDefaults fallback (some sideload setups have no keychain access).
enum Keychain {
    private static let service = "spotiweblite"

    static func set(_ value: String?, for key: String) {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: key]
        SecItemDelete(q as CFDictionary)
        UserDefaults.standard.removeObject(forKey: "kc.\(key)")
        guard let value else { return }
        var add = q
        add[kSecValueData as String] = Data(value.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        if SecItemAdd(add as CFDictionary, nil) != errSecSuccess { UserDefaults.standard.set(value, forKey: "kc.\(key)") }
    }

    static func get(_ key: String) -> String? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: key,
                                kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var out: AnyObject?
        if SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data, let s = String(data: d, encoding: .utf8) { return s }
        return UserDefaults.standard.string(forKey: "kc.\(key)")
    }
}

// MARK: - Library (cached on disk, refreshed on demand)

struct LibraryItem: Codable, Identifiable, Hashable {
    let id: String
    let uri: String
    let name: String
    let subtitle: String
    let image: String?
}

enum LibrarySection: String, CaseIterable, Identifiable, Codable {
    // order = default tab order
    case songs, playlists, albums, artists, files
    var id: String { rawValue }
    var title: String {
        switch self {
        case .playlists: return "Playlists"
        case .songs: return "Songs"
        case .albums: return L("Albums", "Alben")
        case .artists: return L("Artists", "Künstler")
        case .files: return L("Files", "Dateien")
        }
    }
}

@MainActor
@Observable
final class LibraryStore {
    static let shared = LibraryStore()

    private(set) var items: [String: [LibraryItem]] = [:]
    private(set) var loading = false
    private(set) var updated: Date?
    var error: String?

    @ObservationIgnored private let file: URL = {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("library.json")
    }()

    private struct Cache: Codable {
        var items: [String: [LibraryItem]]
        var updated: Date
    }

    private init() {
        if let d = try? Data(contentsOf: file), let c = try? JSONDecoder().decode(Cache.self, from: d) {
            items = c.items
            updated = c.updated
        }
    }

    func list(_ s: LibrarySection) -> [LibraryItem] {
        let all = items[s.rawValue] ?? []
        guard s == .playlists, !pinned.isEmpty else { return all }
        let pins = all.filter { pinned.contains($0.id) }.sorted { (pinned.firstIndex(of: $0.id) ?? 0) < (pinned.firstIndex(of: $1.id) ?? 0) }
        return pins + all.filter { !pinned.contains($0.id) }
    }

    private func saveCache() {
        if let d = try? JSONEncoder().encode(Cache(items: items, updated: updated ?? Date())) { try? d.write(to: file, options: .atomic) }
    }

    /// Loads only if there is no cache yet or it is older than an hour.
    func loadIfNeeded() async {
        if let updated, error == nil, Date().timeIntervalSince(updated) < 3600, !items.isEmpty { return }
        await refresh()
    }

    func refresh() async {
        guard SpotifyAccount.shared.canLoad, !loading else { return }
        loading = true
        error = nil
        defer { loading = false }
        // own Spotify app (dev key); the web login only if no key is set
        do {
            // one after another (Spotify throttles parallel bursts); each section shows up as soon as it is done
            var new = items
            var failure: Error?
            let jobs: [(LibrarySection, String, Int, String?, (([String: Any]) -> LibraryItem?))] = [
                (.playlists, "me/playlists?limit=50", 40, nil, { o in
                    Self.item(o, subtitle: (o["owner"] as? [String: Any])?["display_name"] as? String ?? "Playlist") }),
                (.songs, "me/tracks?limit=50", 200, nil, { o in
                    (o["track"] as? [String: Any]).flatMap { t in Self.item(t, subtitle: Self.artists(t), imageFrom: t["album"] as? [String: Any]) } }),
                (.albums, "me/albums?limit=50", 40, nil, { o in
                    (o["album"] as? [String: Any]).flatMap { a in Self.item(a, subtitle: Self.artists(a)) } }),
                (.artists, "me/following?type=artist&limit=50", 40, "artists", { o in
                    Self.item(o, subtitle: L("Artist", "Künstler")) }),
            ]
            for (section, path, maxPages, container, map) in jobs {
                var shown = 0
                do {
                    new[section.rawValue] = try await pages(path, maxPages: maxPages, container: container, progress: { [weak self] part in
                        guard let self else { return }
                        // big lists: redraw every ~200 rows only (a redraw per page made taps laggy while loading)
                        if section != .playlists, part.count - shown < 200 { return }
                        shown = part.count
                        var snapshot = self.items
                        snapshot[section.rawValue] = part      // songs etc. appear page by page
                        self.items = snapshot
                    }, map: map)
                    items = new
                    updated = Date()
                    saveCache()
                } catch {
                    failure = failure ?? error          // keep what loaded; try the other sections
                }
            }
            if let failure { self.error = failure.localizedDescription }
        } catch {
            self.error = error.localizedDescription
        }
    }

    // MARK: Changing the library (long press / create)

    /// Pinned playlists come first (Spotify's API can't reorder the library itself).
    var pinned: [String] = UserDefaults.standard.stringArray(forKey: "lib.pinned") ?? [] {
        didSet { UserDefaults.standard.set(pinned, forKey: "lib.pinned") }
    }
    func togglePin(_ item: LibraryItem) {
        if pinned.contains(item.id) { pinned.removeAll { $0 == item.id } } else { pinned.insert(item.id, at: 0) }
    }

    static func spotifyID(_ item: LibraryItem) -> String {
        item.uri.split(separator: ":").last.map(String.init) ?? item.id
    }

    func createPlaylist(name: String, description: String, isPublic: Bool) async throws {
        var body: [String: Any] = ["name": name, "public": isPublic]
        if !description.isEmpty { body["description"] = description }
        _ = try await send("POST", "me/playlists", body: body)
        await refresh()
    }

    func renamePlaylist(_ item: LibraryItem, name: String, description: String?) async throws {
        var body: [String: Any] = ["name": name]
        if let description { body["description"] = description }
        _ = try await send("PUT", "playlists/\(Self.spotifyID(item))", body: body)
        replace(item, in: .playlists) { LibraryItem(id: $0.id, uri: $0.uri, name: name, subtitle: $0.subtitle, image: $0.image) }
    }

    /// Playlists: unfollow (Spotify's "delete"). Songs/albums: remove from library. Artists: unfollow.
    func remove(_ item: LibraryItem, from section: LibrarySection) async throws {
        let id = Self.spotifyID(item)
        switch section {
        case .playlists: _ = try await send("DELETE", "playlists/\(id)/followers")
        case .songs: _ = try await send("DELETE", "me/tracks?ids=\(id)")
        case .albums: _ = try await send("DELETE", "me/albums?ids=\(id)")
        case .artists: _ = try await send("DELETE", "me/following?type=artist&ids=\(id)")
        case .files: return
        }
        replace(item, in: section) { _ in nil }
    }

    private func replace(_ item: LibraryItem, in section: LibrarySection, with f: (LibraryItem) -> LibraryItem?) {
        var list = items[section.rawValue] ?? []
        if let i = list.firstIndex(where: { $0.id == item.id }) {
            if let n = f(list[i]) { list[i] = n } else { list.remove(at: i) }
            items[section.rawValue] = list
            saveCache()
        }
    }

    /// Web login first (called from inside the Spotify page, exactly like the web player does it),
    /// the user's own developer app only as a backup. Returns the status and body.
    private func call(_ method: String, _ url: URL, body: [String: Any]? = nil) async throws -> (Int, Data) {
        let bodyText = try body.map { String(decoding: try JSONSerialization.data(withJSONObject: $0), as: UTF8.self) }
        var ownError: Error?
        var ownStatus = 0
        if SpotifyAccount.shared.connected {
            do {
                var req = URLRequest(url: url)
                req.httpMethod = method
                req.setValue("Bearer \(try await SpotifyAccount.shared.ownToken())", forHTTPHeaderField: "Authorization")
                if let bodyText {
                    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
                    req.httpBody = Data(bodyText.utf8)
                }
                for attempt in 0..<4 {
                    let (data, resp) = try await URLSession.shared.data(for: req)
                    let http = resp as? HTTPURLResponse
                    ownStatus = http?.statusCode ?? 0
                    if ownStatus == 429, attempt < 3 {         // throttled: wait as long as Spotify says
                        let wait = min(Double(http?.value(forHTTPHeaderField: "Retry-After") ?? "") ?? 1.5, 6)
                        try await Task.sleep(nanoseconds: UInt64((wait + 0.2) * 1_000_000_000))
                        continue
                    }
                    if ownStatus != 401 && ownStatus != 403 { return (ownStatus, data) }
                    break
                }
            } catch { ownError = error }
        }
        // no key: the login of Spotify Web, called from inside the page
        if WebSession.shared.fresh == nil {
            await WebPlayer.shared.requestToken()
            for _ in 0..<20 where WebSession.shared.fresh == nil {      // or wait for the page to use its token once
                try? await Task.sleep(nanoseconds: 300_000_000)
            }
        }
        if let t = WebSession.shared.fresh,
           let (st, data) = await WebPlayer.shared.pageFetch(method, url.absoluteString, token: t, body: bodyText) {
            if st == 401 { WebSession.shared.invalidate() }
            return (st, data)
        }
        if ownStatus != 0 { return (ownStatus, Data()) }
        throw ownError ?? LibraryError.notConnected
    }

    private func send(_ method: String, _ path: String, body: [String: Any]? = nil) async throws -> Data {
        let (status, data) = try await call(method, URL(string: "https://api.spotify.com/v1/" + path)!, body: body)
        guard (200..<300).contains(status) else {
            if status == 403 || status == 401 {
                throw LibraryError.message(L("Spotify didn't allow this – e.g. you can only change your own playlists.",
                                             "Spotify hat das nicht erlaubt – z. B. kannst du nur eigene Playlists ändern."))
            }
            throw LibraryError.message(L("Spotify error \(status).", "Spotify-Fehler \(status)."))
        }
        return data
    }

    // MARK: Web API helpers

    private func get(_ url: URL) async throws -> [String: Any] {
        let (status, data) = try await call("GET", url)
        if status == 429 {
            throw LibraryError.message(L("Spotify is slowing down requests right now. Pull to refresh in a minute – or add your own Spotify app key below, that's never throttled like this.", "Spotify bremst gerade die Anfragen. In einer Minute neu laden – oder unten deinen eigenen Spotify-App-Key eintragen, der wird so nicht gebremst."))
        }
        if status == 401 || status == 403 {
            throw LibraryError.message(L("Spotify Web didn't hand over the library yet. Open Spotify once, wait a moment, then pull to refresh.",
                                         "Spotify Web hat die Bibliothek noch nicht freigegeben. Öffne Spotify kurz, warte einen Moment und lade dann neu."))
        }
        guard status == 200, let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw LibraryError.message(L("Spotify error \(status).", "Spotify-Fehler \(status)."))
        }
        return json
    }

    private func pages(_ path: String, maxPages: Int, container: String? = nil, progress: (([LibraryItem]) -> Void)? = nil,
                       map: ([String: Any]) -> LibraryItem?) async throws -> [LibraryItem] {
        var next = URL(string: "https://api.spotify.com/v1/" + path)
        var out: [LibraryItem] = []
        var n = 0
        while let url = next, n < maxPages {
            var page = try await get(url)
            if let container, let inner = page[container] as? [String: Any] { page = inner }
            out += (page["items"] as? [[String: Any]] ?? []).compactMap(map)
            progress?(out)
            next = (page["next"] as? String).flatMap(URL.init(string:))
            n += 1
            if next != nil, !SpotifyAccount.shared.connected {
                try? await Task.sleep(nanoseconds: 350_000_000)      // gentle: Spotify throttles bursts on the web login
            }
        }
        return out
    }

    private nonisolated static func item(_ o: [String: Any], subtitle: String, imageFrom: [String: Any]? = nil) -> LibraryItem? {
        guard let id = o["id"] as? String, let uri = o["uri"] as? String, let name = o["name"] as? String else { return nil }
        return LibraryItem(id: id, uri: uri, name: name, subtitle: subtitle, image: image(imageFrom ?? o))
    }

    private nonisolated static func artists(_ o: [String: Any]) -> String {
        ((o["artists"] as? [[String: Any]]) ?? []).compactMap { $0["name"] as? String }.joined(separator: ", ")
    }

    /// Picks a small image (the list shows ~48 pt thumbnails).
    private nonisolated static func image(_ o: [String: Any]) -> String? {
        let imgs = (o["images"] as? [[String: Any]]) ?? []
        let sorted = imgs.sorted { (($0["width"] as? Int) ?? 0) < (($1["width"] as? Int) ?? 0) }
        return (sorted.first { (($0["width"] as? Int) ?? 0) >= 120 } ?? sorted.last)?["url"] as? String
    }
}
