import Foundation
import AuthenticationServices
import CryptoKit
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

private struct TokenResponse: Decodable {
    let access_token: String
    let expires_in: Int
    let refresh_token: String?
}

// MARK: - Auth (Authorization Code + PKCE, no client secret needed)

@MainActor
@Observable
final class AuthManager {
    static let redirectURI = "litespot://callback"
    static let scopes = [
        "user-read-private",
        "user-read-playback-state",
        "user-modify-playback-state",
        "user-read-currently-playing",
        "user-read-recently-played",
        "user-top-read",
        "user-library-read",
        "playlist-read-private",
        "playlist-read-collaborative",
    ]

    var clientID: String
    var isLoggedIn: Bool
    var isBusy = false
    var errorMessage: String?

    @ObservationIgnored private var accessToken: String?
    @ObservationIgnored private var expiry: Date = .distantPast
    @ObservationIgnored private var refreshTask: Task<Void, Error>?
    @ObservationIgnored private var session: ASWebAuthenticationSession?
    @ObservationIgnored private let anchor = AnchorProvider()

    init() {
        clientID = UserDefaults.standard.string(forKey: "clientID") ?? ""
        isLoggedIn = SecureStore.get("refresh") != nil
    }

    func login() async {
        let id = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty else { errorMessage = "Bitte zuerst deine Client ID eintragen."; return }
        clientID = id
        UserDefaults.standard.set(id, forKey: "clientID")
        errorMessage = nil
        isBusy = true
        defer { isBusy = false }

        let verifier = Self.randomString(64)
        var comps = URLComponents(string: "https://accounts.spotify.com/authorize")!
        comps.queryItems = [
            .init(name: "client_id", value: id),
            .init(name: "response_type", value: "code"),
            .init(name: "redirect_uri", value: Self.redirectURI),
            .init(name: "code_challenge_method", value: "S256"),
            .init(name: "code_challenge", value: Self.challenge(for: verifier)),
            .init(name: "scope", value: Self.scopes.joined(separator: " ")),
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
            try await tokenRequest([
                "grant_type": "authorization_code",
                "code": code,
                "redirect_uri": Self.redirectURI,
                "client_id": id,
                "code_verifier": verifier,
            ])
            isLoggedIn = true
        } catch let e as ASWebAuthenticationSessionError where e.code == .canceledLogin {
            // user closed the sheet
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func logout() {
        SecureStore.set(nil, for: "refresh")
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
            guard let refresh = SecureStore.get("refresh") else { throw AuthError.notLoggedIn }
            let task = Task { [clientID] in
                try await self.tokenRequest([
                    "grant_type": "refresh_token",
                    "refresh_token": refresh,
                    "client_id": clientID,
                ])
            }
            refreshTask = task
            defer { refreshTask = nil }
            do { try await task.value } catch {
                if case AuthError.badResponse = error { logout() }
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
            throw AuthError.badResponse("Token-Fehler (\(status)): \(body)")
        }
        accessToken = token.access_token
        expiry = Date().addingTimeInterval(TimeInterval(token.expires_in))
        if let r = token.refresh_token { SecureStore.set(r, for: "refresh") }
    }

    // MARK: PKCE helpers

    private static func randomString(_ length: Int) -> String {
        let chars = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return String((0..<length).map { _ in chars.randomElement()! })
    }

    private static func challenge(for verifier: String) -> String {
        let hash = SHA256.hash(data: Data(verifier.utf8))
        return Data(hash).base64EncodedString()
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
