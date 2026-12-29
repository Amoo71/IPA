import Foundation
import Observation
import Compression

// MARK: - Model

struct Addon: Codable, Identifiable, Hashable {
    enum Kind: String, Codable { case style, script, extensionPack }
    struct Script: Codable, Hashable {
        var code: String
        var atStart: Bool
        /// Match patterns; nil = every site.
        var on: [String]? = nil
        var off: [String]? = nil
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
    /// CSS of an extension: where it applies.
    var cssOn: [String]? = nil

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
    case unreadable, html, badZip, noManifest, status(Int)

    var errorDescription: String? {
        switch self {
        case .status(let c): return L("The server answered with error \(c).", "Der Server antwortet mit Fehler \(c).")
        case .unreadable: return L("The file could not be read.", "Die Datei konnte nicht gelesen werden.")
        case .html: return L("That's a web page, not an add-on file. Use the direct link to the .user.css, .user.js, .css, .js, .zip or .crx file.",
                             "Das ist eine Webseite, keine Add-on-Datei. Nimm den direkten Link zur .user.css-, .user.js-, .css-, .js-, .zip- oder .crx-Datei.")
        case .badZip: return L("The archive is damaged or not a ZIP/CRX.", "Das Archiv ist beschädigt oder kein ZIP/CRX.")
        case .noManifest: return L("No manifest.json found – is this a Chrome extension?", "Keine manifest.json gefunden – ist das eine Chrome-Erweiterung?")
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

    /// For the page script: every style with the addresses it is for.
    var styles: [[String: Any]] {
        addons.filter { $0.enabled && !($0.kind == .extensionPack && WebExtHost.available) }.compactMap { a in
            if let raw = a.raw {
                let p = AddonParser.sections(AddonParser.fillVars(raw, vars: a.vars ?? []))
                return p.isEmpty ? nil : ["p": p.map { ["t": $0.tests, "c": $0.css] }]
            }
            guard !a.css.isEmpty else { return nil }
            var o: [String: Any] = ["p": [["t": [[String]](), "c": a.css] as [String: Any]]]
            if let m = a.cssOn { o["m"] = m }
            return o
        }
    }

    var enabledCount: Int { addons.filter(\.enabled).count }

    /// Scripts for the pages they are made for, each wrapped for its add-on (own chrome API / GM menu).
    var injectedScripts: [Addon.Script] {
        var out: [Addon.Script] = []
        func only(_ s: Addon.Script, _ code: String) -> String {
            let on = PageScripts.json(s.on ?? []), off = PageScripts.json(s.off ?? [])
            return "(function(){ if (!window.__baMatch || !window.__baMatch(\(on), \(off))) return;\n\(code)\n})();"
        }
        for a in addons where a.enabled && !a.scripts.isEmpty {
            switch a.kind {
            case .extensionPack:
                if WebExtHost.available { continue }          // runs in WebKit's own extension engine
                let shim = ExtensionBridge.shim(for: a, inPopup: false)
                for s in a.scripts {
                    let code = shim + "\n(function(chrome, browser){\n" + s.code
                        + "\n}).call(window, window.__baExt['\(a.key)'].api, window.__baExt['\(a.key)'].api);"
                    out.append(.init(code: only(s, code), atStart: s.atStart))
                }
            case .script:
                for s in a.scripts {
                    let pre = a.isUserScript == true ? "var __baId = '\(a.key)';\n" + AddonParser.gmShim : ""
                    out.append(.init(code: only(s, pre + "\n" + s.code), atStart: s.atStart))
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
        try? FileManager.default.removeItem(at: dir.appendingPathComponent("addons/\(a.key)"))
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
        WebExtHost.sync()
        if reload { Browser.shared.reloadForScripts() } else { Browser.shared.applyLook() }
    }

    // MARK: Extension package files (popup / options / getURL)

    private func zipURL(_ key: String) -> URL { dir.appendingPathComponent("addons/\(key).zip") }

    /// The unpacked package (WebKit's extension engine reads it from a folder).
    func folder(_ key: String) -> URL? {
        let to = dir.appendingPathComponent("addons/\(key)", isDirectory: true), fm = FileManager.default
        if fm.fileExists(atPath: to.appendingPathComponent("manifest.json").path) { return to }
        guard let d = try? Data(contentsOf: zipURL(key)), let zip = try? ZipArchive(d) else { return nil }
        let root = to.standardizedFileURL.path + "/"
        for p in zip.paths where !p.hasSuffix("/") {
            let u = to.appendingPathComponent(p).standardizedFileURL
            guard u.path.hasPrefix(root), let f = zip.file(p) else { continue }
            try? fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? f.write(to: u)
        }
        Self.adapt(to)
        return fm.fileExists(atPath: to.appendingPathComponent("manifest.json").path) ? to : nil
    }

    /// Chrome runs an extension's background part as a service worker; iOS wants a background page.
    /// The same scripts are listed for that instead, including the ones they pull in with importScripts().
    private static func adapt(_ dir: URL) {
        let file = dir.appendingPathComponent("manifest.json")
        guard let d = try? Data(contentsOf: file), var text = String(data: d, encoding: .utf8) else { return }
        if text.hasPrefix("\u{FEFF}") { text.removeFirst() }
        guard var m = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any], var bg = m["background"] as? [String: Any] else { return }
        if let main = bg["service_worker"] as? String {
            bg["service_worker"] = nil
            if bg["scripts"] == nil, bg["page"] == nil {
                if bg["type"] as? String == "module" { bg["scripts"] = [main] } else {
                    let shim = "ba-background.js"
                    try? "self.importScripts = self.importScripts || function(){}; self.skipWaiting = self.skipWaiting || function(){ return Promise.resolve(); };".write(to: dir.appendingPathComponent(shim), atomically: true, encoding: .utf8)
                    var list: [String] = []
                    func add(_ p: String, _ depth: Int) {
                        let path = p.hasPrefix("/") ? String(p.dropFirst()) : p
                        guard !list.contains(path), depth < 5 else { return }
                        if let s = try? String(contentsOf: dir.appendingPathComponent(path), encoding: .utf8),
                           let call = try? NSRegularExpression(pattern: "importScripts\\(([^)]*)\\)"), let str = try? NSRegularExpression(pattern: "['\"`]([^'\"`]+)['\"`]") {
                            let folder = (path as NSString).deletingLastPathComponent
                            for c in call.matches(in: s, range: NSRange(s.startIndex..., in: s)) {
                                guard let r = Range(c.range(at: 1), in: s) else { continue }
                                let args = String(s[r])
                                for a in str.matches(in: args, range: NSRange(args.startIndex..., in: args)) {
                                    guard let n = Range(a.range(at: 1), in: args) else { continue }
                                    let v = String(args[n])
                                    add(v.hasPrefix("/") || folder.isEmpty ? v : ((folder as NSString).appendingPathComponent(v) as NSString).standardizingPath, depth + 1)
                                }
                            }
                        }
                        list.append(path)
                    }
                    add(main, 0)
                    bg["scripts"] = [shim] + list
                }
            }
        }
        bg["persistent"] = m["manifest_version"] as? Int == 2 ? false : nil
        m["background"] = bg
        if let out = try? JSONSerialization.data(withJSONObject: m) { try? out.write(to: file) }
    }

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
            try? FileManager.default.removeItem(at: dir.appendingPathComponent("addons/\(a.key)"))      // unpacked again from the new package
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
        if lower.hasSuffix(".zip") || lower.hasSuffix(".crx") || lower.hasSuffix(".xpi") || head == [0x50, 0x4B, 0x03, 0x04] || head == [0x43, 0x72, 0x32, 0x34] {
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
        for ext in [".user.css", ".user.js", ".css", ".js", ".zip", ".crx", ".xpi"] where n.lowercased().hasSuffix(ext) {
            n = String(n.dropLast(ext.count))
            break
        }
        return n.isEmpty ? "Add-on" : n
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
    function GM_getValue(k, d){ var v = localStorage.getItem('ba.gm.' + __baId + '.' + k); if (v == null) return d; try { return JSON.parse(v); } catch(e){ return d; } }
    function GM_setValue(k, v){ localStorage.setItem('ba.gm.' + __baId + '.' + k, JSON.stringify(v)); }
    function GM_deleteValue(k){ localStorage.removeItem('ba.gm.' + __baId + '.' + k); }
    function GM_listValues(){ var p = 'ba.gm.' + __baId + '.', o = []; for (var i = 0; i < localStorage.length; i++) { var k = localStorage.key(i); if (k.indexOf(p) === 0) o.push(k.slice(p.length)); } return o; }
    function GM_log(){ console.log.apply(console, arguments); }
    function GM_openInTab(u){ window.open(u, '_blank'); }
    function GM_setClipboard(t){ try { navigator.clipboard.writeText(String(t)); } catch(e){} }
    function GM_registerMenuCommand(name, fn){ var m = window.__baGM = window.__baGM || {}; var l = m[__baId] = m[__baId] || []; l.push({name: String(name), fn: fn}); return l.length - 1; }
    function GM_unregisterMenuCommand(i){ var l = window.__baGM && window.__baGM[__baId]; if (l && l[i]) l[i] = null; }
    var GM_info = { script: {}, scriptHandler: 'BrowserA', version: '1' };
    var GM = { addStyle: function(c){ return Promise.resolve(GM_addStyle(c)); }, getValue: function(k, d){ return Promise.resolve(GM_getValue(k, d)); },
               setValue: function(k, v){ GM_setValue(k, v); return Promise.resolve(); }, deleteValue: function(k){ GM_deleteValue(k); return Promise.resolve(); },
               listValues: function(){ return Promise.resolve(GM_listValues()); }, registerMenuCommand: GM_registerMenuCommand, openInTab: GM_openInTab,
               setClipboard: GM_setClipboard, info: GM_info };
    """

    static func userScript(_ text: String, filename: String) -> Addon {
        let m = metadata(text, block: "UserScript")
        let name = m.first { $0.key == "name" }?.value ?? baseName(filename)
        let patterns = m.filter { $0.key == "match" || $0.key == "include" }.map(\.value)
        let not = m.filter { $0.key == "exclude" || $0.key == "exclude-match" }.map(\.value)
        var notes: [String] = []
        if m.contains(where: { $0.key == "require" }) { notes.append(L("@require libraries are not loaded", "@require-Bibliotheken werden nicht geladen")) }
        let atStart = m.contains { $0.key == "run-at" && $0.value.contains("document-start") }
        var a = Addon(name: name, kind: .script, scripts: [.init(code: text, atStart: atStart, on: patterns.isEmpty ? nil : patterns, off: not.isEmpty ? nil : not)],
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

    static func buildStyle(_ raw: String, vars: [StyleVar]) -> String { fillVars(raw, vars: vars) }

    /// Puts the user's values into a style.
    static func fillVars(_ raw: String, vars: [StyleVar]) -> String {
        var css = raw
        for v in vars { css = css.replacingOccurrences(of: "/*[[\(v.name)]]*/", with: v.value) }
        let pre = metadata(raw, block: "UserStyle").first { $0.key == "preprocessor" }?.value.lowercased() ?? "default"
        if pre == "default", !vars.isEmpty { css = ":root { " + vars.map { "--\($0.name): \($0.value);" }.joined(separator: " ") + " }\n" + css }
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

    struct Section { var tests: [[String]]; var css: String }

    /// Splits a style into parts with the addresses each is for (`@-moz-document url-prefix("…"), domain("…")`).
    static func sections(_ css: String) -> [Section] {
        let c = Array(css), token = Array("@-moz-document")
        var out: [Section] = [], plain: [Character] = [], i = 0
        while i < c.count {
            if c[i] == "@", i + token.count <= c.count, Array(c[i..<(i + token.count)]) == token,
               let open = c[(i + token.count)...].firstIndex(of: "{"), let close = matchingBrace(c, open) {
                out.append(Section(tests: conditions(String(c[(i + token.count)..<open])), css: String(c[(open + 1)..<close])))
                i = close + 1
            } else { plain.append(c[i]); i += 1 }
        }
        let rest = String(plain)
        if !rest.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { out.insert(Section(tests: [], css: rest), at: 0) }
        return out
    }
    private static func conditions(_ s: String) -> [[String]] {
        guard let re = try? NSRegularExpression(pattern: #"(url-prefix|url|domain|regexp)\(\s*(?:"((?:[^"\\]|\\.)*)"|'((?:[^'\\]|\\.)*)'|([^)]*))\s*\)"#) else { return [] }
        let kinds = ["url-prefix": "prefix", "url": "url", "domain": "domain", "regexp": "re"]
        return re.matches(in: s, range: NSRange(s.startIndex..., in: s)).compactMap { m in
            guard let k = Range(m.range(at: 1), in: s) else { return nil }
            let v = (2...4).compactMap { Range(m.range(at: $0), in: s) }.first.map { String(s[$0]) } ?? ""
            return [kinds[String(s[k])] ?? "url", String(s[k]) == "regexp" ? v.replacingOccurrences(of: "\\\\", with: "\\") : v]
        }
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

        var css: [String] = [], cssOn: [String] = [], scripts: [Addon.Script] = []
        var budget = 3_000_000   // max bytes of images/fonts inlined into CSS
        for cs in manifest["content_scripts"] as? [[String: Any]] ?? [] {
            let on = cs["matches"] as? [String] ?? [], off = cs["exclude_matches"] as? [String]
            for p in cs["css"] as? [String] ?? [] {
                if let d = zip.file(p), let s = String(data: stripBOM(d), encoding: .utf8) { css.append(inlineAssets(s, cssPath: p, zip: zip, budget: &budget)); cssOn += on }
            }
            let code = (cs["js"] as? [String] ?? []).compactMap { zip.file($0).flatMap { String(data: stripBOM($0), encoding: .utf8) } }
            if !code.isEmpty { scripts.append(.init(code: code.joined(separator: "\n;\n"), atStart: (cs["run_at"] as? String) == "document_start", on: on, off: off)) }
        }
        let action = (manifest["action"] ?? manifest["browser_action"] ?? manifest["page_action"]) as? [String: Any]
        let popup = (action?["default_popup"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let options = ((manifest["options_ui"] as? [String: Any])?["page"] as? String) ?? manifest["options_page"] as? String

        var notes: [String] = []
        if manifest["background"] != nil, !WebExtHost.available { notes.append(L("its background part needs iOS 18.4", "der Hintergrund-Teil braucht iOS 18.4")) }
        let small: [String: Any] = ["name": name, "version": manifest["version"] as? String ?? "1",
                                    "manifest_version": manifest["manifest_version"] as? Int ?? 3]
        let mjson = (try? JSONSerialization.data(withJSONObject: small)).flatMap { String(data: $0, encoding: .utf8) }

        var a = Addon(name: name, kind: .extensionPack, css: css.joined(separator: "\n"), scripts: scripts,
                      note: notes.isEmpty ? nil : notes.joined(separator: " · "))
        a.cssOn = cssOn.isEmpty ? nil : cssOn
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
