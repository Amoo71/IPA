import Foundation
import WebKit
import Observation
import UIKit

/// The one and only web view: the official Spotify web player (open.spotify.com).
/// Nothing is bypassed — login, playback and ads are exactly what the web player does.
/// SpotiWebLite only themes it with CSS, replaces its bottom navigation with a native
/// glass bar, runs the user's own add-ons, and mirrors now-playing to the lock screen.
@MainActor
@Observable
final class WebPlayer {
    static let shared = WebPlayer()

    struct State: Equatable {
        var title: String
        var artist: String
        var album: String
        var artwork: URL?
        var playing: Bool
        var positionMs: Int
        var durationMs: Int
    }

    struct NavItem: Hashable {
        let href: String
        let label: String
    }

    private(set) var state: State?
    private(set) var loggedIn = false
    private(set) var loading = true
    private(set) var path = "/"
    private(set) var navItems: [NavItem] = []

    @ObservationIgnored var onState: ((State?) -> Void)?
    @ObservationIgnored private var _webView: WKWebView?
    @ObservationIgnored private let delegate = WebDelegate()

    static let home = URL(string: "https://open.spotify.com/")!

    static let fallbackItems = [
        NavItem(href: "/", label: "Start"),
        NavItem(href: "/search", label: "Suche"),
        NavItem(href: "/collection", label: "Bibliothek"),
    ]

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

        let wv = WKWebView(frame: .zero, configuration: cfg)
        wv.customUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_6 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.6 Mobile/15E148 Safari/604.1"
        wv.allowsBackForwardNavigationGestures = true
        wv.navigationDelegate = delegate
        wv.uiDelegate = delegate
        if #available(iOS 16.4, *) { wv.isInspectable = true }
        _webView = wv
        applyOpacity()
        installScripts()
        wv.load(URLRequest(url: Self.home))
        return wv
    }

    // MARK: Navigation (native bar → Spotify's own router)

    var displayItems: [NavItem] { navItems.isEmpty ? Self.fallbackItems : navItems }

    var activeHref: String? {
        displayItems
            .filter { $0.href == "/" ? path == "/" : path.hasPrefix($0.href) }
            .max { $0.href.count < $1.href.count }?.href
    }

    func go(_ href: String) {
        let h = Self.js(href)
        webView.evaluateJavaScript("window.__lswGo ? window.__lswGo(\(h)) : (location.href = \(h)); 0", completionHandler: nil)
        path = href // optimistic highlight
    }

    func reloadPage() { webView.reload() }

    static func icon(for href: String) -> String {
        let h = href.lowercased()
        if h == "/" { return "house.fill" }
        if h.contains("search") { return "magnifyingglass" }
        if h.contains("collection") || h.contains("library") { return "books.vertical.fill" }
        if h.contains("premium") { return "crown.fill" }
        if h.contains("create") || h.contains("playlist") { return "plus" }
        return "circle.grid.2x2.fill"
    }

    static func label(for item: NavItem) -> String {
        if !item.label.isEmpty { return item.label }
        return fallbackItems.first { $0.href == item.href }?.label ?? item.href
    }

    // MARK: Playback commands (lock screen → web player)

    func command(_ c: String, _ arg: Int = 0) {
        webView.evaluateJavaScript("window.__lswCmd && window.__lswCmd('\(c)', \(arg)); 0", completionHandler: nil)
    }

    func setBackground(_ bg: Bool) {
        guard _webView != nil else { return }
        webView.evaluateJavaScript("window.__lswBG && window.__lswBG(\(bg)); 0", completionHandler: nil)
    }

    // MARK: Look, add-ons and scripts

    private var navMode: String {
        switch Appearance.shared.nav {
        case .floating, .fixed: return "hide"      // keep Spotify's space, our glass bar sits on it
        case .sideLeft, .sideRight, .gestures: return "remove"
        case .spotify: return "off"
        }
    }

    func buildCSS() -> String {
        let look = Appearance.shared
        var css = Self.navCSS + Self.themeCSS(look.webTheme)
        if look.useAccent { css += Self.accentCSS(look.accent.hex) }
        let addons = AddonStore.shared.enabledCSS
        if !addons.isEmpty { css += "\n" + addons }
        return css
    }

    /// Re-applies theme/nav live (no reload) and refreshes the boot script for future loads.
    func applyLook() {
        guard _webView != nil else { return }
        applyOpacity()
        installScripts()
        webView.evaluateJavaScript("window.__lswSetCSS && window.__lswSetCSS(\(Self.js(buildCSS()))); window.__lswSetNav && window.__lswSetNav('\(navMode)'); 0", completionHandler: nil)
    }

    /// Script add-ons only take effect on a fresh page load.
    func reloadForScripts() {
        installScripts()
        webView.reload()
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
        let boot = "window.__lswBoot = {css: \(Self.js(buildCSS())), nav: '\(navMode)'};"
        ucc.addUserScript(WKUserScript(source: boot + Self.bridgeJS, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        for s in AddonStore.shared.enabledScripts {
            ucc.addUserScript(WKUserScript(source: s.code, injectionTime: s.atStart ? .atDocumentStart : .atDocumentEnd, forMainFrameOnly: true))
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
    }

    fileprivate func handle(_ body: Any) {
        guard let d = body as? [String: Any] else { return }
        if let li = d["li"] as? Bool, li != loggedIn { loggedIn = li }
        if let p = d["path"] as? String, p != path { path = p }
        if let raw = d["nav"] as? [[String: Any]] {
            let items = raw.compactMap { o -> NavItem? in
                guard let h = o["h"] as? String else { return nil }
                return NavItem(href: h, label: (o["l"] as? String) ?? "")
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
            durationMs: (d["d"] as? NSNumber)?.intValue ?? 0
        )
        if s != state { state = s }
        onState?(s)
    }

    // MARK: CSS

    static let navCSS = """
    [data-lsw-nav="hide"] { visibility: hidden !important; pointer-events: none !important; }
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

    // MARK: Bridge script (runs at document start, very small and event-light)

    static let bridgeJS = #"""
    (function(){
    if (window.__lsw) return; window.__lsw = true;
    var boot = window.__lswBoot || {css: '', nav: 'off'};
    var H = {}, media = null, pos = null, bg = false, navMode = boot.nav, fast = 20;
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

    // --- Spotify's bottom navigation: find it, hide it, report its items ---
    function findNav(){
      var s = q('a[href="/search"]'), c = q('a[href^="/collection"]');
      if (!s || !c) return null;
      var n = s; while (n && !n.contains(c)) n = n.parentElement;
      if (!n || n === document.body || n === document.documentElement) return null;
      if (n.querySelector('[data-testid*="now-playing"],[data-testid*="control-button"],[data-testid="cover-art-image"]')) return null;
      var r = n.getBoundingClientRect();
      if (r.height === 0 || r.height > 200 || r.bottom < window.innerHeight - 180) return null;
      return n;
    }
    function markNav(){
      var n = q('[data-lsw-nav]');
      if (navMode === 'off') { if (n) n.removeAttribute('data-lsw-nav'); return null; }
      if (!n) n = findNav();
      if (n && n.getAttribute('data-lsw-nav') !== navMode) n.setAttribute('data-lsw-nav', navMode);
      return n;
    }
    function navItems(n){
      if (!n) return [];
      var out = [], seen = {};
      n.querySelectorAll('a[href]').forEach(function(a){
        var h = a.getAttribute('href'); if (!h || h.charAt(0) !== '/' || seen[h]) return; seen[h] = 1;
        out.push({h: h, l: (a.getAttribute('aria-label') || a.textContent || '').trim()});
      });
      return out;
    }
    window.__lswSetNav = function(m){ navMode = m; fast = 10; tick(true); };
    window.__lswGo = function(h){
      var n = q('[data-lsw-nav]');
      var a = (n && n.querySelector('a[href="' + h + '"]')) || q('a[href="' + h + '"]');
      if (a) a.click();
      else { history.pushState({}, '', h); window.dispatchEvent(new PopStateEvent('popstate')); }
      fast = 6; setTimeout(function(){ tick(true); }, 250);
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
              li: !q('[data-testid="login-button"]'), path: location.pathname};
    }
    var lastKey = '', lastP = 0, lastAt = 0, lastPl = false;
    function tick(force){
      try {
        var s = snap(); s.nav = navItems(markNav());
        var key = JSON.stringify([s.t, s.a, s.art, s.pl, s.li, s.d, s.path, s.nav]);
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
      var next = fast > 0 ? (fast--, 400) : bg ? 5000 : (playing() ? 1000 : 4000);
      setTimeout(loop, next);
    })();
    window.__lswBG = function(b){ bg = b; };
    document.addEventListener('play', function(){ tick(true); }, true);
    document.addEventListener('pause', function(){ tick(true); }, true);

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
      }
      setTimeout(function(){ tick(true); }, 400);
    };
    })();
    """#
}

// MARK: - WebKit delegate

@MainActor
private final class WebDelegate: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
    weak var player: WebPlayer?

    /// Hosts that may load inside the app (Spotify itself + its login providers).
    private static let inApp = ["spotify.com", "spotifycdn.com", "scdn.co", "google.com", "apple.com", "facebook.com", "gstatic.com", "googleapis.com"]

    private static func allowedInApp(_ url: URL) -> Bool {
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
            await UIApplication.shared.open(url)   // external links → Safari
            return .cancel
        }
        return .allow
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        player?.didFinish()
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        webView.reload()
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
