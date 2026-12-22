import Foundation
import WebKit
import Observation
import UIKit
import SwiftUI

/// The one and only web view: the official Spotify web player (open.spotify.com).
/// Nothing is bypassed — login, playback and ads are exactly what the web player does.
/// SpotiWebLite only edits the page's look (CSS + DOM attributes), replaces Spotify's
/// navigation with a native glass bar, runs the user's add-ons, and mirrors now-playing
/// to the lock screen.
@MainActor
@Observable
final class WebPlayer {
    static let shared = WebPlayer()

    struct State: Equatable {
        var received = Date()
        var title: String
        var artist: String
        var album: String
        var artwork: URL?
        var playing: Bool
        var positionMs: Int
        var durationMs: Int
        var liked: Bool? = nil
        var shuffle: Bool? = nil
        var repeatMode: String? = nil     // "false", "true" (context) or "mixed" (one track)

        /// Position now, moved on from the last snapshot while playing.
        func position(at now: Date = Date()) -> Int {
            let p = positionMs + (playing ? Int(now.timeIntervalSince(received) * 1000) : 0)
            return durationMs > 0 ? min(p, durationMs) : p
        }
    }

    struct NavItem: Hashable {
        let key: String     // what go() receives: "#index" (mobile site) or href / "lib" (desktop)
        let href: String
        let label: String
        init(key: String? = nil, href: String, label: String) {
            self.key = key ?? href
            self.href = href
            self.label = label
        }
    }

    private(set) var state: State?
    private(set) var loggedIn = false
    private(set) var loading = true
    private(set) var path = "/"
    private(set) var navItems: [NavItem] = []
    private(set) var reportedActive: String?
    private(set) var navSpace: CGFloat?
    /// Colour of the page right under the status bar, so the strip above the page blends in.
    private(set) var topColor: Color?
    /// Finger travel of the native back-swipe (0 = idle), drives the glass back indicator.
    var backDrag: CGFloat = 0
    /// Spotify's full-screen player (or another full-screen sheet) is open on the mobile site.
    private(set) var overlay = false
    /// Our own full player (opened by tapping Spotify's mini player).
    var showPlayer = false
    /// A tapped song/playlist is on its way (shown as a small pill when it takes longer).
    enum Opening { case loading, failed }
    private(set) var opening: Opening? {
        didSet { if opening == .failed { clearOpening(after: 5) } else if opening == .loading { clearOpening(after: 30) } }
    }
    @ObservationIgnored private var openingTask: Task<Void, Never>?
    @ObservationIgnored private var lastOpen: String?
    /// Spotify's page could not be loaded (no network): the app shows its own card and tries again by itself.
    private(set) var failed = false
    @ObservationIgnored private var ready = false
    @ObservationIgnored private var retries = 0
    @ObservationIgnored private var retryTask: Task<Void, Never>?
    @ObservationIgnored private var crashes: [Date] = []
    @ObservationIgnored private var applyTask: Task<Void, Never>?
    /// Page scrolled down (for the auto-collapsing bar).
    var scrolledDown = false
    @ObservationIgnored private var band: CGFloat = 0
    /// Tab the user just tapped: shown as active at once and kept until Spotify confirms it
    /// (older snapshots must not flip the highlight back).
    @ObservationIgnored private var pendingKey: String?
    @ObservationIgnored private var pendingUntil = Date.distantPast

    @ObservationIgnored var onState: ((State?) -> Void)?
    @ObservationIgnored private var _webView: WKWebView?
    @ObservationIgnored private let delegate = WebDelegate()

    static let home = URL(string: "https://open.spotify.com/")!
    static let mobileUA = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_6 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.6 Mobile/15E148 Safari/604.1"
    static let desktopUA = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.6 Safari/605.1.15"

    static let fallbackItems = [
        NavItem(href: "/", label: "Start"),
        NavItem(href: "/search", label: "Suche"),
        NavItem(key: "lib", href: "/collection", label: "Bibliothek"),
    ]
    static let desktopItems = [
        NavItem(href: "/", label: "Start"),
        NavItem(href: "/search", label: "Suche"),
        NavItem(href: "lib", label: "Bibliothek"),
    ]

    private var desktop: Bool { Appearance.shared.desktopMode }

    // MARK: Web view

    var webView: WKWebView {
        if let w = _webView { return w }
        let w = makeWebView()
        _webView = w
        return w
    }

    private func makeWebView() -> WKWebView {
        delegate.player = self
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .default()                 // keeps the Spotify login
        cfg.allowsInlineMediaPlayback = true
        cfg.mediaTypesRequiringUserActionForPlayback = []
        cfg.allowsAirPlayForMediaPlayback = true
        cfg.preferences.javaScriptCanOpenWindowsAutomatically = false
        cfg.userContentController.add(delegate, name: "lsw")
        cfg.userContentController.addScriptMessageHandler(ExtensionBridge.shared, contentWorld: .page, name: "lswext")
        cfg.setURLSchemeHandler(ExtensionFiles.shared, forURLScheme: "lswext")

        let wv = WKWebView(frame: .zero, configuration: cfg)
        // No rubber band on the outer page: it dragged Spotify's whole UI (mini player included)
        // away from our native bar. Spotify's own lists keep their scrolling.
        wv.scrollView.bounces = false
        wv.scrollView.alwaysBounceVertical = false
        wv.scrollView.alwaysBounceHorizontal = false
        wv.scrollView.pinchGestureRecognizer?.isEnabled = false      // no zooming
        wv.allowsBackForwardNavigationGestures = false     // own back swipe (WebKit's shows a white page in this app)
        let edge = UIScreenEdgePanGestureRecognizer(target: delegate, action: #selector(WebDelegate.edgePan(_:)))
        edge.edges = .left
        edge.delegate = delegate
        wv.addGestureRecognizer(edge)
        delegate.edgeGesture = edge
        wv.navigationDelegate = delegate
        wv.uiDelegate = delegate
        if #available(iOS 16.4, *) { wv.isInspectable = true }
        _webView = wv
        _ = applyMode()
        applyOpacity()
        installScripts()
        let start = startURL
        Task {
            await SessionBackup.restoreIfNeeded()      // login handover after updates
            wv.load(Self.request(start))
        }
        return wv
    }

    /// Desktop or mobile site. Returns true when the page must reload.
    private func applyMode() -> Bool {
        guard let wv = _webView else { return false }
        let ua = desktop ? Self.desktopUA : Self.mobileUA
        if wv.pageZoom != 1 { wv.pageZoom = 1 }      // zoom is done with the page's viewport instead
        guard wv.customUserAgent != ua else { return false }
        wv.customUserAgent = ua
        return true
    }

    static func request(_ url: URL) -> URLRequest { URLRequest(url: url, timeoutInterval: 30) }

    // MARK: Bad network

    private func clearOpening(after s: Double) {
        openingTask?.cancel()
        openingTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(s * 1_000_000_000))
            if !Task.isCancelled { self?.opening = nil }
        }
    }

    /// The tap that didn't get through, once more.
    func retryOpen() { if let p = lastOpen { open(p) } }

    private func pageReady() {
        ready = true
        retries = 0
        retryTask?.cancel()
        if failed { failed = false }
        if loading { loading = false }
    }

    func retryLoad() {
        guard let wv = _webView else { return }
        retryTask?.cancel()
        failed = false
        ready = false
        loading = true
        let url = wv.url.flatMap { $0.scheme?.hasPrefix("http") == true ? $0 : nil } ?? startURL
        wv.load(Self.request(url))
    }

    /// Network came back: load what is missing, leave a running page alone.
    func networkBack() { if failed || (!ready && !loading) { retryLoad() } }

    fileprivate func loadFailed(_ error: Error) {
        let e = error as NSError
        // cancelled by a newer load / handed over to another handler: not a failure
        if e.code == NSURLErrorCancelled || (e.domain == "WebKitErrorDomain" && e.code == 102) { return }
        loading = false
        failed = true
        retries += 1
        guard Net.shared.online else { return }          // networkBack() takes over
        let wait = min(3 * pow(2, Double(retries - 1)), 45)
        retryTask?.cancel()
        retryTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            if !Task.isCancelled, self?.failed == true { self?.retryLoad() }
        }
    }

    /// iOS closed the page's process (memory). Reload – but not in an endless loop.
    fileprivate func pageCrashed() {
        crashes = crashes.filter { Date().timeIntervalSince($0) < 60 } + [Date()]
        ready = false
        if var s = state, s.playing { s.playing = false; state = s; onState?(s) }
        if crashes.count > 3 { loading = false; failed = true } else { retryLoad() }
    }

    private var startURL: URL {
        switch Appearance.shared.startPage {
        case .search: return URL(string: "https://open.spotify.com/search")!
        case .last:
            if let p = UserDefaults.standard.string(forKey: "web.lastPath"), p.hasPrefix("/"), !p.hasPrefix("//"),
               let u = URL(string: "https://open.spotify.com" + p) { return u }
            return Self.home
        default: return Self.home
        }
    }

    func goBack() {
        if webView.canGoBack { webView.goBack() }
        else { webView.evaluateJavaScript("history.length > 1 && history.back(); 0", completionHandler: nil) }
    }

    // MARK: Navigation (native bar → Spotify's own router)

    var displayItems: [NavItem] {
        if desktop { return Self.desktopItems }
        var seen = Set<String>()
        let items = navItems
            .filter { !Self.isAppPromo($0) && seen.insert("\($0.href)|\($0.label)").inserted }
            .map { Self.isLibrary($0) ? NavItem(key: "lib", href: $0.href, label: $0.label) : $0 }  // → our native library
        if items.isEmpty { return Self.fallbackItems }
        // Home must always be there, even if Spotify's bar doesn't expose it as a link
        if !items.contains(where: { Self.kind(of: $0) == .home }) { return [Self.fallbackItems[0]] + items }
        return items
    }

    var activeKey: String? {
        let items = displayItems
        if let r = reportedActive, items.contains(where: { $0.key == r }) { return r }
        return items
            .filter { $0.href.hasPrefix("/") && ($0.href == "/" ? path == "/" : path.hasPrefix($0.href)) }
            .max { $0.href.count < $1.href.count }?.key
    }

    func go(_ item: NavItem) {
        guard item.key != "lib" else { return }      // the library is native (RootView)
        webView.evaluateJavaScript("window.__lswGo ? window.__lswGo(\(Self.js(item.key))) : 0; 0", completionHandler: nil)
        pendingKey = item.key
        pendingUntil = Date().addingTimeInterval(1.6)
        reportedActive = item.key
        if item.href.hasPrefix("/") { path = item.href }
    }

    /// Opens a Spotify item ("spotify:playlist:…" or a path like "/collection/tracks") inside
    /// the web player without reloading it, and presses its play button.
    func open(_ uriOrPath: String, autoplay: Bool = true) {
        var p = uriOrPath
        if p.hasPrefix("spotify:") {
            let parts = p.split(separator: ":")
            guard parts.count >= 3 else { return }
            p = "/" + parts[1...].joined(separator: "/")
        }
        if autoplay { lastOpen = p; opening = .loading }
        guard ready || webView.url?.host == "open.spotify.com" else {      // page never came up: load the item directly
            if let u = URL(string: "https://open.spotify.com" + p) { failed = false; loading = true; webView.load(Self.request(u)) }
            opening = nil
            return
        }
        webView.evaluateJavaScript("window.__lswOpen ? window.__lswOpen(\(Self.js(p)), \(autoplay)) : (location.href = \(Self.js(p))); 0", completionHandler: nil)
        path = p
        reportedActive = nil
    }

    static func kind(of i: NavItem) -> NavKind {
        if i.key == "lib" || isLibrary(i) { return .library }
        if isSearch(i) { return .search }
        if i.href == "/" || isHome(i) { return .home }
        return .other
    }

    static func isLibrary(_ i: NavItem) -> Bool {
        let t = (i.href + " " + i.label).lowercased()
        return i.key == "lib" || t.contains("collection") || t.contains("library") || t.contains("bibliothek")
    }

    func reloadPage() { if webView.url == nil || failed { retryLoad() } else { webView.reload() } }

    /// Songs play the same way as everything else: open their page, press its play button.
    func play(track uri: String) { open(uri) }


    static func isAppPromo(_ i: NavItem) -> Bool {
        i.href.hasPrefix("ext:") || i.href.lowercased().contains("download")
            || i.label.range(of: #"\bapp\b"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    static func isHome(_ i: NavItem) -> Bool {
        let l = i.label.lowercased().trimmingCharacters(in: .whitespaces)
        return ["home", "start", "startseite", "inicio", "accueil"].contains(l) || i.href == "/home"
    }

    static func isSearch(_ i: NavItem) -> Bool {
        let t = (i.href + " " + i.label).lowercased()
        return t.contains("search") || t.contains("suche")
    }

    static func icon(for i: NavItem) -> String {
        let h = i.href.lowercased(), l = i.label.lowercased()
        if isSearch(i) { return "magnifyingglass" }
        if h == "lib" || h.contains("collection") || h.contains("library") || l.contains("library") || l.contains("bibliothek") { return "books.vertical.fill" }
        if h == "/" { return "house.fill" }
        if h.contains("premium") { return "crown.fill" }
        if h.contains("create") || h.contains("playlist") { return "plus" }
        return "circle.grid.2x2.fill"
    }

    static func label(for item: NavItem) -> String {
        if !item.label.isEmpty { return item.label }
        return (fallbackItems + desktopItems).first { $0.href == item.href }?.label ?? ""
    }

    // MARK: Playback commands (lock screen → web player)

    func command(_ c: String, _ arg: Int = 0) {
        // optimistic: the bar/lock screen move at once instead of waiting for the next snapshot
        if c == "seek", var s = state {
            s.positionMs = arg
            s.received = Date()
            state = s
            onState?(s)
        }
        webView.evaluateJavaScript("window.__lswCmd && window.__lswCmd('\(c)', \(arg)); 0", completionHandler: nil)
    }

    /// Height (pt) our bottom bar needs; Spotify's own (invisible) bar is grown to it so its mini player moves above ours.
    func setBand(_ pt: CGFloat) {
        let v = pt.rounded()
        guard abs(v - band) >= 1 else { return }
        band = v
        guard _webView != nil else { return }
        // only the running page needs it (rebuilding all scripts on every collapse would be wasted work);
        // after a page load it is sent again in didFinish
        webView.evaluateJavaScript("window.__lswSetBand && window.__lswSetBand(\(Int(v))); 0", completionHandler: nil)
    }

    func setBackground(_ bg: Bool) {
        if bg { Task { await SessionBackup.save() } }
        guard _webView != nil else { return }
        webView.evaluateJavaScript("window.__lswBG && window.__lswBG(\(bg)); 0", completionHandler: nil)
    }

    // MARK: Look, add-ons and scripts

    private var navMode: String {
        if desktop { return "off" }                 // desktop site has no bottom bar
        switch Appearance.shared.nav {
        case .floating, .fixed: return "hide"      // keep Spotify's space, our glass bar sits on it
        case .sideLeft, .sideRight, .gestures: return "remove"
        case .spotify: return "off"
        }
    }

    func buildCSS() -> String {
        let look = Appearance.shared
        var css = Self.navCSS + Self.miniCSS(look) + Self.listCSS(look) + Self.themeCSS(look.webTheme)
        if look.useAccent { css += Self.accentCSS(look.accentHex) }
        let addons = AddonStore.shared.enabledCSS
        if !addons.isEmpty { css += "\n" + addons }
        return css
    }

    /// Same, but once per burst: dragging a slider changed the page dozens of times a second.
    func applyLookSoon() {
        applyTask?.cancel()
        applyTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 70_000_000)
            if !Task.isCancelled { self?.applyLook() }
        }
    }

    /// Re-applies theme/nav live (no reload) and refreshes the boot script for future loads.
    func applyLook() {
        guard _webView != nil else { return }
        let reload = applyMode()
        applyOpacity()
        installScripts()
        if reload {
            // A plain reload would bring back the old page scale (desktop zoom) and cut the
            // mobile page off at the bottom – so load fresh at 100 %.
            navItems = []
            webView.scrollView.setZoomScale(1, animated: false)
            webView.load(URLRequest(url: webView.url ?? startURL))
            return
        }
        webView.evaluateJavaScript("window.__lswSetNP && window.__lswSetNP(\(Appearance.shared.nativePlayer)); window.__lswSetCSS && window.__lswSetCSS(\(Self.js(buildCSS()))); window.__lswSetNav && window.__lswSetNav('\(navMode)'); window.__lswSetZoom && window.__lswSetZoom(\(zoom)); window.__lswSetClean && window.__lswSetClean(\(Appearance.shared.cleanPage)); window.__lswSetMini && window.__lswSetMini(\(Self.miniSizes.text), \(Self.miniSizes.cover)); 0", completionHandler: nil)
    }

    /// Script add-ons only take effect on a fresh page load.
    func reloadForScripts() {
        installScripts()
        webView.reload()
    }

    /// Desktop page scale (e.g. 0.6 → the page lays out 1/0.6 wider and is shrunk to fit).
    private var zoom: Double {
        let z = desktop ? Appearance.shared.desktopZoom : Appearance.shared.mobileZoom
        return (z * 100).rounded() / 100
    }

    private func applyOpacity() {
        guard let wv = _webView else { return }
        let glass = Appearance.shared.webTheme == .glass
        wv.isOpaque = !glass
        wv.backgroundColor = glass ? .clear : .black
        wv.scrollView.backgroundColor = glass ? .clear : .black
    }

    private func installScripts() {
        guard let wv = _webView else { return }
        let ucc = wv.configuration.userContentController
        ucc.removeAllUserScripts()
        let boot = "window.__lswBoot = {css: \(Self.js(buildCSS())), nav: '\(navMode)', desktop: \(desktop), zoom: \(zoom), clean: \(Appearance.shared.cleanPage), band: \(Int(band)), np: \(Appearance.shared.nativePlayer), mts: \(Self.miniSizes.text), mcs: \(Self.miniSizes.cover)};"
        ucc.addUserScript(WKUserScript(source: boot + Self.bridgeJS, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        for s in AddonStore.shared.injectedScripts {
            ucc.addUserScript(WKUserScript(source: s.code, injectionTime: s.atStart ? .atDocumentStart : .atDocumentEnd, forMainFrameOnly: true))
        }
    }

    // MARK: Debug: page structure for precise CSS/HTML edits

    func dumpStructure() async -> String {
        await withCheckedContinuation { cont in
            webView.evaluateJavaScript("window.__lswDump ? window.__lswDump() : 'Bridge nicht geladen'") { result, error in
                cont.resume(returning: (result as? String) ?? (error?.localizedDescription ?? "leer"))
            }
        }
    }

    // MARK: Data

    func clearCache() async {
        let types: Set<String> = [WKWebsiteDataTypeDiskCache, WKWebsiteDataTypeMemoryCache, WKWebsiteDataTypeFetchCache]
        await WKWebsiteDataStore.default().removeData(ofTypes: types, modifiedSince: .distantPast)
    }

    func logoutAndClear() async {
        await WKWebsiteDataStore.default().removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
        state = nil
        onState?(nil)
        webView.load(URLRequest(url: Self.home))
    }

    // MARK: Delegate callbacks

    fileprivate func didFinish() {
        if loading { loading = false }
        // page there but its scripts never arrived (weak network): one more try
        if !ready, retries == 0, webView.url?.host == "open.spotify.com" {
            retryTask?.cancel()
            retryTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 20_000_000_000)
                guard let self, !Task.isCancelled, !self.ready, Net.shared.online else { return }
                self.retries += 1
                self.retryLoad()
            }
        }
        if band > 0 { _webView?.evaluateJavaScript("window.__lswSetBand && window.__lswSetBand(\(Int(band))); 0", completionHandler: nil) }
        // the mobile page always runs at 1:1 (left-over scale = cut-off page)
        if !desktop, Appearance.shared.mobileZoom == 1, let sv = _webView?.scrollView, abs(sv.zoomScale - 1) > 0.01 {
            sv.setZoomScale(1, animated: false)
        }
        _webView?.scrollView.pinchGestureRecognizer?.isEnabled = false   // WebKit can re-create it per page
    }

    fileprivate func handle(_ body: Any) {
        guard let d = body as? [String: Any] else { return }
        if let o = d["opn"] as? Int {
            opening = o < 0 ? .failed : nil
            return
        }
        if let sd = d["sd"] as? Int {
            let down = sd > 0
            if down != scrolledDown { scrolledDown = down }
            return
        }
        if d["open"] as? String == "player" {
            if Appearance.shared.nativePlayer, !showPlayer {
                withAnimation(.smooth(duration: 0.3)) { showPlayer = true }
            }
            return
        }
        if d["rdy"] as? Bool == true, !ready || failed || loading { pageReady() }
        if let li = d["li"] as? Bool, li != loggedIn {
            loggedIn = li
            if li { Task { await SessionBackup.save() } }
        }
        if let p = d["path"] as? String, p != path {
            path = p
            UserDefaults.standard.set(p, forKey: "web.lastPath")
        }
        if let tc = d["tc"] as? String {
            let c = Self.parseCSSColor(tc)
            if c != topColor { topColor = c }
        }
        if let ov = d["ov"] as? Bool, ov != overlay { overlay = ov }
        if d["ah"] != nil {
            let ah = (d["ah"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            if let p = pendingKey {
                if ah == p || Date() > pendingUntil { pendingKey = nil }
            }
            if pendingKey == nil, ah != reportedActive { reportedActive = ah }
        }
        if let ns = (d["ns"] as? NSNumber)?.doubleValue {
            let v: CGFloat? = ns > 20 ? CGFloat(ns) : nil
            if v != navSpace { navSpace = v }
        }
        if let raw = d["nav"] as? [[String: Any]] {
            let items = raw.compactMap { o -> NavItem? in
                guard let h = o["h"] as? String else { return nil }
                return NavItem(key: o["k"] as? String, href: h, label: (o["l"] as? String) ?? "")
            }
            if items != navItems { navItems = items }
        }
        let title = d["t"] as? String ?? ""
        guard !title.isEmpty else { return }
        let s = State(
            title: title,
            artist: d["a"] as? String ?? "",
            album: d["al"] as? String ?? "",
            artwork: (d["art"] as? String).flatMap { $0.isEmpty ? nil : URL(string: $0) },
            playing: d["pl"] as? Bool ?? false,
            positionMs: (d["p"] as? NSNumber)?.intValue ?? 0,
            durationMs: (d["d"] as? NSNumber)?.intValue ?? 0,
            liked: d["lk"] as? Bool,
            shuffle: d["sh"] as? Bool,
            repeatMode: d["rp"] as? String
        )
        if s != state { state = s }
        onState?(s)
    }

    /// "rgb(r, g, b)" / "rgba(r, g, b, a)" → Color (nil for transparent / unknown).
    nonisolated static func parseCSSColor(_ s: String) -> Color? {
        let nums = s.split(whereSeparator: { !"0123456789.".contains($0) }).compactMap { Double($0) }
        guard nums.count >= 3 else { return nil }
        let a = nums.count >= 4 ? nums[3] : 1
        guard a > 0.05 else { return nil }
        return Color(red: nums[0] / 255, green: nums[1] / 255, blue: nums[2] / 255).opacity(a)
    }

    /// Create the web view and start loading early (before the UI that shows it is on screen).
    func prewarm() { _ = webView }

    /// After our own login: show the page with the new session.
    func reloadAfterLogin() {
        guard _webView != nil else { return }
        webView.load(URLRequest(url: startURL))
    }

    // MARK: CSS

    /// Thin dividers between songs/albums in Spotify's lists. Drawn as a background line, so the
    /// rows keep their height (Spotify positions long lists by fixed row height).
    static func listCSS(_ look: Appearance) -> String {
        let rows = ":is([data-testid*=\"tracklist-row\"],[data-testid*=\"track-row\"],[role=\"row\"][aria-rowindex],[role=\"list\"] > [role=\"listitem\"],[data-testid=\"rootlist\"] [role=\"listitem\"])"
        var css = ""
        if look.sepOn && look.sepSpotify {
            let c = rgba(look.sepColorHex, look.sepOpacity)
            let t = max(0.33, (look.sepThickness * 100).rounded() / 100)
            let line: String
            switch look.sepStyle {
            case .solid: line = "linear-gradient(\(c), \(c))"
            case .dashed: line = "repeating-linear-gradient(to right, \(c) 0 6px, transparent 6px 10px)"
            case .dotted: line = "repeating-linear-gradient(to right, \(c) 0 2px, transparent 2px 5px)"
            }
            let inset = Int(look.sepInset)
            css += "\(rows):not(:last-child) { background-image: \(line) !important; background-size: calc(100% - \(inset)px) \(t)px !important; background-position: right bottom !important; background-repeat: no-repeat !important; }\n"
        }
        // extra row spacing only on the mobile page (the desktop page positions rows by fixed height)
        if look.listSpacingSpotify && look.listSpacing > 0 && !look.desktopMode {
            let h = Int(look.listSpacing / 2)
            css += "\(rows) { padding-top: \(h)px !important; padding-bottom: \(h)px !important; }\n"
        }
        return css
    }

    private static func rgba(_ hex: String, _ a: Double) -> String {
        var h = hex.trimmingCharacters(in: .whitespaces)
        if h.hasPrefix("#") { h.removeFirst() }
        guard h.count == 6, let v = Int(h, radix: 16) else { return "rgba(255,255,255,\(a))" }
        return "rgba(\((v >> 16) & 255),\((v >> 8) & 255),\(v & 255),\((a * 100).rounded() / 100))"
    }

    private static func tintHex(_ look: Appearance) -> String {
        switch look.glassTintSource {
        case .accent: return look.accentHex
        case .custom: return look.glassTintHex
        case .white: return "#FFFFFF"
        case .black: return "#000000"
        }
    }

    /// Text and cover size of the mini player (1 = Spotify's own; only when "customize look" is on).
    static var miniSizes: (text: Double, cover: Double) {
        let l = Appearance.shared
        guard l.miniCustom else { return (1, 1) }
        return ((l.miniTextScale * 100).rounded() / 100, (l.miniCoverScale * 100).rounded() / 100)
    }

    /// Look of Spotify's mini player (it stays Spotify's – only shape, size and background change).
    static func miniCSS(_ look: Appearance) -> String {
        guard look.miniCustom else { return "" }
        let r = Int(look.miniRadius), scale = (look.miniScale * 100).rounded() / 100, inset = Int(look.miniInset)
        var css = "[data-lsw-mini][data-lsw-mini] { border-radius: \(r)px !important; overflow: hidden !important; transform-origin: 50% 100% !important;"
        if scale != 1 { css += " scale: \(scale) !important;" }
        if inset != 8 {
            css += " box-sizing: border-box !important; width: calc(100% - \(inset * 2)px) !important; margin-left: \(inset)px !important; margin-right: \(inset)px !important;"
        }
        css += look.miniShadow ? " box-shadow: 0 10px 28px rgba(0,0,0,.45) !important;" : " box-shadow: none !important;"
        switch look.miniBackground {
        case .original: break
        case .glass:
            // follows the Liquid Glass settings: material thickness → blur, tint colour + strength
            let blur = look.glassMaterial.blur
            let tint = look.glassTint > 0.01 ? "color-mix(in srgb, \(Self.tintHex(look)) \(Int(look.glassTint * 100))%, rgba(34,34,40,.5))" : "rgba(34,34,40,.5)"
            css += " background: \(tint) !important; -webkit-backdrop-filter: blur(\(blur)px) saturate(1.8) !important; backdrop-filter: blur(\(blur)px) saturate(1.8) !important;"
            if look.glassRim > 0.01 { css += " outline: \(look.glassRimWidth)px solid rgba(255,255,255,\(look.glassRim * 0.6)) !important; outline-offset: -\(look.glassRimWidth)px !important;" }
        case .dark:
            css += " background: rgba(12,12,14,.94) !important;"
        case .accent:
            css += " background: linear-gradient(120deg, color-mix(in srgb, \(look.accentHex) 58%, #000), color-mix(in srgb, \(look.accentGradient ? look.accent2Hex : look.accentHex) 58%, #000)) !important;"
        }
        css += " }\n"
        // the cover picture has its own corners (40 = round)
        let cr = look.miniCoverRadius >= 40 ? "50%" : "\(Int(look.miniCoverRadius))px"
        css += "[data-lsw-mini] img, [data-lsw-mini] [data-lsw-cover] { border-radius: \(cr) !important; overflow: hidden !important; }\n"
        if look.miniBackground != .original {
            css += "html:not([data-lsw-modal]) [data-lsw-mini] *:not(button):not(button *):not([role=\"progressbar\"]):not([role=\"progressbar\"] *):not([data-testid*=\"progress\"]):not([data-testid*=\"progress\"] *):not(img):not([data-lsw-cover]) { background-color: transparent !important; background-image: none !important; box-shadow: none !important; }\n"
        }
        if look.miniBackground == .glass {
            css += "html:not([data-lsw-modal]) [data-lsw-mini] { position: relative; isolation: isolate; }\n"
            css += "html:not([data-lsw-modal]) [data-lsw-mini]::before { content: ''; position: absolute; inset: 0; border-radius: inherit; pointer-events: none; z-index: -1; background: linear-gradient(180deg, rgba(255,255,255,.16), rgba(255,255,255,.03) 45%, rgba(255,255,255,0) 70%); box-shadow: inset 0 1px 0 rgba(255,255,255,.28), inset 0 -1px 0 rgba(255,255,255,.06); }\n"
        }
        return css
    }

    static let navCSS = """
    html, body { touch-action: manipulation; overscroll-behavior: none; }
    [data-lsw-hide], [data-lsw-gone] { display: none !important; }
    html[data-lsw-clean] :is(footer, [data-testid*="footer" i]):not(:has([data-testid*="control-button"], [data-testid*="now-playing"], [role="progressbar"], [role="slider"], input)) { display: none !important; }
    html[data-lsw-modal] [data-lsw-mini][data-lsw-mini] { translate: none !important; scale: none !important; overflow: visible !important;
      -webkit-backdrop-filter: none !important; backdrop-filter: none !important; isolation: auto !important; }
    [data-lsw-card] { background: #1b1b1e !important; color: #fff !important; border-radius: 26px !important; box-shadow: 0 24px 70px rgba(0,0,0,.6), inset 0 1px 0 rgba(255,255,255,.12) !important; }
    [data-lsw-ink] { color: #fff !important; }
    [data-lsw-navwrap] { background: transparent !important; background-image: none !important; box-shadow: none !important;
      -webkit-backdrop-filter: none !important; backdrop-filter: none !important; border-color: transparent !important; }
    [data-lsw-nav="hide"] * { visibility: hidden !important; }
    [data-lsw-navwrap]::before, [data-lsw-navwrap]::after { background: none !important; }
    [data-lsw-nav="hide"] { visibility: hidden !important; pointer-events: none !important;
      height: var(--lsw-band, auto) !important; min-height: var(--lsw-band, 0) !important; max-height: none !important; box-sizing: border-box !important;
      transition: height .3s ease, min-height .3s ease !important; }
    [data-lsw-mini] { transition: translate .3s ease !important; }
    [data-lsw-nav="remove"] { display: none !important; }

    """

    static func themeCSS(_ t: WebTheme) -> String {
        switch t {
        case .original:
            return ""
        case .oled:
            return """
            html, body { background: #000 !important; }
            .encore-dark-theme, .encore-dark-theme .encore-base-set, .encore-dark-theme .encore-layout-themes {
              --background-base: #000 !important;
              --background-elevated-base: #0d0d0d !important;
              --background-tinted-base: rgba(255,255,255,.06) !important;
            }

            """
        case .glass:
            return """
            html, body, #main, main { background: transparent !important; }
            .encore-dark-theme, .encore-dark-theme .encore-base-set, .encore-dark-theme .encore-layout-themes {
              --background-base: transparent !important;
              --background-highlight: rgba(255,255,255,.08) !important;
              --background-press: rgba(255,255,255,.04) !important;
              --background-elevated-base: rgba(22,22,28,.6) !important;
              --background-elevated-highlight: rgba(40,40,48,.65) !important;
              --background-tinted-base: rgba(255,255,255,.07) !important;
              --background-tinted-highlight: rgba(255,255,255,.11) !important;
            }
            [data-testid="topbar-background"], [data-testid="background-image"] { background: transparent !important; }
            *, *::before, *::after { -webkit-backdrop-filter: none !important; backdrop-filter: none !important; }

            """
        }
    }

    static func accentCSS(_ hex: String) -> String {
        """
        .encore-bright-accent-set, .encore-dark-theme .encore-bright-accent-set {
          --background-base: \(hex) !important; --background-highlight: \(hex) !important; --background-press: \(hex) !important;
        }
        .encore-dark-theme, .encore-dark-theme .encore-base-set {
          --text-bright-accent: \(hex) !important; --essential-bright-accent: \(hex) !important;
        }

        """
    }

    /// JSON-encodes a string as a JavaScript string literal.
    static func js(_ s: String) -> String {
        guard let d = try? JSONSerialization.data(withJSONObject: [s]),
              let a = String(data: d, encoding: .utf8) else { return "''" }
        return String(a.dropFirst().dropLast())
    }

    // MARK: Bridge script (runs at document start, small and event-light)

    static let bridgeJS = #"""
    (function(){
    if (window.__lsw) return; window.__lsw = true;
    var boot = window.__lswBoot || {css: '', nav: 'off', desktop: false, zoom: 1, band: 0, np: false};
    var band = boot.band || 0, np = !!boot.np;
    var H = {}, media = null, pos = null, bg = false, navMode = boot.nav, desktop = !!boot.desktop, zoom = boot.zoom || 1, fast = 25;

    // --- Page size: lay the page out wider/narrower and scale it to fit (desktop site: like "Request Desktop Website") ---
    var fit = 1, origVP = null;   // fit: extra shrink when the desktop page is wider than its minimum width
    function applyViewport(){
      var ms = document.querySelectorAll('meta[name="viewport"]');
      if (!desktop && zoom === 1) {           // mobile site at 100 %: Spotify's own viewport, but no zooming
        var noZoom = 'width=device-width, initial-scale=1, minimum-scale=1, maximum-scale=1, user-scalable=no, viewport-fit=cover';
        if (!ms.length) {
          var nm = document.createElement('meta'); nm.name = 'viewport'; nm.content = noZoom;
          (document.head || document.documentElement).appendChild(nm);
        }
        for (var k = 0; k < ms.length; k++) if (ms[k].getAttribute('content') !== noZoom) ms[k].setAttribute('content', noZoom);
        origVP = null;
        return;
      }
      if (origVP === null && ms.length) origVP = ms[0].getAttribute('content') || '';
      var z = Math.round(zoom * fit * 1000) / 1000;
      var c = 'initial-scale=' + z + ', minimum-scale=' + z + ', maximum-scale=' + z + ', user-scalable=no';
      if (!ms.length) {
        var m = document.createElement('meta'); m.name = 'viewport'; m.content = c;
        (document.head || document.documentElement).appendChild(m);
        return;
      }
      for (var i = 0; i < ms.length; i++) if (ms[i].getAttribute('content') !== c) ms[i].setAttribute('content', c);
    }
    applyViewport();
    // pinch zoom off everywhere
    ['gesturestart', 'gesturechange'].forEach(function(t){
      document.addEventListener(t, function(e){ e.preventDefault(); }, {passive: false});
    });
    document.addEventListener('DOMContentLoaded', applyViewport);
    window.addEventListener('load', applyViewport);
    window.__lswSetZoom = function(z){ zoom = z; fit = 1; applyViewport(); };
    function autoFit(){
      if (!desktop) return;
      var root = q('.Root') || q('#main') || document.body;
      var w = Math.max(document.documentElement.scrollWidth, root ? root.scrollWidth : 0, root ? root.offsetWidth : 0);
      if (w > window.innerWidth + 4) {
        fit = Math.max(0.6, fit * window.innerWidth / w);
        applyViewport();
      }
    }
    try {
      var ms = navigator.mediaSession;
      if (ms) {
        var sah = ms.setActionHandler.bind(ms);
        ms.setActionHandler = function(a, h){ H[a] = h; try { return sah(a, h); } catch(e){} };
        if (ms.setPositionState) {
          var sps = ms.setPositionState.bind(ms);
          ms.setPositionState = function(s){ pos = s ? {d: s.duration||0, p: s.position||0, at: Date.now(), r: s.playbackRate||1} : null; try { return sps(s); } catch(e){} };
        }
      }
    } catch(e){}
    try {
      var op = HTMLMediaElement.prototype.play;
      HTMLMediaElement.prototype.play = function(){ media = this; return op.apply(this, arguments); };
    } catch(e){}
    function q(s){ return document.querySelector(s); }
    function tx(s){ var e = q(s); return e ? (e.textContent||'').trim() : ''; }
    function t2ms(t){ if(!t) return 0; var p = t.replace('-','').split(':').map(Number); if(p.some(isNaN)) return 0; var s=0; for(var i=0;i<p.length;i++) s = s*60+p[i]; return s*1000; }
    function playing(){
      if (media && !media.paused && !media.ended) return true;
      var ms = navigator.mediaSession; return !!(ms && ms.playbackState === 'playing');
    }

    // --- CSS (theme + add-ons) ---
    var styleEl = null;
    window.__lswSetCSS = function(css){
      if (!styleEl) { styleEl = document.createElement('style'); styleEl.id = 'lsw-css'; }
      styleEl.textContent = css;
      if (!styleEl.isConnected) (document.head || document.documentElement).appendChild(styleEl);
    };
    window.__lswSetCSS(boot.css || '');

    // --- Mobile site: find Spotify's bottom bar by where it is, then hide it ---
    var CLICK = 'a,button,[role="link"],[role="tab"]';
    var BAD = '[data-testid*="now-playing"],[data-testid*="control-button"],[data-testid="cover-art-image"],[data-testid*="progress"],[role="progressbar"],input[type="range"]';
    function clickables(n){
      var all = n.querySelectorAll(CLICK), out = [];
      for (var i = 0; i < all.length; i++) {
        var p = all[i].parentElement && all[i].parentElement.closest(CLICK);
        if (!p || !n.contains(p)) out.push(all[i]);
      }
      return out;
    }
    function hrefOf(e, i){
      var h = e.getAttribute('href') || '';
      if (/^https?:/i.test(h)) { try { var u = new URL(h); h = u.hostname === location.hostname ? u.pathname : 'ext:' + h; } catch(x){} }
      if (h.charAt(0) === '/') h = normPath(h);
      return h || ('#' + i);
    }
    function isBottomBar(n){
      if (!n || n === document.body || n === document.documentElement) return false;
      var r = n.getBoundingClientRect(), W = window.innerWidth, Hh = window.innerHeight;
      if (r.height < 30 || r.height > 170 || r.width < W * 0.7 || r.bottom < Hh - 45) return false;
      if (n.querySelector(BAD)) return false;
      var c = clickables(n).filter(function(e){ var b = e.getBoundingClientRect(); return b.width > 0 && b.height > 0; });
      if (c.length < 3 || c.length > 7) return false;
      var tops = c.map(function(e){ return e.getBoundingClientRect().top; });
      return Math.max.apply(null, tops) - Math.min.apply(null, tops) < 40;
    }
    function findNav(){
      var W = window.innerWidth, Hh = window.innerHeight, ys = [10, 28, 48], xs = [0.15, 0.5, 0.85];
      for (var a = 0; a < ys.length; a++) for (var b = 0; b < xs.length; b++) {
        var e = document.elementFromPoint(W * xs[b], Hh - ys[a]);
        while (e && e !== document.body) { if (isBottomBar(e)) return e; e = e.parentElement; }
      }
      return null;
    }
    var navSearchAt = 0;
    function markNav(){
      var n = q('[data-lsw-nav]');
      if (navMode === 'off') { if (n) n.removeAttribute('data-lsw-nav'); return null; }
      if (!n && Date.now() - navSearchAt > (fast > 0 ? 300 : 1500)) { navSearchAt = Date.now(); n = findNav(); }   // not on every check
      if (n && n.getAttribute('data-lsw-nav') !== navMode) n.setAttribute('data-lsw-nav', navMode);
      clearBand(n);
      return n;
    }
    // Spotify's dark backdrop behind its bottom bar (a gradient/blur layer next to or around it):
    // every layer of the bottom area is made transparent, so the page shows behind our glass bar.
    // Layers holding page content (main) or the mini player keep their look.
    var bandCheckAt = 0;
    function clearBand(n){
      if (!n || navMode !== 'hide' || Date.now() - bandCheckAt < 1500) return;
      bandCheckAt = Date.now();
      var H = window.innerHeight, top = H - Math.max(band / zoom, n.getBoundingClientRect().height) - 48;
      function bottomOnly(e){
        if (!e || e.hasAttribute('data-lsw-navwrap') || e.hasAttribute('data-lsw-mini') || e.querySelector('main,[data-lsw-mini]')) return false;
        var r = e.getBoundingClientRect();
        return r.height > 0 && r.top >= top && r.height <= H * 0.3;
      }
      var a = n;
      for (var depth = 0; depth < 8 && a && a.parentElement && a.parentElement !== document.documentElement; depth++) {
        var p = a.parentElement, kids = p.children;
        for (var i = 0; i < kids.length; i++) if (kids[i] !== a && bottomOnly(kids[i])) kids[i].setAttribute('data-lsw-navwrap', '');
        if (p === document.body || p.querySelector('main')) break;      // reached the page itself
        var pr = p.getBoundingClientRect();
        if (pr.top < top - 220 || pr.height > H * 0.45) break;          // no longer a bottom-only container
        p.setAttribute('data-lsw-navwrap', '');
        a = p;
      }
    }
    function navItems(n){
      if (!n) return [];
      return clickables(n).map(function(e, i){
        var cur = e.getAttribute('aria-current'), sel = e.getAttribute('aria-selected');
        return {k: '#' + i, h: hrefOf(e, i), l: (e.textContent || e.getAttribute('aria-label') || '').trim(), on: cur === 'page' || cur === 'true' || sel === 'true'};
      });
    }

    // --- Spotify's dialogs ("Listening on … / Listen on this phone", errors, confirmations) ---
    // Spotify can render them INSIDE the mini player's element. Everything we do to the mini player (tap
    // handling, lift, scale, blur, text sizes) would then hit the dialog too: buttons dead or dialog clipped.
    var modalNow = null, modalOn = false;
    function findModal(){
      var W = window.innerWidth, Hh = window.innerHeight, e = document.elementFromPoint(W / 2, Hh * 0.47), layer = null;
      while (e && e !== document.body && e !== document.documentElement) {
        // reached the bar the dialog hangs in (or the page): what we found so far is the dialog
        if (e.hasAttribute('data-lsw-mini') || e.querySelector('main,[data-lsw-mini],[data-lsw-nav]')) break;
        var r = e.getBoundingClientRect(), dlg = e.matches('[role="dialog"],[role="alertdialog"],[aria-modal="true"],dialog');
        if (dlg) layer = e;
        if (getComputedStyle(e).position === 'fixed' && r.width >= W * 0.6 && r.height >= 80) layer = e;
        e = e.parentElement;
      }
      if (!layer) return null;
      // the page itself, the full-screen player and search/sheets with content are not dialogs
      if (layer.querySelector('main,[data-lsw-nav],[data-lsw-mini],input,textarea,[role="slider"],[role="progressbar"],[data-testid*="control-button"]')) return null;
      var bs = layer.querySelectorAll('button,[role="button"],a');
      return bs.length >= 1 && bs.length <= 6 && layer.querySelectorAll('img').length <= 2 ? layer : null;
    }
    function modalInMini(m){
      if (!m) return null;
      var d = m.querySelector('[role="dialog"],[role="alertdialog"],[aria-modal="true"],dialog');
      if (d) return d;
      var all = m.querySelectorAll('div,section');
      for (var i = 0; i < all.length && i < 60; i++) if (getComputedStyle(all[i]).position === 'fixed') return all[i];
      return null;
    }
    function lum(c){ var n = (c || '').match(/[\d.]+/g); if (!n || n.length < 3 || (n.length > 3 && +n[3] < 0.5)) return -1; return (0.299 * n[0] + 0.587 * n[1] + 0.114 * n[2]) / 255; }
    // white dialog → dark card with white text (its coloured buttons stay)
    function styleModal(layer){
      var W = window.innerWidth, e = document.elementFromPoint(W / 2, window.innerHeight * 0.47), card = null;
      while (e && layer.contains(e)) {
        if (e.offsetWidth > W * 0.5 && lum(getComputedStyle(e).backgroundColor) > 0.7) { card = e; break; }
        e = e.parentElement;
      }
      if (!card) return;
      var all = card.querySelectorAll('*'), ink = [];
      for (var i = 0; i < all.length && i < 200; i++) {
        var l = lum(getComputedStyle(all[i]).color);
        if (l < 0 || l > 0.45) continue;
        var b = all[i], own = false;
        while (b && b !== card) { if (lum(getComputedStyle(b).backgroundColor) >= 0) { own = true; break; } b = b.parentElement; }
        if (!own) ink.push(all[i]);
      }
      card.setAttribute('data-lsw-card', '');
      ink.forEach(function(x){ x.setAttribute('data-lsw-ink', ''); });
    }
    function checkModal(){
      var gone = q('[data-lsw-gone]');
      if (gone && gone.__lswText !== gone.textContent) gone.removeAttribute('data-lsw-gone');   // a new dialog uses the same element
      var m = q('[data-lsw-mini]'), l = findModal(), on = !!l || !!modalInMini(m);
      if (on !== modalOn) {
        modalOn = on;
        if (on) document.documentElement.setAttribute('data-lsw-modal', ''); else document.documentElement.removeAttribute('data-lsw-modal');
        if (on && !l) l = findModal();           // was clipped inside the mini player until now
      }
      if (on && m && m.__lswShift) { m.style.removeProperty('translate'); m.__lswShift = 0; }
      if (l && l !== modalNow) styleModal(l);
      modalNow = l;
      return on;
    }
    // Safety net: a tapped dialog button always does its job. If the tap doesn't arrive as a click it is
    // pressed for the user; if Spotify doesn't react at all the dialog is taken away.
    function press(b){
      ['pointerdown', 'mousedown', 'pointerup', 'mouseup'].forEach(function(t){
        try { b.dispatchEvent(new (/^p/.test(t) ? PointerEvent : MouseEvent)(t, {bubbles: true, cancelable: true, view: window})); } catch(e){}
      });
      b.click();
    }
    function buttonAt(layer, x, y){
      var els = document.elementsFromPoint(x, y);
      for (var i = 0; i < els.length; i++) {
        var b = layer.contains(els[i]) && els[i].closest('button,[role="button"],a');
        if (b && b !== layer && layer.contains(b)) return b;
      }
      return null;
    }
    var mx = 0, my = 0;
    document.addEventListener('touchstart', function(e){ var t = e.touches[0]; if (t) { mx = t.clientX; my = t.clientY; } }, {capture: true, passive: true});
    document.addEventListener('touchend', function(e){
      var t = e.changedTouches[0];
      if (!t || Math.abs(t.clientX - mx) > 12 || Math.abs(t.clientY - my) > 12) return;
      if (!modalOn && !findModal()) return;
      checkModal();
      var layer = modalNow, b = layer && buttonAt(layer, t.clientX, t.clientY);
      if (!b) return;
      var got = false, text = layer.textContent;
      function onClick(ev){ if (b.contains(ev.target)) got = true; }
      window.addEventListener('click', onClick, true);
      function still(){ return layer.isConnected && layer.textContent === text && layer.getBoundingClientRect().height > 0; }
      setTimeout(function(){ window.removeEventListener('click', onClick, true); if (!got && still()) press(b); }, 380);
      setTimeout(function(){ if (still()) press(b); }, 1700);
      setTimeout(function(){
        if (still()) {
          layer.__lswText = text; layer.setAttribute('data-lsw-gone', '');
          if (document.body.style.overflow === 'hidden') document.body.style.overflow = '';
        }
        tick(true);
      }, 3600);
      setTimeout(function(){ tick(true); }, 600);
    }, {capture: true, passive: true});

    // --- Is Spotify's full-screen player (or another full-screen sheet) covering the mini player? ---
    var hadMini = false, lastTitle = '';
    function findMini(n){
      var top = n.getBoundingClientRect().top, W = window.innerWidth;
      var e = document.elementFromPoint(W * 0.5, top - 25);
      while (e && e !== document.body) {
        var r = e.getBoundingClientRect();
        if (r.height >= 40 && r.height <= 120 && r.width >= W * 0.85 && r.bottom <= top + 6 && r.bottom >= top - 60 &&
            e.querySelector('img') && e.querySelector('button')) return e;
        e = e.parentElement;
      }
      return null;
    }
    function overlayOpen(n){
      if (!n || navMode === 'off') return false;
      var m = q('[data-lsw-mini]');
      if (!m) { m = findMini(n); if (m) m.setAttribute('data-lsw-mini', ''); }
      armMini(m);
      if (!modalOn) styleMini(m);
      if (!m) return hadMini && !!lastTitle;     // mini player gone while a track is loaded → full player open
      hadMini = true;
      var r = m.getBoundingClientRect();
      if (r.height < 1) return true;
      var hit = document.elementFromPoint(r.left + r.width * 0.5, r.top + r.height * 0.5);
      return !!hit && !m.contains(hit);
    }
    window.__lswSetNav = function(m){ navMode = m; applyBand(); fast = 10; tick(true); };

    // --- Open an item in the running web app (no reload) and press its play button ---
    // Play as soon as the NEW page is there: its heading changes (or new play buttons appear).
    // Reacts to page changes directly instead of waiting a fixed time.
    function heading(){ var h = q('main h1') || q('h1'); return h ? (h.textContent || '').trim() : ''; }
    function normPath(p){ return (p || '').replace(/^\/intl-[a-z]{2}(-[a-z]{2,4})?(?=\/)/i, '').replace(/\/+$/, '') || '/'; }
    function atPath(p){ return normPath(location.pathname) === normPath(p); }
    var autoplayCancel = null;                    // only the newest tap may play (older ones stop at once)
    function opened(v){ try { window.webkit.messageHandlers.lsw.postMessage({opn: v}); } catch(e){} }
    function tryAutoplay(path, oldHead, oldButtons, oldView){
      if (autoplayCancel) autoplayCancel();
      var started = Date.now(), done = false, mo = null, pending = null;
      function finish(){ done = true; if (mo) mo.disconnect(); if (pending) clearTimeout(pending); if (autoplayCancel === finish) autoplayCancel = null; }
      autoplayCancel = finish;
      function attempt(){
        if (done) return;
        var age = Date.now() - started;
        if (age > 25000) { finish(); opened(-1); return; }     // slow network: keep waiting, then say so
        // Spotify's router didn't react at all (old view still there) → real page load. Never while music
        // plays or without a network: that would only stop the music / show an empty page.
        if (age > 8000 && oldView && oldView.isConnected && heading() === oldHead && navigator.onLine && !playing()) {
          finish();
          try { sessionStorage.setItem('lsw.autoplay', normPath(path)); } catch(e){}
          location.assign(path);
          return;
        }
        if (!atPath(path)) return;
        var fresh = heading() !== oldHead;
        // the page's big play button first; only without it the (many) labelled buttons
        var scope = q('main') || document, cands = scope.querySelectorAll('[data-testid="play-button"]');
        if (!cands.length) cands = scope.querySelectorAll('button[aria-label]');
        for (var i = 0; i < cands.length; i++) {
          var b = cands[i], lab = (b.getAttribute('aria-label') || '').toLowerCase(), tid = b.getAttribute('data-testid') || '';
          if (tid !== 'play-button' && !/^(play|abspielen|wiedergabe|wiedergeben)\b/.test(lab)) continue;
          if (b.disabled || b.closest('[data-lsw-nav],[data-lsw-mini],[data-testid*="now-playing"],footer,aside')) continue;
          // old page's button: only once the new page is clearly there (heading changed or a moment passed)
          if (oldButtons.has(b) && !fresh && age < 1200) continue;
          var r = b.getBoundingClientRect();
          if (r.width < 20 || r.height < 20 || r.bottom < 0 || r.top > window.innerHeight) continue;
          finish();
          if (!/pause/.test(lab)) b.click();
          opened(0);
          setTimeout(function(){ tick(true); }, 250);
          return;
        }
      }
      try {
        mo = new MutationObserver(function(){ if (!pending) pending = setTimeout(function(){ pending = null; attempt(); }, 60); });
        mo.observe(document.body, {childList: true, subtree: true});
      } catch(e){}
      (function poll(){ if (done) return; attempt(); if (!done) setTimeout(poll, Date.now() - started > 3000 ? 700 : 250); })();
    }
    window.__lswOpen = function(path, autoplay){
      var oldHead = heading(), oldButtons = new Set(document.querySelectorAll('[data-testid="play-button"]'));
      var same = atPath(path), mainEl = q('main'), oldView = same ? null : (mainEl && mainEl.firstElementChild);
      if (!same) { history.pushState({}, '', path); window.dispatchEvent(new PopStateEvent('popstate', {state: {}})); }
      fast = 8;
      if (autoplay) tryAutoplay(path, same && oldHead ? oldHead + ' ' : oldHead, oldButtons, oldView);
      else if (autoplayCancel) autoplayCancel();
    };
    try {
      var want = sessionStorage.getItem('lsw.autoplay');
      if (want && atPath(want)) {
        sessionStorage.removeItem('lsw.autoplay');
        window.addEventListener('load', function(){ tryAutoplay(location.pathname, '', new Set(), null); });
      }
    } catch(e){}

    // --- Colour right under the status bar (so the native strip above the page matches) ---
    function colorOf(e){
      var cs = getComputedStyle(e), c = cs.backgroundColor;
      if (c && c !== 'transparent' && !/,\s*0\)$/.test(c)) return c;
      var m = (cs.backgroundImage || '').match(/rgba?\([^)]*\)/g);
      if (m) for (var i = 0; i < m.length; i++) if (!/,\s*0(\.0+)?\)$/.test(m[i])) return m[i];
      return '';
    }
    // Colour behind the status bar = the page BACKGROUND: only layers spanning the full width count
    // (search fields, buttons, cards with side margins are skipped). Measured near the screen edges.
    var FG = 'input,textarea,select,button,a,img,svg,video,[role="search"],[role="button"],[role="textbox"],[contenteditable]';
    function topColor(){
      if (!document.elementsFromPoint) return '';
      var W = window.innerWidth, xs = [3, W - 3, W / 2], soft = '';
      for (var p = 0; p < xs.length; p++) {
        var els = document.elementsFromPoint(xs[p], 2);
        for (var i = 0; i < els.length; i++) {
          var e = els[i];
          if (e.matches(FG) || e.closest(FG)) continue;
          var r = e.getBoundingClientRect();
          if (r.left > 2 || r.right < W - 2) continue;     // not a full-width background layer
          var c = colorOf(e);
          if (!c) continue;
          var a = c.match(/rgba\([^,]+,[^,]+,[^,]+,\s*([\d.]+)\)/);
          if (!a || parseFloat(a[1]) > 0.9) return c;     // first (nearly) opaque background wins
          if (!soft) soft = c;
        }
        if (soft) return soft;
      }
      return soft;
    }
    // Sent on its own (tiny message) as soon as it changes: right after navigation and while scrolling.
    var lastTC = null, tcUntil = 0, tcRAF = 0, tcLast = 0, tcGap = 45;
    function sendTC(){
      var c = topColor();
      if (c !== lastTC) { lastTC = c; window.webkit.messageHandlers.lsw.postMessage({tc: c}); }
    }
    function watchTC(ms, gap){
      tcGap = gap || 45;
      tcUntil = Math.max(tcUntil, Date.now() + ms);
      if (tcRAF) return;
      tcLast = 0;
      tcRAF = requestAnimationFrame(function f(t){
        if (Date.now() > tcUntil || bg) { tcRAF = 0; return; }
        if (!tcLast || t - tcLast > tcGap) { tcLast = t; try { sendTC(); } catch(e){} }
        tcRAF = requestAnimationFrame(f);
      });
    }
    // scroll direction → the native bar can collapse (down) and come back (up / top)
    var lastTop = new WeakMap(), scrollDir = 0, navPath = normPath(location.pathname);
    document.addEventListener('scroll', function(ev){
      cleanDue = true; watchTC(260, 130);
      var t = ev.target === document ? (document.scrollingElement || document.documentElement) : ev.target;
      if (!t || typeof t.scrollTop !== 'number') return;
      var st = t.scrollTop, prev = lastTop.has(t) ? lastTop.get(t) : st;
      var d = st - prev, dir = scrollDir;
      if (st < 40) dir = -1; else if (d > 14) dir = 1; else if (d < -14) dir = -1;
      if (Math.abs(d) > 14 || st < 40) lastTop.set(t, st);
      if (!lastTop.has(t)) lastTop.set(t, st);
      if (dir !== scrollDir) { scrollDir = dir; window.webkit.messageHandlers.lsw.postMessage({sd: dir}); }
    }, {capture: true, passive: true});
    // Spotify navigates with pushState: react at once instead of waiting for the next tick.
    function onNav(){
      if (scrollDir !== -1 && normPath(location.pathname) !== navPath) { scrollDir = -1; window.webkit.messageHandlers.lsw.postMessage({sd: -1}); }
      navPath = normPath(location.pathname);
      fast = Math.max(fast, 6); watchTC(1600); setTimeout(function(){ tick(false); }, 70); }
    ['pushState', 'replaceState'].forEach(function(k){
      var o = history[k];
      history[k] = function(){ var r = o.apply(this, arguments); try { onNav(); } catch(e){} return r; };
    });
    // Heavy work never runs while a finger is on the screen.
    var touching = false, touchAt = 0;
    document.addEventListener('touchstart', function(){ touching = true; touchAt = Date.now(); }, {capture: true, passive: true});
    document.addEventListener('touchend', function(){ touching = false; touchAt = Date.now(); }, {capture: true, passive: true});
    document.addEventListener('touchcancel', function(){ touching = false; }, {capture: true, passive: true});

    // --- Clean page: hide footer/legal text and "Install app" buttons (never playback, ads or content) ---
    if (boot.clean) document.documentElement.setAttribute('data-lsw-clean', '');
    var clean = !!boot.clean, cleanPath = '', cleanDue = false, cleanAt = 0;
    var APP = /^(install app|get app|get the app|open app|open in app|app installieren|app holen|app herunterladen|in der app öffnen|app öffnen)$/i;
    var PLAYER = 'main,[data-lsw-nav],[data-lsw-mini],[data-testid*="now-playing"],[data-testid*="control-button"],video,audio,' +
      'button[aria-label*="play" i],button[aria-label*="pause" i],button[aria-label*="abspielen" i],button[aria-label*="wiedergabe" i]';
    function safeToHide(e){
      if (!e || e === document.body || e === document.documentElement) return false;
      if (e.matches(PLAYER) || e.querySelector(PLAYER) || e.closest('[data-lsw-nav],[data-lsw-mini]')) return false;
      var pos = getComputedStyle(e).position;
      if (pos === 'fixed' || pos === 'sticky') return false;      // bars that stay on screen are never page footers
      var r = e.getBoundingClientRect();
      return r.height < window.innerHeight * 0.7;
    }
    function hide(e){ if (safeToHide(e) && !e.hasAttribute('data-lsw-hide')) e.setAttribute('data-lsw-hide', ''); }

    // Spotify's site footer (Company / Communities / Useful links / Plans / socials) on every page:
    // a block whose links all lead to the Spotify website, its other sites or social networks.
    // It can be taller than the screen, so no height limit here – but it may hold nothing else
    // (no covers, lists, rows, players, inputs).
    var SITE = /^(https?:)?\/\/(?!open\.)([a-z0-9-]+\.)*(spotify\.com|spotifyforbrands\.com|scdn\.co|instagram\.com|twitter\.com|x\.com|facebook\.com|tiktok\.com|youtube\.com|linkedin\.com)(\/|$|\?)/i;
    var CONTENT = 'img:not([src$=".svg"]),video,input,textarea,[data-testid*="card"],[data-testid*="tracklist"],[role="grid"],[role="row"],[role="listitem"] img,[data-encore-id="card"]';
    function siteLink(a){ return SITE.test(a.getAttribute('href') || ''); }
    function blockSafe(e){
      if (!e || e === document.body || e === document.documentElement) return false;
      if (e.matches(PLAYER) || e.querySelector(PLAYER) || e.closest('[data-lsw-nav],[data-lsw-mini]') || e.matches('main > *:only-child')) return false;
      var pos = getComputedStyle(e).position;
      return pos !== 'fixed' && pos !== 'sticky';
    }
    function hideSiteBlocks(){
      var as = document.querySelectorAll('a[href^="http"],a[href^="//"]');
      for (var i = 0; i < as.length; i++) {
        var a = as[i];
        if (!siteLink(a) || a.closest('[data-lsw-hide]')) continue;
        var n = a.parentElement, best = null;
        while (n && n !== document.body) {
          if (!blockSafe(n) || n.querySelector(CONTENT)) break;
          var all = n.querySelectorAll('a'), site = 0;
          for (var k = 0; k < all.length; k++) if (siteLink(all[k])) site++;
          if (site < all.length * 0.8) break;
          if (site >= 4) best = n;
          n = n.parentElement;
        }
        if (best) best.setAttribute('data-lsw-hide', '');
      }
    }
    var checked = new WeakSet();
    function cleanUp(){
      if (!clean) return;
      cleanPath = location.pathname;
      var links = document.querySelectorAll('a[href*="/download"],a[href*="apps.apple.com"],a[href*="/get-app"]');
      for (var i = 0; i < links.length; i++) hide(links[i]);
      var bs = document.querySelectorAll('button,a,[role="button"]');
      for (var j = 0; j < bs.length; j++) {
        if (checked.has(bs[j])) continue;            // each button is looked at once, not on every run
        checked.add(bs[j]);
        if (bs[j].childElementCount > 4) continue;
        var t = (bs[j].textContent || '').trim();
        if (t.length < 30 && APP.test(t)) hide(bs[j]);
      }
      var footers = document.querySelectorAll('footer,[data-testid*="footer"]');
      for (var k = 0; k < footers.length; k++) {
        if (blockSafe(footers[k]) && !footers[k].querySelector(CONTENT)) footers[k].setAttribute('data-lsw-hide', '');
      }
      hideSiteBlocks();
      var legal = document.querySelectorAll('a[href*="/legal"]');
      for (var l = 0; l < legal.length; l++) {
        var n = legal[l].parentElement, best = null;
        while (n && n !== document.body) {
          if (n.querySelector('a[href*="privacy"],a[href*="cookie"]')) {
            if (!safeToHide(n)) break;
            best = n;
            var p = n.parentElement;
            // grow to the whole footer block while it only holds links/text (no cards, no players)
            if (!p || p.querySelector('img,[data-testid*="card"],[role="grid"],[role="row"]') || !safeToHide(p)) break;
          }
          n = n.parentElement;
        }
        if (best) hide(best);
      }
    }
    var cleanTimer = null;
    function scheduleClean(delay){
      if (!clean || cleanTimer) return;
      cleanTimer = setTimeout(function run(){
        if (touching || Date.now() - touchAt < 600) { cleanTimer = setTimeout(run, 450); return; }
        cleanTimer = null; cleanDue = false; cleanAt = Date.now();
        try { cleanUp(); } catch(e){}
      }, delay);
    }
    // Footer blocks mount lazily (when scrolling down / after a page change): react to the DOM change itself
    // instead of waiting for the next poll, so they are gone before they are ever seen.
    try {
      // only real new blocks count: the ticking time label, the mini player and song rows changing are ignored
      var SKIP = '[data-lsw-mini],[data-testid*="now-playing"],[data-testid="tracklist-row"],[role="progressbar"],[data-lsw-nav]';
      var cleanMO = new MutationObserver(function(list){
        if (!clean || cleanTimer) return;
        var real = false;
        for (var i = 0; i < list.length && !real; i++) {
          var add = list[i].addedNodes;
          for (var k = 0; k < add.length; k++) {
            var nd = add[k];
            if (nd.nodeType === 1 && !(nd.closest && nd.closest(SKIP))) { real = true; break; }
          }
        }
        if (!real) return;
        var since = Date.now() - cleanAt;
        scheduleClean(since > 1500 ? 120 : 1500 - since);
      });
      var armClean = function(){ if (document.body) cleanMO.observe(document.body, {childList: true, subtree: true}); else setTimeout(armClean, 50); };
      armClean();
    } catch(e){}
    window.__lswSetClean = function(on){
      clean = !!on;
      if (clean) document.documentElement.setAttribute('data-lsw-clean', ''); else document.documentElement.removeAttribute('data-lsw-clean');
      if (!clean) { var h = document.querySelectorAll('[data-lsw-hide]'); for (var i = 0; i < h.length; i++) h[i].removeAttribute('data-lsw-hide'); }
      else cleanUp();
    };

    window.__lswGo = function(h){
      if (autoplayCancel) { autoplayCancel(); opened(0); }      // user went elsewhere: the old tap must not start later
      var n = q('[data-lsw-nav]'), t = null;
      if (n && h.charAt(0) === '#') t = clickables(n)[parseInt(h.slice(1), 10)] || null;
      if (!t && n) { var c = clickables(n); for (var i = 0; i < c.length; i++) if (hrefOf(c[i], i) === h) { t = c[i]; break; } }
      if (!t && h.charAt(0) === '/') t = q('a[href="' + h + '"]');
      if (!t && h === '/') t = q('[data-testid="home-button"]');
      if (t) t.click();
      else if (h.charAt(0) === '/') { history.pushState({}, '', h); window.dispatchEvent(new PopStateEvent('popstate', {state: {}})); }
      onNav(); setTimeout(function(){ tick(true); }, 160);
    };

    // --- Now playing snapshot ---
    function snap(){
      var m = navigator.mediaSession && navigator.mediaSession.metadata;
      var title = m && m.title ? m.title : tx('[data-testid="context-item-info-title"]');
      var artist = m && m.artist ? m.artist : tx('[data-testid="context-item-info-artist"]');
      var art = '';
      if (m && m.artwork && m.artwork.length) art = m.artwork[m.artwork.length-1].src;
      else { var i = q('[data-testid="cover-art-image"]'); if (i) art = i.src || ''; }
      var pl = playing(), d = 0, p = 0;
      if (pos && pos.d) { d = pos.d*1000; p = (pos.p + (pl ? (Date.now()-pos.at)/1000*pos.r : 0))*1000; }
      else if (media && isFinite(media.duration) && media.duration > 0) { d = media.duration*1000; p = media.currentTime*1000; }
      else { d = t2ms(tx('[data-testid="playback-duration"]')); p = t2ms(tx('[data-testid="playback-position"]')); }
      return {t: title, a: artist, al: (m && m.album) || '', art: art, pl: pl, p: Math.round(p), d: Math.round(d),
              li: !q('[data-testid="login-button"]'), path: normPath(location.pathname)};
    }
    // --- Our bar needs a bit more room than Spotify's bar: grow that (invisible) bar, lift the mini player if needed ---
    function applyBand(){
      document.documentElement.style.setProperty('--lsw-band', band && navMode === 'hide' ? (band / zoom) + 'px' : 'auto');
    }
    applyBand();
    var bandChangedAt = 0;
    window.__lswSetBand = function(b){ if (b !== band) bandChangedAt = Date.now(); band = b; applyBand(); fast = Math.max(fast, 4); };
    // Our lift uses the separate CSS "translate" property, so it never fights Spotify's own
    // transform (drag to open). It's measured only when nothing moves, from the untranslated
    // position, and capped – so it can't add up or run away.
    function fixMini(n){
      var m = q('[data-lsw-mini]');
      if (!m) return;
      var cur = m.__lswShift || 0;
      if (modalOn) return;
      if (!band || navMode !== 'hide' || !n) {
        if (cur) { m.style.removeProperty('translate'); m.__lswShift = 0; }
        return;
      }
      if (touching || Date.now() - bandChangedAt < 450) return;   // let the slide finish first
      var tf = m.style.transform;
      if (tf && tf !== 'none') return;              // Spotify is animating it right now
      var r = m.getBoundingClientRect();
      var maxLift = Math.round(band / zoom);
      var need = Math.max(0, Math.min(maxLift, Math.round(r.bottom + cur - (window.innerHeight - band / zoom))));
      if (Math.abs(need - cur) > 1) {
        if (need) m.style.setProperty('translate', '0 -' + need + 'px', 'important'); else m.style.removeProperty('translate');
        m.__lswShift = need;
      }
    }
    // Text and cover size inside the mini player. Original sizes are remembered per element,
    // so repeated runs never add up; 1 = Spotify's own sizes back.
    var miniTS = boot.mts || 1, miniCS = boot.mcs || 1, miniApplied = '1|1';
    window.__lswSetMini = function(ts, cs){ miniTS = ts; miniCS = cs; styleMini(q('[data-lsw-mini]')); };
    function markCover(m){
      var img = m.querySelector('img');
      if (!img || img.__lswMarked) return;
      var box = img;
      for (var k = 0; k < 3; k++) {
        var p = box.parentElement;
        if (!p || p === m || Math.abs(p.offsetWidth - img.offsetWidth) > 2 || Math.abs(p.offsetHeight - img.offsetHeight) > 2) break;
        box = p;
      }
      if (box !== img) box.setAttribute('data-lsw-cover', '');
      img.__lswMarked = true;
    }
    function styleMini(m){
      if (!m) return;
      markCover(m);
      var key = miniTS + '|' + miniCS;
      if (key === '1|1' && miniApplied === '1|1') return;
      var els = m.querySelectorAll('span,a,p,div,h1,h2,h3,h4');
      for (var i = 0; i < els.length; i++) {
        var el = els[i];
        if (el.children.length || !(el.textContent || '').trim()) continue;
        if (el.__lswFs == null) el.__lswFs = parseFloat(getComputedStyle(el).fontSize) || 0;
        if (!el.__lswFs) continue;
        if (miniTS === 1) el.style.removeProperty('font-size');
        else el.style.setProperty('font-size', (el.__lswFs * miniTS).toFixed(1) + 'px', 'important');
      }
      var img = m.querySelector('img');
      if (img) {
        var box = img;                                   // the frame around the picture has the same size
        for (var k = 0; k < 3; k++) {
          var p = box.parentElement;
          if (!p || p === m || Math.abs(p.offsetWidth - img.offsetWidth) > 2 || Math.abs(p.offsetHeight - img.offsetHeight) > 2) break;
          box = p;
        }
        [box, img].forEach(function(e){
          if (e.__lswW == null) { e.__lswW = e.offsetWidth; e.__lswH = e.offsetHeight; }
          if (!e.__lswW) return;
          ['width', 'height', 'min-width', 'min-height', 'max-width', 'max-height'].forEach(function(prop){
            if (miniCS === 1) e.style.removeProperty(prop);
            else e.style.setProperty(prop, Math.round((/height/.test(prop) ? e.__lswH : e.__lswW) * miniCS) + 'px', 'important');
          });
        });
        if (box !== img) box.setAttribute('data-lsw-cover', '');
      }
      miniApplied = key;
    }
    // Swipe up on the mini player → our player (like the real app). Only this element listens
    // non-passively, so scrolling elsewhere stays smooth; sideways swipes (skip) still go to Spotify.
    function armMini(m){
      if (!m || m.__lswArmed) return;
      m.__lswArmed = true;
      var sy = null, sx = 0, done = false, moT = 0;
      function outside(t){ var r = m.getBoundingClientRect(); return modalOn || t.clientY < r.top - 2 || t.clientY > r.bottom + 2 || t.clientX < r.left - 2 || t.clientX > r.right + 2; }
      try {                                          // a dialog mounting inside is noticed at once
        new MutationObserver(function(){ if (!moT) moT = setTimeout(function(){ moT = 0; var was = modalOn; if (checkModal() !== was) tick(true); }, 50); })
          .observe(m, {childList: true, subtree: true});
      } catch(e){}
      m.addEventListener('touchstart', function(e){
        if (!np || desktop || e.touches.length !== 1 || outside(e.touches[0])) { sy = null; return; }
        sy = e.touches[0].clientY; sx = e.touches[0].clientX; done = false;
      }, {passive: true});
      m.addEventListener('touchend', function(e){
        if (sy === null || done) return;
        var t = e.changedTouches[0];
        if (Math.abs(t.clientX - sx) > 10 || Math.abs(t.clientY - sy) > 10) return;
        var b = e.target.closest && e.target.closest('button,[role="button"],a,input');
        if (b && b !== m && m.contains(b) && b.getBoundingClientRect().width < m.getBoundingClientRect().width * 0.5) return;
        m.__lswTapAt = Date.now();
        if (e.cancelable) e.preventDefault();
        window.webkit.messageHandlers.lsw.postMessage({open: 'player'});
      }, {passive: false});
      m.addEventListener('touchmove', function(e){
        if (sy === null) return;
        var t = e.touches[0], dy = t.clientY - sy, dx = t.clientX - sx;
        if (Math.abs(dx) > Math.abs(dy) && !done) { sy = null; return; }
        if (!done && dy < -16) { done = true; window.webkit.messageHandlers.lsw.postMessage({open: 'player'}); }
        if (dy < -4) { if (e.cancelable) e.preventDefault(); e.stopPropagation(); }
      }, {passive: false});
    }

    // --- Spotify's full-screen player open? (a screen-high layer with a progress slider, not the page itself) ---
    function npvOpen(){
      if (!q('[data-lsw-mini]') && !(navigator.mediaSession && navigator.mediaSession.metadata)) return false;  // nothing loaded
      var W = window.innerWidth, Hh = window.innerHeight;
      var e = document.elementFromPoint(W / 2, Hh * 0.45);
      while (e && e !== document.body && e !== document.documentElement) {
        var r = e.getBoundingClientRect();
        if (r.height >= Hh * 0.85 && r.width >= W * 0.9) {
          if (e.querySelector('main,[data-lsw-nav],[data-lsw-mini]')) return false;
          if (e.querySelector('input[type="range"],[role="slider"],[role="progressbar"],[data-testid*="progress"]')) return true;
        }
        e = e.parentElement;
      }
      return false;
    }

    // --- Like / shuffle / repeat state for the native player ---
    function likeBtn(){
      var scope = q('[data-lsw-mini]') || q('[data-testid="now-playing-widget"]') || q('[data-testid="now-playing-bar"]');
      if (!scope) return null;
      var bs = scope.querySelectorAll('button[aria-label]');
      for (var i = 0; i < bs.length; i++) {
        var l = bs[i].getAttribute('aria-label').toLowerCase();
        if (/liked songs|lieblingssongs|gefällt|like/.test(l)) return bs[i];
      }
      return null;
    }
    function isOn(b){
      var c = b.getAttribute('aria-checked') || b.getAttribute('aria-pressed');
      if (c) return c === 'true';
      return /remove|entfernen|disable|deaktivieren/.test((b.getAttribute('aria-label') || '').toLowerCase());
    }

    // --- Tapping Spotify's mini player opens our own player (its small buttons keep working) ---
    window.__lswSetNP = function(on){ np = !!on; };
    document.addEventListener('click', function(ev){
      if (!np || desktop) return;
      var m = q('[data-lsw-mini]');
      if (!m || !m.contains(ev.target) || modalOn) return;
      var box = m.getBoundingClientRect();
      if (ev.clientY && (ev.clientY < box.top - 2 || ev.clientY > box.bottom + 2)) return;    // belongs to a dialog, not to the bar
      var b = ev.target.closest('button,[role="button"],a,input');
      if (b && b !== m && m.contains(b) && b.getBoundingClientRect().width < m.getBoundingClientRect().width * 0.5) return;
      ev.preventDefault(); ev.stopPropagation(); ev.stopImmediatePropagation();
      if (Date.now() - (m.__lswTapAt || 0) < 700) return;      // already opened on touchend
      window.webkit.messageHandlers.lsw.postMessage({open: 'player'});
    }, true);

    var lastKey = '', lastP = 0, lastAt = 0, lastPl = false;
    function tick(force){
      try {
        applyViewport();
        if (fast > 0) autoFit();
        var n = markNav();
        if (clean && Date.now() - cleanAt > 700 && (fast > 0 || cleanPath !== location.pathname || cleanDue)) scheduleClean(fast > 0 ? 200 : 120);
        fixMini(n);
        var items = navItems(n), ah = '';
        for (var i = 0; i < items.length; i++) if (items[i].on) { ah = items[i].k; break; }
        var s = snap();
        lastTitle = s.t;
        s.nav = items.map(function(x){ return {k: x.k, h: x.h, l: x.l}; });
        s.ah = ah;
        s.ns = n ? Math.round(window.innerHeight - n.getBoundingClientRect().top) : 0;
        var mod = checkModal();
        s.ov = mod ? false : (overlayOpen(n) || npvOpen());      // a dialog never takes our bar away
        s.rdy = !!q('main');
        sendTC();
        var lb = likeBtn(); s.lk = lb ? isOn(lb) : null;
        var sb = q('[data-testid="control-button-shuffle"]'); s.sh = sb ? isOn(sb) : null;
        var rb = q('[data-testid="control-button-repeat"]'); s.rp = rb ? (rb.getAttribute('aria-checked') || 'false') : null;
        var key = JSON.stringify([s.t, s.a, s.art, s.pl, s.li, s.d, s.path, s.nav, s.ah, s.ns, s.ov, s.lk, s.sh, s.rp, s.rdy]);
        var expect = lastP + (lastPl ? Date.now() - lastAt : 0);
        if (force || key !== lastKey || Math.abs(s.p - expect) > 2500) {
          lastKey = key; lastP = s.p; lastAt = Date.now(); lastPl = s.pl;
          window.webkit.messageHandlers.lsw.postMessage(s);
        }
      } catch(e){}
    }
    // Adaptive: fast right after load/navigation, 1 s while playing, slow when idle or in background.
    (function loop(){
      tick(false);
      // background: 5 s while music plays (lock screen stays right), otherwise nearly asleep
      var next = fast > 0 ? (fast--, 400) : bg ? (playing() ? 5000 : 20000) : (playing() ? 1000 : 4000);
      setTimeout(loop, next);
    })();
    window.__lswBG = function(b){ bg = b; };
    document.addEventListener('play', function(){ tick(true); }, true);
    document.addEventListener('pause', function(){ tick(true); }, true);
    window.addEventListener('popstate', onNav, true);
    // A tap may open/close Spotify's full-screen player: check quickly for a moment.
    document.addEventListener('click', function(){ fast = Math.max(fast, 5); watchTC(900); setTimeout(function(){ tick(false); }, 90); }, {capture: true, passive: true});

    // --- Commands (lock screen) ---
    function click(id){ var b = q('[data-testid="'+id+'"]'); if (b) { b.click(); return true; } return false; }
    function act(a, extra){
      var h = H[a]; if (!h) return false;
      try { var d = {action: a}; if (extra) for (var k in extra) d[k] = extra[k]; h(d); return true; } catch(e){ return false; }
    }
    window.__lswCmd = function(c, arg){
      switch(c){
        case 'play': if (!playing()) { act('play') || click('control-button-playpause'); } break;
        case 'pause': if (playing()) { act('pause') || click('control-button-playpause'); } break;
        case 'toggle': if (playing()) { act('pause') || click('control-button-playpause'); } else { act('play') || click('control-button-playpause'); } break;
        case 'next': act('nexttrack') || click('control-button-skip-forward'); break;
        case 'prev': act('previoustrack') || click('control-button-skip-back'); break;
        case 'seek': if (!act('seekto', {seekTime: arg/1000, fastSeek: false}) && media) media.currentTime = arg/1000; break;
        case 'like': var lb = likeBtn(); if (lb) lb.click(); break;
        case 'shuffle': click('control-button-shuffle'); break;
        case 'repeat': click('control-button-repeat'); break;
      }
      setTimeout(function(){ tick(true); }, 400);
    };

    // --- Debug: compact outline of the page (ids, classes, test ids, labels, positions) ---
    window.__lswDump = function(){
      var out = [], n = 0, W = window.innerWidth, Hh = window.innerHeight;
      var SKIP = {SCRIPT:1, STYLE:1, LINK:1, META:1, NOSCRIPT:1, TEMPLATE:1, PATH:1, G:1};
      function walk(e, d){
        if (n > 900 || d > 16 || SKIP[e.tagName.toUpperCase()]) return;
        var r = e.getBoundingClientRect();
        if ((r.width < 1 || r.height < 1) && d > 4) return;
        var s = e.tagName.toLowerCase();
        if (e.id) s += '#' + e.id;
        var cls = (typeof e.className === 'string' ? e.className : '').split(/\s+/).filter(function(c){ return /^(Root|encore)|__/.test(c); }).slice(0, 3);
        if (cls.length) s += '.' + cls.join('.');
        var tid = e.getAttribute('data-testid'); if (tid) s += ' tid=' + tid;
        var al = e.getAttribute('aria-label'); if (al) s += ' al="' + al.slice(0, 30) + '"';
        var role = e.getAttribute('role'); if (role) s += ' role=' + role;
        var href = e.getAttribute('href'); if (href) s += ' href=' + href.slice(0, 40);
        var pos = getComputedStyle(e).position; if (pos === 'fixed' || pos === 'sticky') s += ' ' + pos;
        out.push(new Array(d + 1).join(' ') + s + ' [' + Math.round(r.left) + ',' + Math.round(r.top) + ' ' + Math.round(r.width) + 'x' + Math.round(r.height) + ']');
        n++;
        if (e.tagName.toUpperCase() === 'SVG') return;
        for (var c = e.firstElementChild; c; c = c.nextElementSibling) walk(c, d + 1);
      }
      walk(document.body, 0);
      return 'SpotiWebLite DOM | ' + W + 'x' + Hh + ' | ' + (desktop ? 'desktop' : 'mobile') + ' | ' + location.pathname + '\n' + out.join('\n');
    };
    })();
    """#
}

// MARK: - WebKit delegate

@MainActor
private final class WebDelegate: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler, UIGestureRecognizerDelegate {
    weak var player: WebPlayer?
    weak var edgeGesture: UIScreenEdgePanGestureRecognizer?

    /// Native back swipe from the left edge with a liquid-glass indicator.
    @objc func edgePan(_ g: UIScreenEdgePanGestureRecognizer) {
        guard let player else { return }
        let dx = max(0, g.translation(in: g.view).x)
        switch g.state {
        case .changed:
            player.backDrag = dx
        case .ended:
            let go = dx > 90 || g.velocity(in: g.view).x > 700
            player.backDrag = 0
            if go {
                if Appearance.shared.haptics { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
                player.goBack()
            }
        default:
            player.backDrag = 0
        }
    }

    func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
        g !== edgeGesture || Appearance.shared.backSwipe
    }

    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        true
    }

    /// Hosts that may load inside the app (Spotify itself + its login providers).
    private static let inApp = ["spotify.com", "spotifycdn.com", "scdn.co", "google.com", "apple.com", "facebook.com", "gstatic.com", "googleapis.com"]

    static func allowedInApp(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased() else { return false }
        return inApp.contains { host == $0 || host.hasSuffix("." + $0) }
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        player?.handle(message.body)
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let url = navigationAction.request.url, let scheme = url.scheme?.lowercased() else { return .cancel }
        if scheme == "about" || scheme == "blob" || scheme == "data" { return .allow }
        guard scheme == "https" || scheme == "http" else { return .cancel }   // never jump to the Spotify app
        if let host = url.host, host.hasSuffix("apps.apple.com") || host.hasSuffix("itunes.apple.com") { return .cancel }
        if navigationAction.navigationType == .linkActivated, navigationAction.targetFrame?.isMainFrame == true,
           !Self.allowedInApp(url) {
            _ = await UIApplication.shared.open(url)   // external links → Safari
            return .cancel
        }
        return .allow
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        player?.didFinish()
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        player?.loadFailed(error)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        player?.pageCrashed()
    }

    // window.open (login popups) → same view; anything else → Safari.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = navigationAction.request.url {
            if Self.allowedInApp(url) { webView.load(navigationAction.request) }
            else { UIApplication.shared.open(url) }
        }
        return nil
    }
}
