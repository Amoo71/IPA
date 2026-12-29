import Foundation
import Observation
import UIKit
import WebKit

/// Connects login forms with the vault: notices them, fills them in, saves new logins.
@MainActor
@Observable
final class Autofill {
    static let shared = Autofill()

    /// Offered at the bottom of the page while a login form is on it.
    struct Offer: Equatable {
        var tab: UUID
        var url: URL
        var fresh = false            // registration → suggest a strong password
        var code = false             // one-time code wanted
        var known = false            // something is saved for this site
    }
    private(set) var offer: Offer?
    /// A login that was just used and is not saved yet.
    struct Save: Equatable { var url: URL; var user: String; var password: String; var update: Bool }
    var save: Save?
    @ObservationIgnored private var frame: WKFrameInfo?
    @ObservationIgnored private var done: Set<String> = []

    func message(_ d: [String: Any], _ tab: Tab, _ f: WKFrameInfo) {
        // only the page itself or a frame of the same site – a foreign frame never gets to see logins
        guard let url = tab.url, let page = SiteStore.key(url), !f.securityOrigin.host.isEmpty,
              Vault.same(SiteStore.key(URL(string: "https://" + f.securityOrigin.host)) ?? "", page), f.securityOrigin.protocol == "https" else { return }
        switch d["k"] as? String {
        case "form":
            guard Appearance.shared.pwFill, tab.id == Browser.shared.currentID else { return }
            let pw = d["pw"] as? Bool ?? false, user = d["user"] as? Bool ?? false, code = d["code"] as? Bool ?? false
            guard pw || user || code else { if offer?.tab == tab.id { offer = nil }; return }
            frame = f
            let known = Vault.shared.has(url), fresh = d["fresh"] as? Bool ?? false
            guard known || fresh else { offer = nil; return }
            offer = Offer(tab: tab.id, url: url, fresh: fresh && !known, code: code, known: known)
            // nothing to choose and already unlocked → just fill it in
            if known, Vault.shared.unlocked, pw || user, let l = only(url) { fill(l, auto: true) }
        case "focus":
            guard Appearance.shared.pwFill, tab.id == Browser.shared.currentID, offer != nil else { return }
            frame = f
            if Vault.shared.has(url), !Vault.shared.unlocked, Once.allow("pw.ask." + page, every: 600) { Task { await fillNow() } }
        case "login":
            guard Appearance.shared.pwSave, !tab.isPrivate, !(SiteStore.shared.prefs(url).noSave ?? false),
                  let p = d["p"] as? String, !p.isEmpty, p.count < 500 else { return }
            let u = String((d["u"] as? String ?? "").prefix(200))
            let change = Vault.shared.check(url, u, p)
            guard change == .new || change == .updated else { return }
            let s = Save(url: url, user: u, password: p, update: change == .updated)
            if Appearance.shared.pwAsk { save = s } else {
                Vault.shared.remember(url, u, p)
                Toast.show(s.update ? L("Password updated", "Passwort aktualisiert") : L("Login saved", "Login gespeichert"), icon: "key.fill")
            }
        default: break
        }
    }

    func leave(_ tab: Tab) { if offer?.tab == tab.id { offer = nil; frame = nil } }

    private func only(_ url: URL) -> Login? {
        let host = SiteStore.key(url), l = Vault.shared.logins(for: url).filter { $0.host == host }
        return l.count == 1 ? l[0] : nil
    }

    /// Unlock, then fill – with one saved account directly, with several the list opens.
    var choosing: [Login]?
    func fillNow() async {
        guard let o = offer, await Vault.shared.unlock(L("Fill in your login", "Login ausfüllen")) else { return }
        let l = Vault.shared.logins(for: o.url)
        if o.code, let t = l.first(where: { !$0.totp.isEmpty }), let c = VaultCrypto.totp(t.totp) { run("code", c.code); return }
        if l.count == 1 { fill(l[0], auto: false) } else if !l.isEmpty { choosing = l }
    }

    func fill(_ l: Login, auto: Bool) {
        run("fill", ["u": l.user, "p": l.password, "auto": auto] as [String: Any])
        if !auto { Vault.shared.used(l) }
        if let c = VaultCrypto.totp(l.totp) {                    // the code is usually asked for next
            UIPasteboard.general.setItems([[UIPasteboard.typeAutomatic: c.code]], options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(60)])
            Toast.show(L("Code copied: \(c.code)", "Code kopiert: \(c.code)"), icon: "clock.badge.checkmark")
        }
    }

    func suggest() {
        guard offer != nil else { return }
        run("fill", ["p": VaultCrypto.password(), "gen": true] as [String: Any])
        Toast.show(L("Strong password filled in – it's saved when you sign up", "Starkes Passwort eingesetzt – wird beim Registrieren gespeichert"), icon: "key.fill")
    }

    private func run(_ c: String, _ a: Any) {
        guard let o = offer, let t = Browser.shared.tabs.first(where: { $0.id == o.tab }), let wv = t.web, SiteStore.key(wv.url) == SiteStore.key(o.url) else { return }
        wv.callAsyncJavaScript("return window.__baForms ? window.__baForms(c, a) : false;", arguments: ["c": c, "a": a], in: frame, in: PageScripts.world) { _ in }
    }
}
