import Foundation
import WebKit
import Observation
import UIKit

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
    private(set) var reportedActive: String?
    private(set) var navSpace: CGFloat?
    private(set) var libOpen = false

    @ObservationIgnored var onState: ((State?) -> Void)?
    @ObservationIgnored private var _webView: WKWebView?
    @ObservationIgnored private let delegate = WebDelegate()

    static let home = URL(string: "https://open.spotify.com/")!
    static let mobileUA = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_6 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.6 Mobile/15E148 Safari/604.1"
    static let desktopUA = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.6 Safari/605.1.15"

    static let fallbackItems = [
        NavItem(href: "/", label: "Start"),
        NavItem(href: "/search", label: "Suche"),
        NavItem(href: "/collection", label: "Bibliothek"),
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

        let wv = WKWebView(frame: .zero, configuration: cfg)
        wv.allowsBackForwardNavigationGestures = true
        wv.navigationDelegate = delegate
        wv.uiDelegate = delegate
        if #available(iOS 16.4, *) { wv.isInspectable = true }
        _webView = wv
        _ = applyMode()
        applyOpacity()
        installScripts()
        wv.load(URLRequest(url: Self.home))
        return wv
    }

    /// Desktop or mobile site. Returns true when the page must reload.
    private func applyMode() -> Bool {
        guard let wv = _webView else { return false }
        let ua = desktop ? Self.desktopUA : Self.mobileUA
        let zoom = desktop ? CGFloat(Appearance.shared.desktopZoom) : 1
        if abs(wv.pageZoom - zoom) > 0.001 { wv.pageZoom = zoom }   // smaller zoom = wider desktop layout
        guard wv.customUserAgent != ua else { return false }
        wv.customUserAgent = ua
        return true
    }

    // MARK: Navigation (native bar → Spotify's own router)

    var displayItems: [NavItem] {
        if desktop { return Self.desktopItems }
        let items = navItems.filter { !Self.isAppPromo($0) }
        return items.isEmpty ? Self.fallbackItems : items
    }

    var activeHref: String? {
        if desktop && libOpen { return "lib" }
        let items = displayItems
        if let r = reportedActive, items.contains(where: { $0.href == r }) { return r }
        return items
            .filter { $0.href.hasPrefix("/") && ($0.href == "/" ? path == "/" : path.hasPrefix($0.href)) }
            .max { $0.href.count < $1.href.count }?.href
    }

    func go(_ href: String) {
        let h = Self.js(href)
        webView.evaluateJavaScript("window.__lswGo ? window.__lswGo(\(h)) : 0; 0", completionHandler: nil)
        if href == "lib" {
            libOpen.toggle()
        } else {
            libOpen = false
            if href.hasPrefix("/") { path = href; reportedActive = nil }
        }
    }

    func reloadPage() { webView.reload() }

    static func isAppPromo(_ i: NavItem) -> Bool {
        i.href.hasPrefix("ext:") || i.href.lowercased().contains("download")
            || i.label.range(of: #"\bapp\b"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    static func icon(for href: String) -> String {
        let h = href.lowercased()
        if h == "/" { return "house.fill" }
        if h.contains("search") { return "magnifyingglass" }
        if h == "lib" || h.contains("collection") || h.contains("library") { return "books.vertical.fill" }
        if h.contains("premium") { return "crown.fill" }
        if h.contains("create") || h.contains("playlist") { return "plus" }
        return "circle.grid.2x2.fill"
    }

    static func label(for item: NavItem) -> String {
        if !item.label.isEmpty { return item.label }
        return (fallbackItems + desktopItems).first { $0.href == item.href }?.label ?? item.href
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
        if desktop { return "off" }                 // desktop site has no bottom bar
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
        let reload = applyMode()
        applyOpacity()
        installScripts()
        if reload {
            navItems = []
            libOpen = false
            webView.reload()
            return
        }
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
        let boot = "window.__lswBoot = {css: \(Self.js(buildCSS())), nav: '\(navMode)', desktop: \(desktop)};"
        ucc.addUserScript(WKUserScript(source: boot + Self.bridgeJS, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        for s in AddonStore.shared.enabledScripts {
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
    }

    fileprivate func handle(_ body: Any) {
        guard let d = body as? [String: Any] else { return }
        if let li = d["li"] as? Bool, li != loggedIn { loggedIn = li }
        if let p = d["path"] as? String, p != path { path = p }
        if let lib = d["lib"] as? Bool, lib != libOpen { libOpen = lib }
        let ah = (d["ah"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        if ah != reportedActive { reportedActive = ah }
        if let ns = (d["ns"] as? NSNumber)?.doubleValue {
            let v: CGFloat? = ns > 20 ? CGFloat(ns) : nil
            if v != navSpace { navSpace = v }
        }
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
    html.lsw-lib [data-lsw-lib] {
      position: fixed !important; left: 0 !important; top: 0 !important; bottom: 0 !important;
      width: 100vw !important; max-width: none !important; min-width: 0 !important;
      z-index: 9999 !important; background: #121212 !important; overflow: auto !important;
    }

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
            html.lsw-lib [data-lsw-lib] { background: #000 !important; }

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
            html.lsw-lib [data-lsw-lib] { background: rgba(10,10,14,.94) !important; }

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
    var boot = window.__lswBoot || {css: '', nav: 'off', desktop: false};
    var H = {}, media = null, pos = null, bg = false, navMode = boot.nav, desktop = !!boot.desktop, fast = 25;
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
      return h || ('#' + i);
    }
    function isBottomBar(n){
      if (!n || n === document.body || n === document.documentElement) return false;
      var r = n.getBoundingClientRect(), W = window.innerWidth, Hh = window.innerHeight;
      if (r.height < 30 || r.height > 170 || r.width < W * 0.7 || r.bottom < Hh - 45) return false;
      if (n.querySelector(BAD)) return false;
      var c = clickables(n); if (c.length < 3 || c.length > 7) return false;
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
    function markNav(){
      var n = q('[data-lsw-nav]');
      if (navMode === 'off') { if (n) n.removeAttribute('data-lsw-nav'); return null; }
      if (!n) n = findNav();
      if (n && n.getAttribute('data-lsw-nav') !== navMode) n.setAttribute('data-lsw-nav', navMode);
      return n;
    }
    function navItems(n){
      if (!n) return [];
      return clickables(n).map(function(e, i){
        var cur = e.getAttribute('aria-current'), sel = e.getAttribute('aria-selected');
        return {h: hrefOf(e, i), l: (e.getAttribute('aria-label') || e.textContent || '').trim(), on: cur === 'page' || cur === 'true' || sel === 'true'};
      });
    }
    window.__lswSetNav = function(m){ navMode = m; fast = 10; tick(true); };

    // --- Desktop site: the left sidebar (Your Library) becomes a full-screen panel ---
    var libOpen = false, libPath = '';
    function findSidebar(){
      var m = q('[data-lsw-lib]'); if (m) return m;
      var c = q('.Root__nav-bar');
      if (!c) {
        var e = document.elementFromPoint(8, window.innerHeight / 2);
        while (e && e !== document.body) {
          var r = e.getBoundingClientRect();
          if (r.left <= 2 && r.width > 40 && r.width < window.innerWidth * 0.6 && r.height > window.innerHeight * 0.5) c = e;
          e = e.parentElement;
        }
      }
      if (c) c.setAttribute('data-lsw-lib', '');
      return c;
    }
    function setLib(open){
      var s = findSidebar();
      if (open && s && s.getBoundingClientRect().width < 150) {
        var b = s.querySelector('button[aria-label*="ibrar" i],button[aria-label*="ibliothek" i]');
        if (b) b.click();
      }
      libOpen = !!(open && s);
      libPath = location.pathname;
      document.documentElement.classList.toggle('lsw-lib', libOpen);
      tick(true);
    }

    window.__lswGo = function(h){
      if (h === 'lib') { setLib(!libOpen); return; }
      if (libOpen) setLib(false);
      var n = q('[data-lsw-nav]'), t = null;
      if (n) { var c = clickables(n); for (var i = 0; i < c.length; i++) if (hrefOf(c[i], i) === h) { t = c[i]; break; } }
      if (!t && h.charAt(0) === '/') t = q('a[href="' + h + '"]');
      if (!t && h === '/') t = q('[data-testid="home-button"]');
      if (t) t.click();
      else if (h.charAt(0) === '/') { history.pushState({}, '', h); window.dispatchEvent(new PopStateEvent('popstate', {state: {}})); }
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
              li: !q('[data-testid="login-button"]'), path: location.pathname, lib: libOpen};
    }
    var lastKey = '', lastP = 0, lastAt = 0, lastPl = false;
    function tick(force){
      try {
        if (libOpen && location.pathname !== libPath) setLibClosedSilently();
        var n = markNav(), items = navItems(n), ah = '';
        for (var i = 0; i < items.length; i++) if (items[i].on) { ah = items[i].h; break; }
        var s = snap();
        s.nav = items.map(function(x){ return {h: x.h, l: x.l}; });
        s.ah = ah;
        s.ns = n ? Math.round(window.innerHeight - n.getBoundingClientRect().top) : 0;
        var key = JSON.stringify([s.t, s.a, s.art, s.pl, s.li, s.d, s.path, s.nav, s.ah, s.ns, s.lib]);
        var expect = lastP + (lastPl ? Date.now() - lastAt : 0);
        if (force || key !== lastKey || Math.abs(s.p - expect) > 2500) {
          lastKey = key; lastP = s.p; lastAt = Date.now(); lastPl = s.pl;
          window.webkit.messageHandlers.lsw.postMessage(s);
        }
      } catch(e){}
    }
    function setLibClosedSilently(){ libOpen = false; document.documentElement.classList.remove('lsw-lib'); }
    // Adaptive: fast right after load/navigation, 1 s while playing, slow when idle or in background.
    (function loop(){
      tick(false);
      var next = fast > 0 ? (fast--, 400) : bg ? 5000 : (playing() ? 1000 : 4000);
      setTimeout(loop, next);
    })();
    window.__lswBG = function(b){ bg = b; };
    document.addEventListener('play', function(){ tick(true); }, true);
    document.addEventListener('pause', function(){ tick(true); }, true);
    window.addEventListener('popstate', function(){ fast = 6; }, true);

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
private final class WebDelegate: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
    weak var player: WebPlayer?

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
