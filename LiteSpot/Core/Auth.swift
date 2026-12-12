import Foundation
import AuthenticationServices
import CryptoKit
import Network
import Security
import UIKit
import Observation

// MARK: - Keychain (falls back to UserDefaults if the keychain is unavailable, e.g. in some LiveContainer setups)

enum SecureStore {
    private static let service = "litespot"

    static func set(_ value: String?, for key: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
        ]
        SecItemDelete(query as CFDictionary)
        UserDefaults.standard.removeObject(forKey: "fallback.\(key)")
        guard let value else { return }
        var add = query
        add[kSecValueData as String] = Data(value.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        if SecItemAdd(add as CFDictionary, nil) != errSecSuccess {
            UserDefaults.standard.set(value, forKey: "fallback.\(key)")
        }
    }

    static func get(_ key: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var out: AnyObject?
        if SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess,
           let data = out as? Data, let s = String(data: data, encoding: .utf8) {
            return s
        }
        return UserDefaults.standard.string(forKey: "fallback.\(key)")
    }
}

enum AuthError: LocalizedError {
    case notLoggedIn, noCode, badResponse(String)
    var errorDescription: String? {
        switch self {
        case .notLoggedIn: return "Nicht angemeldet."
        case .noCode: return "Spotify hat keinen Anmeldecode zurückgegeben."
        case .badResponse(let m): return m
        }
    }
}

private final class AnchorProvider: NSObject, ASWebAuthenticationPresentationContextProviding {
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.compactMap(\.keyWindow).first ?? scenes.first?.windows.first ?? ASPresentationAnchor()
    }
}

// MARK: - Loopback receiver for the OAuth redirect (http://127.0.0.1:8898/login)

final class LoopbackReceiver {
    private var listener: NWListener?

    /// Starts listening and waits until the socket is ready (so the browser can't race us).
    func start(port: UInt16, onResult: @escaping (Result<String, Error>) -> Void) async throws {
        stop()
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!)
        let l = try NWListener(using: params)
        listener = l
        l.newConnectionHandler = { conn in Self.handle(conn, onResult: onResult) }
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            var resumed = false
            let resume: (Error?) -> Void = { err in
                guard !resumed else { return }
                resumed = true
                if let err { cont.resume(throwing: err) } else { cont.resume() }
            }
            l.stateUpdateHandler = { state in
                switch state {
                case .ready: resume(nil)
                case .failed(let e): resume(e)
                default: break
                }
            }
            l.start(queue: .main)
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                resume(AuthError.badResponse("Anmeldung konnte nicht vorbereitet werden (Port \(port) belegt?)."))
            }
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
    }

    private static func handle(_ conn: NWConnection, onResult: @escaping (Result<String, Error>) -> Void) {
        conn.start(queue: .main)
        conn.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { data, _, _, _ in
            let request = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
            let path = request.split(separator: " ").dropFirst().first.map(String.init) ?? ""
            let items = URLComponents(string: "http://127.0.0.1" + path)?.queryItems ?? []
            let html = """
            <html><head><meta name='viewport' content='width=device-width'></head>\
            <body style='font-family:-apple-system;background:#000;color:#fff;text-align:center;padding-top:30vh'>\
            <h2>Fertig ✓</h2><p>Du kannst zu LiteSpot zurück.</p></body></html>
            """
            let response = "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(html.utf8.count)\r\nConnection: close\r\n\r\n\(html)"
            conn.send(content: response.data(using: .utf8), completion: .contentProcessed { _ in conn.cancel() })
            if let code = items.first(where: { $0.name == "code" })?.value {
                onResult(.success(code))
            } else if let err = items.first(where: { $0.name == "error" })?.value {
                onResult(.failure(AuthError.badResponse("Spotify meldet: \(err)")))
            }
        }
    }
}

private struct TokenResponse: Decodable {
    let access_token: String
    let expires_in: Int
    let refresh_token: String?
}

// MARK: - Logins
//
// 1. Playback login with Spotify's own desktop client ID (like librespot). Required: only
//    this kind of token lets the engine stream. Also the fallback for the Web API.
// 2. Optional Web API login with the user's *own* developer client ID. Spotify heavily
//    rate-limits the shared desktop ID for the Web API (HTTP 429), so browsing, search and
//    library use the personal ID whenever it is set up.

@MainActor
final class TokenSlot {
    let refreshKey: String
    var clientID: String
    var accessToken: String?
    var expiry: Date = .distantPast
    var refreshTask: Task<Void, Error>?

    init(refreshKey: String, clientID: String) {
        self.refreshKey = refreshKey
        self.clientID = clientID
    }

    var hasRefresh: Bool { SecureStore.get(refreshKey) != nil }
}

@MainActor
@Observable
final class AuthManager {
    static let sharedClientID = "65b708073fc0480ea92a077233ca87bd"
    static let port: UInt16 = 8898
    static var loopbackRedirect: String { "http://127.0.0.1:\(port)/login" }
    static let webRedirect = "litespot://callback"

    static let engineScopes = [
        "streaming",
        "user-read-private",
        "user-library-read",
        "user-library-modify",
        "user-top-read",
        "user-read-recently-played",
        "user-follow-read",
        "playlist-read-private",
        "playlist-read-collaborative",
    ]
    /// Bump when `webScopes` changes so the user re-confirms once.
    static let webScopesVersion = 2
    static let webScopes = [
        "user-read-private",
        "user-read-playback-state",
        "user-modify-playback-state",
        "user-read-currently-playing",
        "user-library-read",
        "user-library-modify",
        "user-top-read",
        "user-read-recently-played",
        "user-follow-read",
        "playlist-read-private",
        "playlist-read-collaborative",
    ]

    /// Playback login done (required to use the app).
    var isLoggedIn: Bool
    /// Own developer client connected for the Web API.
    var hasWebClient: Bool
    /// User chose "later" on the client-ID setup screen.
    var webSetupSkipped: Bool
    var isBusy = false
    var errorMessage: String?

    @ObservationIgnored private let engineSlot = TokenSlot(refreshKey: "km.refresh", clientID: AuthManager.sharedClientID)
    @ObservationIgnored private let webSlot = TokenSlot(refreshKey: "web.refresh", clientID: UserDefaults.standard.string(forKey: "clientID") ?? "")
    @ObservationIgnored private var session: ASWebAuthenticationSession?
    @ObservationIgnored private let receiver = LoopbackReceiver()
    @ObservationIgnored private let anchor = AnchorProvider()

    init() {
        isLoggedIn = SecureStore.get("km.refresh") != nil
        hasWebClient = SecureStore.get("web.refresh") != nil
            && !(UserDefaults.standard.string(forKey: "clientID") ?? "").isEmpty
            && UserDefaults.standard.integer(forKey: "web.scopes") >= AuthManager.webScopesVersion
        webSetupSkipped = UserDefaults.standard.bool(forKey: "web.skipped")
    }

    var webClientID: String { webSlot.clientID }

    // MARK: Playback login (loopback redirect, Spotify desktop client)

    /// Runs the browser login. Returns a fresh access token (the engine needs it once).
    func login() async -> String? {
        errorMessage = nil
        isBusy = true
        defer {
            isBusy = false
            receiver.stop()
            session = nil
        }

        let verifier = Self.randomString(64)
        var comps = URLComponents(string: "https://accounts.spotify.com/authorize")!
        comps.queryItems = [
            .init(name: "client_id", value: Self.sharedClientID),
            .init(name: "response_type", value: "code"),
            .init(name: "redirect_uri", value: Self.loopbackRedirect),
            .init(name: "code_challenge_method", value: "S256"),
            .init(name: "code_challenge", value: Self.challenge(for: verifier)),
            .init(name: "scope", value: Self.engineScopes.joined(separator: " ")),
        ]
        let authURL = comps.url!

        do {
            let code: String = try await withCheckedThrowingContinuation { cont in
                var done = false
                let finish: (Result<String, Error>) -> Void = { result in
                    DispatchQueue.main.async {
                        guard !done else { return }
                        done = true
                        self.session?.cancel()
                        cont.resume(with: result)
                    }
                }
                Task { @MainActor in
                    do {
                        try await self.receiver.start(port: Self.port, onResult: finish)
                    } catch {
                        finish(.failure(error))
                        return
                    }
                    let s = ASWebAuthenticationSession(url: authURL, callbackURLScheme: "litespot") { _, error in
                        if let error { finish(.failure(error)) }
                    }
                    s.presentationContextProvider = self.anchor
                    s.prefersEphemeralWebBrowserSession = false
                    self.session = s
                    if !s.start() { finish(.failure(AuthError.badResponse("Anmeldefenster konnte nicht geöffnet werden."))) }
                }
            }
            try await tokenRequest([
                "grant_type": "authorization_code",
                "code": code,
                "redirect_uri": Self.loopbackRedirect,
                "client_id": Self.sharedClientID,
                "code_verifier": verifier,
            ], slot: engineSlot)
            isLoggedIn = true
            return engineSlot.accessToken
        } catch let e as ASWebAuthenticationSessionError where e.code == .canceledLogin {
            return nil
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }

    // MARK: Web API login with the user's own client ID

    func connectWebClient(_ rawID: String) async -> Bool {
        let id = rawID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard id.count >= 20 else { errorMessage = "Das sieht nicht nach einer Client ID aus."; return false }
        errorMessage = nil
        isBusy = true
        defer { isBusy = false; session = nil }

        let verifier = Self.randomString(64)
        var comps = URLComponents(string: "https://accounts.spotify.com/authorize")!
        comps.queryItems = [
            .init(name: "client_id", value: id),
            .init(name: "response_type", value: "code"),
            .init(name: "redirect_uri", value: Self.webRedirect),
            .init(name: "code_challenge_method", value: "S256"),
            .init(name: "code_challenge", value: Self.challenge(for: verifier)),
            .init(name: "scope", value: Self.webScopes.joined(separator: " ")),
        ]
        do {
            let callback: URL = try await withCheckedThrowingContinuation { cont in
                let s = ASWebAuthenticationSession(url: comps.url!, callbackURLScheme: "litespot") { url, error in
                    if let url { cont.resume(returning: url) } else { cont.resume(throwing: error ?? AuthError.noCode) }
                }
                s.presentationContextProvider = anchor
                s.prefersEphemeralWebBrowserSession = false
                session = s
                if !s.start() { cont.resume(throwing: AuthError.badResponse("Anmeldefenster konnte nicht geöffnet werden.")) }
            }
            let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
            if let err = items.first(where: { $0.name == "error" })?.value {
                throw AuthError.badResponse("Spotify meldet: \(err)")
            }
            guard let code = items.first(where: { $0.name == "code" })?.value else { throw AuthError.noCode }
            webSlot.clientID = id
            UserDefaults.standard.set(id, forKey: "clientID")
            try await tokenRequest([
                "grant_type": "authorization_code",
                "code": code,
                "redirect_uri": Self.webRedirect,
                "client_id": id,
                "code_verifier": verifier,
            ], slot: webSlot)
            UserDefaults.standard.set(Self.webScopesVersion, forKey: "web.scopes")
            UserDefaults.standard.set(false, forKey: "web.skipped")
            webSetupSkipped = false
            hasWebClient = true
            return true
        } catch let e as ASWebAuthenticationSessionError where e.code == .canceledLogin {
            return false
        } catch {
            let msg = error.localizedDescription
            if msg.contains("INVALID_CLIENT") || msg.contains("invalid_client") {
                errorMessage = "Spotify kennt diese Client ID nicht – bitte im Dashboard kopieren."
            } else if msg.lowercased().contains("redirect") {
                errorMessage = "Redirect URI fehlt: trag im Dashboard litespot://callback ein."
            } else {
                errorMessage = msg
            }
            return false
        }
    }

    func skipWebSetup() {
        webSetupSkipped = true
        UserDefaults.standard.set(true, forKey: "web.skipped")
    }

    func disconnectWebClient() {
        SecureStore.set(nil, for: webSlot.refreshKey)
        webSlot.accessToken = nil
        webSlot.expiry = .distantPast
        hasWebClient = false
    }

    func logout() {
        SecureStore.set(nil, for: engineSlot.refreshKey)
        engineSlot.accessToken = nil
        engineSlot.expiry = .distantPast
        disconnectWebClient()
        isLoggedIn = false
    }

    // MARK: Tokens

    /// Token for the Web API: own client if connected, otherwise the shared one.
    func validToken() async throws -> String {
        try await token(hasWebClient ? webSlot : engineSlot)
    }

    /// Token that the playback engine accepts (Spotify desktop client, `streaming` scope).
    func engineToken() async throws -> String {
        try await token(engineSlot)
    }

    var usingSharedWebClient: Bool { !hasWebClient }

    func invalidateAccessToken() {
        (hasWebClient ? webSlot : engineSlot).expiry = .distantPast
    }

    private func token(_ slot: TokenSlot) async throws -> String {
        if let t = slot.accessToken, Date() < slot.expiry.addingTimeInterval(-60) { return t }
        if let running = slot.refreshTask {
            try await running.value
        } else {
            guard let refresh = SecureStore.get(slot.refreshKey) else { throw AuthError.notLoggedIn }
            let task = Task {
                try await self.tokenRequest([
                    "grant_type": "refresh_token",
                    "refresh_token": refresh,
                    "client_id": slot.clientID,
                ], slot: slot)
            }
            slot.refreshTask = task
            defer { slot.refreshTask = nil }
            do { try await task.value } catch {
                if case AuthError.badResponse(let m) = error, m.contains("invalid_grant") {
                    if slot === webSlot { disconnectWebClient() } else { logout() }
                }
                throw error
            }
        }
        guard let t = slot.accessToken else { throw AuthError.notLoggedIn }
        return t
    }

    private func tokenRequest(_ params: [String: String], slot: TokenSlot) async throws {
        var req = URLRequest(url: URL(string: "https://accounts.spotify.com/api/token")!)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.httpBody = params.map { "\($0.key)=\(Self.formEncode($0.value))" }.joined(separator: "&").data(using: .utf8)
        let (data, resp) = try await URLSession.shared.data(for: req)
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200, let token = try? JSONDecoder().decode(TokenResponse.self, from: data) else {
            let body = String(data: data, encoding: .utf8) ?? ""
            throw AuthError.badResponse("Anmeldung fehlgeschlagen (\(status)): \(body)")
        }
        slot.accessToken = token.access_token
        slot.expiry = Date().addingTimeInterval(TimeInterval(token.expires_in))
        if let r = token.refresh_token { SecureStore.set(r, for: slot.refreshKey) }
    }

    // MARK: PKCE helpers

    private static func randomString(_ length: Int) -> String {
        let chars = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789")
        return String((0..<length).map { _ in chars.randomElement()! })
    }

    private static func challenge(for verifier: String) -> String {
        Data(SHA256.hash(data: Data(verifier.utf8))).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private static func formEncode(_ s: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
    }
}
