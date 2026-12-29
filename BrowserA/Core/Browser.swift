import AVFoundation
import Foundation
import Observation
import SwiftUI
import UIKit
import WebKit

@MainActor
@Observable
final class Browser {
    static let shared = Browser()

    private(set) var tabs: [Tab] = []
    private(set) var currentID: UUID
    /// Tab whose video keeps running in the small floating player.
    private(set) var miniID: UUID?
    /// The big glass player covers the page.
    var player = false
    /// Game mode: only the page, edge to edge.
    private(set) var gaming = false
    var gameOffer: UUID?
    var showTabs = false
    var editing = false
    var menu = false
    private(set) var collapsed = false
    private(set) var closed: [Place] = []

    @ObservationIgnored private var privateStore: WKWebsiteDataStore?
    @ObservationIgnored private let scripts = WKUserContentController()
    @ObservationIgnored private var saver: Task<Void, Never>?
    @ObservationIgnored private var applying: Task<Void, Never>?
    @ObservationIgnored private var autoPip: UUID?
    @ObservationIgnored let dir: URL = {
        let d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("tabs")
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()

    private init() {
        let first = Tab()
        tabs = [first]
        currentID = first.id
    }

    /// Called once at launch (not in init: other stores are asked here).
    func start() {
        ScriptRouter.shared.connect(scripts)
        PageScripts.install(on: scripts)
        if Appearance.shared.restoreTabs, !Note.fresh { restore() }
        _ = Net.shared
    }

    var current: Tab { tabs.first { $0.id == currentID } ?? tabs[0] }
    var mini: Tab? { miniID.flatMap { m in tabs.first { $0.id == m } } }
    func tab(of wv: WKWebView) -> Tab? { tabs.first { $0.web === wv } }
    var shownTabs: [Tab] { tabs.filter { $0.isPrivate == current.isPrivate } }

    // MARK: Configuration

    func configuration(_ isPrivate: Bool) -> WKWebViewConfiguration {
        let c = WKWebViewConfiguration()
        if isPrivate {
            if privateStore == nil { privateStore = .nonPersistent() }
            c.websiteDataStore = privateStore!
        }
        c.userContentController = scripts
        c.allowsInlineMediaPlayback = true
        c.allowsPictureInPictureMediaPlayback = true
        c.allowsAirPlayForMediaPlayback = true
        c.mediaTypesRequiringUserActionForPlayback = []
        c.allowsInlinePredictions = true
        c.upgradeKnownHostsToHTTPS = true
        c.ignoresViewportScaleLimits = true
        c.dataDetectorTypes = []
        c.preferences.isElementFullscreenEnabled = true
        c.preferences.javaScriptCanOpenWindowsAutomatically = !Appearance.shared.blockPopups
        c.preferences.isFraudulentWebsiteWarningEnabled = true
        c.preferences.inactiveSchedulingPolicy = .throttle             // tabs out of sight use next to no power
        c.setURLSchemeHandler(ExtensionFiles.shared, forURLScheme: "baext")
        PageScripts.tune(c.preferences, highRefresh: Appearance.shared.highRefresh)
        WebExtHost.attach(c)
        return c
    }

    // MARK: Opening

    enum Target { case page(URL), torrent(String), nothing }

    /// What somebody typed: address, search or magnet link.
    static func target(_ text: String) -> Target {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return .nothing }
        if t.lowercased().hasPrefix("magnet:") { return .torrent(t) }
        if let u = URL(string: t), let s = u.scheme?.lowercased(), ["http", "https", "about", "file", "data", "blob", "view-source"].contains(s) { return .page(u) }
        let head = t.split(whereSeparator: { "/?#".contains($0) }).first.map(String.init) ?? t
        let host = head.split(separator: ":").first.map(String.init) ?? head
        let ip = host.split(separator: ".").count == 4 && host.allSatisfy { $0.isNumber || $0 == "." }
        let word = host.split(separator: ".").last.map(String.init) ?? ""
        if !t.contains(" "), ip || host == "localhost" || (host.contains(".") && !host.hasPrefix(".") && word.count >= 2 && word.allSatisfy(\.isLetter) && !host.contains("..")) {
            let local = ip || host == "localhost" || host.hasSuffix(".local")
            if let u = URL(string: (local ? "http://" : "https://") + t) { return .page(u) }
        }
        return Appearance.shared.searchEngine.url(t).map { .page($0) } ?? .nothing
    }

    func open(_ text: String, newTab: Bool = false) {
        switch Self.target(text) {
        case .nothing: break
        case .torrent(let m): Torrents.shared.add(m)
        case .page(let u): if newTab { self.newTab(u) } else { current.load(u) }
        }
        editing = false
        touch()
    }

    @discardableResult
    func newTab(_ url: URL? = nil, isPrivate: Bool? = nil, background: Bool = false, parent: Tab? = nil) -> Tab {
        let t = Tab(isPrivate: isPrivate ?? current.isPrivate)
        t.parent = parent?.id
        var u = url
        if u == nil, !Appearance.shared.homeURL.isEmpty, case .page(let h) = Self.target(Appearance.shared.homeURL) { u = h }
        if let u { t.load(u) }
        let i = tabs.firstIndex { $0.id == (parent ?? current).id } ?? tabs.count - 1
        tabs.insert(t, at: i + 1)
        WebExtHost.opened(t)
        if background { t.wake(); trim(); Toast.show(L("Opened in the background", "Im Hintergrund geöffnet"), icon: "plus.square.on.square") } else { select(t.id); showTabs = false }
        touch()
        return t
    }

    /// Windows that pages open: WebKit's own configuration has to be used, or logins can't talk back.
    func popup(_ cfg: WKWebViewConfiguration, from: Tab?) -> WKWebView {
        let t = Tab(isPrivate: from?.isPrivate ?? false)
        t.parent = from?.id
        let i = tabs.firstIndex { $0.id == from?.id } ?? tabs.count - 1
        tabs.insert(t, at: i + 1)
        let wv = t.wake(cfg)
        WebExtHost.opened(t)
        select(t.id)
        return wv
    }

    func select(_ id: UUID, keepVideo: Bool = false) {
        guard id != currentID, let next = tabs.first(where: { $0.id == id }) else { showTabs = false; return }
        let old = current
        if gaming { setGame(false) }
        if player { player = false; old.player("big", 0); old.player("watch", 0) }
        // a running video goes on small instead of disappearing
        if miniID == id { endMini(restore: true) }
        else if old.playing, old.video?.pip != true, keepVideo || Appearance.shared.miniOnSwitch { startMini(old) }
        else { old.snap() }
        next.lastUsed = Date()
        currentID = id
        collapsed = false
        WebExtHost.activated(next, old)
        trim()
        touch()
    }

    /// Next / previous tab (swipe on the address bar).
    func step(_ d: Int) {
        let l = shownTabs
        guard let i = l.firstIndex(where: { $0.id == currentID }), l.indices.contains(i + d) else {
            if d > 0, !current.isStart { newTab() }
            return
        }
        select(l[i + d].id)
    }

    func close(_ t: Tab) {
        guard let i = tabs.firstIndex(where: { $0.id == t.id }) else { return }
        if miniID == t.id { miniID = nil }
        if t.id == currentID { player = false; if gaming { setGame(false) } }
        if let u = t.url, !t.isPrivate { closed = Array(([Place(title: t.name, url: u.absoluteString)] + closed).prefix(25)) }
        WebExtHost.closed(t)
        t.drop()
        Autofill.shared.leave(t)
        tabs.remove(at: i)
        try? FileManager.default.removeItem(at: dir.appendingPathComponent(t.id.uuidString))
        if tabs.isEmpty || !tabs.contains(where: { !$0.isPrivate }) { tabs.append(Tab()) }
        if t.id == currentID {
            let same = tabs.filter { $0.isPrivate == t.isPrivate }
            let next = same.isEmpty ? tabs.last! : (tabs.indices.contains(i) && tabs[i].isPrivate == t.isPrivate ? tabs[i] : same.last!)
            currentID = next.id
            next.lastUsed = Date()
            if miniID == next.id { endMini(restore: true) }
        }
        if t.isPrivate, !tabs.contains(where: \.isPrivate) { privateStore = nil }       // last private tab: everything of it is gone
        touch()
    }

    func closeAll(_ isPrivate: Bool) {
        for t in tabs where t.isPrivate == isPrivate { close(t) }
        if current.isPrivate != isPrivate, isPrivate == false { select(tabs.first { !$0.isPrivate }!.id) }
    }
    func reopen() { if let p = closed.first, let u = p.link { closed.removeFirst(); newTab(u, isPrivate: false) } }

    func switchPrivate(_ on: Bool) {
        guard current.isPrivate != on else { return }
        if let t = tabs.filter({ $0.isPrivate == on }).max(by: { $0.lastUsed < $1.lastUsed }) { select(t.id) } else { let keep = showTabs; newTab(nil, isPrivate: on); showTabs = keep }
    }

    // MARK: Memory

    /// Only a few pages stay awake; the rest sleeps with its state kept.
    func trim(_ limit: Int? = nil) {
        let max = limit ?? (gaming ? 1 : ProcessInfo.processInfo.physicalMemory > 7_000_000_000 ? 7 : 4)
        let awake = tabs.filter { $0.web != nil && $0.id != currentID && $0.id != miniID }.sorted { $0.lastUsed > $1.lastUsed }
        for t in awake.dropFirst(Swift.max(0, max - 1)) { t.sleep() }
    }
    func memoryWarning() { trim(1); for t in tabs where t.id != currentID { t.snapshot = nil } }

    // MARK: Keeping tabs

    private struct Saved: Codable { var id: UUID; var url: String; var title: String; var state: Bool }
    private struct Session: Codable { var tabs: [Saved]; var current: UUID }

    func touch() {
        saver?.cancel()
        saver = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            if !Task.isCancelled { self?.save() }
        }
    }

    func save() {
        guard Appearance.shared.restoreTabs else { return }
        let list = tabs.filter { !$0.isPrivate }.map { t -> Saved in
            if let d = (t.web?.interactionState as? Data) ?? t.saved { try? d.write(to: dir.appendingPathComponent(t.id.uuidString), options: .atomic) }
            return Saved(id: t.id, url: t.url?.absoluteString ?? "", title: t.title, state: true)
        }
        if let d = try? JSONEncoder().encode(Session(tabs: list, current: currentID)) { try? d.write(to: dir.appendingPathComponent("session.json"), options: .atomic) }
    }

    private func restore() {
        guard let d = try? Data(contentsOf: dir.appendingPathComponent("session.json")), let s = try? JSONDecoder().decode(Session.self, from: d), !s.tabs.isEmpty else { return }
        tabs = s.tabs.map { v in
            let t = Tab(id: v.id, url: URL(string: v.url), title: v.title)
            if t.url != nil { t.saved = try? Data(contentsOf: dir.appendingPathComponent(v.id.uuidString)) }
            return t
        }
        currentID = tabs.contains { $0.id == s.current } ? s.current : tabs[0].id
        let ids = Set(tabs.map(\.id.uuidString))
        for f in (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? [] where UUID(uuidString: f) != nil && !ids.contains(f) { try? FileManager.default.removeItem(at: dir.appendingPathComponent(f)) }
    }

    /// Nuke: every tab, every page state.
    func wipe() {
        saver?.cancel()
        for t in tabs { t.drop(); WebExtHost.closed(t) }
        miniID = nil; player = false; gaming = false; showTabs = false; closed = []; privateStore = nil
        let t = Tab()
        tabs = [t]; currentID = t.id
        for f in (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [] { try? FileManager.default.removeItem(at: f) }
    }

    // MARK: Settings → pages

    func applyLook() {
        applying?.cancel()
        applying = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 120_000_000)
            guard let self, !Task.isCancelled else { return }
            self.installScripts()
            for t in self.tabs where t.web != nil { self.refresh(t) }
        }
    }
    func installScripts() { PageScripts.install(on: scripts) }

    /// Live, without loading the page again.
    func refresh(_ t: Tab) {
        t.dress(); t.zoom()
        t.web?.allowsBackForwardNavigationGestures = Appearance.shared.swipeNav && !gaming
        let force = SiteStore.shared.prefs(t.url).dark.map { $0 ? "true" : "false" } ?? "undefined"
        t.js("window.__baDark && window.__baDark(\(DarkMode.active(t.url)), \(PageScripts.json(DarkMode.theme)), \(force)); window.__ba && window.__ba('glass', \(Appearance.shared.glassPages)); 0")
        t.web?.evaluateJavaScript("window.__baCSS && window.__baCSS(\(PageScripts.json(AddonStore.shared.styles))); 0", completionHandler: nil)
    }

    /// Script add-ons need a fresh page: once, after the last switch.
    func reloadForScripts() {
        installScripts()
        applying?.cancel()
        applying = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 700_000_000)
            if !Task.isCancelled { self?.current.web?.reload() }
        }
    }

    func setMode(_ m: DeviceMode?, for t: Tab) {
        SiteStore.shared.edit(t.url) { $0.mode = m == Appearance.shared.deviceMode ? nil : m }
        installScripts()
        t.web?.customUserAgent = SiteStore.shared.mode(t.url).userAgent
        if t.web != nil, let u = t.url { t.load(URLRequest(url: DesktopLinks.fix(u, SiteStore.shared.mode(u)), cachePolicy: .reloadRevalidatingCacheData)) }
    }
    func toggleDesktop(_ t: Tab) { setMode(SiteStore.shared.mode(t.url).desktop ? .mobile : (Appearance.shared.deviceMode.desktop ? Appearance.shared.deviceMode : .windows), for: t) }

    func toggleDark(_ t: Tab) {
        let want = !DarkMode.active(t.url)
        SiteStore.shared.edit(t.url) { $0.dark = want == DarkMode.active ? nil : want }
        let had = t.web != nil && DarkMode.possible
        installScripts()
        if want, had, DarkMode.known.contains(SiteStore.key(t.url) ?? "") { SiteStore.shared.edit(t.url) { $0.dark = true }; installScripts() }
        refresh(t)
        // the engine isn't in this page yet (dark mode was off everywhere)
        t.web?.evaluateJavaScript("typeof window.__baDark", in: nil, in: PageScripts.world) { [weak t] r in
            if want, case .success(let v) = r, v as? String != "function" { t?.web?.reload() }
        }
    }

    func collapse(_ on: Bool) {
        let v = on && Appearance.shared.barCollapse
        if v != collapsed { withAnimation(.lsHide) { collapsed = v } }
    }

    func networkBack() { if let f = current.failure, f.offline { current.failure = nil; if let u = f.url ?? current.url { current.load(u) } } }

    // MARK: Video

    func started(_ t: Tab) {
        if Appearance.shared.playerAutoOpen, t.id == currentID, !player, t.video?.muted != true, Once.allow("open." + (t.url?.absoluteString ?? ""), every: 3600) { openPlayer() }
    }

    func openPlayer() {
        let t = current
        guard t.video != nil else { return }
        t.player("watch", 1); t.player("big", 1)
        withAnimation(.smooth(duration: 0.3)) { player = true }
    }
    func closePlayer() {
        current.player("big", 0); current.player("watch", 0)
        withAnimation(.smooth(duration: 0.28)) { player = false }
        AppOrientation.free()
    }

    func startMini(_ t: Tab) {
        t.player("big", 1); t.player("watch", 1)
        withAnimation(Appearance.shared.spring) { miniID = t.id }
    }
    /// From the big player: the video goes small, a new or the last other tab comes up.
    func minimize() {
        let t = current
        player = false
        AppOrientation.free()
        let others = shownTabs.filter { $0.id != t.id }
        if let o = others.max(by: { $0.lastUsed < $1.lastUsed }) { select(o.id, keepVideo: true) } else { newTab() }
        if miniID == nil { startMini(t) }
    }
    func endMini(restore: Bool, pause: Bool = false) {
        guard let t = mini else { miniID = nil; return }
        if pause { t.player("pause") }
        if restore || pause { t.player("big", 0); t.player("watch", 0) }
        withAnimation(Appearance.shared.spring) { miniID = nil }
    }
    func expandMini() {
        guard let t = mini else { return }
        miniID = nil
        select(t.id)
        t.player("big", 0)
        openPlayer()
    }

    /// Leaving the app with a running video → picture in picture; coming back ends it again.
    func background(_ away: Bool) {
        if away {
            save()
            if Appearance.shared.pipOnLeave, let t = [current, mini].compactMap({ $0 }).first(where: { $0.playing && $0.video?.canPip == true && $0.video?.pip != true && $0.video?.muted != true }) {
                autoPip = t.id
                t.player("pip", 1)
            }
        } else if let id = autoPip {
            autoPip = nil
            tabs.first { $0.id == id }?.player("pip", 0)
        }
    }

    // MARK: Games

    func gameFound(_ t: Tab) {
        guard t.id == currentID, !gaming else { return }
        if SiteStore.shared.prefs(t.url).game == true, Once.allow("game." + t.host, every: 20) { setGame(true); return }
        if Appearance.shared.gameAuto { startGame() } else if Once.allow("offer." + t.host, every: 600) {
            withAnimation(Appearance.shared.spring) { gameOffer = t.id }
            Task { try? await Task.sleep(nanoseconds: 9_000_000_000); if self.gameOffer == t.id { withAnimation(.lsHide) { self.gameOffer = nil } } }
        }
    }

    /// Remembers the site as a game. The resolution limit only works on a freshly loaded page → once.
    func startGame() {
        let t = current
        let first = SiteStore.shared.prefs(t.url).game != true
        SiteStore.shared.edit(t.url) { $0.game = true }
        installScripts()
        setGame(true)
        if first, Appearance.shared.gameRes.cap != nil { t.web?.reload() }
    }

    func setGame(_ on: Bool) {
        withAnimation(.smooth(duration: 0.3)) { gaming = on; gameOffer = nil }
        collapsed = false
        let t = current
        t.gameJS("window.__ba && window.__ba('game', \(on ? 1 : 0)); 0")
        t.web?.scrollView.isScrollEnabled = !on
        t.web?.scrollView.pinchGestureRecognizer?.isEnabled = !on
        t.web?.allowsBackForwardNavigationGestures = on ? false : Appearance.shared.swipeNav
        UIApplication.shared.isIdleTimerDisabled = on
        if on { trim(); endMini(restore: true, pause: true) } else { AppOrientation.free() }
    }

    func key(_ code: String, _ down: Bool) {
        current.gameJS("window.__ba && window.__ba('keys', ['\(code)', \(down)]); 0")
    }
}

/// m.youtube.com, de.m.wikipedia.org … would stay mobile whatever browser we claim to be.
enum DesktopLinks {
    static func fix(_ u: URL, _ m: DeviceMode) -> URL {
        guard m.desktop, var c = URLComponents(url: u, resolvingAgainstBaseURL: false), let h = c.host else { return u }
        if h.hasPrefix("m.") { c.host = "www." + h.dropFirst(2) }
        else if h.hasPrefix("mobile.") { c.host = String(h.dropFirst(7)) }
        else if h.contains(".m.") { c.host = h.replacingOccurrences(of: ".m.", with: ".") }
        else { return u }
        return c.url ?? u
    }
}

@MainActor
enum AppOrientation {
    static func turn(landscape: Bool) {
        guard let s = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else { return }
        s.requestGeometryUpdate(.iOS(interfaceOrientations: landscape ? .landscapeRight : .portrait)) { _ in }
        s.keyWindow?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
    }
    static var landscape: Bool {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first?.interfaceOrientation.isLandscape ?? false
    }
    /// Back to however the phone is held.
    static func free() {
        guard let s = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else { return }
        s.requestGeometryUpdate(.iOS(interfaceOrientations: .allButUpsideDown)) { _ in }
    }
}
