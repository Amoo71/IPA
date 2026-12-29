import CryptoKit
import Foundation

/// The WebAuthn part of a passkey: what an authenticator has to answer. No interface code, checked in the build.
enum PasskeyCore {
    static let es256 = -7, mldsa65 = -49

    struct Made { var id: Data; var key: Data; var alg: Int; var client: Data; var att: Data; var auth: Data; var spki: Data? }

    /// ES256 is what every site accepts. ML-DSA (post-quantum) is taken when a site offers nothing else.
    static func algorithm(_ offered: [Int]) -> Int? {
        if offered.isEmpty || offered.contains(es256) { return es256 }
        #if compiler(>=6.2)
        if #available(iOS 26.0, macOS 26.0, *), offered.contains(mldsa65) { return mldsa65 }
        #endif
        return nil
    }

    /// May a page on `host` use `rp`? Only its own name or a parent domain – never a bare ending like "com".
    static func allowed(rp: String, host: String) -> Bool {
        let r = rp.lowercased(), h = host.lowercased()
        guard !r.isEmpty, !r.hasPrefix("."), !r.hasSuffix(".") else { return false }
        if r == h { return true }
        let parts = r.split(separator: ".")
        guard h.hasSuffix("." + r), parts.count >= 2 else { return false }
        // "co.uk", "com.au", "github.io" … belong to many owners
        let shared: Set<String> = ["github.io", "gitlab.io", "pages.dev", "workers.dev", "vercel.app", "netlify.app", "web.app", "firebaseapp.com",
                                   "herokuapp.com", "blogspot.com", "appspot.com", "azurewebsites.net", "cloudfront.net", "amazonaws.com", "ngrok.io", "ngrok-free.app", "itch.io", "myshopify.com"]
        if shared.contains(r) { return false }
        if parts.count == 2, parts[1].count == 2, ["co", "com", "net", "org", "gov", "edu", "ac", "or", "ne", "go"].contains(String(parts[0])) { return false }
        return true
    }

    static func clientData(_ type: String, challenge: Data, origin: String) -> Data {
        func esc(_ s: String) -> String { s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") }
        return Data("{\"type\":\"\(type)\",\"challenge\":\"\(b64url(challenge))\",\"origin\":\"\(esc(origin))\",\"crossOrigin\":false}".utf8)
    }

    static func b64url(_ d: Data) -> String {
        d.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    static func create(rp: String, origin: String, challenge: Data, alg: Int) throws -> Made {
        let id = Data((0..<32).map { _ in UInt8.random(in: 0...255) })
        var cose = Data(), key = Data(), spki: Data?
        if alg == es256 {
            let k = P256.Signing.PrivateKey(), pub = k.publicKey.rawRepresentation
            key = k.rawRepresentation
            spki = k.publicKey.derRepresentation
            cose = Data([0xA5, 0x01, 0x02, 0x03, 0x26, 0x20, 0x01, 0x21]) + bytes(pub.prefix(32)) + Data([0x22]) + bytes(pub.suffix(32))
        } else {
            #if compiler(>=6.2)
            guard #available(iOS 26.0, macOS 26.0, *) else { throw VaultError.noKey }
            let k = try MLDSA65.PrivateKey()
            key = k.seedRepresentation
            cose = Data([0xA3, 0x01, 0x07, 0x03, 0x38, 0x30, 0x20]) + bytes(k.publicKey.rawRepresentation)
            #else
            throw VaultError.noKey
            #endif
        }
        // user present + verified + new key data
        var auth = Data(SHA256.hash(data: Data(rp.utf8))) + Data([0x45, 0, 0, 0, 0])
        auth += Data(count: 16) + Data([UInt8(id.count >> 8), UInt8(id.count & 255)]) + id + cose
        let att = Data([0xA3]) + text("fmt") + text("none") + text("attStmt") + Data([0xA0]) + text("authData") + bytes(auth)
        return Made(id: id, key: key, alg: alg, client: clientData("webauthn.create", challenge: challenge, origin: origin), att: att, auth: auth, spki: spki)
    }

    static func sign(rp: String, origin: String, challenge: Data, alg: Int, key: Data) throws -> (client: Data, auth: Data, sig: Data) {
        let client = clientData("webauthn.get", challenge: challenge, origin: origin)
        let auth = Data(SHA256.hash(data: Data(rp.utf8))) + Data([0x05, 0, 0, 0, 0])
        let msg = auth + Data(SHA256.hash(data: client))
        if alg == es256 { return (client, auth, try P256.Signing.PrivateKey(rawRepresentation: key).signature(for: msg).derRepresentation) }
        #if compiler(>=6.2)
        if #available(iOS 26.0, macOS 26.0, *) { return (client, auth, try MLDSA65.PrivateKey(seedRepresentation: key, publicKey: nil).signature(for: msg)) }
        #endif
        throw VaultError.noKey
    }

    // CBOR
    private static func head(_ major: UInt8, _ n: Int) -> Data {
        let m = major << 5
        if n < 24 { return Data([m | UInt8(n)]) }
        if n < 256 { return Data([m | 24, UInt8(n)]) }
        return Data([m | 25, UInt8(n >> 8), UInt8(n & 255)])
    }
    private static func bytes<D: Collection>(_ d: D) -> Data where D.Element == UInt8 { head(2, d.count) + Data(d) }
    private static func text(_ s: String) -> Data { head(3, s.utf8.count) + Data(s.utf8) }
}
