import Foundation
import Observation
import UIKit

// MARK: - Device modes ("desktop mode", several of them)

/// What a website believes it runs on: browser, system and window width.
enum DeviceMode: String, CaseIterable, Identifiable, Codable {
    case mobile, tablet, mac, windows, edge, linux, android, wide, custom
    var id: String { rawValue }

    var title: String {
        switch self {
        case .mobile: return "iPhone · Safari"
        case .tablet: return "iPad · Safari"
        case .mac: return "Mac · Safari"
        case .windows: return "Windows · Chrome"
        case .edge: return "Windows · Edge"
        case .linux: return "Linux · Firefox"
        case .android: return "Android · Chrome"
        case .wide: return L("Ultra wide · Chrome", "Ultrabreit · Chrome")
        case .custom: return L("Own", "Eigener")
        }
    }
    var detail: String {
        switch self {
        case .mobile: return L("Mobile sites", "Mobile Seiten")
        case .android: return L("Mobile sites for Android", "Mobile Seiten für Android")
        default: return "\(Int(width ?? 0)) px"
        }
    }
    var icon: String {
        switch self {
        case .mobile: return "iphone"
        case .tablet: return "ipad.landscape"
        case .mac: return "macbook"
        case .windows: return "pc"
        case .edge: return "desktopcomputer"
        case .linux: return "terminal"
        case .android: return "candybarphone"
        case .wide: return "display"
        case .custom: return "slider.horizontal.3"
        }
    }
    /// Page width in CSS pixels; nil = the site's own mobile layout.
    var width: Double? {
        switch self {
        case .mobile, .android: return nil
        case .tablet: return 834
        case .mac: return 1280
        case .windows: return 1440
        case .edge: return 1366
        case .linux: return 1200
        case .wide: return 1920
        case .custom: return Appearance.shared.customWidth
        }
    }
    var desktop: Bool { width != nil }

    // Current versions are worked out from the date, so sites don't call the browser outdated in a year.
    private static func grown(_ base: Int, days: Double) -> Int {
        let since = Date().timeIntervalSince1970 - 1_797_811_200        // 21 Dec 2026
        return base + max(0, Int(since / 86_400 / days))
    }
    private static var chrome: Int { grown(159, days: 14) }
    private static var firefox: Int { grown(161, days: 21) }
    private static var safari: String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return "\(v.majorVersion).\(v.minorVersion)"
    }

    var userAgent: String {
        let kit = "AppleWebKit/537.36 (KHTML, like Gecko) Chrome/\(Self.chrome).0.0.0"
        switch self {
        case .mobile: return "Mozilla/5.0 (iPhone; CPU iPhone OS 18_7 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/\(Self.safari) Mobile/15E148 Safari/604.1"
        case .tablet, .mac: return "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/\(Self.safari) Safari/605.1.15"
        case .windows, .wide: return "Mozilla/5.0 (Windows NT 10.0; Win64; x64) \(kit) Safari/537.36"
        case .edge: return "Mozilla/5.0 (Windows NT 10.0; Win64; x64) \(kit) Safari/537.36 Edg/\(Self.chrome).0.0.0"
        case .linux: return "Mozilla/5.0 (X11; Linux x86_64; rv:\(Self.firefox).0) Gecko/20100101 Firefox/\(Self.firefox).0"
        case .android: return "Mozilla/5.0 (Linux; Android 10; K) \(kit) Mobile Safari/537.36"
        case .custom:
            let own = Appearance.shared.customUA.trimmingCharacters(in: .whitespacesAndNewlines)
            return own.isEmpty ? DeviceMode.mac.userAgent : own
        }
    }

    /// For the page script: width, navigator values.
    var script: [String: Any] {
        var o: [String: Any] = ["m": rawValue, "touch": self == .mobile || self == .android || self == .tablet]
        if let width { o["w"] = Int(width) }
        switch self {
        case .windows, .wide, .edge: o["p"] = "Win32"
        case .linux: o["p"] = "Linux x86_64"
        case .android: o["p"] = "Linux armv81"
        case .mac, .tablet: o["p"] = "MacIntel"
        case .mobile, .custom: break
        }
        if [.windows, .wide, .edge, .android].contains(self) {
            o["v"] = "Google Inc."
            o["ch"] = Self.chrome
            o["os"] = self == .android ? "Android" : "Windows"
            o["edge"] = self == .edge
        }
        return o
    }
}

// MARK: - Settings per website

struct SitePrefs: Codable, Equatable {
    var mode: DeviceMode?
    var zoom: Double?
    /// true = always dark, false = never, nil = like everywhere
    var dark: Bool?
    var glass: Bool?
    var js: Bool?
    var game: Bool?
    var res: GameRes?
    var noSave: Bool?
    var isEmpty: Bool { self == SitePrefs() }
}

@MainActor
@Observable
final class SiteStore {
    static let shared = SiteStore()
    private(set) var sites: [String: SitePrefs] = [:]

    private init() { reload() }

    func reload() {
        if let d = UserDefaults.standard.data(forKey: "sites"), let s = try? JSONDecoder().decode([String: SitePrefs].self, from: d) { sites = s }
    }

    /// "www.example.com" → "example.com"
    nonisolated static func key(_ url: URL?) -> String? {
        guard var h = url?.host?.lowercased(), !h.isEmpty else { return nil }
        for p in ["www.", "m."] where h.hasPrefix(p) && h.split(separator: ".").count > 2 { h = String(h.dropFirst(p.count)) }
        return h
    }

    func prefs(_ url: URL?) -> SitePrefs { Self.key(url).flatMap { sites[$0] } ?? SitePrefs() }

    func edit(_ url: URL?, _ change: (inout SitePrefs) -> Void) {
        guard let k = Self.key(url) else { return }
        var p = sites[k] ?? SitePrefs()
        change(&p)
        sites[k] = p.isEmpty ? nil : p
        save()
    }

    func remove(_ key: String) { sites[key] = nil; save() }

    private func save() {
        if let d = try? JSONEncoder().encode(sites) { UserDefaults.standard.set(d, forKey: "sites") }
    }

    // what applies to a page: its own setting, else the general one
    func mode(_ url: URL?) -> DeviceMode { prefs(url).mode ?? Appearance.shared.deviceMode }
    func zoom(_ url: URL?) -> Double { prefs(url).zoom ?? Appearance.shared.pageZoom }
    func js(_ url: URL?) -> Bool { prefs(url).js ?? Appearance.shared.javaScript }
}

// MARK: - Favourites, bookmarks, history

struct Place: Codable, Identifiable, Hashable {
    var id = UUID()
    var title: String
    var url: String
    var date = Date()
    var folder: String?
    var link: URL? { URL(string: url) }
    var host: String { SiteStore.key(link) ?? url }
}

@MainActor
@Observable
final class Places {
    static let shared = Places()

    var favs: [Place] = [] { didSet { if ready { Self.store(favs, "favs") } } }
    var books: [Place] = [] { didSet { if ready { Self.store(books, "books") } } }
    private(set) var history: [Place] = []
    @ObservationIgnored private var ready = false
    @ObservationIgnored private var saver: Task<Void, Never>?
    @ObservationIgnored private let file = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("history.json")

    private init() {
        reload()
        if let d = try? Data(contentsOf: file), let h = try? JSONDecoder().decode([Place].self, from: d) { history = h }
    }

    func reload() {
        ready = false
        favs = Self.load("favs") ?? [
            Place(title: "Google", url: "https://www.google.com"), Place(title: "YouTube", url: "https://m.youtube.com"),
            Place(title: "Wikipedia", url: "https://www.wikipedia.org"), Place(title: "GitHub", url: "https://github.com"),
            Place(title: "three.js", url: "https://threejs.org/examples/"), Place(title: "Reddit", url: "https://www.reddit.com"),
        ]
        books = Self.load("books") ?? []
        ready = true
    }

    private static func load(_ k: String) -> [Place]? {
        UserDefaults.standard.data(forKey: k).flatMap { try? JSONDecoder().decode([Place].self, from: $0) }
    }
    private static func store(_ l: [Place], _ k: String) {
        if let d = try? JSONEncoder().encode(l) { UserDefaults.standard.set(d, forKey: k) }
    }

    func visited(_ url: URL, _ title: String) {
        guard url.scheme?.hasPrefix("http") == true else { return }
        let s = url.absoluteString
        if let i = history.prefix(30).firstIndex(where: { $0.url == s }) { history.remove(at: i) }
        history.insert(Place(title: title.isEmpty ? (url.host ?? s) : title, url: s), at: 0)
        if history.count > 4000 { history.removeLast(history.count - 4000) }
        // written once things are calm, not on every page
        saver?.cancel()
        saver = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            if !Task.isCancelled { self?.saveHistory() }
        }
    }
    func saveHistory() {
        let h = history, f = file
        Task.detached(priority: .utility) { if let d = try? JSONEncoder().encode(h) { try? d.write(to: f, options: .atomic) } }
    }
    func removeHistory(_ ids: Set<UUID>) { history.removeAll { ids.contains($0.id) }; saveHistory() }
    func clearHistory() { saver?.cancel(); history = []; try? FileManager.default.removeItem(at: file) }

    func isBookmarked(_ url: URL?) -> Bool { url.map { u in books.contains { $0.url == u.absoluteString } } ?? false }
    func toggleBookmark(_ url: URL, _ title: String) {
        if let i = books.firstIndex(where: { $0.url == url.absoluteString }) { books.remove(at: i) }
        else { books.insert(Place(title: title.isEmpty ? (url.host ?? "") : title, url: url.absoluteString), at: 0) }
    }
    func isFav(_ url: URL?) -> Bool { url.map { u in favs.contains { $0.url == u.absoluteString } } ?? false }
    func toggleFav(_ url: URL, _ title: String) {
        if let i = favs.firstIndex(where: { $0.url == url.absoluteString }) { favs.remove(at: i) }
        else { favs.append(Place(title: title.isEmpty ? (url.host ?? "") : title, url: url.absoluteString)) }
    }

    /// Matches for the address field: bookmarks first, then recent pages; each address once.
    func matches(_ q: String, limit: Int = 6) -> [Place] {
        let t = q.lowercased()
        guard !t.isEmpty else { return [] }
        var seen = Set<String>(), out: [Place] = []
        for p in favs + books + history {
            guard p.title.lowercased().contains(t) || p.url.lowercased().contains(t), seen.insert(p.url).inserted else { continue }
            out.append(p)
            if out.count == limit { break }
        }
        return out
    }
}

// MARK: - Site icons

@MainActor
final class Favicons {
    static let shared = Favicons()
    private var map: [String: String] = UserDefaults.standard.dictionary(forKey: "icons") as? [String: String] ?? [:]

    func set(_ icon: String, for url: URL?) {
        guard let k = SiteStore.key(url), icon.hasPrefix("https://"), map[k] != icon else { return }
        if map.count > 600 { map.removeAll() }
        map[k] = icon
        UserDefaults.standard.set(map, forKey: "icons")
    }
    func icon(_ url: URL?) -> URL? {
        guard let k = SiteStore.key(url) else { return nil }
        return URL(string: map[k] ?? "https://\(url?.host ?? k)/apple-touch-icon.png")
    }
    func clear() { map = [:]; UserDefaults.standard.removeObject(forKey: "icons") }
}
