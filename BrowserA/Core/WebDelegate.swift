import Foundation
import SwiftUI
import UIKit
import WebKit

@MainActor
final class WebDelegate: NSObject, WKNavigationDelegate, WKUIDelegate {
    static let shared = WebDelegate()

    private var trusted: Set<String> = []          // certificates the user accepted by hand (until the app closes)
    func trust(_ host: String) { trusted.insert(host) }

    /// Opens links in the browser instead of jumping into installed apps.
    private static let stay = WKNavigationActionPolicy(rawValue: WKNavigationActionPolicy.allow.rawValue + 2) ?? .allow

    // MARK: Navigation

    func webView(_ wv: WKWebView, decidePolicyFor a: WKNavigationAction, preferences p: WKWebpagePreferences) async -> (WKNavigationActionPolicy, WKWebpagePreferences) {
        guard let url = a.request.url, let scheme = url.scheme?.lowercased(), let tab = Browser.shared.tab(of: wv) else { return (.allow, p) }
        let main = a.targetFrame?.isMainFrame == true
        switch scheme {
        case "http", "https": break
        case "about", "blob", "data", "file", "javascript", "webkit-extension", "safari-web-extension":
            return (a.shouldPerformDownload ? .download : .allow, p)
        case "magnet":
            Torrents.shared.add(url.absoluteString)
            return (.cancel, p)
        default:
            // tel:, mailto:, app links – only after a tap, never by the page alone
            if a.navigationType == .linkActivated || (main && Once.allow("ext." + scheme, every: 4)) { await Self.outside(url) }
            return (.cancel, p)
        }
        if a.request.httpMethod == "POST" {
            if tab.posts.count > 40 { tab.posts.removeAll() }
            tab.posts.insert(url.absoluteString)
        } else { tab.posts.remove(url.absoluteString) }

        if a.shouldPerformDownload, a.request.httpMethod != "POST" {
            await Downloads.shared.start(url, from: wv)
            return (.cancel, p)
        }
        p.allowsContentJavaScript = SiteStore.shared.js(main ? url : tab.url)
        p.preferredContentMode = .mobile           // the page width is ours to set (several desktop modes)
        guard main else { return (Self.stay, p) }

        // browser name for this site; a page that was already asked for with the wrong one is asked for again
        let mode = SiteStore.shared.mode(url), agent = mode.userAgent
        if (wv.customUserAgent ?? "") != agent {
            wv.customUserAgent = agent
            if a.request.httpMethod == "GET" || a.request.httpMethod == nil, a.navigationType != .backForward, a.navigationType != .formSubmitted, a.sourceFrame.isMainFrame || a.navigationType == .other {
                var r = a.request
                r.url = DesktopLinks.fix(url, mode)
                r.setValue(nil, forHTTPHeaderField: "User-Agent")
                wv.load(r)
                return (.cancel, p)
            }
        }
        return (Self.stay, p)
    }

    func webView(_ wv: WKWebView, decidePolicyFor r: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        guard let url = r.response.url else { return .allow }
        let http = r.response as? HTTPURLResponse
        let attached = (http?.value(forHTTPHeaderField: "Content-Disposition") ?? "").lowercased().hasPrefix("attachment")
        guard attached || !r.canShowMIMEType else { return .allow }
        let posted = Browser.shared.tab(of: wv)?.posts.contains(url.absoluteString) ?? false
        guard url.scheme?.hasPrefix("http") == true, !posted else { return .download }
        // our own engine: several connections, resumable
        await Downloads.shared.start(url, from: wv, name: r.response.suggestedFilename, size: r.response.expectedContentLength)
        if let t = Browser.shared.tab(of: wv), wv.url == nil, wv.backForwardList.currentItem == nil { t.home() }     // a tab opened only for the file
        return .cancel
    }

    func webView(_ wv: WKWebView, navigationAction a: WKNavigationAction, didBecome d: WKDownload) { Downloads.shared.take(d, a.request.url) }
    func webView(_ wv: WKWebView, navigationResponse r: WKNavigationResponse, didBecome d: WKDownload) { Downloads.shared.take(d, r.response.url) }

    func webView(_ wv: WKWebView, didCommit n: WKNavigation!) { Browser.shared.tab(of: wv)?.committed() }
    func webView(_ wv: WKWebView, didFinish n: WKNavigation!) { Browser.shared.tab(of: wv)?.finished() }
    func webView(_ wv: WKWebView, didFailProvisionalNavigation n: WKNavigation!, withError e: Error) { failed(wv, e) }
    func webView(_ wv: WKWebView, didFail n: WKNavigation!, withError e: Error) { failed(wv, e) }

    private func failed(_ wv: WKWebView, _ error: Error) {
        let e = error as NSError
        // stopped, replaced by a newer page, or handed to the download engine
        if e.code == NSURLErrorCancelled || (e.domain == "WebKitErrorDomain" && [102, 204].contains(e.code)) { return }
        guard let t = Browser.shared.tab(of: wv) else { return }
        let url = (e.userInfo[NSURLErrorFailingURLErrorKey] as? URL) ?? t.url
        let bad = [NSURLErrorServerCertificateUntrusted, NSURLErrorServerCertificateHasBadDate, NSURLErrorServerCertificateHasUnknownRoot,
                   NSURLErrorServerCertificateNotYetValid, NSURLErrorSecureConnectionFailed].contains(e.code)
        let off = [NSURLErrorNotConnectedToInternet, NSURLErrorNetworkConnectionLost, NSURLErrorDataNotAllowed].contains(e.code)
        t.failure = .init(text: e.localizedDescription, url: url, certificate: bad, offline: off)
    }

    func webViewWebContentProcessDidTerminate(_ wv: WKWebView) {
        guard let t = Browser.shared.tab(of: wv) else { return }
        t.crashes = t.crashes.filter { Date().timeIntervalSince($0) < 60 } + [Date()]
        if t.id != Browser.shared.currentID { t.saved = wv.interactionState as? Data; t.drop() }           // comes back when it's looked at
        else if t.crashes.count < 3 { wv.reload() }
        else { t.failure = .init(text: L("This page needs too much memory and was closed by iOS.", "Diese Seite braucht zu viel Speicher und wurde von iOS geschlossen."), url: t.url) }
    }

    func webView(_ wv: WKWebView, respondTo c: URLAuthenticationChallenge) async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        let space = c.protectionSpace
        switch space.authenticationMethod {
        case NSURLAuthenticationMethodServerTrust:
            if trusted.contains(space.host), let t = space.serverTrust { return (.useCredential, URLCredential(trust: t)) }
            return (.performDefaultHandling, nil)
        case NSURLAuthenticationMethodHTTPBasic, NSURLAuthenticationMethodHTTPDigest, NSURLAuthenticationMethodNTLM:
            guard c.previousFailureCount < 3, let r = await Dialogs.login(space.host, space.realm ?? "") else { return (.cancelAuthenticationChallenge, nil) }
            return (.useCredential, URLCredential(user: r.0, password: r.1, persistence: .forSession))
        default: return (.performDefaultHandling, nil)
        }
    }

    static func outside(_ url: URL) async {
        guard UIApplication.shared.canOpenURL(url) || true, await Dialogs.confirm(L("Open another app?", "Andere App öffnen?"), url.absoluteString.prefix(120) + "") else { return }
        if !(await UIApplication.shared.open(url)) { Toast.show(L("No app for this link", "Keine App für diesen Link"), icon: "app.dashed") }
    }

    // MARK: Windows, dialogs, permissions

    func webView(_ wv: WKWebView, createWebViewWith c: WKWebViewConfiguration, for a: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        guard let from = Browser.shared.tab(of: wv) else { return nil }
        if let u = a.request.url, u.scheme?.lowercased() == "magnet" { Torrents.shared.add(u.absoluteString); return nil }
        return Browser.shared.popup(c, from: from)
    }
    func webViewDidClose(_ wv: WKWebView) { if let t = Browser.shared.tab(of: wv) { Browser.shared.close(t); if let p = t.parent { Browser.shared.select(p) } } }

    func webView(_ wv: WKWebView, runJavaScriptAlertPanelWithMessage m: String, initiatedByFrame f: WKFrameInfo) async { await Dialogs.alert(f.securityOrigin.host, m) }
    func webView(_ wv: WKWebView, runJavaScriptConfirmPanelWithMessage m: String, initiatedByFrame f: WKFrameInfo) async -> Bool { await Dialogs.confirm(f.securityOrigin.host, m) }
    func webView(_ wv: WKWebView, runJavaScriptTextInputPanelWithPrompt m: String, defaultText d: String?, initiatedByFrame f: WKFrameInfo) async -> String? { await Dialogs.prompt(f.securityOrigin.host, m, d ?? "") }

    func webView(_ wv: WKWebView, decideMediaCapturePermissionsFor o: WKSecurityOrigin, initiatedBy f: WKFrameInfo, type: WKMediaCaptureType) async -> WKPermissionDecision { .prompt }

    /// Long press on a link: our entries on top of WebKit's own (copy, share, save picture …).
    func webView(_ wv: WKWebView, contextMenuConfigurationForElement e: WKContextMenuElementInfo, completionHandler done: @escaping (UIContextMenuConfiguration?) -> Void) {
        guard let url = e.linkURL else { done(nil); return }
        done(UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { suggested in
            func item(_ t: String, _ i: String, _ f: @escaping @MainActor () -> Void) -> UIAction { UIAction(title: t, image: UIImage(systemName: i)) { _ in MainActor.assumeIsolated { f() } } }
            let parent = Browser.shared.tab(of: wv)
            var own: [UIMenuElement] = [
                item(L("Open in new tab", "In neuem Tab öffnen"), "plus.square.on.square") { Browser.shared.newTab(url, parent: parent) },
                item(L("Open in background", "Im Hintergrund öffnen"), "square.stack.3d.down.right") { Browser.shared.newTab(url, background: true, parent: parent) },
                item(L("Open in private tab", "In privatem Tab öffnen"), "eyeglasses") { Browser.shared.newTab(url, isPrivate: true, parent: parent) },
                item(L("Download", "Laden"), "arrow.down.circle") { Task { await Downloads.shared.start(url, from: wv) } },
            ]
            if url.scheme?.lowercased() == "magnet" { own = [item(L("Download torrent", "Torrent laden"), "arrow.down.circle") { Torrents.shared.add(url.absoluteString) }] }
            return UIMenu(children: [UIMenu(options: .displayInline, children: own)] + suggested)
        })
    }
}

/// Simple system dialogs, one after another. Never lost: without a screen the answer is "no".
@MainActor
enum Dialogs {
    static var top: UIViewController? {
        var v = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first?.rootViewController
        while let n = v?.presentedViewController, !n.isBeingDismissed { v = n }
        return v
    }
    private static var last: Task<Void, Never>?

    private static func show<T>(_ no: T, _ build: @escaping (UIAlertController, @escaping (T) -> Void) -> Void, _ title: String, _ text: String) async -> T {
        let before = last
        let t = Task { () -> T in
            await before?.value
            return await withCheckedContinuation { c in
                guard let host = top, !(host is UIAlertController) else { c.resume(returning: no); return }
                var done = false
                let a = UIAlertController(title: title, message: String(text.prefix(1500)), preferredStyle: .alert)
                build(a) { v in if !done { done = true; c.resume(returning: v) } }
                host.present(a, animated: true)
            }
        }
        last = Task { _ = await t.value }
        return await t.value
    }

    static func alert(_ title: String, _ text: String) async {
        await show((), { a, r in a.addAction(UIAlertAction(title: "OK", style: .default) { _ in r(()) }) }, title, text)
    }
    static func confirm(_ title: String, _ text: String, ok: String = "OK", danger: Bool = false) async -> Bool {
        await show(false, { a, r in
            a.addAction(UIAlertAction(title: L("Cancel", "Abbrechen"), style: .cancel) { _ in r(false) })
            a.addAction(UIAlertAction(title: ok, style: danger ? .destructive : .default) { _ in r(true) })
        }, title, text)
    }
    static func prompt(_ title: String, _ text: String, _ value: String) async -> String? {
        await show(nil, { a, r in
            a.addTextField { $0.text = value }
            a.addAction(UIAlertAction(title: L("Cancel", "Abbrechen"), style: .cancel) { _ in r(nil) })
            a.addAction(UIAlertAction(title: "OK", style: .default) { _ in r(a.textFields?.first?.text ?? "") })
        }, title, text)
    }
    static func login(_ host: String, _ realm: String) async -> (String, String)? {
        await show(nil, { a, r in
            a.addTextField { $0.placeholder = L("User", "Benutzer"); $0.textContentType = .username; $0.autocapitalizationType = .none }
            a.addTextField { $0.placeholder = L("Password", "Passwort"); $0.isSecureTextEntry = true; $0.textContentType = .password }
            a.addAction(UIAlertAction(title: L("Cancel", "Abbrechen"), style: .cancel) { _ in r(nil) })
            a.addAction(UIAlertAction(title: L("Log in", "Anmelden"), style: .default) { _ in r((a.textFields?[0].text ?? "", a.textFields?[1].text ?? "")) })
        }, host, realm)
    }
}
