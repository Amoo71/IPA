import CryptoKit
import Foundation

// Checks of everything that works without an iPhone: encryption, passkeys, one-time codes, downloads, unpacking.
var bad = 0
func check(_ n: String, _ ok: Bool) { print((ok ? "ok    " : "FAIL  ") + n); if !ok { bad += 1 } }
let dir = URL(fileURLWithPath: CommandLine.arguments[1]), base = "http://127.0.0.1:\(CommandLine.arguments[2])"

// encryption
let key = VaultCrypto.newKey(), msg = Data("secret".utf8)
let box = try VaultCrypto.seal(msg, key, "a")
check("AES round trip", (try? VaultCrypto.open(box, key, "a")) == msg)
check("wrong context refused", (try? VaultCrypto.open(box, key, "b")) == nil)
var broken = box; broken[broken.count - 1] ^= 1
check("changed data refused", (try? VaultCrypto.open(broken, key, "a")) == nil)
let file = try VaultCrypto.export(msg, passphrase: "correct horse")
check("backup round trip", (try? VaultCrypto.import(file, passphrase: "correct horse")) == msg)
check("backup wrong passphrase", (try? VaultCrypto.import(file, passphrase: "correct horsE")) == nil)
if SecureEnclave.isAvailable, let s = try? VaultCrypto.wrap(key) {
    let k = try VaultCrypto.unwrap(s)
    check("enclave slot v\(s.v)", k == key)
} else { print("skip  no secure enclave on this machine") }
if #available(macOS 26.0, *) {
    let k = try MLKEM768.PrivateKey(), r = try k.publicKey.encapsulate()
    check("ML-KEM-768 agrees", try k.decapsulate(r.encapsulated) == r.sharedSecret)
}

// RFC 6238
let seed = "GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ"
check("TOTP 59", VaultCrypto.totp("otpauth://totp/x?secret=\(seed)&digits=8", at: Date(timeIntervalSince1970: 59))?.code == "94287082")
check("TOTP 1111111109", VaultCrypto.totp("otpauth://totp/x?secret=\(seed)&digits=8", at: Date(timeIntervalSince1970: 1_111_111_109))?.code == "07081804")
check("password", Set((0..<200).map { _ in VaultCrypto.password() }).count == 200 && VaultCrypto.password(24).count == 24)

// passkeys: written out, checked by a separate implementation (check.py)
let ch = Data((0..<32).map { UInt8($0) })
var algs = [PasskeyCore.es256]
if #available(macOS 26.0, *) { algs.append(PasskeyCore.mldsa65) }
var out: [[String: Any]] = []
for a in algs {
    let m = try PasskeyCore.create(rp: "example.com", origin: "https://login.example.com", challenge: ch, alg: a)
    let s = try PasskeyCore.sign(rp: "example.com", origin: "https://login.example.com", challenge: ch, alg: a, key: m.key)
    out.append(["alg": a, "id": m.id.base64EncodedString(), "client": m.client.base64EncodedString(), "att": m.att.base64EncodedString(), "client2": s.client.base64EncodedString(),
                "auth": s.auth.base64EncodedString(), "sig": s.sig.base64EncodedString(), "spki": m.spki?.base64EncodedString() ?? ""])
}
try JSONSerialization.data(withJSONObject: out).write(to: dir.appendingPathComponent("passkeys.json"))
check("rp parent ok", PasskeyCore.allowed(rp: "example.com", host: "login.example.com"))
check("rp foreign refused", !PasskeyCore.allowed(rp: "example.com", host: "badexample.com") && !PasskeyCore.allowed(rp: "com", host: "example.com") && !PasskeyCore.allowed(rp: "co.uk", host: "x.co.uk") && !PasskeyCore.allowed(rp: "github.io", host: "me.github.io"))

// downloads
let want = try Data(contentsOf: dir.appendingPathComponent("big.bin"))
func fetch(_ path: String, parts: [Fetcher.Part] = [], total: Int64 = -1, tag: String? = nil, to: String, stopAt: Int64? = nil) -> (Fetcher.Result?, Fetcher) {
    let done = DispatchSemaphore(value: 0)
    nonisolated(unsafe) var res: Fetcher.Result?
    let f = Fetcher(URLRequest(url: URL(string: base + path)!), file: dir.appendingPathComponent(to), total: total, parts: parts, tag: tag, connections: 8) { r in res = r; done.signal() }
    f.start()
    if let stopAt {
        while f.state.done < stopAt { usleep(3000) }
        f.stop(); usleep(300_000)
        return (nil, f)
    }
    _ = done.wait(timeout: .now() + 90)
    return (res, f)
}
func same(_ n: String) -> Bool { (try? Data(contentsOf: dir.appendingPathComponent(n))) == want }
func isDone(_ r: Fetcher.Result?) -> Bool { if case .done = r { return true }; return false }
var t = Date()
var r = fetch("/range", to: "a")
check("several connections, \(r.1.state.parts.count) parts, \(String(format: "%.1f", Date().timeIntervalSince(t))) s", isDone(r.0) && same("a") && r.1.state.parts.count > 1)
t = Date()
r = fetch("/plain", to: "b")
check("server without ranges, \(String(format: "%.1f", Date().timeIntervalSince(t))) s", isDone(r.0) && same("b"))
r = fetch("/flaky", to: "c")
check("connections that break off", isDone(r.0) && same("c"))
r = fetch("/chunked", to: "d")
check("unknown size", isDone(r.0) && same("d"))
let half = fetch("/range", to: "e", stopAt: 12_000_000).1.state
r = fetch("/range", parts: half.parts, total: half.total, tag: half.tag, to: "e")
check("stopped at \(half.done / 1_000_000) MB and resumed", isDone(r.0) && same("e") && half.done < half.total)
r = fetch("/range", parts: half.parts, total: half.total, tag: "\"old\"", to: "e")
check("file changed on the server → fresh start", isDone(r.0) && same("e"))
r = fetch("/missing", to: "f")
check("404 reported", { if case .failed(let t) = r.0 { return t.contains("404") }; return false }())

// unpacking
let n = try Unzip.run(dir.appendingPathComponent("t.zip"), to: dir.appendingPathComponent("unz"))
check("unzip \(n) files", n == 3 && (try? Data(contentsOf: dir.appendingPathComponent("unz/x/big.bin"))) == want && (try? String(contentsOf: dir.appendingPathComponent("unz/ä ö.txt"), encoding: .utf8)) == "hallo")
_ = try? Unzip.run(dir.appendingPathComponent("evil.zip"), to: dir.appendingPathComponent("unz2"))
check("unzip can't leave its folder", !FileManager.default.fileExists(atPath: dir.appendingPathComponent("evil.txt").path))

print(bad == 0 ? "all good" : "\(bad) failed")
exit(bad == 0 ? 0 : 1)
