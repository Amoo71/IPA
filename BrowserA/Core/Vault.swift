import CryptoKit
import Foundation
import LocalAuthentication
import Observation
import Security
import UIKit
import WebKit

struct Login: Codable, Identifiable, Hashable {
    var id = UUID()
    var host: String
    var user: String
    var password: String
    var note = ""
    var totp = ""
    var created = Date()
    var changed = Date()
    var used: Date?
}

struct Passkey: Codable, Identifiable, Hashable {
    var id: Data
    var rp: String
    var rpName: String
    var userID: Data
    var user: String
    var display: String
    var alg: Int
    var key: Data
    var created = Date()
    var used: Date?
}

private struct VaultData: Codable {
    var logins: [Login] = []
    var passkeys: [Passkey] = []
    var never: [String] = []          // sites the user doesn't want saved
}

/// Passwords, one-time codes and passkeys. Encrypted on this device, nothing leaves it.
@MainActor
@Observable
final class Vault {
    static let shared = Vault()

    private(set) var logins: [Login] = []
    private(set) var passkeys: [Passkey] = []
    /// Contents may be shown and filled in (Face ID passed).
    private(set) var unlocked = false
    private(set) var problem: String?
    /// "Quantum-safe" lock in use (iOS 26 with Secure Enclave).
    private(set) var quantum = false

    /// Neither Secure Enclave nor keychain could be used.
    private(set) var weak = false
    @ObservationIgnored private var never: [String] = []
    @ObservationIgnored private var key: SymmetricKey?
    @ObservationIgnored private var loaded = false
    @ObservationIgnored private var asking: Task<Bool, Never>?
    @ObservationIgnored private var leftAt: Date?
    @ObservationIgnored private let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    private var file: URL { dir.appendingPathComponent("vault.bin") }
    private var plainFile: URL { dir.appendingPathComponent("vault.key") }
    private var slotFile: URL { dir.appendingPathComponent("vault.slot") }

    // MARK: Key

    private func loadKey() throws -> SymmetricKey {
        if let key { return key }
        let slot = (try? Data(contentsOf: slotFile)).flatMap { try? JSONDecoder().decode(VaultCrypto.Slot.self, from: $0) }
        if let slot {
            let k = try VaultCrypto.unwrap(slot)
            key = k
            quantum = slot.v == 2
            if slot.v == 1, let better = try? VaultCrypto.wrap(k), better.v == 2 { try? store(better) }     // iOS was updated: stronger lock
            return k
        }
        if let raw = try? Data(contentsOf: plainFile), raw.count == 32 {
            let k = SymmetricKey(data: raw)
            key = k
            // possible by now? then lock it properly
            if let s = try? VaultCrypto.wrap(k), let back = try? VaultCrypto.unwrap(s), back == k { try store(s); try? FileManager.default.removeItem(at: plainFile) } else { weak = true }
            return k
        }
        if let raw = Self.keychain() { let k = SymmetricKey(data: raw); key = k; return k }
        guard !FileManager.default.fileExists(atPath: file.path) else { throw VaultError.noKey }      // never write over a vault we can't open
        let k = VaultCrypto.newKey()
        if let slot = try? VaultCrypto.wrap(k), let back = try? VaultCrypto.unwrap(slot), back == k {
            try store(slot)
            quantum = slot.v == 2
        } else {
            let raw = k.withUnsafeBytes { Data($0) }
            // some sideloading setups allow neither enclave nor keychain: then iOS' own file encryption is all there is, and the app says so
            if Self.keychain(set: raw) == nil { try raw.write(to: plainFile, options: [.atomic, .completeFileProtection]); weak = true }
        }
        key = k
        return k
    }

    private func store(_ slot: VaultCrypto.Slot) throws {
        try JSONEncoder().encode(slot).write(to: slotFile, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        quantum = slot.v == 2
    }

    /// Real keychain only – unlike other settings the vault key is never written anywhere in the clear.
    private static func keychain(set data: Data? = nil) -> Data? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "browsera.vault", kSecAttrAccount as String: "key"]
        if let data {
            SecItemDelete(q as CFDictionary)
            var a = q
            a[kSecValueData as String] = data
            a[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            return SecItemAdd(a as CFDictionary, nil) == errSecSuccess ? data : nil
        }
        var a = q, out: AnyObject?
        a[kSecReturnData as String] = true
        return SecItemCopyMatching(a as CFDictionary, &out) == errSecSuccess ? out as? Data : nil
    }

    // MARK: Contents

    private func load() -> Bool {
        if loaded { return true }
        do {
            let k = try loadKey()
            if let d = try? Data(contentsOf: file) {
                let v = try JSONDecoder().decode(VaultData.self, from: VaultCrypto.open(d, k, "vault"))
                logins = v.logins; passkeys = v.passkeys; never = v.never
            }
            loaded = true
            problem = nil
            return true
        } catch {
            Note.add("vault \(error)")
            problem = L("The vault can't be opened on this device. Import a backup to use it again.", "Der Tresor lässt sich auf diesem Gerät nicht öffnen. Importiere ein Backup, um ihn wieder zu nutzen.")
            return false
        }
    }

    private func save() {
        guard loaded, let k = key, let d = try? JSONEncoder().encode(VaultData(logins: logins, passkeys: passkeys, never: never)),
              let c = try? VaultCrypto.seal(d, k, "vault") else { return }
        try? c.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    /// Start over after a vault that can't be opened any more (e.g. phone changed); the old file is kept aside.
    func startOver() {
        let fm = FileManager.default
        try? fm.moveItem(at: file, to: dir.appendingPathComponent("vault-old-\(Int(Date().timeIntervalSince1970)).bin"))
        try? fm.removeItem(at: slotFile)
        try? fm.removeItem(at: plainFile)
        key = nil; loaded = false; logins = []; passkeys = []; never = []
        _ = load()
    }

    // MARK: Lock

    /// Face ID / code. Several askers at once get the same dialog.
    func unlock(_ reason: String? = nil) async -> Bool {
        guard load() else { return false }
        if unlocked { return true }
        guard Appearance.shared.pwFaceID else { unlocked = true; return true }
        if let asking { return await asking.value }
        let t = Task { () -> Bool in
            let c = LAContext()
            var e: NSError?
            guard c.canEvaluatePolicy(.deviceOwnerAuthentication, error: &e) else { return true }      // no code set on this phone
            return (try? await c.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason ?? L("Open your passwords", "Passwörter öffnen"))) ?? false
        }
        asking = t
        let ok = await t.value
        asking = nil
        if ok { unlocked = true }
        return ok
    }

    func lock() {
        guard unlocked else { return }
        unlocked = false
        logins = []; passkeys = []; loaded = false; key = nil
    }

    func background(_ away: Bool) {
        if away { leftAt = Date(); return }
        if let l = leftAt, Date().timeIntervalSince(l) > Appearance.shared.pwLockMinutes * 60 { lock() }
        leftAt = nil
    }

    // MARK: Logins

    nonisolated static func same(_ a: String, _ b: String) -> Bool { a == b || a.hasSuffix("." + b) || b.hasSuffix("." + a) }

    /// Saved for this site. Exact host first, then the same domain's other hosts.
    func logins(for url: URL?) -> [Login] {
        guard let h = SiteStore.key(url), load() else { return [] }
        return logins.filter { Self.same(h, $0.host) }
            .sorted { ($0.host == h ? 1 : 0, $0.used ?? $0.changed) > ($1.host == h ? 1 : 0, $1.used ?? $1.changed) }
    }
    func has(_ url: URL?) -> Bool { !logins(for: url).isEmpty }
    var hosts: [String] { load() ? logins.map(\.host) + passkeys.map(\.rp) : [] }

    enum Change { case new, updated, known, never }
    func check(_ url: URL?, _ user: String, _ password: String) -> Change {
        guard let h = SiteStore.key(url), load() else { return .never }
        if never.contains(h) { return .never }
        guard let old = logins.first(where: { Self.same(h, $0.host) && ($0.user == user || user.isEmpty) }) else { return .new }
        return old.password == password ? .known : .updated
    }

    func remember(_ url: URL?, _ user: String, _ password: String) {
        guard let h = SiteStore.key(url), load() else { return }
        if let i = logins.firstIndex(where: { Self.same(h, $0.host) && ($0.user == user || user.isEmpty) }) {
            logins[i].password = password; logins[i].changed = Date()
        } else {
            logins.insert(Login(host: h, user: user, password: password), at: 0)
        }
        save()
    }
    func forget(_ url: URL?, _ user: String) {
        guard let h = SiteStore.key(url) else { return }
        logins.removeAll { $0.host == h && $0.user == user }
        save()
    }
    func neverFor(_ url: URL?) { if let h = SiteStore.key(url), load(), !never.contains(h) { never.append(h); save() } }
    func used(_ l: Login) { if let i = logins.firstIndex(where: { $0.id == l.id }) { logins[i].used = Date(); save() } }
    func upsert(_ l: Login) {
        guard load() else { return }
        if let i = logins.firstIndex(where: { $0.id == l.id }) { logins[i] = l } else { logins.insert(l, at: 0) }
        save()
    }
    func delete(_ l: Login) { logins.removeAll { $0.id == l.id }; save() }
    func delete(_ p: Passkey) { passkeys.removeAll { $0.id == p.id }; save() }

    // MARK: Backup

    func export(passphrase: String) async throws -> Data {
        guard await unlock() else { throw VaultError.noKey }
        let d = try JSONEncoder().encode(VaultData(logins: logins, passkeys: passkeys, never: never))
        return try await Task.detached { try VaultCrypto.export(d, passphrase: passphrase) }.value      // slow on purpose
    }

    func importBackup(_ d: Data, passphrase: String) async throws -> Int {
        let raw = try await Task.detached { try VaultCrypto.import(d, passphrase: passphrase) }.value
        let v = try JSONDecoder().decode(VaultData.self, from: raw)
        guard load() else { throw VaultError.noKey }
        for l in v.logins where !logins.contains(where: { $0.host == l.host && $0.user == l.user && $0.password == l.password }) { logins.append(l) }
        for p in v.passkeys where !passkeys.contains(where: { $0.id == p.id }) { passkeys.append(p) }
        save()
        return v.logins.count + v.passkeys.count
    }

    /// Passwords exported from Safari, Chrome, Firefox, Bitwarden, 1Password … as CSV.
    func importCSV(_ text: String) throws -> Int {
        guard load() else { throw VaultError.noKey }
        let rows = Self.csv(text)
        guard let head = rows.first?.map({ $0.lowercased().trimmingCharacters(in: .whitespaces) }) else { return 0 }
        func col(_ names: [String]) -> Int? { names.compactMap { n in head.firstIndex(of: n) }.first ?? head.firstIndex { h in names.contains { h.contains($0) } } }
        guard let u = col(["login_uri", "url", "website", "hostname"]), let p = col(["login_password", "password", "passwort"]) else { throw VaultError.damaged }
        let n = col(["login_username", "username", "benutzername", "user"]), o = col(["login_totp", "otpauth", "otp", "totp"]), m = col(["notes", "note"])
        var count = 0
        for r in rows.dropFirst() where r.count > max(u, p) && !r[p].isEmpty {
            let s = r[u].contains("://") ? r[u] : "https://" + r[u]
            guard let h = SiteStore.key(URL(string: s)) else { continue }
            func f(_ i: Int?) -> String { i.flatMap { $0 < r.count ? r[$0] : nil } ?? "" }
            if let i = logins.firstIndex(where: { $0.host == h && $0.user == f(n) }) { logins[i].password = r[p] }
            else { logins.append(Login(host: h, user: f(n), password: r[p], note: f(m), totp: f(o))) }
            count += 1
        }
        save()
        return count
    }

    nonisolated static func csv(_ t: String) -> [[String]] {
        var rows: [[String]] = [], row: [String] = [], cell = "", quoted = false
        var it = t.replacingOccurrences(of: "\r\n", with: "\n").makeIterator(), next = it.next()
        while let c = next {
            next = it.next()
            if quoted {
                if c == "\"" { if next == "\"" { cell.append("\""); next = it.next() } else { quoted = false } } else { cell.append(c) }
            } else if c == "\"" { quoted = true }
            else if c == "," { row.append(cell); cell = "" }
            else if c == "\n" { row.append(cell); rows.append(row); row = []; cell = "" }
            else { cell.append(c) }
        }
        if !cell.isEmpty || !row.isEmpty { row.append(cell); rows.append(row) }
        return rows
    }

    // MARK: Passkeys

    /// What the sheet asks. `choices` empty = create a new one.
    struct Ask: Identifiable {
        let id = UUID()
        let rp: String
        let title: String
        let user: String
        let choices: [Passkey]
        let request: String
        let answer: (Passkey?, Bool) -> Void
    }
    var ask: Ask?

    /// Called by the page script. Origin and domain come from WebKit, not from the page's own words.
    func passkey(_ m: [String: Any], frame: WKFrameInfo) async -> [String: Any] {
        func no(_ e: String, _ t: String = "") -> [String: Any] { ["error": e, "text": t] }
        func data(_ k: String) -> Data { (m[k] as? String).flatMap { Data(base64Encoded: $0) } ?? Data() }
        let o = frame.securityOrigin, host = o.host
        let request = m["n"] as? String ?? ""
        if m["op"] as? String == "cancel" { if ask?.request == request { ask?.answer(nil, false) }; return [:] }
        guard Appearance.shared.passkeys, o.protocol == "https" || host == "localhost", !host.isEmpty else { return no("SecurityError") }
        let origin = o.protocol + "://" + host + (o.port == 0 || o.port == 443 ? "" : ":\(o.port)")
        let rp = (m["rp"] as? String).flatMap { $0.isEmpty ? nil : $0.lowercased() } ?? host
        guard PasskeyCore.allowed(rp: rp, host: host) else { return no("SecurityError", "The relying party ID is not valid for this domain.") }
        guard load() else { return no("NotAllowedError") }

        if m["op"] as? String == "create" {
            guard let alg = PasskeyCore.algorithm(m["algs"] as? [Int] ?? []) else { return no("NotSupportedError") }
            let exclude = Set((m["exclude"] as? [String] ?? []).compactMap { Data(base64Encoded: $0) })
            if passkeys.contains(where: { $0.rp == rp && exclude.contains($0.id) }) { return no("InvalidStateError", "A passkey for this account exists already.") }
            let name = m["name"] as? String ?? ""
            let (_, ok) = await choose(rp: rp, title: m["rpName"] as? String ?? rp, user: name, choices: [], request: request)
            guard ok, await unlock(L("Create a passkey for \(rp)", "Passkey für \(rp) erstellen")), load(),
                  let made = try? PasskeyCore.create(rp: rp, origin: origin, challenge: data("challenge"), alg: alg) else { return no("NotAllowedError") }
            let user = data("user")
            passkeys.removeAll { $0.rp == rp && $0.userID == user }            // one per account, like Apple's
            passkeys.insert(Passkey(id: made.id, rp: rp, rpName: m["rpName"] as? String ?? rp, userID: user, user: name,
                                    display: m["display"] as? String ?? "", alg: alg, key: made.key), at: 0)
            save()
            Toast.show(L("Passkey saved", "Passkey gespeichert"), icon: "person.badge.key.fill")
            return ["id": made.id.base64EncodedString(), "client": made.client.base64EncodedString(), "att": made.att.base64EncodedString(),
                    "auth": made.auth.base64EncodedString(), "spki": made.spki?.base64EncodedString() ?? "", "alg": alg]
        }

        let allow = (m["allow"] as? [String] ?? []).compactMap { Data(base64Encoded: $0) }
        let fits = passkeys.filter { $0.rp == rp && (allow.isEmpty || allow.contains($0.id)) }
        if fits.isEmpty { return no("NotAllowedError") }
        let (picked, ok) = await choose(rp: rp, title: rp, user: "", choices: fits, request: request)
        guard ok, let p = picked, await unlock(L("Sign in to \(rp)", "Bei \(rp) anmelden")),
              let r = try? PasskeyCore.sign(rp: rp, origin: origin, challenge: data("challenge"), alg: p.alg, key: p.key) else { return no("NotAllowedError") }
        if let i = passkeys.firstIndex(where: { $0.id == p.id }) { passkeys[i].used = Date(); save() }
        return ["id": p.id.base64EncodedString(), "client": r.client.base64EncodedString(), "auth": r.auth.base64EncodedString(),
                "sig": r.sig.base64EncodedString(), "user": p.userID.base64EncodedString()]
    }

    private func choose(rp: String, title: String, user: String, choices: [Passkey], request: String) async -> (Passkey?, Bool) {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)      // the keyboard would cover the question
        ask?.answer(nil, false)                 // a newer request replaces an open one
        return await withCheckedContinuation { c in
            var done = false
            ask = Ask(rp: rp, title: title, user: user, choices: choices, request: request) { [weak self] p, ok in
                guard !done else { return }
                done = true
                self?.ask = nil
                c.resume(returning: (p, ok))
            }
        }
    }
}

/// The iPhone's own check (Face ID, Touch ID or code).
enum DeviceCheck {
    @MainActor
    static func run(_ reason: String) async -> Bool {
        let c = LAContext()
        var e: NSError?
        guard c.canEvaluatePolicy(.deviceOwnerAuthentication, error: &e) else { return true }      // no code set on this phone
        return (try? await c.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)) ?? false
    }
}
