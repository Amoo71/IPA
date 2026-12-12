import Foundation
import WebKit
import Observation
import UIKit

/// Hosts the official Spotify web player (open.spotify.com) in a WKWebView and
/// controls it from LiteSpot's native UI. Nothing is bypassed: playback, login and
/// ads are exactly what Spotify's web player does. We only read now-playing info and
/// press its buttons (or its own Media Session handlers), plus optional CSS theming.
@MainActor
@Observable
final class SpotifyWebEngine {
    static let shared = SpotifyWebEngine()

    struct State: Equatable {
        var title: String
        var artist: String
        var album: String
        var artwork: URL?
        var playing: Bool
        var positionMs: Int
        var durationMs: Int
    }

    private(set) var activated = false
    private(set) var loggedIn = false
    private(set) var state: State?
    private(set) var canGoBack = false

    /// Glass theme: transparent page background so the app's animated theme shows through.
    var glassTheme: Bool = UserDefaults.standard.object(forKey: "web.glass") as? Bool ?? true {
        didSet { UserDefaults.standard.set(glassTheme, forKey: "web.glass"); applyCSS() }
    }
    /// User-supplied CSS (e.g. a Spotify userstyle).
    var customCSS: String = UserDefaults.standard.string(forKey: "web.css") ?? "" {
        didSet { UserDefaults.standard.set(customCSS, forKey: "web.css"); applyCSS() }
    }

    @ObservationIgnored var onState: ((State) -> Void)?
    @ObservationIgnored private var _webView: WKWebView?
    @ObservationIgnored private let delegate = WebDelegate()
    @ObservationIgnored private var autoplayPending = false

    static let home = URL(string: "https://open.spotify.com/")!

    var webView: WKWebView {
        if let w = _webView { return w }
        let w = makeWebView()
        _webView = w
        return w
    }

    /// Loads the web player on first use only (saves battery and data until needed).
    func activate() {
        guard !activated else { return }
        activated = true
        _ = webView
    }

    private func makeWebView() -> WKWebView {
        delegate.engine = self
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .default()            // keeps the Spotify login
        cfg.allowsInlineMediaPlayback = true
        cfg.mediaTypesRequiringUserActionForPlayback = []
        cfg.allowsAirPlayForMediaPlayback = true
        let ucc = WKUserContentController()
        ucc.addUserScript(WKUserScript(source: Self.bridgeJS, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        ucc.add(delegate, name: "litespot")
        cfg.userContentController = ucc

        let wv = WKWebView(frame: .zero, configuration: cfg)
        wv.customUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_6 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.6 Mobile/15E148 Safari/604.1"
        wv.isOpaque = false
        wv.backgroundColor = .clear
        wv.scrollView.backgroundColor = .clear
        wv.allowsBackForwardNavigationGestures = true
        if #available(iOS 16.4, *) { wv.isInspectable = true }
        wv.navigationDelegate = delegate
        wv.uiDelegate = delegate
        wv.load(URLRequest(url: Self.home))
        return wv
    }

    /// Releases the web player (and its WebContent process) when nothing is playing.
    func suspendIfIdle() {
        guard activated, state?.playing != true, let wv = _webView else { return }
        wv.configuration.userContentController.removeScriptMessageHandler(forName: "litespot")
        wv.stopLoading()
        wv.removeFromSuperview()
        _webView = nil
        activated = false
        state = nil
    }

    // MARK: Navigation

    func goHome() { activate(); webView.load(URLRequest(url: Self.home)) }
    func back() { if webView.canGoBack { webView.goBack() } }
    func reload() { activate(); webView.reload() }

    /// Open a Spotify URI (track/album/playlist/artist) in the web player and press play.
    func play(uri: String) {
        activate()
        let parts = uri.split(separator: ":")
        guard parts.count >= 3, parts[0] == "spotify",
              let url = URL(string: "https://open.spotify.com/\(parts[1])/\(parts[2])") else { return }
        autoplayPending = true
        webView.load(URLRequest(url: url))
    }

    // MARK: Commands (play, pause, toggle, next, prev, seek, shuffle, repeat)

    func command(_ c: String, _ arg: Int = 0) {
        guard activated else { return }
        webView.evaluateJavaScript("window.__lsCmd && window.__lsCmd('\(c)', \(arg)); 0", completionHandler: nil)
    }

    // MARK: CSS theming

    func applyCSS() {
        guard let wv = _webView else { return }
        var css = ""
        if glassTheme { css += Self.glassCSS }
        css += "\n" + customCSS
        guard let data = try? JSONSerialization.data(withJSONObject: [css]),
              let arr = String(data: data, encoding: .utf8) else { return }
        wv.evaluateJavaScript("window.__lsCSS && window.__lsCSS(\(arr)[0]); 0", completionHandler: nil)
    }

    // MARK: Delegate callbacks

    fileprivate func didFinishLoad() {
        canGoBack = webView.canGoBack
        applyCSS()
        if autoplayPending {
            autoplayPending = false
            command("playPage")
        }
    }

    fileprivate func handle(_ body: Any) {
        guard let d = body as? [String: Any] else { return }
        if let li = d["li"] as? Bool, li != loggedIn { loggedIn = li }
        if canGoBack != webView.canGoBack { canGoBack = webView.canGoBack }
        let s = State(
            title: d["t"] as? String ?? "",
            artist: d["a"] as? String ?? "",
            album: d["al"] as? String ?? "",
            artwork: (d["art"] as? String).flatMap { $0.isEmpty ? nil : URL(string: $0) },
            playing: d["pl"] as? Bool ?? false,
            positionMs: (d["p"] as? NSNumber)?.intValue ?? 0,
            durationMs: (d["d"] as? NSNumber)?.intValue ?? 0
        )
        guard !s.title.isEmpty else { return }
        if s != state { state = s }
        onState?(s)
    }

    // MARK: Injected scripts

    /// Glass look: page backgrounds become transparent / frosted so LiteSpot's theme shows.
    static let glassCSS = """
    html, body, #main, .Root, .Root__top-container, main, [data-testid="root"],
    [data-testid="topbar-background"], [data-testid="background-image"] { background: transparent !important; }
    [data-testid="now-playing-bar"], [data-testid="mobile-now-playing-bar"], nav, header { background: rgba(12,12,16,0.55) !important; }
    *, *::before, *::after { -webkit-backdrop-filter: none !important; backdrop-filter: none !important; }
    """

    static let bridgeJS = #"""
    (function(){
    if (window.__ls) return; window.__ls = true;
    var H = {}, media = null, pos = null;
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
    function snap(){
      var m = navigator.mediaSession && navigator.mediaSession.metadata;
      var title = m && m.title ? m.title : tx('[data-testid="context-item-info-title"]');
      var artist = m && m.artist ? m.artist : tx('[data-testid="context-item-info-artist"]');
      var album = m && m.album ? m.album : '';
      var art = '';
      if (m && m.artwork && m.artwork.length) art = m.artwork[m.artwork.length-1].src;
      else { var i = q('[data-testid="cover-art-image"]'); if (i) art = i.src || ''; }
      var pl = playing(), d = 0, p = 0;
      if (pos && pos.d) { d = pos.d*1000; p = (pos.p + (pl ? (Date.now()-pos.at)/1000*pos.r : 0))*1000; }
      else if (media && isFinite(media.duration) && media.duration > 0) { d = media.duration*1000; p = media.currentTime*1000; }
      else { d = t2ms(tx('[data-testid="playback-duration"]')); p = t2ms(tx('[data-testid="playback-position"]')); }
      return {t:title, a:artist, al:album, art:art, pl:pl, p:Math.round(p), d:Math.round(d), li: !q('[data-testid="login-button"]')};
    }
    var last = '';
    function tick(force){
      try {
        var s = snap();
        var key = JSON.stringify([s.t, s.a, s.art, s.pl, s.li, Math.round(s.p/3000), s.d]);
        if (force || key !== last) { last = key; window.webkit.messageHandlers.litespot.postMessage(s); }
      } catch(e){}
    }
    function click(id){ var b = q('[data-testid="'+id+'"]'); if (b) { b.click(); return true; } return false; }
    function act(a, extra){
      var h = H[a]; if (!h) return false;
      try { var d = {action: a}; if (extra) for (var k in extra) d[k] = extra[k]; h(d); return true; } catch(e){ return false; }
    }
    window.__lsCmd = function(c, arg){
      switch(c){
        case 'play': if (!playing()) { act('play') || click('control-button-playpause'); } break;
        case 'pause': if (playing()) { act('pause') || click('control-button-playpause'); } break;
        case 'toggle': if (playing()) { act('pause') || click('control-button-playpause'); } else { act('play') || click('control-button-playpause'); } break;
        case 'next': act('nexttrack') || click('control-button-skip-forward'); break;
        case 'prev': act('previoustrack') || click('control-button-skip-back'); break;
        case 'seek': if (!act('seekto', {seekTime: arg/1000, fastSeek: false}) && media) media.currentTime = arg/1000; break;
        case 'shuffle': click('control-button-shuffle'); break;
        case 'repeat': click('control-button-repeat'); break;
        case 'playPage':
          var n = 0;
          (function tryPlay(){
            var b = q('[data-testid="action-bar-row"] [data-testid="play-button"]') || q('main [data-testid="play-button"]') || q('[data-testid="play-button"]');
            if (b) b.click(); else if (n++ < 20) setTimeout(tryPlay, 400);
          })();
          break;
      }
      setTimeout(function(){ tick(true); }, 400);
    };
    window.__lsCSS = function(css){
      var el = document.getElementById('litespot-css');
      if (!el) { el = document.createElement('style'); el.id = 'litespot-css'; (document.head || document.documentElement).appendChild(el); }
      el.textContent = css;
    };
    (function loop(){ tick(false); setTimeout(loop, playing() ? 1000 : 6000); })();
    document.addEventListener('play', function(){ tick(true); }, true);
    document.addEventListener('pause', function(){ tick(true); }, true);
    })();
    """#
}

// MARK: - WebKit delegate (separate NSObject so the engine can stay a plain @Observable class)

@MainActor
private final class WebDelegate: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
    weak var engine: SpotifyWebEngine?

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        engine?.handle(message.body)
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let url = navigationAction.request.url, let scheme = url.scheme?.lowercased() else { return .cancel }
        if scheme == "about" || scheme == "blob" || scheme == "data" { return .allow }
        guard scheme == "https" || scheme == "http" else { return .cancel }   // no jumping to the Spotify app
        if let host = url.host, host.hasSuffix("apps.apple.com") || host.hasSuffix("itunes.apple.com") { return .cancel }
        return .allow
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        engine?.didFinishLoad()
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        webView.reload()
    }

    // Login popups (Apple/Google/Facebook) open in the same view.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if navigationAction.targetFrame == nil { webView.load(navigationAction.request) }
        return nil
    }
}
