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
    var scripts: [Script] = []       // raw code; wrapped per add-on when injected
    var note: String? = nil
    var source: String? = nil
    // Menus
    var popup: String? = nil         // extension popup page (path inside the package)
    var options: String? = nil       // extension options page
    var raw: String? = nil           // original userstyle text (rebuilt when variables change)
    var vars: [StyleVar]? = nil      // userstyle variables
    var manifest: String? = nil      // small manifest JSON for chrome.runtime.getManifest()
    var messages: [String: String]? = nil
    var isUserScript: Bool? = nil

    /// Lower-case id used in URLs and in the page.
    var key: String { id.uuidString.lowercased() }

    var icon: String {
        switch kind {
        case .style: return "paintbrush.fill"
        case .script: return "curlybraces"
        case .extensionPack: return "puzzlepiece.extension.fill"
        }
    }

    var kindTitle: String {
        switch kind {
        case .style: return L("Theme / CSS", "Theme / CSS")
        case .script: return L("Script", "Skript")
        case .extensionPack: return L("Chrome extension", "Chrome-Erweiterung")
        }
    }

    var hasMenu: Bool { popup != nil || options != nil || !(vars ?? []).isEmpty || isUserScript == true }
}

struct StyleVar: Codable, Hashable, Identifiable {
    struct Option: Codable, Hashable { var label: String; var value: String }
    var name: String
    var label: String
    var type: String            // color, text, number, range, checkbox, select
    var value: String
    var defaultValue: String
    var options: [Option]? = nil
    var id: String { name }
}

enum AddonError: LocalizedError {
    case unreadable, html, badZip, noManifest, noSpotifyContent, status(Int)

    var errorDescription: String? {
        switch self {
        case .status(let c): return L("The server answered with error \(c).", "Der Server antwortet mit Fehler \(c).")
        case .unreadable: return L("The file could not be read.", "Die Datei konnte nicht gelesen werden.")
        case .html: return L("That's a web page, not an add-on file. Use the direct link to the .user.css, .user.js, .css, .js, .zip or .crx file.",
                             "Das ist eine Webseite, keine Add-on-Datei. Nimm den direkten Link zur .user.css-, .user.js-, .css-, .js-, .zip- oder .crx-Datei.")
        case .badZip: return L("The archive is damaged or not a ZIP/CRX.", "Das Archiv ist beschädigt oder kein ZIP/CRX.")
        case .noManifest: return L("No manifest.json found – is this a Chrome extension?", "Keine manifest.json gefunden – ist das eine Chrome-Erweiterung?")
        case .noSpotifyContent: return L("This extension has nothing for open.spotify.com.", "Die Erweiterung enthält nichts für open.spotify.com.")
        }
    }
}

// MARK: - Store

@MainActor
@Observable
final class AddonStore {
    static let shared = AddonStore()

    private(set) var addons: [Addon] = []

    @ObservationIgnored private let dir: URL = {
        let d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: d.appendingPathComponent("addons"), withIntermediateDirectories: true)
        return d
    }()
    @ObservationIgnored private var zips: [String: ZipArchive] = [:]

    private var file: URL { dir.appendingPathComponent("addons.json") }

    private init() {
        if let d = try? Data(contentsOf: file), let list = try? JSONDecoder().decode([Addon].self, from: d) {
            addons = list
        }
    }

    var enabledCSS: String {
        addons.filter { $0.enabled && !$0.css.isEmpty }.map(\.css).joined(separator: "\n")
    }

    var enabledCount: Int { addons.filter(\.enabled).count }

    /// Scripts to inject into Spotify, each wrapped for its add-on (own chrome API / GM menu).
    var injectedScripts: [Addon.Script] {
        var out: [Addon.Script] = []
        for a in addons where a.enabled && !a.scripts.isEmpty {
            switch a.kind {
            case .extensionPack:
                let shim = ExtensionBridge.shim(for: a, inPopup: false)
                for s in a.scripts {
                    let code = shim + "\n(function(chrome, browser){\n" + s.code
                        + "\n}).call(window, window.__lswExt['\(a.key)'].api, window.__lswExt['\(a.key)'].api);"
                    out.append(.init(code: code, atStart: s.atStart))
                }
            case .script:
                for s in a.scripts {
                    let pre = a.isUserScript == true ? "var __lswId = '\(a.key)';\n" + AddonParser.gmShim : ""
                    out.append(.init(code: "(function(){\n\(pre)\n\(s.code)\n})();", atStart: s.atStart))
                }
            case .style:
                break
            }
        }
        return out
    }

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

    func move(from: IndexSet, to: Int) {
        addons.move(fromOffsets: from, toOffset: to)
        changed(reload: addons.contains { $0.enabled && !$0.scripts.isEmpty })
    }

    func remove(_ id: UUID) {
        guard let i = addons.firstIndex(where: { $0.id == id }) else { return }
        let a = addons[i]
        addons.remove(at: i)
        try? FileManager.default.removeItem(at: zipURL(a.key))
        zips[a.key] = nil
        ExtensionStorage.shared.removeAll(a.key)
        changed(reload: a.enabled && !a.scripts.isEmpty)
    }

    /// New values for a userstyle's variables → rebuild its CSS (applies live).
    func updateVars(_ id: UUID, _ vars: [StyleVar]) {
        guard let i = addons.firstIndex(where: { $0.id == id }), let raw = addons[i].raw else { return }
        addons[i].vars = vars
        addons[i].css = AddonParser.buildStyle(raw, vars: vars)
        changed(reload: false)
    }

    private func changed(reload: Bool) {
        if let d = try? JSONEncoder().encode(addons) { try? d.write(to: file, options: .atomic) }
        if reload { WebPlayer.shared.reloadForScripts() } else { WebPlayer.shared.applyLookSoon() }
    }

    // MARK: Extension package files (popup / options / getURL)

    private func zipURL(_ key: String) -> URL { dir.appendingPathComponent("addons/\(key).zip") }

    func extensionFile(_ key: String, _ path: String) -> Data? {
        if zips[key] == nil, let d = try? Data(contentsOf: zipURL(key)) { zips[key] = try? ZipArchive(d) }
        return zips[key]?.file(path)
    }

    func addon(key: String) -> Addon? { addons.first { $0.key == key.lowercased() } }

    // MARK: Import

    @discardableResult
    func importData(_ data: Data, filename: String, source: String?) throws -> Addon {
        var a = try AddonParser.parse(data, filename: filename)
        a.source = source
        if let source, let existing = addons.first(where: { $0.source == source }) {
            a.id = existing.id          // re-installing replaces instead of duplicating
            if let oldVars = existing.vars, let raw = a.raw, let newVars = a.vars {   // keep the user's style settings
                let merged = newVars.map { v -> StyleVar in
                    var v = v
                    if let o = oldVars.first(where: { $0.name == v.name }) { v.value = o.value }
                    return v
                }
                a.vars = merged
                a.css = AddonParser.buildStyle(raw, vars: merged)
            }
        }
        if a.kind == .extensionPack {
            try? data.write(to: zipURL(a.key), options: .atomic)
            zips[a.key] = nil
        }
        upsert(a)
        return a
    }

    @discardableResult
    func importURL(_ url: URL) async throws -> Addon {
        let (data, response) = try await URLSession.shared.data(from: url)
        if let http = response as? HTTPURLResponse, http.statusCode >= 400 { throw AddonError.status(http.statusCode) }   // "404: Not Found" is no theme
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

    // MARK: Userscripts (Greasy Fork / Tampermonkey style) – GM menu commands show up in the add-on menu

    static let gmShim = """
    var unsafeWindow = window;
    function GM_addStyle(c){ var s = document.createElement('style'); s.textContent = c; (document.head || document.documentElement).appendChild(s); return s; }
    function GM_getValue(k, d){ var v = localStorage.getItem('lsw.gm.' + __lswId + '.' + k); if (v == null) return d; try { return JSON.parse(v); } catch(e){ return d; } }
    function GM_setValue(k, v){ localStorage.setItem('lsw.gm.' + __lswId + '.' + k, JSON.stringify(v)); }
    function GM_deleteValue(k){ localStorage.removeItem('lsw.gm.' + __lswId + '.' + k); }
    function GM_listValues(){ var p = 'lsw.gm.' + __lswId + '.', o = []; for (var i = 0; i < localStorage.length; i++) { var k = localStorage.key(i); if (k.indexOf(p) === 0) o.push(k.slice(p.length)); } return o; }
    function GM_log(){ console.log.apply(console, arguments); }
    function GM_openInTab(u){ window.open(u, '_blank'); }
    function GM_setClipboard(t){ try { navigator.clipboard.writeText(String(t)); } catch(e){} }
    function GM_registerMenuCommand(name, fn){ var m = window.__lswGM = window.__lswGM || {}; var l = m[__lswId] = m[__lswId] || []; l.push({name: String(name), fn: fn}); return l.length - 1; }
    function GM_unregisterMenuCommand(i){ var l = window.__lswGM && window.__lswGM[__lswId]; if (l && l[i]) l[i] = null; }
    var GM_info = { script: {}, scriptHandler: 'SpotiWebLite', version: '1' };
    var GM = { addStyle: function(c){ return Promise.resolve(GM_addStyle(c)); }, getValue: function(k, d){ return Promise.resolve(GM_getValue(k, d)); },
               setValue: function(k, v){ GM_setValue(k, v); return Promise.resolve(); }, deleteValue: function(k){ GM_deleteValue(k); return Promise.resolve(); },
               listValues: function(){ return Promise.resolve(GM_listValues()); }, registerMenuCommand: GM_registerMenuCommand, openInTab: GM_openInTab,
               setClipboard: GM_setClipboard, info: GM_info };
    """

    static func userScript(_ text: String, filename: String) -> Addon {
        let m = metadata(text, block: "UserScript")
        let name = m.first { $0.key == "name" }?.value ?? baseName(filename)
        let patterns = m.filter { $0.key == "match" || $0.key == "include" }.map(\.value)
        var notes: [String] = []
        if !patterns.isEmpty && !patterns.contains(where: matchesSpotify) {
            notes.append(L("Header says it isn't made for open.spotify.com", "Skript ist laut Kopf nicht für open.spotify.com gedacht"))
        }
        if m.contains(where: { $0.key == "require" }) { notes.append(L("@require libraries are not loaded", "@require-Bibliotheken werden nicht geladen")) }
        let atStart = m.contains { $0.key == "run-at" && $0.value.contains("document-start") }
        var a = Addon(name: name, kind: .script, scripts: [.init(code: text, atStart: atStart)],
                      note: notes.isEmpty ? nil : notes.joined(separator: " · "))
        a.isUserScript = true
        return a
    }

    static func plainScript(_ text: String, filename: String) -> Addon {
        Addon(name: baseName(filename), kind: .script, scripts: [.init(code: text, atStart: false)])
    }

    // MARK: Userstyles (Stylus / userstyles.world) – variables are editable in the add-on menu

    static func userStyle(_ text: String, filename: String) -> Addon {
        let m = metadata(text, block: "UserStyle")
        let name = m.first { $0.key == "name" }?.value ?? baseName(filename)
        var notes: [String] = []
        let pre = m.first { $0.key == "preprocessor" }?.value.lowercased() ?? "default"
        if pre.contains("stylus") || pre.contains("less") {
            notes.append(L("Preprocessor “\(pre)” isn't supported – may look off", "Präprozessor „\(pre)“ wird nicht unterstützt – kann fehlerhaft aussehen"))
        }
        let vars = m.filter { $0.key == "var" || $0.key == "advanced" }.compactMap { parseVar($0.value) }
        var a = Addon(name: name, kind: .style, css: "", note: notes.isEmpty ? nil : notes.joined(separator: " · "))
        a.raw = text
        a.vars = vars.isEmpty ? nil : vars
        a.css = buildStyle(text, vars: vars)
        return a
    }

    /// Applies variable values and keeps only the Spotify parts of `@-moz-document` blocks.
    static func buildStyle(_ raw: String, vars: [StyleVar]) -> String {
        var css = raw
        for v in vars { css = css.replacingOccurrences(of: "/*[[\(v.name)]]*/", with: v.value) }
        css = unwrapMozDocument(css)
        let pre = metadata(raw, block: "UserStyle").first { $0.key == "preprocessor" }?.value.lowercased() ?? "default"
        if pre == "default", !vars.isEmpty {
            css = ":root { " + vars.map { "--\($0.name): \($0.value);" }.joined(separator: " ") + " }\n" + css
        }
        return css
    }

    /// `@var <type> <name> "<label>" <default>`
    static func parseVar(_ v: String) -> StyleVar? {
        let parts = v.split(maxSplits: 2, whereSeparator: \.isWhitespace).map(String.init)
        guard parts.count == 3 else { return nil }
        let type = parts[0].lowercased(), name = parts[1]
        var rest = parts[2].trimmingCharacters(in: .whitespaces)
        var label = name
        if let q = rest.first, q == "\"" || q == "'" {
            let afterQuote = rest.index(after: rest.startIndex)
            if let close = rest[afterQuote...].firstIndex(of: q) {
                label = String(rest[afterQuote..<close])
                rest = rest[rest.index(after: close)...].trimmingCharacters(in: .whitespaces)
            }
        } else if let sp = rest.firstIndex(where: \.isWhitespace) {
            label = String(rest[..<sp])
            rest = rest[sp...].trimmingCharacters(in: .whitespaces)
        }
        let options = selectOptions(rest)
        let def = options.map { opts in opts.first { $0.label.hasSuffix("*") }?.value ?? opts.first?.value ?? "" } ?? rest
        let cleaned = options?.map { StyleVar.Option(label: $0.label.replacingOccurrences(of: "*", with: ""), value: $0.value) }
        let kind = (["select", "dropdown", "image"].contains(type) || cleaned != nil) ? "select" : type
        return StyleVar(name: name, label: label, type: kind, value: def, defaultValue: def, options: cleaned)
    }

    /// Options of select/dropdown definitions: `{"Label*": "value", …}` or `["value:Label*", …]`.
    private static func selectOptions(_ raw: String) -> [StyleVar.Option]? {
        let r = raw.trimmingCharacters(in: .whitespaces)
        if r.hasPrefix("{"), let re = try? NSRegularExpression(pattern: #""((?:[^"\\]|\\.)*)"\s*:\s*"((?:[^"\\]|\\.)*)""#) {
            let ms = re.matches(in: r, range: NSRange(r.startIndex..., in: r))
            let out = ms.compactMap { m -> StyleVar.Option? in
                guard let a = Range(m.range(at: 1), in: r), let b = Range(m.range(at: 2), in: r) else { return nil }
                return StyleVar.Option(label: String(r[a]), value: String(r[b]))
            }
            return out.isEmpty ? nil : out
        }
        if r.hasPrefix("["), let d = r.data(using: .utf8), let arr = try? JSONSerialization.jsonObject(with: d) as? [String] {
            return arr.map { item in
                let star = item.contains("*")
                let parts = item.replacingOccurrences(of: "*", with: "").split(separator: ":", maxSplits: 1).map(String.init)
                let value = parts.first ?? ""
                return StyleVar.Option(label: (parts.count > 1 ? parts[1] : value) + (star ? "*" : ""), value: value)
            }
        }
        return nil
    }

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

    // MARK: Chrome extensions (.zip / .crx): content scripts + CSS, plus popup/options pages as the add-on menu

    static func parseExtension(_ data: Data, filename: String) throws -> Addon {
        let zip = try ZipArchive(data)
        guard let md = zip.file("manifest.json"),
              let manifest = (try? JSONSerialization.jsonObject(with: stripBOM(md))) as? [String: Any] else {
            throw AddonError.noManifest
        }
        let messages = localeMessages(zip: zip, manifest: manifest)
        var name = manifest["name"] as? String ?? baseName(filename)
        if name.hasPrefix("__MSG_") { name = msg(name, messages) ?? baseName(filename) }

        var css: [String] = []
        var startCode: [String] = [], endCode: [String] = []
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
                    if atStart { startCode.append(s) } else { endCode.append(s) }
                }
            }
        }
        let action = (manifest["action"] ?? manifest["browser_action"] ?? manifest["page_action"]) as? [String: Any]
        let popup = (action?["default_popup"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let options = ((manifest["options_ui"] as? [String: Any])?["page"] as? String) ?? manifest["options_page"] as? String

        guard !css.isEmpty || !startCode.isEmpty || !endCode.isEmpty || popup != nil else { throw AddonError.noSpotifyContent }

        var scripts: [Addon.Script] = []
        if !startCode.isEmpty { scripts.append(.init(code: startCode.joined(separator: "\n;\n"), atStart: true)) }
        if !endCode.isEmpty { scripts.append(.init(code: endCode.joined(separator: "\n;\n"), atStart: false)) }

        var notes: [String] = []
        if manifest["background"] != nil { notes.append(L("background part not available on iOS", "Hintergrund-Teil gibt es auf iOS nicht")) }
        let small: [String: Any] = ["name": name, "version": manifest["version"] as? String ?? "1",
                                    "manifest_version": manifest["manifest_version"] as? Int ?? 3]
        let mjson = (try? JSONSerialization.data(withJSONObject: small)).flatMap { String(data: $0, encoding: .utf8) }

        var a = Addon(name: name, kind: .extensionPack, css: css.joined(separator: "\n"), scripts: scripts,
                      note: notes.isEmpty ? nil : notes.joined(separator: " · "))
        a.popup = popup
        a.options = options
        a.manifest = mjson
        a.messages = messages.isEmpty ? nil : messages
        return a
    }

    private static func stripBOM(_ d: Data) -> Data {
        d.starts(with: [0xEF, 0xBB, 0xBF]) ? d.dropFirst(3) : d
    }

    private static func localeMessages(zip: ZipArchive, manifest: [String: Any]) -> [String: String] {
        let locales = [Appearance.shared.language.rawValue, manifest["default_locale"] as? String, "en"].compactMap { $0 }
        for loc in locales {
            guard let d = zip.file("_locales/\(loc)/messages.json"),
                  let o = (try? JSONSerialization.jsonObject(with: stripBOM(d))) as? [String: Any] else { continue }
            var out: [String: String] = [:]
            for (k, v) in o {
                if let m = (v as? [String: Any])?["message"] as? String { out[k] = m; out[k.lowercased()] = m }
            }
            return out
        }
        return [:]
    }

    private static func msg(_ key: String, _ messages: [String: String]) -> String? {
        let k = key.replacingOccurrences(of: "__MSG_", with: "").replacingOccurrences(of: "__", with: "")
        return messages[k] ?? messages[k.lowercased()]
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

    static func mime(_ path: String) -> String {
        switch (path as NSString).pathExtension.lowercased() {
        case "html", "htm": return "text/html"
        case "js", "mjs": return "text/javascript"
        case "css": return "text/css"
        case "json": return "application/json"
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
    private struct Entry { let method: Int; let compressed: Int; let size: Int; let local: Int; var attributes = 0 }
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
            entries[name] = Entry(method: u16(p + 10), compressed: u32(p + 20), size: u32(p + 24), local: base + u32(p + 42),
                                  attributes: u32(p + 38))
            p += 46 + nameLen + extraLen + commentLen
        }
        guard !entries.isEmpty else { throw AddonError.badZip }
    }

    /// All file paths in the archive.
    var paths: [String] { Array(entries.keys) }

    /// Unpacked size of a file.
    func size(_ path: String) -> Int? { entries[path]?.size }

    /// Unix permissions stored by zip (nil when the archive has none).
    func mode(_ path: String) -> Int? {
        guard let e = entries[path] else { return nil }
        let m = (e.attributes >> 16) & 0xFFFF
        return m == 0 ? nil : m
    }

    private func u16(_ o: Int) -> Int { Int(b[o]) | Int(b[o + 1]) << 8 }
    private func u32(_ o: Int) -> Int { u16(o) | u16(o + 2) << 16 }

    func file(_ path: String) -> Data? {
        var key = path.hasPrefix("/") ? String(path.dropFirst()) : path
        if let q = key.firstIndex(where: { $0 == "?" || $0 == "#" }) { key = String(key[..<q]) }
        key = key.removingPercentEncoding ?? key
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
