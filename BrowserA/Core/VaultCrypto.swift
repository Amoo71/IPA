import CommonCrypto
import CryptoKit
import Foundation

// Only Foundation + CryptoKit here: the same file is compiled and checked on its own in the build.

enum VaultError: LocalizedError {
    case damaged, wrongPassphrase, noKey
    var errorDescription: String? {
        switch self {
        case .damaged: return "Damaged data"
        case .wrongPassphrase: return "Wrong passphrase"
        case .noKey: return "No key"
        }
    }
}

/// Contents: AES-256-GCM. 256-bit symmetric keys also hold up against quantum computers.
/// The key itself is locked to this device's Secure Enclave with two independent methods at once –
/// classic P-256 and, from iOS 26, the post-quantum ML-KEM-768. Both would have to be broken.
enum VaultCrypto {
    static func newKey() -> SymmetricKey { SymmetricKey(size: .bits256) }

    static func seal(_ d: Data, _ key: SymmetricKey, _ context: String) throws -> Data {
        guard let c = try AES.GCM.seal(d, using: key, authenticating: Data(context.utf8)).combined else { throw VaultError.damaged }
        return c
    }

    static func open(_ d: Data, _ key: SymmetricKey, _ context: String) throws -> Data {
        try AES.GCM.open(AES.GCM.SealedBox(combined: d), using: key, authenticating: Data(context.utf8))
    }

    // MARK: Device lock

    struct Slot: Codable {
        var v: Int                 // 1 = Secure Enclave P-256, 2 = P-256 + ML-KEM-768
        var p: Data                // enclave key (usable only by this device's enclave)
        var k: Data?               // enclave ML-KEM key
        var e: Data                // one-time public key
        var c: Data?               // ML-KEM ciphertext
        var s: Data                // the sealed vault key
    }

    private static func mix(_ a: Data, _ b: Data?, salt: Data) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: a + (b ?? Data())), salt: salt,
                               info: Data("BrowserA vault slot".utf8), outputByteCount: 32)
    }

    static func wrap(_ key: SymmetricKey) throws -> Slot {
        guard SecureEnclave.isAvailable else { throw VaultError.noKey }
        let enclave = try SecureEnclave.P256.KeyAgreement.PrivateKey()
        let once = P256.KeyAgreement.PrivateKey()
        let classic = try once.sharedSecretFromKeyAgreement(with: enclave.publicKey).withUnsafeBytes { Data($0) }
        let raw = key.withUnsafeBytes { Data($0) }
        let e = once.publicKey.x963Representation
        #if compiler(>=6.2)
        if #available(iOS 26.0, macOS 26.0, *), let pq = try? SecureEnclave.MLKEM768.PrivateKey(), let r = try? pq.publicKey.encapsulate() {
            let quantum = r.sharedSecret.withUnsafeBytes { Data($0) }
            return Slot(v: 2, p: enclave.dataRepresentation, k: pq.dataRepresentation, e: e, c: r.encapsulated,
                        s: try seal(raw, mix(classic, quantum, salt: e), "slot2"))
        }
        #endif
        return Slot(v: 1, p: enclave.dataRepresentation, k: nil, e: e, c: nil, s: try seal(raw, mix(classic, nil, salt: e), "slot1"))
    }

    static func unwrap(_ s: Slot) throws -> SymmetricKey {
        let enclave = try SecureEnclave.P256.KeyAgreement.PrivateKey(dataRepresentation: s.p)
        let classic = try enclave.sharedSecretFromKeyAgreement(with: P256.KeyAgreement.PublicKey(x963Representation: s.e)).withUnsafeBytes { Data($0) }
        if s.v == 1 { return SymmetricKey(data: try open(s.s, mix(classic, nil, salt: s.e), "slot1")) }
        #if compiler(>=6.2)
        if #available(iOS 26.0, macOS 26.0, *), let k = s.k, let c = s.c {
            let quantum = try SecureEnclave.MLKEM768.PrivateKey(dataRepresentation: k).decapsulate(c).withUnsafeBytes { Data($0) }
            return SymmetricKey(data: try open(s.s, mix(classic, quantum, salt: s.e), "slot2"))
        }
        #endif
        throw VaultError.noKey
    }

    // MARK: Backup file with a passphrase

    private struct Backup: Codable { var app = "BrowserA"; var v = 1; var salt: Data; var rounds: Int; var data: Data }

    static func stretch(_ pass: String, _ salt: Data, _ rounds: Int) throws -> SymmetricKey {
        var out = [UInt8](repeating: 0, count: 32)
        let ok = salt.withUnsafeBytes { s in
            CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), pass, pass.utf8.count, s.bindMemory(to: UInt8.self).baseAddress, salt.count,
                                 CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA512), UInt32(rounds), &out, 32)
        }
        guard ok == kCCSuccess else { throw VaultError.damaged }
        return SymmetricKey(data: Data(out))
    }

    static func export(_ d: Data, passphrase: String) throws -> Data {
        let salt = newKey().withUnsafeBytes { Data($0) }, rounds = 600_000
        return try JSONEncoder().encode(Backup(salt: salt, rounds: rounds, data: try seal(d, stretch(passphrase, salt, rounds), "backup")))
    }

    static func `import`(_ d: Data, passphrase: String) throws -> Data {
        guard let b = try? JSONDecoder().decode(Backup.self, from: d), b.rounds >= 100_000, b.rounds <= 10_000_000 else { throw VaultError.damaged }
        do { return try open(b.data, stretch(passphrase, b.salt, b.rounds), "backup") } catch { throw VaultError.wrongPassphrase }
    }

    // MARK: Strong passwords, one-time codes

    static func password(_ length: Int = 20) -> String {
        let sets = ["ABCDEFGHJKLMNPQRSTUVWXYZ", "abcdefghijkmnopqrstuvwxyz", "23456789", "-_.!*+#%"].map(Array.init)
        var g = SystemRandomNumberGenerator()
        var c = sets.map { $0.randomElement(using: &g)! }            // one of each kind, so every site accepts it
        let all = sets.flatMap { $0 }
        while c.count < length { c.append(all.randomElement(using: &g)!) }
        return String(c.shuffled(using: &g))
    }

    /// Secret or otpauth:// link → current 6-digit code and the seconds it is still valid.
    static func totp(_ text: String, at date: Date = Date()) -> (code: String, left: Int)? {
        var secret = text, digits = 6, period = 30, sha = "SHA1"
        if text.lowercased().hasPrefix("otpauth://"), let c = URLComponents(string: text) {
            func q(_ n: String) -> String? { c.queryItems?.first { $0.name.lowercased() == n }?.value }
            secret = q("secret") ?? ""
            digits = min(8, max(6, q("digits").flatMap(Int.init) ?? 6))
            period = max(10, q("period").flatMap(Int.init) ?? 30)
            sha = (q("algorithm") ?? "SHA1").uppercased()
        }
        guard let key = base32(secret), !key.isEmpty else { return nil }
        let t = UInt64(max(0, date.timeIntervalSince1970)), step = t / UInt64(period)
        let msg = withUnsafeBytes(of: step.bigEndian) { Data($0) }, k = SymmetricKey(data: key)
        let h: [UInt8]
        switch sha {
        case "SHA256": h = Array(HMAC<SHA256>.authenticationCode(for: msg, using: k))
        case "SHA512": h = Array(HMAC<SHA512>.authenticationCode(for: msg, using: k))
        default: h = Array(HMAC<Insecure.SHA1>.authenticationCode(for: msg, using: k))
        }
        let o = Int(h[h.count - 1] & 15)
        let n = (UInt32(h[o] & 0x7f) << 24) | (UInt32(h[o + 1]) << 16) | (UInt32(h[o + 2]) << 8) | UInt32(h[o + 3])
        var mod: UInt32 = 1
        for _ in 0..<digits { mod *= 10 }
        let s = String(n % mod)
        return (String(repeating: "0", count: digits - s.count) + s, period - Int(t % UInt64(period)))
    }

    private static func base32(_ s: String) -> Data? {
        let table = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ234567")
        var bits = 0, value = 0, out = Data()
        for ch in s.uppercased() where ch != " " && ch != "=" && ch != "-" {
            guard let i = table.firstIndex(of: ch) else { return nil }
            value = (value << 5) | i; bits += 5
            if bits >= 8 { bits -= 8; out.append(UInt8((value >> bits) & 255)); value &= (1 << bits) - 1 }
        }
        return out
    }
}
