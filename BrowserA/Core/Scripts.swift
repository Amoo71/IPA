import Foundation
import UIKit
import WebKit

/// The scripts that come with every page, filled with the current settings.
@MainActor
enum PageScripts {
    /// Shielded from websites: they can neither see nor change what runs here.
    static let world = WKContentWorld.world(name: "BrowserA")

    private static var files: [String: String] = [:]
    static func file(_ name: String) -> String {
        if let f = files[name] { return f }
        let parts = name.split(separator: ".")
        let s = Bundle.main.url(forResource: String(parts[0]), withExtension: String(parts[1])).flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
        files[name] = s
        return s
    }

    static func json(_ o: Any) -> String {
        guard JSONSerialization.isValidJSONObject(o), let d = try? JSONSerialization.data(withJSONObject: o) else { return "{}" }
        // U+2028/2029 are line breaks inside a script
        return String(decoding: d, as: UTF8.self).replacingOccurrences(of: "\u{2028}", with: "\\u2028").replacingOccurrences(of: "\u{2029}", with: "\\u2029")
    }
    private static func fill(_ name: String, _ c: [String: Any]) -> String {
        file(name).replacingOccurrences(of: "(__C__)", with: "(" + json(c) + ")")
    }

    static func config() -> [String: Any] {
        let look = Appearance.shared
        var sites: [String: Any] = [:]
        for (k, p) in SiteStore.shared.sites {
            var o: [String: Any] = [:]
            if let m = p.mode { o["d"] = m.script }
            if p.game == true {
                o["game"] = 1
                if let c = (p.res ?? look.gameRes).cap { o["cap"] = c }
            } else if let c = p.res?.cap { o["cap"] = c }
            if !o.isEmpty { sites[k] = o }
        }
        var c: [String: Any] = ["def": look.deviceMode.script, "sites": sites, "game": look.gameDetect ? 1 : 0, "noAA": look.gameNoAA,
                                "styles": AddonStore.shared.styles, "passkeys": look.passkeys, "pkAlways": 1]
        if look.useAccent { c["accent"] = look.accentHex }
        return c
    }

    static func install(on ucc: WKUserContentController) {
        let look = Appearance.shared
        ucc.removeAllUserScripts()
        func add(_ s: String, _ w: WKContentWorld, start: Bool = true, main: Bool = false) {
            ucc.addUserScript(WKUserScript(source: s, injectionTime: start ? .atDocumentStart : .atDocumentEnd, forMainFrameOnly: main, in: w))
        }
        add(fill("page.js", config()), .page)
        if DarkMode.possible {
            add(file("darkhelper.js"), .page)
            add(file("darkreader.js"), world)
            add(fill("dark.js", ["on": DarkMode.active, "skip": look.darkSkipDark, "known": DarkMode.known, "force": DarkMode.forced, "theme": DarkMode.theme]), world)
        }
        add(fill("media.js", ["video": look.playerDetect ? 1 : 0, "mini": look.miniOnScroll ? 1 : 0, "game": look.gameDetect ? 1 : 0, "glass": look.glassPages ? 1 : 0]), world)
        if look.pwSave || look.pwFill { add(fill("forms.js", [:]), world) }
        for s in AddonStore.shared.injectedScripts { add(s.code, .page, start: s.atStart, main: true) }
    }

    /// Switches WebKit offers for its own testing: full display rate (120 Hz) instead of 60 for page animations and games.
    static func tune(_ p: WKPreferences, highRefresh: Bool) {
        let list = NSSelectorFromString("_features"), set = NSSelectorFromString("_setEnabled:forFeature:")
        guard WKPreferences.responds(to: list), p.responds(to: set),
              let features = (WKPreferences.self as AnyObject).perform(list)?.takeUnretainedValue() as? [NSObject],
              let imp = p.method(for: set) else { return }
        typealias Fn = @convention(c) (AnyObject, Selector, Bool, AnyObject) -> Void
        let call = unsafeBitCast(imp, to: Fn.self)
        let want: [String: Bool] = ["PreferPageRenderingUpdatesNear60FPSEnabled": !highRefresh, "WebGPUEnabled": true,
                                    "OffscreenCanvasEnabled": true, "OffscreenCanvasInWorkersEnabled": true,
                                    "ScreenOrientationLockingAPIEnabled": true, "FullScreenEnabled": true]
        for f in features {
            guard f.responds(to: NSSelectorFromString("key")), let k = f.value(forKey: "key") as? String, let on = want[k] else { continue }
            call(p, set, on, f)
        }
    }
}

// MARK: - Dark mode for websites

@MainActor
enum DarkMode {
    private static var look: Appearance { .shared }

    /// Any site could turn dark → the engine is part of the page scripts.
    static var possible: Bool { look.darkWhen != .off || SiteStore.shared.sites.values.contains { $0.dark == true } }

    /// Dark right now, by the general rule.
    static var active: Bool {
        switch look.darkWhen {
        case .off: return false
        case .always: return true
        case .system: return UIScreen.main.traitCollection.userInterfaceStyle == .dark
        case .night: let h = Calendar.current.component(.hour, from: Date()); return h >= 19 || h < 7
        }
    }
    static func active(_ url: URL?) -> Bool { SiteStore.shared.prefs(url).dark ?? active }

    static var forced: [String: Bool] { SiteStore.shared.sites.compactMapValues(\.dark) }

    static var theme: [String: Any] {
        ["mode": 1, "brightness": Int(look.darkBrightness), "contrast": Int(look.darkContrast), "sepia": Int(look.darkSepia), "grayscale": 0,
         "darkSchemeBackgroundColor": look.darkBg, "darkSchemeTextColor": look.darkText, "scrollbarColor": "", "selectionColor": "auto", "styleSystemControls": true]
    }

    // Sites that are dark by themselves: learned while browsing + Dark Reader's own list
    static private(set) var known: [String] = UserDefaults.standard.stringArray(forKey: "dark.known") ?? []
    static func learn(_ host: String) {
        guard !host.isEmpty, !known.contains(host) else { return }
        known = Array(([host] + known).prefix(400))
        UserDefaults.standard.set(known, forKey: "dark.known")
    }
    static func forgetLearned() { known = []; UserDefaults.standard.removeObject(forKey: "dark.known") }

    // Corrections per site (Dark Reader's community list), read once in the background
    private struct Fix { var urls: [String]; var invert: [String] = []; var css = ""; var style: [String] = []; var image: [String] = [] }
    private static var table: Task<([String: [Int]], [Fix]), Never>?

    private static func fixes() async -> ([String: [Int]], [Fix]) {
        if let table { return await table.value }
        let text = PageScripts.file("darkfixes.txt")
        let t = Task.detached(priority: .userInitiated) { parse(text) }
        table = t
        return await t.value
    }

    nonisolated private static func parse(_ text: String) -> ([String: [Int]], [Fix]) {
        var list: [Fix] = [], index: [String: [Int]] = [:]
        for block in text.components(separatedBy: "\n================================\n") {
            var f = Fix(urls: []), part = "", css: [Substring] = []
            for line in block.split(separator: "\n", omittingEmptySubsequences: false) {
                let l = line.trimmingCharacters(in: .whitespaces)
                if ["INVERT", "CSS", "IGNORE INLINE STYLE", "IGNORE IMAGE ANALYSIS", "IGNORE CSS URL"].contains(l) { part = l; continue }
                if part == "CSS" { css.append(line); continue }
                guard !l.isEmpty else { continue }
                switch part {
                case "": f.urls.append(l)
                case "INVERT": f.invert.append(l)
                case "IGNORE INLINE STYLE": f.style.append(l)
                case "IGNORE IMAGE ANALYSIS": f.image.append(l)
                default: break
                }
            }
            f.css = css.joined(separator: "\n")
            for u in f.urls { index[domain(u), default: []].append(list.count) }
            list.append(f)
        }
        return (index, list)
    }
    /// "*.docs.example.com/x" → "example.com" (coarse key for the lookup)
    nonisolated private static func domain(_ u: String) -> String {
        if u == "*" { return "*" }
        let host = u.split(separator: "/").first.map(String.init) ?? u
        return host.split(separator: ".").suffix(2).joined(separator: ".")
    }
    nonisolated private static func covers(_ pattern: String, _ url: String) -> Bool {
        if pattern == "*" { return true }
        let p = pattern.split(separator: "/", maxSplits: 1).map(String.init), u = url.split(separator: "/", maxSplits: 1).map(String.init)
        guard let ph = p.first, let uh = u.first else { return false }
        let a = ph.split(separator: "."), b = uh.split(separator: ".")
        if ph.hasPrefix("*.") {
            guard b.count >= a.count - 1, Array(b.suffix(a.count - 1)) == Array(a.dropFirst()) else { return false }
        } else {
            guard a.count == b.count, zip(a, b).allSatisfy({ $0 == "*" || $0 == $1 }) || "www." + ph == uh else { return false }
        }
        guard p.count > 1 else { return true }
        return u.count > 1 && u[1].hasPrefix(p[1].replacingOccurrences(of: "*", with: "").replacingOccurrences(of: "$", with: ""))
    }

    static func fix(for url: String) async -> [String: Any] {
        let (index, list) = await fixes()
        var f = Fix(urls: [])
        for i in (index["*"] ?? []) + (index[domain(url)] ?? []) where list[i].urls.contains(where: { covers($0, url) }) {
            f.invert += list[i].invert; f.css += "\n" + list[i].css; f.style += list[i].style; f.image += list[i].image
        }
        return ["invert": f.invert, "css": f.css, "ignoreInlineStyle": f.style, "ignoreImageAnalysis": f.image,
                "disableStyleSheetsProxy": false, "disableCustomElementRegistryProxy": false]
    }

    /// Style sheets from other servers, for the engine only: no cookies, only real CSS or images, with a size limit.
    private static let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.httpCookieStorage = nil
        c.httpShouldSetCookies = false
        c.timeoutIntervalForRequest = 12
        c.requestCachePolicy = .returnCacheDataElseLoad
        return URLSession(configuration: c)
    }()
    private static let flights = SingleFlight<String?>()
    static func css(_ s: String) async -> String? {
        guard let u = URL(string: s), u.scheme == "https" || u.scheme == "http" else { return nil }
        return try? await flights.run(s) {
            let (d, r) = try await session.data(from: u)
            guard let h = r as? HTTPURLResponse, h.statusCode == 200, d.count < 6_000_000,
                  (h.mimeType ?? "").contains("css") || u.path.hasSuffix(".css") else { return nil }
            return String(decoding: d, as: UTF8.self)
        }
    }
}

// MARK: - Messages from pages

@MainActor
final class ScriptRouter: NSObject, WKScriptMessageHandler {
    static let shared = ScriptRouter()

    func connect(_ ucc: WKUserContentController) {
        ucc.add(self, contentWorld: PageScripts.world, name: "ba")
        ucc.add(self, contentWorld: PageScripts.world, name: "baform")
        ucc.addScriptMessageHandler(ScriptReplies.shared, contentWorld: PageScripts.world, name: "badark")
        ucc.addScriptMessageHandler(ScriptReplies.shared, contentWorld: .page, name: "bapk")
        ucc.addScriptMessageHandler(ExtensionBridge.shared, contentWorld: .page, name: "baext")
    }

    func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) {
        Note.add("message \(m.name) \(m.body)")
        guard let d = m.body as? [String: Any], let tab = m.webView.flatMap({ Browser.shared.tab(of: $0) }) else { return }
        if m.name == "baform" { Autofill.shared.message(d, tab, m.frameInfo) } else { tab.message(d, m.frameInfo) }
    }
}

@MainActor
final class ScriptReplies: NSObject, WKScriptMessageHandlerWithReply {
    static let shared = ScriptReplies()

    func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) async -> (Any?, String?) {
        guard let d = m.body as? [String: Any] else { return (NSNull(), nil) }
        if m.name == "bapk" {
            let r = await Vault.shared.passkey(d, frame: m.frameInfo)
            Note.add("passkey \(d["op"] ?? "") → \(r["error"] ?? "ok") \(r["text"] ?? "")")
            return (r, nil)
        }
        switch d["op"] as? String {
        case "css": return (await DarkMode.css(d["u"] as? String ?? "") ?? NSNull(), nil)
        case "fix": return (await DarkMode.fix(for: d["h"] as? String ?? ""), nil)
        case "dark": DarkMode.learn(d["h"] as? String ?? ""); return (NSNull(), nil)
        default: return (NSNull(), nil)
        }
    }
}
