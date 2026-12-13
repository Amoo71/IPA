import Foundation
import UIKit
import QuartzCore
import SwiftUI
import Observation
import ObjectiveC

// MARK: - Models

/// A public wallpaper catalog (Nugget-style JSON array or Placard-style `{items: [...]}`).
struct WallpaperRepo: Codable, Identifiable, Hashable {
    var name: String
    var url: String
    var id: String { url }
}

struct WallpaperItem: Identifiable, Hashable {
    let id: String
    let name: String
    let author: String?
    let package: URL
    let thumb: URL?
}

/// A downloaded wallpaper: one or more Core Animation (.ca) packages from a .tendies file.
struct InstalledWallpaper: Codable, Identifiable, Hashable {
    let id: String
    var name: String
    var source: String?
    var thumb: String?
    var layers: [String]          // relative paths of the .ca bundles, back to front
}

enum WallpaperError: LocalizedError {
    case noPackages
    var errorDescription: String? {
        L("No Core Animation wallpaper found in this file.", "In dieser Datei ist kein Core-Animation-Wallpaper.")
    }
}

// MARK: - Store

@MainActor
@Observable
final class WallpaperStore {
    static let shared = WallpaperStore()

    /// Public catalogs. Formats: Nugget list, Placard/Wallive `items`, CAPlayground `wallpapers` + `base_url`,
    /// Camlo `packs`, 3105 `packages` – and plain GitHub repos (all .tendies files in them).
    static let defaultRepos = [
        WallpaperRepo(name: "Apple (official)", url: "https://raw.githubusercontent.com/SerStars/Nugget-Wallpapers/main/wallpapers-apple.json"),
        WallpaperRepo(name: "Nugget / Cowabunga", url: "https://raw.githubusercontent.com/SerStars/Nugget-Wallpapers/main/wallpapers-custom.json"),
        WallpaperRepo(name: "CAPlayground", url: "https://raw.githubusercontent.com/CAPlayground/wallpapers/main/wallpapers.json"),
        WallpaperRepo(name: "Placard (kun)", url: "https://raw.githubusercontent.com/kun-5201/wallpapers/main/catalog.json"),
        WallpaperRepo(name: "Camlo · Unlock morphs", url: "https://raw.githubusercontent.com/Kianuni/Camlo/main/wallpapers/catalog.json"),
        WallpaperRepo(name: "Unlock collection", url: "https://github.com/xxzhil/unlock-tendies"),
        WallpaperRepo(name: "LSNguyen (3105)", url: "https://raw.githubusercontent.com/nguyenls3005-cell/LSNguyen-repo/main/repo.json"),
        WallpaperRepo(name: "Wallive", url: "https://raw.githubusercontent.com/zylovehh/wallive-catalog/main/catalog.json"),
        WallpaperRepo(name: "iPhone Duo (Apple)", url: "https://github.com/jhao941/iPhone-Duo.tendies"),
    ]

    private(set) var repos: [WallpaperRepo] = []
    private(set) var installed: [InstalledWallpaper] = []
    private(set) var busy: String?          // id of the item being downloaded
    @ObservationIgnored private var catalogs: [String: [WallpaperItem]] = [:]

    private let dir: URL = {
        let d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("wallpapers")
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()
    private var indexFile: URL { dir.appendingPathComponent("installed.json") }

    private init() {
        if let d = try? Data(contentsOf: indexFile), let list = try? JSONDecoder().decode([InstalledWallpaper].self, from: d) {
            installed = list
        }
        let saved = (UserDefaults.standard.data(forKey: "wp.repos")).flatMap { try? JSONDecoder().decode([WallpaperRepo].self, from: $0) }
        repos = saved ?? Self.defaultRepos
        // new built-in repos also reach existing installs – except ones the user removed
        let removed = Set(UserDefaults.standard.stringArray(forKey: "wp.removedDefaults") ?? [])
        let missing = Self.defaultRepos.filter { d in !repos.contains { $0.url == d.url } && !removed.contains(d.url) }
        if !missing.isEmpty {
            repos.append(contentsOf: missing)
            saveRepos()
        }
    }

    func folder(_ w: InstalledWallpaper) -> URL { dir.appendingPathComponent(w.id, isDirectory: true) }
    func wallpaper(_ id: String?) -> InstalledWallpaper? { installed.first { $0.id == id } }

    // MARK: Repos

    /// After importing settings.
    func reloadRepos() {
        if let d = UserDefaults.standard.data(forKey: "wp.repos"), let list = try? JSONDecoder().decode([WallpaperRepo].self, from: d) {
            repos = list
            catalogs = [:]
        }
    }

    func addRepo(name: String, url: String) {
        var u = url.trimmingCharacters(in: .whitespacesAndNewlines)
        if u.hasSuffix("/") { u.removeLast() }
        if u.hasSuffix(".git") { u.removeLast(4) }
        guard URL(string: u)?.scheme?.hasPrefix("http") == true, !repos.contains(where: { $0.url == u }) else { return }
        repos.append(WallpaperRepo(name: name.isEmpty ? (URL(string: u)?.host ?? "Repo") : name, url: u))
        saveRepos()
    }

    func removeRepo(_ r: WallpaperRepo) {
        repos.removeAll { $0.url == r.url }
        if Self.defaultRepos.contains(where: { $0.url == r.url }) {
            var removed = UserDefaults.standard.stringArray(forKey: "wp.removedDefaults") ?? []
            if !removed.contains(r.url) { removed.append(r.url) }
            UserDefaults.standard.set(removed, forKey: "wp.removedDefaults")
        }
        catalogs[r.url] = nil
        saveRepos()
    }

    private func saveRepos() {
        if let d = try? JSONEncoder().encode(repos) { UserDefaults.standard.set(d, forKey: "wp.repos") }
    }

    func catalog(_ repo: WallpaperRepo, reload: Bool = false) async throws -> [WallpaperItem] {
        if !reload, let c = catalogs[repo.url] { return c }
        guard let url = URL(string: repo.url) else { return [] }
        // a plain GitHub repo without catalog: list its .tendies files
        if let gh = Self.githubRepo(url) {
            var req = URLRequest(url: URL(string: "https://api.github.com/repos/\(gh)/git/trees/HEAD?recursive=1")!)
            req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            req.cachePolicy = reload ? .reloadIgnoringLocalCacheData : .useProtocolCachePolicy
            let (data, _) = try await URLSession.shared.data(for: req)
            let items = Self.parseGitHubTree(data, repo: gh)
            catalogs[repo.url] = items
            return items
        }
        var req = URLRequest(url: url)
        req.cachePolicy = reload ? .reloadIgnoringLocalCacheData : .useProtocolCachePolicy
        let (data, _) = try await URLSession.shared.data(for: req)
        let items = Self.parseCatalog(data, base: url)
        catalogs[repo.url] = items
        return items
    }

    /// "https://github.com/owner/repo" → "owner/repo".
    nonisolated static func githubRepo(_ url: URL) -> String? {
        guard url.host?.lowercased() == "github.com" || url.host?.lowercased() == "www.github.com" else { return nil }
        let parts = url.path.split(separator: "/").map(String.init)
        guard parts.count >= 2 else { return nil }
        return parts[0] + "/" + parts[1]
    }

    /// All .tendies of a GitHub repo; a preview is an image whose name matches.
    nonisolated static func parseGitHubTree(_ data: Data, repo: String) -> [WallpaperItem] {
        guard let d = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tree = d["tree"] as? [[String: Any]] else { return [] }
        let paths = tree.filter { $0["type"] as? String == "blob" }.compactMap { $0["path"] as? String }
        let images = paths.filter { ["png", "jpg", "jpeg", "gif", "webp"].contains(($0 as NSString).pathExtension.lowercased()) }
        let packages = paths.filter { $0.lowercased().hasSuffix(".tendies") }
        func key(_ s: String) -> String { ((s as NSString).lastPathComponent as NSString).deletingPathExtension.lowercased().filter { $0.isLetter || $0.isNumber } }
        func raw(_ p: String) -> URL? {
            let enc = p.split(separator: "/").map { String($0).addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? String($0) }.joined(separator: "/")
            return URL(string: "https://raw.githubusercontent.com/\(repo)/HEAD/\(enc)")
        }
        return packages.compactMap { p in
            guard let pkg = raw(p) else { return nil }
            let k = key(p)
            let img = images.first { let i = key($0); return !i.isEmpty && (k.contains(i) || i.contains(k)) }
                ?? (packages.count == 1 ? images.first : nil)
            let name = ((p as NSString).lastPathComponent as NSString).deletingPathExtension.replacingOccurrences(of: "-", with: " ")
            return WallpaperItem(id: p, name: name, author: repo.split(separator: "/").first.map(String.init),
                                 package: pkg, thumb: img.flatMap(raw))
        }
    }

    /// Understands the common catalogs: Nugget (`[{name, url, preview}]`), Placard/Wallive (`{items: […]}`),
    /// CAPlayground (`{base_url, wallpapers: [{file, preview}]}`), Camlo (`{repo, packs: [{packagePath, thumbPath}]}`)
    /// and 3105 sources (`{packages: [{download, icon, screenshots}]}`).
    nonisolated static func parseCatalog(_ data: Data, base: URL) -> [WallpaperItem] {
        guard let obj = try? JSONSerialization.jsonObject(with: data) else { return [] }
        var arr: [[String: Any]] = []
        var root = base
        if let a = obj as? [[String: Any]] { arr = a }
        else if let d = obj as? [String: Any] {
            arr = (d["items"] ?? d["wallpapers"] ?? d["packs"] ?? d["packages"] ?? d["data"] ?? d["list"]) as? [[String: Any]] ?? []
            if let b = d["base_url"] as? String, let u = URL(string: b.hasSuffix("/") ? b : b + "/") {
                root = u
            } else if let r = d["repo"] as? String, r.split(separator: "/").count == 2,
                      let u = URL(string: "https://raw.githubusercontent.com/\(r)/HEAD/") {
                root = u
            }
        }
        let folder = base.deletingLastPathComponent().lastPathComponent
        func link(_ s: String?) -> URL? {
            guard let s, !s.isEmpty else { return nil }
            if s.hasPrefix("http://") || s.hasPrefix("https://") { return URL(string: s) ?? s.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed).flatMap(URL.init(string:)) }
            // "wallpapers/x.tendies" listed inside "…/wallpapers/catalog.json" means the repo root
            var b = root
            if root == base, !folder.isEmpty, s.hasPrefix(folder + "/") { b = base.deletingLastPathComponent().deletingLastPathComponent() }
            if let u = URL(string: s, relativeTo: b)?.absoluteURL { return u }
            return s.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed).flatMap { URL(string: $0, relativeTo: b)?.absoluteURL }
        }
        var out: [WallpaperItem] = []
        for (i, o) in arr.enumerated() {
            if let dev = o["device"] as? String, dev.lowercased() == "ipad" { continue }
            if let kind = o["kind"] as? String, ["app", "tweak", "theme", "font"].contains(kind.lowercased()) { continue }
            let pkg = link((o["package"] ?? o["packagePath"] ?? o["url"] ?? o["download"] ?? o["file"]) as? String)
            guard let pkg, ["tendies", "zip"].contains(pkg.pathExtension.lowercased()) else { continue }
            let name = (o["name"] ?? o["title"] ?? o["titleEn"]) as? String ?? pkg.deletingPathExtension().lastPathComponent
            var thumbStr = (o["thumbnail"] ?? o["thumb"] ?? o["thumbPath"] ?? o["image"] ?? o["icon"]) as? String
            if thumbStr == nil, let shots = o["screenshots"] as? [String] { thumbStr = shots.first }
            if thumbStr == nil, let p = (o["preview"] ?? o["previewPath"]) as? String,
               !["mp4", "mov", "webm"].contains((p as NSString).pathExtension.lowercased()) { thumbStr = p }
            let author: String?
            if let a = (o["authors"] ?? o["author"] ?? o["creator"]) as? String { author = a }
            else if let a = o["authors"] as? [String] { author = a.joined(separator: ", ") }
            else { author = nil }
            let idValue = o["id"].map { "\($0)" } ?? "\(i)"
            out.append(WallpaperItem(id: idValue + "|" + pkg.lastPathComponent, name: name, author: author, package: pkg, thumb: link(thumbStr)))
        }
        return out
    }

    // MARK: Install / remove

    @discardableResult
    func install(_ item: WallpaperItem) async throws -> InstalledWallpaper {
        if let w = installed.first(where: { $0.source == item.package.absoluteString }) { return w }
        busy = item.id
        defer { busy = nil }
        let (data, _) = try await URLSession.shared.data(from: item.package)
        return try add(data, name: item.name, source: item.package.absoluteString, thumb: item.thumb?.absoluteString)
    }

    @discardableResult
    func add(_ data: Data, name: String, source: String?, thumb: String?) throws -> InstalledWallpaper {
        let id = UUID().uuidString.lowercased()
        let target = dir.appendingPathComponent(id, isDirectory: true)
        let layers: [String]
        do {
            layers = try Self.extract(data, to: target)
        } catch {
            try? FileManager.default.removeItem(at: target)
            throw error
        }
        let w = InstalledWallpaper(id: id, name: name, source: source, thumb: thumb, layers: layers)
        installed.insert(w, at: 0)
        save()
        return w
    }

    func remove(_ w: InstalledWallpaper) {
        try? FileManager.default.removeItem(at: folder(w))
        installed.removeAll { $0.id == w.id }
        if Appearance.shared.wallpaperID == w.id {
            Appearance.shared.wallpaperID = nil
            Appearance.shared.backgroundSource = .animated
        }
        save()
    }

    /// Makes a wallpaper the app background (needs the see-through Glass look).
    func use(_ w: InstalledWallpaper) {
        let look = Appearance.shared
        look.wallpaperID = w.id
        look.backgroundSource = .wallpaper
        if look.webTheme != .glass { look.webTheme = .glass }
    }

    private func save() {
        if let d = try? JSONEncoder().encode(installed) { try? d.write(to: indexFile, options: .atomic) }
    }

    /// Small picture of the wallpaper's lock state (for the auto theme colours).
    func snapshot(_ w: InstalledWallpaper, size: CGSize = CGSize(width: 36, height: 78)) -> UIImage? {
        let folder = folder(w)
        let scenes = w.layers.compactMap { CAMLScene(bundle: folder.appendingPathComponent($0)) }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        if !scenes.isEmpty {
            return UIGraphicsImageRenderer(size: size, format: format).image { ctx in
                UIColor.black.setFill()
                ctx.fill(CGRect(origin: .zero, size: size))
                for scene in scenes {
                    scene.show(unlocked: false, animated: false)
                    let b = scene.root.bounds.size
                    guard b.width > 0, b.height > 0 else { continue }
                    let k = max(size.width / b.width, size.height / b.height)
                    let cg = ctx.cgContext
                    cg.saveGState()
                    cg.translateBy(x: (size.width - b.width * k) / 2, y: (size.height - b.height * k) / 2)
                    cg.scaleBy(x: k, y: k)
                    scene.root.render(in: cg)
                    cg.restoreGState()
                }
            }
        }
        guard let img = WallpaperUIView.largestImage(in: folder) else { return nil }
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in img.draw(in: CGRect(origin: .zero, size: size)) }
    }

    /// Writes only the .ca bundles of a .tendies/.zip and returns them back-to-front.
    nonisolated static func extract(_ data: Data, to target: URL) throws -> [String] {
        let zip = try ZipArchive(data)
        let files = zip.paths.filter { p in
            !p.hasSuffix("/") && !p.hasPrefix("__MACOSX/") && !p.contains("/._") && !p.hasSuffix(".DS_Store")
                && !p.split(separator: "/").contains("..") && !p.hasPrefix("/")
        }
        var roots = Set<String>()
        for p in files {
            if let r = p.range(of: ".ca/", options: .caseInsensitive) { roots.insert(String(p[..<r.lowerBound]) + ".ca") }
        }
        guard !roots.isEmpty else { throw WallpaperError.noPackages }
        let fm = FileManager.default
        for p in files where roots.contains(where: { p.hasPrefix($0 + "/") }) {
            guard let d = zip.file(p) else { continue }
            let url = target.appendingPathComponent(p)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try d.write(to: url)
        }
        func rank(_ r: String) -> Int {
            let n = r.lowercased()
            if n.contains("background") || n.contains("/bg") { return 0 }
            if n.contains("foreground") || n.contains("/fg") { return 2 }
            if n.contains("floating") { return 3 }
            return 1
        }
        return roots.sorted { rank($0) == rank($1) ? $0 < $1 : rank($0) < rank($1) }
    }
}

// MARK: - Core Animation package rendering (the same engine the Lock Screen uses)

/// Loads `.ca` bundles via QuartzCore's package loader and switches their Lock/Unlock states.
@MainActor
final class CAMLScene {
    let root: CALayer
    private let controller: AnyObject?
    let lockState: String?
    let unlockState: String?

    init?(bundle: URL) {
        guard let layer = Self.loadPackage(bundle) else { return nil }
        root = layer
        controller = Self.makeStateController(layer)
        // Some layers have "Locked Light"/"Locked Dark" variants – the app is dark, so prefer those.
        let all = Self.stateNames(layer)
        let dark = all.filter { $0.lowercased().contains("dark") }
        let names = dark.isEmpty ? all : dark
        lockState = names.first { $0.lowercased().hasPrefix("lock") } ?? names.first { !$0.lowercased().hasPrefix("sleep") && !$0.lowercased().hasPrefix("unlock") }
        unlockState = names.first { $0.lowercased().hasPrefix("unlock") || $0.lowercased().contains("home") }
    }

    func show(unlocked: Bool, animated: Bool) {
        guard let name = unlocked ? (unlockState ?? lockState) : lockState,
              let controller, let state = Self.state(named: name, in: root) else { return }
        let sel = NSSelectorFromString("setState:ofLayer:transitionSpeed:")
        guard let cls = object_getClass(controller), let m = class_getInstanceMethod(cls, sel) else { return }
        typealias Fn = @convention(c) (AnyObject, Selector, AnyObject, CALayer, Float) -> Void
        unsafeBitCast(method_getImplementation(m), to: Fn.self)(controller, sel, state, root, animated ? 1 : 1000)
    }

    func setPaused(_ paused: Bool) {
        if paused, root.speed != 0 {
            let t = root.convertTime(CACurrentMediaTime(), from: nil)
            root.speed = 0
            root.timeOffset = t
        } else if !paused, root.speed == 0 {
            let p = root.timeOffset
            root.speed = 1
            root.timeOffset = 0
            root.beginTime = 0
            root.beginTime = root.convertTime(CACurrentMediaTime(), from: nil) - p
        }
    }

    private static func loadPackage(_ url: URL) -> CALayer? {
        guard let cls: AnyClass = NSClassFromString("CAPackage") else { return nil }
        let sel = NSSelectorFromString("packageWithContentsOfURL:type:options:error:")
        guard let m = class_getClassMethod(cls, sel) else { return nil }
        typealias Fn = @convention(c) (AnyClass, Selector, NSURL, NSString, NSDictionary?, AutoreleasingUnsafeMutablePointer<NSError?>?) -> AnyObject?
        let fn = unsafeBitCast(method_getImplementation(m), to: Fn.self)
        for type in ["com.apple.coreanimation-bundle", "com.apple.coreanimation-xml"] {
            let target = type.hasSuffix("xml") ? url.appendingPathComponent("main.caml") : url
            if let pkg = fn(cls, sel, target as NSURL, type as NSString, nil, nil) as? NSObject,
               let layer = pkg.value(forKey: "rootLayer") as? CALayer {
                return layer
            }
        }
        return nil
    }

    private static func makeStateController(_ layer: CALayer) -> AnyObject? {
        guard let cls: AnyClass = NSClassFromString("CAStateController") else { return nil }
        let allocSel = NSSelectorFromString("alloc"), initSel = NSSelectorFromString("initWithLayer:")
        guard let am = class_getClassMethod(cls, allocSel), let im = class_getInstanceMethod(cls, initSel) else { return nil }
        typealias Alloc = @convention(c) (AnyClass, Selector) -> Unmanaged<AnyObject>
        typealias Init = @convention(c) (Unmanaged<AnyObject>, Selector, CALayer) -> Unmanaged<AnyObject>?
        let raw = unsafeBitCast(method_getImplementation(am), to: Alloc.self)(cls, allocSel)
        return unsafeBitCast(method_getImplementation(im), to: Init.self)(raw, initSel, layer)?.takeRetainedValue()
    }

    private static func stateNames(_ layer: CALayer) -> [String] {
        (layer.value(forKey: "states") as? [NSObject])?.compactMap { $0.value(forKey: "name") as? String } ?? []
    }

    private static func state(named: String, in layer: CALayer) -> AnyObject? {
        (layer.value(forKey: "states") as? [NSObject])?.first { ($0.value(forKey: "name") as? String) == named }
    }
}

/// Hosts the wallpaper's layers, scaled to fill the screen; falls back to its largest picture.
final class WallpaperUIView: UIView {
    private var scenes: [CAMLScene] = []
    private var fallback: UIImageView?
    private(set) var loadedID: String?
    private var unlocked = false
    private var paused = false

    @MainActor
    func load(_ w: InstalledWallpaper, folder: URL) {
        guard loadedID != w.id else { return }
        loadedID = w.id
        scenes.forEach { $0.root.removeFromSuperlayer() }
        scenes = []
        fallback?.removeFromSuperview()
        fallback = nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for rel in w.layers {
            if let s = CAMLScene(bundle: folder.appendingPathComponent(rel)) {
                layer.addSublayer(s.root)
                s.show(unlocked: unlocked, animated: false)
                scenes.append(s)
            }
        }
        CATransaction.commit()
        if scenes.isEmpty, let img = Self.largestImage(in: folder) {
            let iv = UIImageView(image: img)
            iv.contentMode = .scaleAspectFill
            iv.clipsToBounds = true
            iv.frame = bounds
            iv.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            addSubview(iv)
            fallback = iv
        }
        setNeedsLayout()
    }

    @MainActor
    func set(unlocked u: Bool, paused p: Bool) {
        if u != unlocked {
            unlocked = u
            scenes.forEach { $0.show(unlocked: u, animated: true) }
        }
        if p != paused {
            paused = p
            scenes.forEach { $0.setPaused(p) }
        }
    }

    /// Union of the layers that show images (in root coordinates); falls back to everything drawn.
    static func drawnRect(_ root: CALayer) -> CGRect {
        var images = CGRect.null, drawn = CGRect.null
        func visit(_ l: CALayer, _ depth: Int) {
            guard depth < 6 else { return }
            for sub in l.sublayers ?? [] where !sub.isHidden && sub.opacity > 0.01 {
                let f = sub.convert(sub.bounds, to: root)
                if f.width > 4, f.height > 4 {
                    if sub.contents != nil { images = images.union(f) }
                    else if sub.backgroundColor != nil || sub is CAShapeLayer || sub is CAGradientLayer { drawn = drawn.union(f) }
                }
                visit(sub, depth + 1)
            }
        }
        visit(root, 0)
        let r = images.isNull ? drawn : images
        // ignore far-away helper layers: stay within a generous area around the frame
        return r.isNull ? r : r.intersection(root.bounds.insetBy(dx: -root.bounds.width, dy: -root.bounds.height))
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        // Fill the screen with what the wallpaper actually draws (its images), not with its frame:
        // some wallpapers have a frame bigger than the picture or the picture off-centre → black bars.
        let content = scenes.first.map { Self.drawnRect($0.root) } ?? .null
        for s in scenes {
            let rb = s.root.bounds
            guard rb.width > 0, rb.height > 0 else { continue }
            let c = content.isNull || content.width < 8 || content.height < 8 ? rb : content
            let scale = max(bounds.width / c.width, bounds.height / c.height) * 1.01    // tiny overscan: no hairline edges
            let dx = c.midX - rb.midX
            var dy = c.midY - rb.midY
            if s.root.isGeometryFlipped { dy = -dy }
            s.root.anchorPoint = CGPoint(x: 0.5, y: 0.5)
            s.root.position = CGPoint(x: bounds.midX - dx * scale, y: bounds.midY - dy * scale)
            s.root.setAffineTransform(CGAffineTransform(scaleX: scale, y: scale))
        }
        CATransaction.commit()
    }

    static func largestImage(in folder: URL) -> UIImage? {
        let fm = FileManager.default
        guard let e = fm.enumerator(at: folder, includingPropertiesForKeys: [.fileSizeKey]) else { return nil }
        var best: (URL, Int)?
        for case let u as URL in e where ["png", "jpg", "jpeg", "heic"].contains(u.pathExtension.lowercased()) {
            let size = (try? u.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            if size > (best?.1 ?? 0) { best = (u, size) }
        }
        return best.flatMap { UIImage(contentsOfFile: $0.0.path) }
    }
}

struct WallpaperView: UIViewRepresentable {
    let wallpaper: InstalledWallpaper
    var unlocked: Bool
    var paused: Bool

    func makeUIView(context: Context) -> WallpaperUIView {
        let v = WallpaperUIView()
        v.clipsToBounds = true
        v.isUserInteractionEnabled = false
        v.backgroundColor = .black
        return v
    }

    func updateUIView(_ v: WallpaperUIView, context: Context) {
        v.load(wallpaper, folder: WallpaperStore.shared.folder(wallpaper))
        v.set(unlocked: unlocked, paused: paused)
    }
}
