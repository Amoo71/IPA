import Foundation
import Observation
import UIKit
import WebKit

/// Finds and removes what nobody needs – and the Nuke button.
@MainActor
@Observable
final class Cleaner {
    static let shared = Cleaner()

    enum Kind: String, CaseIterable, Identifiable {
        case cache, images, temp, parts, sites, history
        var id: String { rawValue }
        var title: String {
            switch self {
            case .cache: return L("Website cache", "Website-Cache")
            case .images: return L("Pictures & icons", "Bilder & Symbole")
            case .temp: return L("Temporary files", "Temporäre Dateien")
            case .parts: return L("Unfinished downloads", "Unfertige Downloads")
            case .sites: return L("Data of old websites", "Daten alter Websites")
            case .history: return L("History", "Verlauf")
            }
        }
        var detail: String {
            switch self {
            case .cache: return L("Loads again when needed. Logins stay.", "Wird bei Bedarf neu geladen. Logins bleiben.")
            case .images: return L("Previews and site icons", "Vorschauen und Website-Symbole")
            case .temp: return L("Leftovers", "Reste")
            case .parts: return L("Parts nobody finished", "Teile, die niemand fertig lädt")
            case .sites: return L("Not visited for 30 days, not saved anywhere", "Seit 30 Tagen nicht besucht und nirgends gespeichert")
            case .history: return L("All visited pages", "Alle besuchten Seiten")
            }
        }
        var icon: String {
            switch self {
            case .cache: return "globe"
            case .images: return "photo.on.rectangle"
            case .temp: return "clock.arrow.circlepath"
            case .parts: return "arrow.down.circle.dotted"
            case .sites: return "calendar.badge.clock"
            case .history: return "clock"
            }
        }
    }

    private(set) var sizes: [Kind: Int64] = [:]
    private(set) var counts: [Kind: Int] = [:]
    private(set) var doubles: [[FileItem]] = []
    private(set) var large: [FileItem] = []
    private(set) var scanning = false
    private(set) var working = false
    private(set) var freed: Int64?
    var chosen: Set<Kind> = [.cache, .images, .temp, .parts, .sites]
    @ObservationIgnored private var old: [WKWebsiteDataRecord] = []

    nonisolated private static var home: URL { URL(fileURLWithPath: NSHomeDirectory()) }
    nonisolated private static var caches: URL { FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0] }

    var total: Int64 { chosen.reduce(0) { $0 + (sizes[$1] ?? 0) } }
    var doubleSize: Int64 { doubles.reduce(0) { $0 + ($1.first?.size ?? 0) * Int64($1.count - 1) } }

    /// Sites that must keep their data: saved logins, favourites, bookmarks.
    private func keep() -> [String] {
        Vault.shared.hosts + (Places.shared.favs + Places.shared.books).map(\.host) + Array(SiteStore.shared.sites.keys)
    }

    func scan() async {
        guard !scanning else { return }
        scanning = true
        defer { scanning = false }
        let parts = Set(Downloads.shared.list.filter { $0.state != .done }.map { $0.part.path })
        let r = await Task.detached(priority: .userInitiated) { () -> ([Kind: Int64], Int, [[FileItem]], [FileItem]) in
            let all = Self.caches
            let web = FileStore.size(all.appendingPathComponent("WebKit")) + FileStore.size(all.appendingPathComponent(Bundle.main.bundleIdentifier ?? "-").appendingPathComponent("WebKit"))
            var s: [Kind: Int64] = [.cache: web, .images: max(0, FileStore.size(all) - web), .temp: FileStore.size(FileManager.default.temporaryDirectory)]
            // pieces of downloads that aren't in the list any more
            var lost: Int64 = 0, n = 0
            if let e = FileManager.default.enumerator(at: FileStore.root, includingPropertiesForKeys: [.totalFileAllocatedSizeKey]) {
                for case let u as URL in e where u.pathExtension == "part" && !parts.contains(u.path) { lost += Int64((try? u.resourceValues(forKeys: [.totalFileAllocatedSizeKey]).totalFileAllocatedSize) ?? 0); n += 1 }
            }
            s[.parts] = lost
            let files = FileStore.all(FileStore.root)
            // same size → compare contents
            let same = Dictionary(grouping: files.filter { $0.size > 50_000 }, by: \.size).values.filter { $0.count > 1 }
            var twins: [[FileItem]] = []
            for g in same { twins += Dictionary(grouping: g) { Self.print($0.url) }.filter { $0.key != nil && $0.value.count > 1 }.values.map { $0.sorted { $0.date < $1.date } } }
            return (s, n, twins, Array(files.filter { $0.size > 100_000_000 }.sorted { $0.size > $1.size }.prefix(30)))
        }.value
        sizes = r.0; counts[.parts] = r.1; doubles = r.2; large = r.3
        counts[.history] = Places.shared.history.count
        let records = await WKWebsiteDataStore.default().dataRecords(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes())
        let since = Date().addingTimeInterval(-30 * 86_400), seen = keep() + Places.shared.history.filter { $0.date > since }.map(\.host)
        old = records.filter { r in !seen.contains { Vault.same($0, r.displayName) } }
        counts[.sites] = old.count
    }

    /// Fingerprint: beginning, middle and end – enough to tell files of the same size apart, also huge ones.
    nonisolated private static func print(_ u: URL) -> Int? {
        guard let h = try? FileHandle(forReadingFrom: u), let end = try? h.seekToEnd() else { return nil }
        defer { try? h.close() }
        var x = Hasher()
        let step: UInt64 = end > 8_000_000 ? end / 8 : 1_000_000
        var o: UInt64 = 0
        while o < end { try? h.seek(toOffset: o); if let d = try? h.read(upToCount: 1_000_000) { x.combine(d) }; o += step }
        if end > 1_000_000 { try? h.seek(toOffset: end - 1_000_000); if let d = try? h.read(upToCount: 1_000_000) { x.combine(d) } }
        return x.finalize()
    }

    func clean() async {
        guard !working else { return }
        working = true
        let before = await Task.detached { () -> Int64 in FileStore.size(Self.home) }.value
        for k in chosen { await run(k) }
        chosen.remove(.history)
        await scan()
        let after = await Task.detached { () -> Int64 in FileStore.size(Self.home) }.value
        freed = max(0, before - after)
        working = false
        if Appearance.shared.haptics { UINotificationFeedbackGenerator().notificationOccurred(.success) }
    }

    private func run(_ k: Kind) async {
        let store = WKWebsiteDataStore.default()
        switch k {
        case .cache: await store.removeData(ofTypes: [WKWebsiteDataTypeDiskCache, WKWebsiteDataTypeMemoryCache, WKWebsiteDataTypeFetchCache, WKWebsiteDataTypeOfflineWebApplicationCache], modifiedSince: .distantPast)
        case .images:
            URLCache.shared.removeAllCachedResponses()
            ImageCache.shared.clear()
            for t in Browser.shared.tabs where t.id != Browser.shared.currentID { t.snapshot = nil }
        case .temp: await Self.empty(FileManager.default.temporaryDirectory)
        case .parts:
            let keep = Set(Downloads.shared.list.filter { $0.state != .done }.map { $0.part.path })
            await Task.detached { () -> Void in
                guard let e = FileManager.default.enumerator(at: FileStore.root, includingPropertiesForKeys: nil) else { return }
                for u in e.allObjects.compactMap({ $0 as? URL }) where u.pathExtension == "part" && !keep.contains(u.path) { try? FileManager.default.removeItem(at: u) }
            }.value
        case .sites: await store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), for: old)
        case .history: Places.shared.clearHistory()
        }
    }
    nonisolated private static func empty(_ dir: URL) async {
        for u in (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [] { try? FileManager.default.removeItem(at: u) }
    }

    /// Keeps the oldest of each group.
    func removeDoubles() { FileStore.shared.delete(doubles.flatMap { $0.dropFirst().map(\.url) }); doubles = [] }

    /// Once a week, quietly: only things that come back by themselves.
    func auto() async {
        guard Appearance.shared.cleanAuto else { return }
        let last = UserDefaults.standard.object(forKey: "clean.last") as? Date ?? .distantPast
        guard Date().timeIntervalSince(last) > 7 * 86_400 else { return }
        UserDefaults.standard.set(Date(), forKey: "clean.last")
        guard last != .distantPast else { return }
        await run(.temp); await run(.parts)
        let big = await Task.detached { () -> Int64 in FileStore.size(Self.caches) }.value
        if big > 600_000_000 { await run(.cache); await run(.images) }
    }

    // MARK: Nuke

    /// Everything about browsing goes, at once: tabs, history, cookies, caches, unfinished downloads.
    /// Passwords, passkeys, bookmarks, favourites, settings, add-ons and wallpapers stay.
    func nuke() async {
        guard Once.allow("nuke", every: 3) else { return }
        let look = Appearance.shared
        if look.nukeConfirm {
            let stay = L("Stays: passwords, passkeys, bookmarks, favourites, settings, add-ons", "Bleibt: Passwörter, Passkeys, Lesezeichen, Favoriten, Einstellungen, Add-ons")
                + (look.nukeKeepLogins ? L(", logins of saved sites", ", Logins gespeicherter Seiten") : "") + (look.nukeFiles ? "." : L(", downloaded files.", ", geladene Dateien."))
            guard await Dialogs.confirm("Nuke", L("Deletes all tabs, history, cookies and caches.\n\n", "Löscht alle Tabs, den Verlauf, Cookies und Caches.\n\n") + stay, ok: L("Delete everything", "Alles löschen"), danger: true) else { return }
        }
        working = true
        defer { working = false }
        if look.haptics { UIImpactFeedbackGenerator(style: .heavy).impactOccurred() }
        Browser.shared.wipe()
        Places.shared.clearHistory()
        Downloads.shared.wipe()
        Favicons.shared.clear()
        DarkMode.forgetLearned()
        let store = WKWebsiteDataStore.default(), types = WKWebsiteDataStore.allWebsiteDataTypes()
        if look.nukeKeepLogins {
            let stay = Vault.shared.hosts + (Places.shared.favs + Places.shared.books).map(\.host)
            let all = await store.dataRecords(ofTypes: types)
            await store.removeData(ofTypes: types, for: all.filter { r in !stay.contains { Vault.same($0, r.displayName) } })
        } else { await store.removeData(ofTypes: types, modifiedSince: .distantPast) }
        for k in [Kind.cache, .images, .temp, .parts] { await run(k) }
        UserDefaults.standard.removeObject(forKey: "web.log")
        if look.nukeFiles {
            for t in Torrents.shared.list { Torrents.shared.remove(t, files: true) }
            FileStore.shared.delete(FileStore.list(FileStore.root).map(\.url))
        }
        if look.haptics { UINotificationFeedbackGenerator().notificationOccurred(.success) }
        Toast.show(L("Everything gone 🔥", "Alles weg 🔥"), icon: "flame.fill")
    }
}
