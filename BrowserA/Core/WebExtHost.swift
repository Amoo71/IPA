import Foundation
import Observation
import UIKit
import WebKit

/// Real browser extensions (Chrome / Firefox / Safari format) with background scripts, menus and blocking rules.
/// Needs iOS 18.4; on older systems the simple version in ExtensionBridge is used.
@MainActor
enum WebExtHost {
    nonisolated static var available: Bool { if #available(iOS 18.4, *) { return true }; return false }

    static func attach(_ c: WKWebViewConfiguration) { if #available(iOS 18.4, *) { c.webExtensionController = WebExt.shared.controller } }
    static func opened(_ t: Tab) { if #available(iOS 18.4, *) { WebExt.shared.controller.didOpenTab(WebExt.tab(t)) } }
    static func closed(_ t: Tab) { if #available(iOS 18.4, *), let e = t.ext as? ExtTab { WebExt.shared.controller.didCloseTab(e, windowIsClosing: false); t.ext = nil } }
    static func activated(_ t: Tab, _ old: Tab) { if #available(iOS 18.4, *) { WebExt.shared.controller.didActivateTab(WebExt.tab(t), previousActiveTab: WebExt.tab(old)) } }
    static func changed(_ t: Tab, title: Bool) { if #available(iOS 18.4, *) { WebExt.shared.controller.didChangeTabProperties(title ? .title : [.URL, .loading], for: WebExt.tab(t)) } }
    /// Loads / unloads what was switched on or off.
    static func sync() { if #available(iOS 18.4, *) { Task { await WebExt.shared.sync() } } }
    static func problem(_ key: String) -> String? { if #available(iOS 18.4, *) { return WebExt.shared.problems[key] }; return nil }
    /// The extension's button was tapped: opens its menu. False = there is none.
    static func press(_ key: String) -> Bool { if #available(iOS 18.4, *) { return WebExt.shared.press(key) }; return false }
    static func running(_ key: String) -> Bool { if #available(iOS 18.4, *) { return WebExt.shared.contexts[key] != nil }; return false }
}

@available(iOS 18.4, *)
@MainActor
final class ExtTab: NSObject, WKWebExtensionTab {
    weak var tab: Tab?
    init(_ t: Tab) { tab = t }

    func window(for c: WKWebExtensionContext) -> (any WKWebExtensionWindow)? { WebExt.shared.window }
    func indexInWindow(for c: WKWebExtensionContext) -> Int { Browser.shared.shownTabs.firstIndex { $0 === tab } ?? 0 }
    func webView(for c: WKWebExtensionContext) -> WKWebView? { tab?.web }
    func title(for c: WKWebExtensionContext) -> String? { tab?.title }
    func url(for c: WKWebExtensionContext) -> URL? { tab?.url }
    func isLoadingComplete(for c: WKWebExtensionContext) -> Bool { !(tab?.loading ?? false) }
    func isSelected(for c: WKWebExtensionContext) -> Bool { tab?.id == Browser.shared.currentID }
    func isPlayingAudio(for c: WKWebExtensionContext) -> Bool { tab?.playing ?? false }
    func loadURL(_ url: URL, for c: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) { tab?.load(url); completionHandler(nil) }
    func reload(fromOrigin: Bool, for c: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) { tab?.reload(); completionHandler(nil) }
    func goBack(for c: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) { tab?.web?.goBack(); completionHandler(nil) }
    func goForward(for c: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) { tab?.web?.goForward(); completionHandler(nil) }
    func activate(for c: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) { if let tab { Browser.shared.select(tab.id) }; completionHandler(nil) }
    func close(for c: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) { if let tab { Browser.shared.close(tab) }; completionHandler(nil) }
    func shouldGrantPermissionsOnUserGesture(for c: WKWebExtensionContext) -> Bool { true }
}

@available(iOS 18.4, *)
@MainActor
final class ExtWindow: NSObject, WKWebExtensionWindow {
    func tabs(for c: WKWebExtensionContext) -> [any WKWebExtensionTab] { Browser.shared.shownTabs.map(WebExt.tab) }
    func activeTab(for c: WKWebExtensionContext) -> (any WKWebExtensionTab)? { WebExt.tab(Browser.shared.current) }
    func windowType(for c: WKWebExtensionContext) -> WKWebExtension.WindowType { .normal }
    func windowState(for c: WKWebExtensionContext) -> WKWebExtension.WindowState { .fullscreen }
    func isPrivate(for c: WKWebExtensionContext) -> Bool { Browser.shared.current.isPrivate }
    func frame(for c: WKWebExtensionContext) -> CGRect { UIScreen.main.bounds }
}

@available(iOS 18.4, *)
@MainActor
@Observable
final class WebExt: NSObject, WKWebExtensionControllerDelegate {
    static let shared = WebExt()

    @ObservationIgnored let controller = WKWebExtensionController(configuration: .default())
    @ObservationIgnored let window = ExtWindow()
    private(set) var contexts: [String: WKWebExtensionContext] = [:]
    private(set) var problems: [String: String] = [:]
    @ObservationIgnored private var busy = false
    @ObservationIgnored private var again = false

    override init() {
        super.init()
        controller.delegate = self
        controller.didOpenWindow(window)
        controller.didFocusWindow(window)
    }

    static func tab(_ t: Tab) -> ExtTab {
        if let e = t.ext as? ExtTab { return e }
        let e = ExtTab(t)
        t.ext = e
        return e
    }

    func sync() async {
        if busy { again = true; return }
        busy = true
        defer { busy = false; if again { again = false; Task { await sync() } } }
        let want = AddonStore.shared.addons.filter { $0.kind == .extensionPack && $0.enabled }
        for (k, c) in contexts where !want.contains(where: { $0.key == k }) { try? controller.unload(c); contexts[k] = nil }
        for a in want where contexts[a.key] == nil {
            do {
                guard let folder = AddonStore.shared.folder(a.key) else { throw AddonError.badZip }
                let e = try await WKWebExtension(resourceBaseURL: folder)
                let c = WKWebExtensionContext(for: e)
                c.uniqueIdentifier = a.key                         // keeps its storage over restarts
                if #available(iOS 16.4, *) { c.isInspectable = true }
                // installing it was the consent, like in Chrome
                for p in e.requestedPermissions { c.setPermissionStatus(.grantedExplicitly, for: p) }
                for m in e.allRequestedMatchPatterns { c.setPermissionStatus(.grantedExplicitly, for: m) }
                try controller.load(c)
                contexts[a.key] = c
                if e.hasBackgroundContent { c.loadBackgroundContent { err in Note.add("extension background \(err?.localizedDescription ?? "loaded")") } }
                if Note.on { Task { try? await Task.sleep(nanoseconds: 9_000_000_000); Note.add("extension errors \(c.errors.map { ($0 as NSError).localizedDescription + " " + String(describing: ($0 as NSError).userInfo) }) has background \(e.hasBackgroundContent)") } }
                problems[a.key] = nil
            } catch { problems[a.key] = error.localizedDescription }
        }
    }

    func press(_ key: String) -> Bool {
        guard let c = contexts[key] else { return false }
        Note.add("extension pressed")
        c.performAction(for: Self.tab(Browser.shared.current))
        return true
    }

    // MARK: Questions from extensions

    func webExtensionController(_ c: WKWebExtensionController, openWindowsFor x: WKWebExtensionContext) -> [any WKWebExtensionWindow] { [window] }
    func webExtensionController(_ c: WKWebExtensionController, focusedWindowFor x: WKWebExtensionContext) -> (any WKWebExtensionWindow)? { window }

    func webExtensionController(_ c: WKWebExtensionController, openNewTabUsing cfg: WKWebExtension.TabConfiguration, for x: WKWebExtensionContext,
                                completionHandler: @escaping ((any WKWebExtensionTab)?, (any Error)?) -> Void) {
        completionHandler(Self.tab(open(cfg.url, x, background: !cfg.shouldBeActive)), nil)
    }
    func webExtensionController(_ c: WKWebExtensionController, openOptionsPageFor x: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) {
        if let u = x.optionsPageURL { open(u, x, background: false) }
        completionHandler(nil)
    }
    /// An extension's own pages only work with its configuration.
    @discardableResult
    private func open(_ url: URL?, _ x: WKWebExtensionContext, background: Bool) -> Tab {
        guard let url, url.scheme?.hasPrefix("http") != true, let cfg = x.webViewConfiguration else { return Browser.shared.newTab(url, background: background) }
        Browser.shared.showTabs = false
        let wv = Browser.shared.popup(cfg, from: nil)
        wv.load(URLRequest(url: url))
        return Browser.shared.tab(of: wv)!
    }

    func webExtensionController(_ c: WKWebExtensionController, promptForPermissions p: Set<WKWebExtension.Permission>, in t: (any WKWebExtensionTab)?, for x: WKWebExtensionContext,
                                completionHandler: @escaping (Set<WKWebExtension.Permission>, Date?) -> Void) {
        Task { completionHandler(await ask(x, p.map(\.rawValue).sorted().joined(separator: ", ")) ? p : [], nil) }
    }
    func webExtensionController(_ c: WKWebExtensionController, promptForPermissionToAccess u: Set<URL>, in t: (any WKWebExtensionTab)?, for x: WKWebExtensionContext,
                                completionHandler: @escaping (Set<URL>, Date?) -> Void) {
        Task { completionHandler(await ask(x, u.compactMap(\.host).sorted().joined(separator: ", ")) ? u : [], nil) }
    }
    func webExtensionController(_ c: WKWebExtensionController, promptForPermissionMatchPatterns m: Set<WKWebExtension.MatchPattern>, in t: (any WKWebExtensionTab)?, for x: WKWebExtensionContext,
                                completionHandler: @escaping (Set<WKWebExtension.MatchPattern>, Date?) -> Void) {
        Task { completionHandler(await ask(x, m.map(\.string).sorted().joined(separator: ", ")) ? m : [], nil) }
    }
    private func ask(_ x: WKWebExtensionContext, _ what: String) async -> Bool {
        await Dialogs.confirm(x.webExtension.displayName ?? L("Extension", "Erweiterung"), L("wants access to: ", "möchte Zugriff auf: ") + what, ok: L("Allow", "Erlauben"))
    }

    func webExtensionController(_ c: WKWebExtensionController, presentActionPopup a: WKWebExtension.Action, for x: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) {
        Note.add("extension popup \(a.popupViewController != nil) on \(Dialogs.top.map { "\(type(of: $0))" } ?? "-")")
        guard let v = a.popupViewController else { completionHandler(nil); return }
        v.modalPresentationStyle = .pageSheet
        v.sheetPresentationController?.detents = [.medium(), .large()]
        v.sheetPresentationController?.prefersGrabberVisible = true
        Dialogs.top?.present(v, animated: true)
        completionHandler(nil)
    }
}
