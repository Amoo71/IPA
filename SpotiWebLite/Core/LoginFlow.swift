import Foundation
import Observation
import WebKit
import UIKit

/// Our own login screen drives Spotify's real login page (accounts.spotify.com) in a web view:
/// it types the details in, presses the buttons and reports what Spotify asks for next.
/// The password stays in memory only for the attempt and goes nowhere but Spotify's page.
/// Captchas and Google/Apple/Facebook logins are shown on Spotify's page itself.
@MainActor
@Observable
final class LoginFlow: NSObject {
    static let shared = LoginFlow()

    enum Stage: Equatable { case idle, working, code, failed(String), done }

    private(set) var stage: Stage = .idle
    /// Spotify's own page is shown (captcha, other login methods, anything unexpected).
    var showPage = false
    /// Settings asked for the login screen (e.g. after logging out).
    var requested = false

    @ObservationIgnored private var user = ""
    @ObservationIgnored private var pass = ""
    @ObservationIgnored private var code = ""
    @ObservationIgnored private var poller: Task<Void, Never>?
    @ObservationIgnored private var startedAt = Date()
    @ObservationIgnored private var _webView: WKWebView?

    static let loginURL = URL(string: "https://accounts.spotify.com/login?allow_password=1&continue=https%3A%2F%2Fopen.spotify.com%2F")!

    var webView: WKWebView {
        if let w = _webView { return w }
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .default()           // same cookies as the player
        let wv = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 700), configuration: cfg)
        wv.customUserAgent = WebPlayer.mobileUA
        wv.navigationDelegate = self
        wv.uiDelegate = self
        wv.isOpaque = false
        wv.backgroundColor = .black
        _webView = wv
        return wv
    }

    var busy: Bool { stage == .working }

    static func hasSession() async -> Bool {
        let cookies = await WKWebsiteDataStore.default().httpCookieStore.allCookies()
        return cookies.contains { $0.name == "sp_dc" && !$0.value.isEmpty && $0.domain.lowercased().contains("spotify.com") }
    }

    // MARK: Actions

    func start(user: String, password: String) {
        guard Once.allow("login", every: 1.5) else { return }
        self.user = user.trimmingCharacters(in: .whitespacesAndNewlines)
        pass = password
        code = ""
        UserDefaults.standard.set(self.user, forKey: "login.user")
        stage = .working
        startedAt = Date()
        webView.load(URLRequest(url: Self.loginURL))
        poll()
    }

    func submit(code c: String) {
        code = c.filter(\.isNumber)
        stage = .working
        startedAt = Date()
        poll()
    }

    /// Spotify's page itself – for Google, Apple, Facebook, phone number, captchas.
    func openPage() {
        if webView.url?.host?.contains("spotify.com") != true || stage == .idle || stage == .done {
            webView.load(URLRequest(url: URL(string: "https://accounts.spotify.com/login?continue=https%3A%2F%2Fopen.spotify.com%2F")!))
        }
        showPage = true
        poll()
    }

    func closePage() {
        showPage = false
        if stage == .working { stage = .idle }
    }

    func cancel() {
        poller?.cancel()
        poller = nil
        pass = ""; code = ""
        stage = .idle
        showPage = false
    }

    func skip() {
        UserDefaults.standard.set(true, forKey: "login.skipped")
        cancel()
        requested = false
    }

    // MARK: Driving Spotify's page

    private func poll() {
        poller?.cancel()
        poller = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 450_000_000)
                guard let self, !Task.isCancelled else { return }
                if await self.step() { return }
            }
        }
    }

    /// One look at the page. Returns true when finished.
    private func step() async -> Bool {
        if await Self.hasSession() {
            finish()
            return true
        }
        let auto = stage == .working && !showPage
        let args: [String: Any] = ["u": user, "p": pass, "c": code, "auto": auto]
        let result = try? await webView.callAsyncJavaScript(Self.stepJS, arguments: args, in: nil, contentWorld: .defaultClient)
        let d = result as? [String: Any] ?? [:]
        let s = d["s"] as? String ?? ""
        let e = (d["e"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        switch s {
        case "challenge":
            showPage = true                         // a captcha only the user can solve
        case "code":
            if stage == .working, code.isEmpty { stage = .code }
        case "error":
            if stage == .working {
                stage = .failed(e.isEmpty ? L("Spotify didn't accept the login.", "Spotify hat den Login nicht angenommen.") : e)
                code = ""
            }
        default:
            break
        }
        // Spotify wants something we don't understand → show its page instead of waiting forever.
        if stage == .working, !showPage, Date().timeIntervalSince(startedAt) > 25 {
            showPage = true
        }
        let idle: Bool
        switch stage {
        case .idle, .failed: idle = true
        default: idle = false
        }
        return idle && !showPage
    }

    private func finish() {
        poller?.cancel()
        poller = nil
        pass = ""; code = ""
        showPage = false
        stage = .done
        requested = false
        UserDefaults.standard.set(false, forKey: "login.skipped")
        Task { await SessionBackup.save() }
        WebPlayer.shared.reloadAfterLogin()
        // free the login page (it is a full web process)
        _webView?.stopLoading()
        _webView?.navigationDelegate = nil
        _webView = nil
    }

    /// Runs in Spotify's login page: fills in what it asks for and presses its button.
    /// Answers {s: done|challenge|code|error|wait|manual, e: message}.
    private static let stepJS = #"""
    var vis = function(e){ if (!e) return false; var r = e.getBoundingClientRect(); return r.width > 0 && r.height > 0 && getComputedStyle(e).visibility !== 'hidden'; };
    var all = function(s){ return Array.prototype.filter.call(document.querySelectorAll(s), vis); };
    var one = function(s){ return all(s)[0] || null; };
    var setVal = function(el, v){
      if (!el || el.value === v) return;
      var proto = el instanceof HTMLTextAreaElement ? HTMLTextAreaElement.prototype : HTMLInputElement.prototype;
      Object.getOwnPropertyDescriptor(proto, 'value').set.call(el, v);
      el.dispatchEvent(new Event('input', {bubbles: true}));
      el.dispatchEvent(new Event('change', {bubbles: true}));
    };
    var host = location.hostname;
    if (/(^|\.)open\.spotify\.com$/.test(host)) return {s: 'done'};
    if (/challenge/.test(host) || one('iframe[src*="recaptcha"],iframe[src*="hcaptcha"],iframe[src*="challenge"],iframe[title*="captcha" i]')) return {s: 'challenge'};
    if (!auto) return {s: 'manual'};
    var now = Date.now(), last = window.__lswLoginAt || 0;
    var errEl = one('[data-encore-id="banner"],[role="alert"],[data-testid*="error" i],[aria-live="assertive"]');
    var err = errEl ? (errEl.innerText || '').trim().slice(0, 200) : '';
    var failed = !!err && last > 0 && now - last > 1500;
    var press = function(b){ if (!b || now - last < 2500) return false; window.__lswLoginAt = now; b.click(); return true; };
    var submit = function(){ return one('#login-button,button[data-testid="login-button"],button[type="submit"]'); };

    var codes = all('input[autocomplete="one-time-code"],input[data-testid*="otp" i],input[name*="code" i],input[id*="code" i]');
    if (codes.length) {
      if (!c) return {s: 'code', e: err};
      if (failed) return {s: 'error', e: err};
      if (codes.length >= 4 && codes.every(function(x){ return x.maxLength === 1; })) {
        for (var i = 0; i < codes.length && i < c.length; i++) setVal(codes[i], c.charAt(i));
      } else setVal(codes[0], c);
      press(submit());
      return {s: 'wait'};
    }
    var userEl = one('#login-username,input[name="username"],input[autocomplete="username"],input[type="email"]');
    var passEl = one('#login-password,input[name="password"],input[type="password"]');
    if (passEl || userEl) {
      if (failed) return {s: 'error', e: err};
      if (userEl && userEl.value !== u) setVal(userEl, u);
      if (passEl && p && passEl.value !== p) setVal(passEl, p);
      press(submit());
      return {s: 'wait'};
    }
    // Spotify offers a code first: take the password route
    var pw = all('button,a').filter(function(b){ return /password|passwort/i.test(b.textContent || ''); })[0];
    if (pw && p && press(pw)) return {s: 'wait'};
    return {s: failed ? 'error' : 'wait', e: err};
    """#
}

extension LoginFlow: WKNavigationDelegate, WKUIDelegate {
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let url = navigationAction.request.url, let scheme = url.scheme?.lowercased() else { return .cancel }
        return ["https", "http", "about", "blob", "data"].contains(scheme) ? .allow : .cancel   // no jumps into other apps
    }

    /// Google/Apple/Facebook open popups: keep them in the same page.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = navigationAction.request.url { webView.load(URLRequest(url: url)) }
        return nil
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { webView.reload() }
}
