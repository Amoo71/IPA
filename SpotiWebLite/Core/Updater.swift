import Foundation
import Observation
import UIKit
import WebKit
import ObjectiveC

// MARK: - In-app updates
// The app downloads the new build itself, unpacks it and swaps its own bundle on disk.
// LiveContainer's per-app info (incl. this app's data folder) is carried over, so the login stays.
// The only thing left is a restart: LiveContainer then patches/signs the new build and opens it.

@MainActor
@Observable
final class Updater {
    static let shared = Updater()

    enum Phase: Equatable { case idle, downloading(Double), installing, ready, failed(String) }

    let current = Int(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "0") ?? 0
    private(set) var latest: Int?
    private(set) var latestURL: URL?
    private(set) var checking = false
    private(set) var phase: Phase = .idle
    private(set) var lastCheck: Date? = UserDefaults.standard.object(forKey: "upd.last") as? Date
    /// Build already written to disk, waiting for a restart.
    private(set) var pendingBuild: Int?
    var error: String?

    private init() {
        let p = UserDefaults.standard.integer(forKey: "upd.pending")
        if p > current { pendingBuild = p; phase = .ready } else { UserDefaults.standard.removeObject(forKey: "upd.pending") }
        InPlaceUpdate.cleanup()
    }

    var available: Bool { (latest ?? 0) > max(current, pendingBuild ?? 0) }
    var needsRestart: Bool { (pendingBuild ?? 0) > current }
    var busy: Bool {
        switch phase { case .downloading, .installing: return true; default: return false }
    }
    /// Can this copy replace itself (running in LiveContainer)?
    var inPlace: Bool { InPlaceUpdate.possible }

    /// Where new builds are listed; set at build time (see project.yml). Builds without a feed never ask.
    private static let feed: URL? = (Bundle.main.infoDictionary?["SWLFeed"] as? String)
        .flatMap { Data(base64Encoded: $0) }.flatMap { String(data: $0, encoding: .utf8) }
        .flatMap { $0.hasPrefix("https://") ? URL(string: $0) : nil }
    private static let channel = Bundle.main.infoDictionary?["SWLChannel"] as? String ?? "release-"
    /// This build has an update feed.
    static var supported: Bool { feed != nil }

    /// `force == false`: at most every 6 hours.
    func check(force: Bool = false) async {
        if !force, let lastCheck, Date().timeIntervalSince(lastCheck) < 6 * 3600 { return }
        guard !checking, let feed = Self.feed, Once.allow("upd.check", every: 5) else { return }
        checking = true
        error = nil
        defer { checking = false }
        do {
            var req = URLRequest(url: feed, timeoutInterval: 20)
            req.setValue("application/json", forHTTPHeaderField: "Accept")
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard (resp as? HTTPURLResponse)?.statusCode == 200,
                  let releases = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] else {
                throw URLError(.badServerResponse)
            }
            var best: (Int, URL)?
            for r in releases {
                guard let tag = r["tag_name"] as? String, tag.hasPrefix(Self.channel), let n = Int(tag.dropFirst(Self.channel.count)) else { continue }
                let links = (r["assets"] as? [[String: Any]] ?? []).compactMap { $0["browser_download_url"] as? String }
                guard let s = links.first(where: { $0.hasSuffix(".ipa") }), let u = URL(string: s) else { continue }
                if n > (best?.0 ?? 0) { best = (n, u) }
            }
            latest = best?.0
            latestURL = best?.1
            lastCheck = Date()
            UserDefaults.standard.set(lastCheck, forKey: "upd.last")
        } catch {
            self.error = L("Couldn't check for updates.", "Update-Prüfung fehlgeschlagen.")
        }
    }

    /// Check, and when allowed download + install right away (only a restart is asked for afterwards).
    func checkAndPrepare(autoInstall: Bool) async {
        await check()
        if autoInstall, available, inPlace, !busy { await install(quiet: true) }
    }

    /// Downloads and installs in place. Outside LiveContainer the downloaded IPA goes to the share sheet,
    /// from where the user's sideload app installs it.
    /// `quiet`: started by itself – a broken connection just means "later", no error banner.
    func install(quiet: Bool = false) async {
        guard let build = latest, let url = latestURL, !busy else { return }
        phase = .downloading(0)
        do {
            let ipa = try await download(url)
            guard inPlace else {
                let file = FileManager.default.temporaryDirectory.appendingPathComponent("SpotiWebLite-\(build).ipa")
                try await Task.detached { try ipa.write(to: file, options: .atomic) }.value
                phase = .idle
                Self.share(file)
                return
            }
            phase = .installing
            try await Task.detached(priority: .userInitiated) { try InPlaceUpdate.install(ipa: ipa, build: build) }.value
            await SessionBackup.save()
            pendingBuild = build
            UserDefaults.standard.set(build, forKey: "upd.pending")
            phase = .ready
        } catch let e as URLError where quiet {
            _ = e
            phase = .idle
        } catch {
            phase = .failed((error as? InPlaceUpdate.Failure)?.text ?? error.localizedDescription)
        }
    }

    private static func share(_ file: URL) {
        let windows = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }
        guard var top = windows.first?.rootViewController else { return }
        while let next = top.presentedViewController, !next.isBeingDismissed { top = next }
        let sheet = UIActivityViewController(activityItems: [file], applicationActivities: nil)
        sheet.popoverPresentationController?.sourceView = top.view
        sheet.popoverPresentationController?.sourceRect = CGRect(x: top.view.bounds.midX, y: top.view.bounds.maxY - 60, width: 1, height: 1)
        sheet.completionWithItemsHandler = { _, _, _, _ in try? FileManager.default.removeItem(at: file) }
        top.present(sheet, animated: true)
    }

    /// Restart LiveContainer: it opens SpotiWebLite again through its normal launch,
    /// which patches and signs the new build first.
    func restart() async {
        await SessionBackup.save()
        if LiveContainer.setPageForNextLaunch("spotiweblite://updated"), LiveContainer.restartIntoUI() { return }
        phase = .failed(L("Close LiveContainer completely and open SpotiWebLite again.",
                          "Schließe LiveContainer komplett und öffne SpotiWebLite wieder."))
    }

    /// Reads the download off the main thread (byte by byte on the main actor froze the UI),
    /// progress is reported every 256 KB.
    private func download(_ url: URL) async throws -> Data {
        let report: @Sendable (Double) -> Void = { p in Task { @MainActor in Updater.shared.phase = .downloading(p) } }
        let data = try await Task.detached(priority: .userInitiated) { () -> Data in
            let (bytes, resp) = try await URLSession.shared.bytes(from: url)
            guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
            let total = max(resp.expectedContentLength, 1)
            var data = Data()
            data.reserveCapacity(Int(max(resp.expectedContentLength, 0)))
            var chunk = [UInt8]()
            chunk.reserveCapacity(256 * 1024)
            for try await b in bytes {
                chunk.append(b)
                if chunk.count == 256 * 1024 {
                    data.append(contentsOf: chunk)
                    chunk.removeAll(keepingCapacity: true)
                    report(min(0.99, Double(data.count) / Double(total)))
                }
            }
            data.append(contentsOf: chunk)
            return data
        }.value
        phase = .downloading(1)
        return data
    }
}

/// Replacing the app bundle inside LiveContainer.
enum InPlaceUpdate {
    struct Failure: Error { let text: String }

    /// Own copy of the bundle id: containers may rewrite CFBundleIdentifier.
    private static let appID = Bundle.main.infoDictionary?["SWLAppID"] as? String ?? ""
    static var bundleURL: URL { Bundle.main.bundleURL }
    /// LiveContainer's per-app settings (data folder, options) live in the bundle.
    private static var lcInfoURL: URL { bundleURL.appendingPathComponent("LCAppInfo.plist") }
    private static var parent: URL { bundleURL.deletingLastPathComponent() }
    private static var staging: URL { parent.appendingPathComponent(".spotiweblite-update", isDirectory: true) }
    private static var backup: URL { parent.appendingPathComponent(".spotiweblite-old", isDirectory: true) }

    static var possible: Bool {
        let fm = FileManager.default
        return fm.fileExists(atPath: lcInfoURL.path) && fm.isWritableFile(atPath: parent.path)
    }

    /// Leftovers of the last update (the old bundle can only go once nothing runs from it).
    static func cleanup() {
        let fm = FileManager.default
        for u in [staging, backup] where fm.fileExists(atPath: u.path) { try? fm.removeItem(at: u) }
    }

    static func install(ipa: Data, build: Int) throws {
        let fm = FileManager.default
        guard let zip = try? ZipArchive(ipa) else { throw Failure(text: L("The download is damaged.", "Der Download ist beschädigt.")) }
        guard let infoPath = zip.paths.first(where: { p in
                  let parts = p.split(separator: "/", omittingEmptySubsequences: false)
                  return parts.count == 3 && parts[0] == "Payload" && parts[1].hasSuffix(".app") && parts[2] == "Info.plist"
              }),
              let infoData = zip.file(infoPath),
              let info = try? PropertyListSerialization.propertyList(from: infoData, format: nil) as? [String: Any],
              !appID.isEmpty, info["SWLAppID"] as? String == appID,
              let exe = info["CFBundleExecutable"] as? String else {
            throw Failure(text: L("That's not a SpotiWebLite build.", "Das ist kein SpotiWebLite-Build."))
        }
        if let v = info["CFBundleVersion"] as? String, Int(v) != build {
            throw Failure(text: L("Unexpected build number.", "Unerwartete Build-Nummer."))
        }
        guard let lcInfo = NSDictionary(contentsOf: lcInfoURL) as? [String: Any] else {
            throw Failure(text: L("LiveContainer info not found.", "LiveContainer-Info nicht gefunden."))
        }
        let root = String(infoPath.dropLast("Info.plist".count))

        cleanup()
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        let newApp = staging.appendingPathComponent(bundleURL.lastPathComponent, isDirectory: true)
        try fm.createDirectory(at: newApp, withIntermediateDirectories: true)
        do {
            for path in zip.paths where path.hasPrefix(root) && path.count > root.count {
                let rel = String(path.dropFirst(root.count))
                guard !rel.hasPrefix("/"), !rel.split(separator: "/").contains("..") else { continue }
                let dest = newApp.appendingPathComponent(rel)
                if path.hasSuffix("/") {
                    try fm.createDirectory(at: dest, withIntermediateDirectories: true)
                    continue
                }
                guard let d = zip.file(path) else { throw Failure(text: L("The download is damaged.", "Der Download ist beschädigt.")) }
                try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
                try d.write(to: dest)
                var mode = (zip.mode(path) ?? 0o644) & 0o777
                if rel == exe { mode |= 0o755 }
                if mode != 0 { try fm.setAttributes([.posixPermissions: mode], ofItemAtPath: dest.path) }
            }
            guard fm.fileExists(atPath: newApp.appendingPathComponent(exe).path) else {
                throw Failure(text: L("The download is damaged.", "Der Download ist beschädigt."))
            }
            // Same data folder and settings; without a patch revision LiveContainer patches
            // and signs the new executable on the next launch.
            var carried = lcInfo
            carried.removeValue(forKey: "LCPatchRevision")
            let plist = try PropertyListSerialization.data(fromPropertyList: carried, format: .binary, options: 0)
            try plist.write(to: newApp.appendingPathComponent("LCAppInfo.plist"))

            // Swap. This process keeps running from the old files until the restart.
            try fm.moveItem(at: bundleURL, to: backup)
            do {
                try fm.moveItem(at: newApp, to: bundleURL)
            } catch {
                try? fm.moveItem(at: backup, to: bundleURL)
                throw error
            }
            try? fm.removeItem(at: staging)
        } catch {
            try? fm.removeItem(at: staging)
            throw error
        }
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
            Playback.command("pause")              // Spotify or an own file, whichever plays
            self?.endDate = nil
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
        endDate = nil
    }
}
