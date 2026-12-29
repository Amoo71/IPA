import Foundation
import Observation
import SwiftUI
import UIKit
import WebKit

/// What the page script reports about the video in a page.
struct VideoInfo: Equatable {
    var playing = false
    var time = 0.0
    var duration = 0.0
    var live = false
    var rate = 1.0
    var muted = false
    var loop = false
    var width = 0
    var height = 0
    var title = ""
    var artist = ""
    var art: URL?
    var pip = false
    var canPip = false
    var tracks: [Track] = []
    var at = Date()

    struct Track: Equatable, Identifiable { var id: Int; var label: String; var on: Bool }

    var aspect: CGFloat { width > 0 && height > 0 ? min(2.6, max(0.5, CGFloat(width) / CGFloat(height))) : 16 / 9 }
    /// Moved on from the last report while playing.
    func position(_ now: Date = Date()) -> Double {
        let p = time + (playing ? now.timeIntervalSince(at) * rate : 0)
        return duration > 0 ? min(p, duration) : p
    }
}

@MainActor
@Observable
final class Tab: Identifiable {
    let id: UUID
    let isPrivate: Bool
    private(set) var url: URL?
    private(set) var title = ""
    private(set) var progress = 0.0
    private(set) var loading = false
    private(set) var canBack = false
    private(set) var canForward = false
    private(set) var secure = false
    private(set) var tint: Color?
    var failure: Failure?
    var snapshot: UIImage?
    /// Video in the page (best one of all frames).
    private(set) var video: VideoInfo?
    /// Small version inside the page is showing (scrolled on).
    private(set) var inlineMini = false
    /// "webgl|180": a game or 3D scene fills the page.
    private(set) var game = ""

    struct Failure: Equatable { var text: String; var url: URL?; var certificate = false; var offline = false }

    @ObservationIgnored private(set) var web: WKWebView?
    @ObservationIgnored var lastUsed = Date()
    @ObservationIgnored var saved: Data?                       // page state of a sleeping tab
    @ObservationIgnored var pending: URLRequest?
    @ObservationIgnored var posts: Set<String> = []            // addresses that were opened with a form
    @ObservationIgnored var crashes: [Date] = []
    @ObservationIgnored var parent: UUID?
    @ObservationIgnored private var frames: [String: (VideoInfo, WKFrameInfo)] = [:]
    @ObservationIgnored private var frame: WKFrameInfo?
    /// Where the game's canvas is (many sites put games into a frame).
    @ObservationIgnored private(set) var gameFrame: WKFrameInfo?
    @ObservationIgnored private var watch: [NSKeyValueObservation] = []
    @ObservationIgnored private var lastY: CGFloat = 0
    @ObservationIgnored var ext: AnyObject?                    // this tab for browser extensions
    @ObservationIgnored private var recorded: URL?

    init(id: UUID = UUID(), isPrivate: Bool = false, url: URL? = nil, title: String = "") {
        self.id = id; self.isPrivate = isPrivate; self.url = url; self.title = title
    }

    /// Nothing opened yet → the start page shows.
    var isStart: Bool { url == nil && pending == nil && web == nil }
    var host: String { SiteStore.key(url) ?? "" }
    var name: String { title.isEmpty ? (host.isEmpty ? L("Start page", "Startseite") : host) : title }
    var playing: Bool { video?.playing == true }

    // MARK: Web view

    @discardableResult
    func wake(_ cfg: WKWebViewConfiguration? = nil) -> WKWebView {
        if let web { return web }
        let wv = PageView(frame: CGRect(x: 0, y: 0, width: 390, height: 700), configuration: cfg ?? Browser.shared.configuration(isPrivate))
        wv.navigationDelegate = WebDelegate.shared
        wv.uiDelegate = WebDelegate.shared
        wv.allowsBackForwardNavigationGestures = Appearance.shared.swipeNav
        wv.isFindInteractionEnabled = true
        wv.customUserAgent = SiteStore.shared.mode(url).userAgent
        wv.scrollView.contentInsetAdjustmentBehavior = .never
        if #available(iOS 16.4, *) { wv.isInspectable = true }
        web = wv
        observe(wv)
        dress()
        if let saved { wv.interactionState = saved; self.saved = nil }
        if let p = pending { pending = nil; wv.load(p) }
        else if wv.url == nil, !wv.isLoading, cfg == nil, let url { wv.load(URLRequest(url: url)) }
        return wv
    }

    /// Frees the memory of a tab nobody looks at; it comes back where it was.
    func sleep() {
        guard let wv = web, video?.playing != true, wv.fullscreenState == .notInFullscreen else { return }
        saved = wv.interactionState as? Data
        drop()
    }

    func drop() {
        watch = []
        web?.stopLoading()
        web?.navigationDelegate = nil
        web?.uiDelegate = nil
        web?.removeFromSuperview()
        web = nil
        frames = [:]; frame = nil; video = nil; game = ""; loading = false; inlineMini = false
    }

    private func observe(_ wv: WKWebView) {
        // WebKit reports these on the main thread
        func on<V>(_ k: KeyPath<WKWebView, V>, _ f: @escaping @MainActor (Tab, WKWebView) -> Void) -> NSKeyValueObservation {
            wv.observe(k, options: [.new]) { [weak self] w, _ in MainActor.assumeIsolated { if let self { f(self, w) } } }
        }
        watch = [
            on(\.url) { t, w in if let u = w.url, u != t.url { t.url = u; t.changed() } },
            on(\.title) { t, w in let s = w.title ?? ""; if s != t.title, !(s.isEmpty && w.isLoading) { t.title = s; WebExtHost.changed(t, title: true) } },
            on(\.estimatedProgress) { t, w in if abs(w.estimatedProgress - t.progress) > 0.02 || w.estimatedProgress == 1 { t.progress = w.estimatedProgress } },
            on(\.isLoading) { t, w in if t.loading != w.isLoading { t.loading = w.isLoading; WebExtHost.changed(t, title: false) } },
            on(\.canGoBack) { t, w in t.canBack = w.canGoBack },
            on(\.canGoForward) { t, w in t.canForward = w.canGoForward },
            on(\.hasOnlySecureContent) { t, w in t.secure = w.hasOnlySecureContent },
            on(\.themeColor) { t, w in t.color(w) },
            on(\.underPageBackgroundColor) { t, w in t.color(w) },
            wv.scrollView.observe(\.contentOffset, options: [.new]) { [weak self] s, _ in MainActor.assumeIsolated { self?.scrolled(s) } },
        ]
    }

    private func color(_ w: WKWebView) {
        guard !Appearance.shared.glassPages else { if tint != nil { tint = nil }; return }
        let c = DarkMode.active(url) ? w.underPageBackgroundColor : (w.themeColor ?? w.underPageBackgroundColor)
        let n = c.map { Color($0) }
        if n != tint { tint = n }
    }

    private func changed() {
        Autofill.shared.leave(self)
        zoom()
        WebExtHost.changed(self, title: false)
        Browser.shared.touch()
    }

    /// Background and dark mode of the web view itself (no white flash before a page is drawn).
    func dress() {
        guard let wv = web else { return }
        let glass = Appearance.shared.glassPages, dark = DarkMode.active(url)
        let bg: UIColor = glass ? .clear : dark ? UIColor(Color(cssHex: Appearance.shared.darkBg) ?? .black) : .white
        wv.isOpaque = !glass && !dark
        wv.backgroundColor = bg
        wv.scrollView.backgroundColor = bg
        wv.overrideUserInterfaceStyle = dark || glass ? .dark : .unspecified          // sites with their own dark design use it
    }

    func zoom() {
        let z = SiteStore.shared.zoom(url)
        if let wv = web, abs(wv.pageZoom - z) > 0.001 { wv.pageZoom = z }
    }

    // MARK: Actions

    func load(_ u: URL) { load(URLRequest(url: u)) }
    func load(_ r: URLRequest) {
        failure = nil
        if let u = r.url { url = u }
        if let web { web.load(r) } else { pending = r; saved = nil }
    }
    func reload() {
        guard Once.allow("reload." + id.uuidString, every: 0.6) else { return }
        if let f = failure { failure = nil; if let u = f.url ?? url { load(u) } }
        else if web?.url == nil, let url { load(url) }
        else { web?.reload() }
    }
    func stop() { web?.stopLoading() }
    func back() {
        guard Once.allow("back." + id.uuidString, every: 0.25) else { return }
        failure = nil
        if let web, web.canGoBack { web.goBack() } else if let p = parent, Browser.shared.tabs.contains(where: { $0.id == p }) { Browser.shared.close(self); Browser.shared.select(p) } else { home() }
    }
    func forward() { if Once.allow("fwd." + id.uuidString, every: 0.25) { web?.goForward() } }
    /// Back to the start page; the page is gone from memory.
    func home() {
        drop()
        url = nil; title = ""; pending = nil; saved = nil; failure = nil; snapshot = nil; canBack = false; canForward = false; tint = nil
        Browser.shared.touch()
    }

    func js(_ s: String) { web?.evaluateJavaScript(s, in: nil, in: PageScripts.world) { _ in } }

    func gameJS(_ s: String) {
        js(s)
        if let gameFrame, !gameFrame.isMainFrame { web?.evaluateJavaScript(s, in: gameFrame, in: PageScripts.world) { _ in } }
    }

    // MARK: Page events

    func committed() {
        Note.add("committed \(url?.absoluteString ?? "")")
        frames = [:]; frame = nil
        if video != nil { video = nil }
        if !game.isEmpty { game = "" }
        inlineMini = false
        gameFrame = nil
        failure = nil
        dress(); zoom()
        lastY = 0
        if Browser.shared.currentID == id { Browser.shared.collapse(false) }
    }

    func finished() {
        guard let wv = web, let u = wv.url else { return }
        if !isPrivate, u != recorded { recorded = u; Places.shared.visited(u, wv.title ?? "") }
        if wv.pageZoom != SiteStore.shared.zoom(u) { zoom() }
        Browser.shared.touch()
        color(wv)
    }

    func message(_ d: [String: Any], _ f: WKFrameInfo) {
        guard let key = d["f"] as? String else { return }
        switch d["k"] as? String {
        case "v":
            if d["has"] as? Bool != true { frames[key] = nil } else {
                func num(_ k: String) -> Double { (d[k] as? NSNumber)?.doubleValue ?? 0 }
                frames[key] = (VideoInfo(
                    playing: d["on"] as? Bool ?? false, time: num("t"), duration: num("d"), live: d["live"] as? Bool ?? false, rate: num("r"),
                    muted: d["mu"] as? Bool ?? false, loop: d["lp"] as? Bool ?? false, width: Int(num("w")), height: Int(num("h")),
                    title: d["ti"] as? String ?? "", artist: d["au"] as? String ?? "", art: (d["art"] as? String).flatMap { $0.isEmpty ? nil : URL(string: $0) },
                    pip: d["pip"] as? Bool ?? false, canPip: d["cp"] as? Bool ?? false,
                    tracks: (d["tr"] as? [[String: Any]] ?? []).compactMap { t in (t["i"] as? Int).map { .init(id: $0, label: t["l"] as? String ?? "", on: t["on"] as? Bool ?? false) } }), f)
            }
            let best = frames.values.max { a, b in (a.0.playing ? 2 : 0) + (a.0.duration > b.0.duration ? 1 : 0) < (b.0.playing ? 2 : 0) + (b.0.duration > a.0.duration ? 1 : 0) }
            let was = playing
            frame = best?.1
            Note.add("video frames \(frames.count) has \(d["has"] as? Bool ?? false) best \(best != nil) had \(video != nil) current \(Browser.shared.currentID == id)")
            if best?.0 != video { video = best?.0 }
            if playing, !was { Browser.shared.started(self) }
        case "inmini": inlineMini = d["on"] as? Bool ?? false
        case "game":
            let g = d["gl"] as? String ?? ""
            if !g.isEmpty { gameFrame = f }
            if g != game { game = g; if !g.isEmpty { Browser.shared.gameFound(self) } }
        case "icon": if f.isMainFrame, let u = d["u"] as? String { Favicons.shared.set(u, for: url) }
        default: break
        }
    }

    /// To the frame the video is in. Counts as a tap for WebKit, so picture in picture may start.
    func player(_ c: String, _ a: Any? = nil) {
        guard let web else { return }
        let arg = a.map { $0 is String ? "'\($0)'" : "\($0)" } ?? "null"
        web.evaluateJavaScript("window.__ba && window.__ba('\(c)', \(arg)); 0", in: frame, in: PageScripts.world) { _ in }
        // shown at once, the page confirms a moment later
        guard var v = video else { return }
        v.time = v.position(); v.at = Date()
        switch c {
        case "toggle": v.playing.toggle()
        case "play": v.playing = true
        case "pause": v.playing = false
        case "seek": v.time = (a as? Double) ?? v.time
        case "skip": v.time = max(0, v.time + ((a as? Double) ?? 0))
        case "rate": v.rate = (a as? Double) ?? 1
        case "mute": v.muted.toggle()
        case "loop": v.loop.toggle()
        default: return
        }
        video = v
    }

    private func scrolled(_ s: UIScrollView) {
        guard Browser.shared.currentID == id, s.isTracking || s.isDecelerating || s.contentOffset.y <= 0 else { return }
        let y = s.contentOffset.y + s.contentInset.top, d = y - lastY
        if y < 40 { lastY = y; Browser.shared.collapse(false) }
        else if abs(d) > 24 { lastY = y; if y < s.contentSize.height - s.bounds.height - 10 { Browser.shared.collapse(d > 0) } }
    }

    /// Started at once, while the page is still on screen.
    func snap() {
        guard let wv = web, wv.window != nil, failure == nil else { return }
        let c = WKSnapshotConfiguration()
        c.snapshotWidth = 220
        c.afterScreenUpdates = false
        wv.takeSnapshot(with: c) { [weak self] i, _ in if let i { self?.snapshot = i } }
    }
}
