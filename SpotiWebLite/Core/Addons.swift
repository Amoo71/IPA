import Foundation
import Observation
import Compression

// MARK: - Model

struct Addon: Codable, Identifiable, Hashable {
    enum Kind: String, Codable { case style, script, extensionPack }
    struct Script: Codable, Hashable {
        var code: String
        var atStart: Bool
    }

    var id = UUID()
    var name: String
    var kind: Kind
    var enabled = true
    var css = ""
    var scripts: [Script] = []
    var note: String? = nil
    var source: String? = nil

    var icon: String {
        switch kind {
        case .style: return "paintbrush.fill"
        case .script: return "curlybraces"
        case .extensionPack: return "puzzlepiece.extension.fill"
        }
    }

    var kindTitle: String {
        switch kind {
        case .style: return "Theme / CSS"
        case .script: return "Skript"
        case .extensionPack: return "Chrome-Erweiterung"
        }
    }
}

enum AddonError: LocalizedError {
    case unreadable, html, badZip, noManifest, noSpotifyContent

    var errorDescription: String? {
        switch self {
        case .unreadable: return "Die Datei konnte nicht gelesen werden."
        case .html: return "Das ist eine Webseite, keine Add-on-Datei. Nimm den direkten Link zur .user.css-, .user.js-, .css-, .js-, .zip- oder .crx-Datei."
        case .badZip: return "Das Archiv ist beschädigt oder kein ZIP/CRX."
        case .noManifest: return "Keine manifest.json gefunden – ist das eine Chrome-Erweiterung?"
        case .noSpotifyContent: return "Die Erweiterung enthält nichts für open.spotify.com."
        }
    }
}

// MARK: - Store

@MainActor
@Observable
final class AddonStore {
    static let shared = AddonStore()

    private(set) var addons: [Addon] = []

    @ObservationIgnored private let file: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("addons.json")
    }()

    private init() {
        if let d = try? Data(contentsOf: file), let list = try? JSONDecoder().decode([Addon].self, from: d) {
            addons = list
        }
    }

    var enabledCSS: String {
        addons.filter { $0.enabled && !$0.css.isEmpty }.map(\.css).joined(separator: "\n")
    }

    var enabledScripts: [Addon.Script] {
        addons.filter(\.enabled).flatMap(\.scripts)
    }

    var enabledCount: Int { addons.filter(\.enabled).count }

    func upsert(_ a: Addon) {
        let old = addons.first { $0.id == a.id }
        if let i = addons.firstIndex(where: { $0.id == a.id }) { addons[i] = a } else { addons.append(a) }
        let before: [Addon.Script] = (old?.enabled ?? false) ? (old?.scripts ?? []) : []
        let after: [Addon.Script] = a.enabled ? a.scripts : []
        changed(reload: before != after)
    }

    func setEnabled(_ id: UUID, _ on: Bool) {
        guard let i = addons.firstIndex(where: { $0.id == id }), addons[i].enabled != on else { return }
        addons[i].enabled = on
        changed(reload: !addons[i].scripts.isEmpty)
    }

    func remove(_ id: UUID) {
        guard let i = addons.firstIndex(where: { $0.id == id }) else { return }
        let hadScripts = addons[i].enabled && !addons[i].scripts.isEmpty
        addons.remove(at: i)
        changed(reload: hadScripts)
    }

    private func changed(reload: Bool) {
        if let d = try? JSONEncoder().encode(addons) { try? d.write(to: file, options: .atomic) }
        WebPlayer.shared.applyLook()
        if reload { WebPlayer.shared.reloadForScripts() }
    }

    // MARK: Import

    @discardableResult
    func importData(_ data: Data, filename: String, source: String?) throws -> Addon {
        var a = try AddonParser.parse(data, filename: filename)
        a.source = source
        if let source, let existing = addons.first(where: { $0.source == source }) {
            a.id = existing.id          // re-installing replaces instead of duplicating
        }
        upsert(a)
        return a
    }

    @discardableResult
    func importURL(_ url: URL) async throws -> Addon {
        let (data, response) = try await URLSession.shared.data(from: url)
        let name = response.suggestedFilename ?? url.lastPathComponent
        let filename = url.pathExtension.isEmpty ? name : url.lastPathComponent
        return try importData(data, filename: filename, source: url.absoluteString)
    }
}

// MARK: - Parsing

enum AddonParser {
    static func parse(_ data: Data, filename: String) throws -> Addon {
        let lower = filename.lowercased()
        let head = [UInt8](data.prefix(4))
        if lower.hasSuffix(".zip") || lower.hasSuffix(".crx") || head == [0x50, 0x4B, 0x03, 0x04] || head == [0x43, 0x72, 0x32, 0x34] {
            return try parseExtension(data, filename: filename)
        }
        guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            throw AddonError.unreadable
        }
        return try parseText(text, filename: filename)
    }

    static func parseText(_ raw: String, filename: String) throws -> Addon {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("<!") || text.lowercased().hasPrefix("<html") { throw AddonError.html }
        let lower = filename.lowercased()
        if text.contains("==UserScript==") { return userScript(text, filename: filename) }
        if text.contains("==UserStyle==") || text.contains("@-moz-document") || lower.hasSuffix(".css") {
            return userStyle(text, filename: filename)
        }
        if lower.hasSuffix(".js") { return plainScript(text, filename: filename) }
        let looksJS = ["function", "=>", "document.", "const ", "let ", "window."].contains { text.contains($0) }
        return looksJS ? plainScript(text, filename: filename) : userStyle(text, filename: filename)
    }

    static func baseName(_ filename: String) -> String {
        var n = (filename as NSString).lastPathComponent
        for ext in [".user.css", ".user.js", ".css", ".js", ".zip", ".crx"] where n.lowercased().hasSuffix(ext) {
            n = String(n.dropLast(ext.count))
            break
        }
        return n.isEmpty ? "Add-on" : n
    }

    /// Does a match/include pattern cover open.spotify.com?
    static func matchesSpotify(_ pattern: String) -> Bool {
        let p = pattern.trimmingCharacters(in: .whitespaces).lowercased()
        if p == "<all_urls>" || p == "*" || p.hasPrefix("*://*/") || p.hasPrefix("http*://*/") { return true }
        if p.hasPrefix("https://*/") || p.hasPrefix("http://*/") { return true }
        return p.contains("spotify")
    }

    /// Lines like `@key value` between `==Block==` and `==/Block==`.
    static func metadata(_ text: String, block: String) -> [(key: String, value: String)] {
        guard let start = text.range(of: "==\(block)=="),
              let end = text.range(of: "==/\(block)==", range: start.upperBound..<text.endIndex) else { return [] }
        var out: [(key: String, value: String)] = []
        for line in text[start.upperBound..<end.lowerBound].split(whereSeparator: \.isNewline) {
            var l = line.trimmingCharacters(in: .whitespaces)
            while let f = l.first, f == "/" || f == "*" { l.removeFirst() }
            l = l.trimmingCharacters(in: .whitespaces)
            guard l.hasPrefix("@") else { continue }
            let body = l.dropFirst()
            if let sp = body.firstIndex(where: \.isWhitespace) {
                out.append((key: String(body[..<sp]).lowercased(), value: body[sp...].trimmingCharacters(in: .whitespaces)))
            } else {
                out.append((key: String(body).lowercased(), value: ""))
            }
        }
        return out
    }

    // MARK: Userscripts (Greasy Fork / Tampermonkey style)

    static let gmShim = """
    var unsafeWindow = window;
    function GM_addStyle(c){ var s = document.createElement('style'); s.textContent = c; (document.head || document.documentElement).appendChild(s); return s; }
    function GM_getValue(k, d){ var v = localStorage.getItem('lsw.gm.' + k); if (v == null) return d; try { return JSON.parse(v); } catch(e){ return d; } }
    function GM_setValue(k, v){ localStorage.setItem('lsw.gm.' + k, JSON.stringify(v)); }
    function GM_deleteValue(k){ localStorage.removeItem('lsw.gm.' + k); }
    function GM_log(){ console.log.apply(console, arguments); }
    var GM_info = { script: {}, scriptHandler: 'SpotiWebLite', version: '1' };
    var GM = { addStyle: function(c){ return Promise.resolve(GM_addStyle(c)); }, getValue: function(k, d){ return Promise.resolve(GM_getValue(k, d)); },
               setValue: function(k, v){ GM_setValue(k, v); return Promise.resolve(); }, deleteValue: function(k){ GM_deleteValue(k); return Promise.resolve(); }, info: GM_info };
    """

    static func userScript(_ text: String, filename: String) -> Addon {
        let m = metadata(text, block: "UserScript")
        let name = m.first { $0.key == "name" }?.value ?? baseName(filename)
        let patterns = m.filter { $0.key == "match" || $0.key == "include" }.map(\.value)
        var notes: [String] = []
        if !patterns.isEmpty && !patterns.contains(where: matchesSpotify) { notes.append("Skript ist laut Kopf nicht für open.spotify.com gedacht") }
        if m.contains(where: { $0.key == "require" }) { notes.append("@require-Bibliotheken werden nicht geladen") }
        let atStart = m.contains { $0.key == "run-at" && $0.value.contains("document-start") }
        let code = "(function(){\n\(gmShim)\n\(text)\n})();"
        return Addon(name: name, kind: .script, scripts: [.init(code: code, atStart: atStart)],
                     note: notes.isEmpty ? nil : notes.joined(separator: " · "))
    }

    static func plainScript(_ text: String, filename: String) -> Addon {
        Addon(name: baseName(filename), kind: .script, scripts: [.init(code: "(function(){\n\(text)\n})();", atStart: false)])
    }

    // MARK: Userstyles (Stylus / userstyles.world style)

    static func userStyle(_ text: String, filename: String) -> Addon {
        let m = metadata(text, block: "UserStyle")
        let name = m.first { $0.key == "name" }?.value ?? baseName(filename)
        var css = text
        var notes: [String] = []
        let pre = m.first { $0.key == "preprocessor" }?.value.lowercased() ?? "default"
        if pre.contains("stylus") || pre.contains("less") {
            notes.append("Präprozessor „\(pre)“ wird nicht unterstützt – kann fehlerhaft aussehen")
        }
        var rootVars: [String] = []
        for entry in m where entry.key == "var" || entry.key == "advanced" {
            guard let parsed = parseVar(entry.value) else { continue }
            let (varName, value) = parsed
            css = css.replacingOccurrences(of: "/*[[\(varName)]]*/", with: value)
            rootVars.append("--\(varName): \(value);")
        }
        css = unwrapMozDocument(css)
        if pre == "default", !rootVars.isEmpty {
            css = ":root { \(rootVars.joined(separator: " ")) }\n" + css
        }
        return Addon(name: name, kind: .style, css: css, note: notes.isEmpty ? nil : notes.joined(separator: " · "))
    }

    /// `@var <type> <name> "<label>" <default>` → (name, default)
    static func parseVar(_ v: String) -> (String, String)? {
        let parts = v.split(maxSplits: 2, whereSeparator: \.isWhitespace).map(String.init)
        guard parts.count == 3 else { return nil }
        let name = parts[1]
        var rest = parts[2].trimmingCharacters(in: .whitespaces)
        if let q = rest.first, q == "\"" || q == "'" {
            let afterQuote = rest.index(after: rest.startIndex)
            if let close = rest[afterQuote...].firstIndex(of: q) {
                rest = rest[rest.index(after: close)...].trimmingCharacters(in: .whitespaces)
            }
        } else if let sp = rest.firstIndex(where: \.isWhitespace) {
            rest = rest[sp...].trimmingCharacters(in: .whitespaces)
        }
        return (name, defaultValue(rest))
    }

    /// Picks the default out of select/dropdown definitions, otherwise returns the value as is.
    static func defaultValue(_ raw: String) -> String {
        let r = raw.trimmingCharacters(in: .whitespaces)
        if r.hasPrefix("{"),
           let re = try? NSRegularExpression(pattern: #""[^"]*\*[^"]*"\s*:\s*"((?:[^"\\]|\\.)*)""#),
           let m = re.firstMatch(in: r, range: NSRange(r.startIndex..., in: r)), let g = Range(m.range(at: 1), in: r) {
            return String(r[g])
        }
        if r.hasPrefix("{"),
           let re = try? NSRegularExpression(pattern: #":\s*"((?:[^"\\]|\\.)*)""#),
           let m = re.firstMatch(in: r, range: NSRange(r.startIndex..., in: r)), let g = Range(m.range(at: 1), in: r) {
            return String(r[g])
        }
        if r.hasPrefix("["), let d = r.data(using: .utf8), let arr = try? JSONSerialization.jsonObject(with: d) as? [String] {
            let pick = arr.first { $0.contains("*") } ?? arr.first ?? ""
            let v = pick.replacingOccurrences(of: "*", with: "")
            return String(v.split(separator: ":", maxSplits: 1).first ?? "")
        }
        return r
    }

    /// Keeps the contents of `@-moz-document` blocks that target Spotify, drops the others.
    static func unwrapMozDocument(_ css: String) -> String {
        let c = Array(css)
        let token = Array("@-moz-document")
        var out: [Character] = []
        var i = 0
        while i < c.count {
            if c[i] == "@", i + token.count <= c.count, Array(c[i..<(i + token.count)]) == token,
               let open = c[(i + token.count)...].firstIndex(of: "{"),
               let close = matchingBrace(c, open) {
                let condition = String(c[(i + token.count)..<open]).lowercased()
                if condition.contains("spotify") || condition.contains("regexp(\".*\")") || condition.contains("url-prefix(\"\")") {
                    out.append(contentsOf: c[(open + 1)..<close])
                }
                i = close + 1
            } else {
                out.append(c[i])
                i += 1
            }
        }
        return String(out)
    }

    private static func matchingBrace(_ c: [Character], _ open: Int) -> Int? {
        var depth = 0
        var i = open
        var quote: Character? = nil
        while i < c.count {
            let ch = c[i]
            if let q = quote {
                if ch == "\\" { i += 2; continue }
                if ch == q { quote = nil }
            } else if ch == "/", i + 1 < c.count, c[i + 1] == "*" {
                i += 2
                while i + 1 < c.count, !(c[i] == "*" && c[i + 1] == "/") { i += 1 }
                i += 2
                continue
            } else if ch == "\"" || ch == "'" {
                quote = ch
            } else if ch == "{" {
                depth += 1
            } else if ch == "}" {
                depth -= 1
                if depth == 0 { return i }
            }
            i += 1
        }
        return nil
    }

    // MARK: Chrome extensions (.zip / .crx) – content scripts + CSS only

    static let chromeStub = """
    (function(){
    if (window.chrome && window.chrome.runtime && window.chrome.runtime.__lsw) return;
    var c = window.chrome = window.chrome || {};
    function area(pre){ return {
      get: function(k, cb){ var r = {}, ks;
        if (k == null) { ks = []; for (var i = 0; i < localStorage.length; i++) { var x = localStorage.key(i); if (x.indexOf(pre) === 0) ks.push(x.slice(pre.length)); } }
        else if (typeof k === 'string') ks = [k]; else if (Array.isArray(k)) ks = k; else ks = Object.keys(k);
        ks.forEach(function(x){ var v = localStorage.getItem(pre + x);
          if (v != null) { try { r[x] = JSON.parse(v); } catch(e){} } else if (k && typeof k === 'object' && !Array.isArray(k)) r[x] = k[x]; });
        if (cb) cb(r); return Promise.resolve(r); },
      set: function(o, cb){ for (var x in o) localStorage.setItem(pre + x, JSON.stringify(o[x])); if (cb) cb(); return Promise.resolve(); },
      remove: function(k, cb){ (Array.isArray(k) ? k : [k]).forEach(function(x){ localStorage.removeItem(pre + x); }); if (cb) cb(); return Promise.resolve(); },
      clear: function(cb){ var ks = []; for (var i = 0; i < localStorage.length; i++) { var x = localStorage.key(i); if (x.indexOf(pre) === 0) ks.push(x); } ks.forEach(function(x){ localStorage.removeItem(x); }); if (cb) cb(); return Promise.resolve(); }
    }; }
    var ev = { addListener: function(){}, removeListener: function(){}, hasListener: function(){ return false; } };
    c.runtime = { __lsw: true, id: 'spotiweblite', lastError: null, onMessage: ev, onInstalled: ev,
      getURL: function(p){ return p; }, getManifest: function(){ return {}; },
      sendMessage: function(){ var cb = arguments[arguments.length - 1]; if (typeof cb === 'function') cb(); return Promise.resolve(); } };
    c.storage = { local: area('lsw.cl.'), sync: area('lsw.cs.'), session: area('lsw.cx.'), onChanged: ev };
    c.i18n = c.i18n || { getMessage: function(){ return ''; }, getUILanguage: function(){ return navigator.language; } };
    })();
    """

    static func parseExtension(_ data: Data, filename: String) throws -> Addon {
        let zip = try ZipArchive(data)
        guard let md = zip.file("manifest.json"),
              let manifest = (try? JSONSerialization.jsonObject(with: stripBOM(md))) as? [String: Any] else {
            throw AddonError.noManifest
        }
        var name = manifest["name"] as? String ?? baseName(filename)
        if name.hasPrefix("__MSG_") { name = localized(name, zip: zip, manifest: manifest) ?? baseName(filename) }

        var css: [String] = []
        var scripts: [Addon.Script] = []
        var budget = 3_000_000   // max bytes of images/fonts inlined into CSS
        for cs in manifest["content_scripts"] as? [[String: Any]] ?? [] {
            let matches = (cs["matches"] as? [String] ?? []) + (cs["include_globs"] as? [String] ?? [])
            guard matches.contains(where: matchesSpotify) else { continue }
            let atStart = (cs["run_at"] as? String) == "document_start"
            for p in cs["css"] as? [String] ?? [] {
                if let d = zip.file(p), let s = String(data: stripBOM(d), encoding: .utf8) {
                    css.append(inlineAssets(s, cssPath: p, zip: zip, budget: &budget))
                }
            }
            for p in cs["js"] as? [String] ?? [] {
                if let d = zip.file(p), let s = String(data: stripBOM(d), encoding: .utf8) {
                    scripts.append(.init(code: s, atStart: atStart))
                }
            }
        }
        guard !css.isEmpty || !scripts.isEmpty else { throw AddonError.noSpotifyContent }

        var notes = ["Nur Inhalts-Skripte & CSS der Erweiterung laufen"]
        if manifest["background"] != nil { notes.append("Hintergrund-Teil ignoriert") }
        if manifest["action"] != nil || manifest["browser_action"] != nil { notes.append("Popup ignoriert") }
        if !scripts.isEmpty { scripts.insert(.init(code: chromeStub, atStart: true), at: 0) }
        return Addon(name: name, kind: .extensionPack, css: css.joined(separator: "\n"), scripts: scripts,
                     note: notes.joined(separator: " · "))
    }

    private static func stripBOM(_ d: Data) -> Data {
        d.starts(with: [0xEF, 0xBB, 0xBF]) ? d.dropFirst(3) : d
    }

    private static func localized(_ key: String, zip: ZipArchive, manifest: [String: Any]) -> String? {
        let msg = key.replacingOccurrences(of: "__MSG_", with: "").replacingOccurrences(of: "__", with: "")
        let locales = [manifest["default_locale"] as? String, "de", "en"].compactMap { $0 }
        for loc in locales {
            guard let d = zip.file("_locales/\(loc)/messages.json"),
                  let o = (try? JSONSerialization.jsonObject(with: stripBOM(d))) as? [String: Any] else { continue }
            if let entry = o.first(where: { $0.key.lowercased() == msg.lowercased() })?.value as? [String: Any],
               let m = entry["message"] as? String { return m }
        }
        return nil
    }

    /// Turns `url(...)` references to files inside the extension into data: URLs.
    private static func inlineAssets(_ css: String, cssPath: String, zip: ZipArchive, budget: inout Int) -> String {
        guard let re = try? NSRegularExpression(pattern: #"url\(\s*['"]?([^'")]+)['"]?\s*\)"#) else { return css }
        let ns = css as NSString
        var result = ""
        var last = 0
        for m in re.matches(in: css, range: NSRange(location: 0, length: ns.length)) {
            let ref = ns.substring(with: m.range(at: 1))
            result += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            last = m.range.location + m.range.length
            var replacement = ns.substring(with: m.range)
            if !ref.hasPrefix("data:"), !ref.hasPrefix("http"), !ref.hasPrefix("//") {
                let path = resolve(ref, relativeTo: cssPath)
                if let d = zip.file(path), d.count < 400_000, d.count <= budget {
                    budget -= d.count
                    replacement = "url(\"data:\(mime(path));base64,\(d.base64EncodedString())\")"
                }
            }
            result += replacement
        }
        result += ns.substring(from: last)
        return result
    }

    private static func resolve(_ ref: String, relativeTo cssPath: String) -> String {
        var r = ref
        if let q = r.firstIndex(where: { $0 == "?" || $0 == "#" }) { r = String(r[..<q]) }
        if let range = r.range(of: "chrome-extension://") {
            let afterScheme = r[range.upperBound...]
            r = "/" + (afterScheme.split(separator: "/", maxSplits: 1).dropFirst().first.map(String.init) ?? "")
        }
        var parts: [Substring] = r.hasPrefix("/") ? [] : Array(cssPath.split(separator: "/").dropLast())
        for comp in r.split(separator: "/") {
            if comp == ".." { if !parts.isEmpty { parts.removeLast() } } else if comp != "." { parts.append(comp) }
        }
        return parts.joined(separator: "/")
    }

    private static func mime(_ path: String) -> String {
        switch (path as NSString).pathExtension.lowercased() {
        case "png": return "image/png"
        case "jpg", "jpeg": return "image/jpeg"
        case "gif": return "image/gif"
        case "webp": return "image/webp"
        case "svg": return "image/svg+xml"
        case "woff": return "font/woff"
        case "woff2": return "font/woff2"
        case "ttf": return "font/ttf"
        case "otf": return "font/otf"
        default: return "application/octet-stream"
        }
    }
}

// MARK: - Minimal ZIP / CRX reader (stored + deflate)

struct ZipArchive {
    private struct Entry { let method: Int; let compressed: Int; let size: Int; let local: Int }
    private let b: [UInt8]
    private var entries: [String: Entry] = [:]

    init(_ data: Data) throws {
        b = [UInt8](data)
        guard b.count >= 22 else { throw AddonError.badZip }
        var e = b.count - 22
        let minE = max(0, b.count - 65_557)
        while e >= minE, u32(e) != 0x0605_4b50 { e -= 1 }
        guard e >= minE else { throw AddonError.badZip }
        let count = u16(e + 10), cdSize = u32(e + 12), cdOffset = u32(e + 16)
        let base = e - cdSize - cdOffset           // > 0 for .crx (header before the zip)
        guard base >= 0 else { throw AddonError.badZip }
        var p = base + cdOffset
        for _ in 0..<count {
            guard p + 46 <= b.count, u32(p) == 0x0201_4b50 else { break }
            let nameLen = u16(p + 28), extraLen = u16(p + 30), commentLen = u16(p + 32)
            guard p + 46 + nameLen <= b.count else { break }
            let name = String(decoding: b[(p + 46)..<(p + 46 + nameLen)], as: UTF8.self)
            entries[name] = Entry(method: u16(p + 10), compressed: u32(p + 20), size: u32(p + 24), local: base + u32(p + 42))
            p += 46 + nameLen + extraLen + commentLen
        }
        guard !entries.isEmpty else { throw AddonError.badZip }
    }

    private func u16(_ o: Int) -> Int { Int(b[o]) | Int(b[o + 1]) << 8 }
    private func u32(_ o: Int) -> Int { u16(o) | u16(o + 2) << 16 }

    func file(_ path: String) -> Data? {
        let key = path.hasPrefix("/") ? String(path.dropFirst()) : path
        guard let e = entries[key] ?? entries.first(where: { $0.key.lowercased() == key.lowercased() })?.value,
              e.local + 30 <= b.count, u32(e.local) == 0x0403_4b50 else { return nil }
        let start = e.local + 30 + u16(e.local + 26) + u16(e.local + 28)
        guard start + e.compressed <= b.count, e.size < 32_000_000 else { return nil }
        if e.size == 0 { return Data() }
        let slice = Array(b[start..<(start + e.compressed)])
        switch e.method {
        case 0:
            return Data(slice)
        case 8:
            guard !slice.isEmpty else { return nil }
            var out = [UInt8](repeating: 0, count: e.size)
            let n = slice.withUnsafeBufferPointer { src in
                out.withUnsafeMutableBufferPointer { dst in
                    compression_decode_buffer(dst.baseAddress!, e.size, src.baseAddress!, src.count, nil, COMPRESSION_ZLIB)
                }
            }
            return n == e.size ? Data(out) : nil
        default:
            return nil
        }
    }
}
