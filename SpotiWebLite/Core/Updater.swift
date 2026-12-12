import Foundation
import Observation
import UIKit
import WebKit
import ObjectiveC

// MARK: - In-app updates (GitHub releases → LiveContainer "install from URL")

@MainActor
@Observable
final class Updater {
    static let shared = Updater()

    let current = Int(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "0") ?? 0
    private(set) var latest: Int?
    private(set) var latestURL: URL?
    private(set) var latestManifest: URL?
    private(set) var checking = false
    private(set) var lastCheck: Date? = UserDefaults.standard.object(forKey: "upd.last") as? Date
    var error: String?

    var available: Bool { (latest ?? 0) > current }

    private static let api = URL(string: "https://api.github.com/repos/Amoo71/IPA/releases?per_page=30")!

    /// `force == false`: at most every 6 hours (GitHub allows 60 anonymous requests per hour).
    func check(force: Bool = false) async {
        if !force, let lastCheck, Date().timeIntervalSince(lastCheck) < 6 * 3600 { return }
        guard !checking else { return }
        checking = true
        error = nil
        defer { checking = false }
        do {
            var req = URLRequest(url: Self.api)
            req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard (resp as? HTTPURLResponse)?.statusCode == 200,
                  let releases = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] else {
                throw URLError(.badServerResponse)
            }
            var best: (Int, URL, URL?)?
            for r in releases {
                guard let tag = r["tag_name"] as? String, tag.hasPrefix("spotiweblite-b"), let n = Int(tag.dropFirst(14)) else { continue }
                let links = (r["assets"] as? [[String: Any]] ?? []).compactMap { $0["browser_download_url"] as? String }
                guard let s = links.first(where: { $0.hasSuffix(".ipa") }), let u = URL(string: s) else { continue }
                if n > (best?.0 ?? 0) { best = (n, u, links.first { $0.hasSuffix(".plist") }.flatMap(URL.init(string:))) }
            }
            latest = best?.0
            latestURL = best?.1
            latestManifest = best?.2
            lastCheck = Date()
            UserDefaults.standard.set(lastCheck, forKey: "upd.last")
        } catch {
            self.error = L("Couldn't check for updates.", "Update-Prüfung fehlgeschlagen.")
        }
    }

    /// Running inside LiveContainer? Then it can install the update itself on its next start.
    var viaLiveContainer: Bool { LiveContainer.available }

    /// Saves the Spotify login, then lets LiveContainer install the new build.
    /// A running app can't be replaced inside LiveContainer, so we leave LiveContainer an
    /// install link for its next start and restart it straight into its own UI.
    func install() async {
        guard let latestURL else { return }
        await SessionBackup.save()
        if LiveContainer.available {
            let manifest = latestManifest?.absoluteString ?? Self.dataManifest(ipa: latestURL)
            let encoded = manifest.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? manifest
            if LiveContainer.setPageForNextLaunch("itms-services://?action=download-manifest&url=\(encoded)"),
               LiveContainer.restartIntoUI() { return }
        }
        // Not in LiveContainer (or an old one): hand the link over / download in Safari.
        let encoded = latestURL.absoluteString.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? latestURL.absoluteString
        if let lc = URL(string: "livecontainer://install?url=\(encoded)"), !LiveContainer.available,
           await UIApplication.shared.open(lc) { return }
        _ = await UIApplication.shared.open(latestURL)
    }

    /// Manifest inline (older releases without manifest.plist).
    private static func dataManifest(ipa: URL) -> String {
        let plist: [String: Any] = ["items": [["assets": [["kind": "software-package", "url": ipa.absoluteString]],
                                               "metadata": ["bundle-identifier": "com.amoo71.spotiweblite", "kind": "software", "title": "SpotiWebLite"]]]]
        let data = (try? PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)) ?? Data()
        return "data:application/x-plist;base64," + data.base64EncodedString()
    }
}

// MARK: - LiveContainer host (its helper class lives in the same process as the guest app)

enum LiveContainer {
    private static var utils: AnyClass? { NSClassFromString("LCSharedUtils") }

    static var available: Bool {
        guard let cls = utils else { return false }
        return class_getClassMethod(cls, NSSelectorFromString("setWebPageUrlForNextLaunch:")) != nil
            && class_getClassMethod(cls, NSSelectorFromString("launchToGuestAppWithURL:")) != nil
    }

    /// LiveContainer opens this link in its own UI on its next start (an itms-services link installs).
    static func setPageForNextLaunch(_ link: String) -> Bool {
        let sel = NSSelectorFromString("setWebPageUrlForNextLaunch:")
        guard let cls = utils, let m = class_getClassMethod(cls, sel) else { return false }
        typealias Fn = @convention(c) (AnyClass, Selector, NSString) -> Void
        unsafeBitCast(method_getImplementation(m), to: Fn.self)(cls, sel, link as NSString)
        return true
    }

    /// Restarts LiveContainer into its own app list (not back into this app).
    static func restartIntoUI() -> Bool {
        let sel = NSSelectorFromString("launchToGuestAppWithURL:")
        guard let cls = utils, let m = class_getClassMethod(cls, sel),
              let url = URL(string: "livecontainer://livecontainer-launch?bundle-name=ui") else { return false }
        typealias Fn = @convention(c) (AnyClass, Selector, NSURL) -> Bool
        return unsafeBitCast(method_getImplementation(m), to: Fn.self)(cls, sel, url as NSURL)
    }
}

// MARK: - Login handover: Spotify session cookies survive reinstalls/updates

enum SessionBackup {
    private static var file: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent(".spotiweblite-session")
    }

    @MainActor
    static func save() async {
        let cookies = await WKWebsiteDataStore.default().httpCookieStore.allCookies()
            .filter { $0.domain.lowercased().contains("spotify.com") }
        guard cookies.contains(where: { $0.name == "sp_dc" }) else { return }     // only when logged in
        let list: [[String: Any]] = cookies.map { c in
            var o: [String: Any] = ["name": c.name, "value": c.value, "domain": c.domain, "path": c.path,
                                    "secure": c.isSecure, "httpOnly": c.isHTTPOnly]
            if let e = c.expiresDate { o["expires"] = e.timeIntervalSince1970 }
            if let s = c.sameSitePolicy { o["sameSite"] = s.rawValue }
            return o
        }
        guard let data = try? JSONSerialization.data(withJSONObject: list) else { return }
        try? data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        Keychain.set(data.base64EncodedString(), for: "session")
    }

    /// Forget the saved login (after logging out).
    static func clear() {
        try? FileManager.default.removeItem(at: file)
        Keychain.set(nil, for: "session")
    }

    /// Restores the login if the web view has none (e.g. right after an update).
    @MainActor
    static func restoreIfNeeded() async {
        let store = WKWebsiteDataStore.default().httpCookieStore
        let existing = await store.allCookies()
        guard !existing.contains(where: { $0.name == "sp_dc" && $0.domain.contains("spotify.com") }) else { return }
        let data = (try? Data(contentsOf: file)) ?? Keychain.get("session").flatMap { Data(base64Encoded: $0) }
        guard let data, let list = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] else { return }
        for o in list {
            guard let name = o["name"] as? String, let value = o["value"] as? String, let domain = o["domain"] as? String else { continue }
            var p: [HTTPCookiePropertyKey: Any] = [.name: name, .value: value, .domain: domain, .path: o["path"] as? String ?? "/"]
            if let e = o["expires"] as? Double {
                guard e > Date().timeIntervalSince1970 else { continue }
                p[.expires] = Date(timeIntervalSince1970: e)
            }
            if o["secure"] as? Bool == true { p[.secure] = "TRUE" }
            if o["httpOnly"] as? Bool == true { p[HTTPCookiePropertyKey("HttpOnly")] = "TRUE" }
            if let s = o["sameSite"] as? String { p[.sameSitePolicy] = s }
            if let cookie = HTTPCookie(properties: p) { await store.setCookie(cookie) }
        }
    }
}

// MARK: - Sleep timer

@MainActor
@Observable
final class SleepTimer {
    static let shared = SleepTimer()
    private(set) var endDate: Date?
    @ObservationIgnored private var task: Task<Void, Never>?

    func start(minutes: Int) {
        task?.cancel()
        let end = Date().addingTimeInterval(Double(minutes) * 60)
        endDate = end
        task = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(minutes) * 60 * 1_000_000_000)
            guard !Task.isCancelled else { return }
            WebPlayer.shared.command("pause")
            self?.endDate = nil
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
        endDate = nil
    }
}
