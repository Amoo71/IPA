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

// MARK: - One login for everything
//
// Uses Spotify's own desktop client ID (like librespot), so no developer app is needed.
// The same token unlocks the Web API (browsing) and the playback engine (streaming).

@MainActor
@Observable
final class AuthManager {
    static let clientID = "65b708073fc0480ea92a077233ca87bd"
    static let port: UInt16 = 8898
    static var redirectURI: String { "http://127.0.0.1:\(port)/login" }
    static let scopes = [
        "streaming",
        "user-read-private",
        "user-read-email",
        "user-library-read",
        "user-library-modify",
        "user-top-read",
        "user-read-recently-played",
        "user-read-playback-state",
        "user-modify-playback-state",
        "user-read-currently-playing",
        "user-follow-read",
        "playlist-read-private",
        "playlist-read-collaborative",
    ]
    private static let refreshKey = "km.refresh"

    var isLoggedIn: Bool
    var isBusy = false
    var errorMessage: String?

    @ObservationIgnored private var accessToken: String?
    @ObservationIgnored private var expiry: Date = .distantPast
    @ObservationIgnored private var refreshTask: Task<Void, Error>?
    @ObservationIgnored private var session: ASWebAuthenticationSession?
    @ObservationIgnored private let receiver = LoopbackReceiver()
    @ObservationIgnored private let anchor = AnchorProvider()

    init() {
        isLoggedIn = SecureStore.get(Self.refreshKey) != nil
    }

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
            .init(name: "client_id", value: Self.clientID),
            .init(name: "response_type", value: "code"),
            .init(name: "redirect_uri", value: Self.redirectURI),
            .init(name: "code_challenge_method", value: "S256"),
            .init(name: "code_challenge", value: Self.challenge(for: verifier)),
            .init(name: "scope", value: Self.scopes.joined(separator: " ")),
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
                "redirect_uri": Self.redirectURI,
                "client_id": Self.clientID,
                "code_verifier": verifier,
            ])
            isLoggedIn = true
            return accessToken
        } catch let e as ASWebAuthenticationSessionError where e.code == .canceledLogin {
            return nil
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }

    func logout() {
        SecureStore.set(nil, for: Self.refreshKey)
        accessToken = nil
        expiry = .distantPast
        isLoggedIn = false
    }

    func invalidateAccessToken() { expiry = .distantPast }

    func validToken() async throws -> String {
        if let t = accessToken, Date() < expiry.addingTimeInterval(-60) { return t }
        if let running = refreshTask {
            try await running.value
        } else {
            guard let refresh = SecureStore.get(Self.refreshKey) else { throw AuthError.notLoggedIn }
            let task = Task {
                try await self.tokenRequest([
                    "grant_type": "refresh_token",
                    "refresh_token": refresh,
                    "client_id": Self.clientID,
                ])
            }
            refreshTask = task
            defer { refreshTask = nil }
            do { try await task.value } catch {
                if case AuthError.badResponse(let m) = error, m.contains("invalid_grant") { logout() }
                throw error
            }
        }
        guard let t = accessToken else { throw AuthError.notLoggedIn }
        return t
    }

    private func tokenRequest(_ params: [String: String]) async throws {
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
        accessToken = token.access_token
        expiry = Date().addingTimeInterval(TimeInterval(token.expires_in))
        if let r = token.refresh_token { SecureStore.set(r, for: Self.refreshKey) }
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
