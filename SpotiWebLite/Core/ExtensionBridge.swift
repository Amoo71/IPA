import Foundation
import WebKit
import UIKit

// MARK: - chrome.storage for extensions, shared by their content scripts (in Spotify) and their menu pages

@MainActor
final class ExtensionStorage {
    static let shared = ExtensionStorage()

    private var cache: [String: [String: [String: Any]]] = [:]     // key → area → item
    private let dir: URL = {
        let d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("ext-storage")
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()

    private func url(_ key: String) -> URL { dir.appendingPathComponent("\(key).json") }

    private func load(_ key: String) -> [String: [String: Any]] {
        if let c = cache[key] { return c }
        let c = (try? Data(contentsOf: url(key))).flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: [String: Any]] } ?? [:]
        cache[key] = c
        return c
    }

    private func save(_ key: String, _ value: [String: [String: Any]]) {
        cache[key] = value
        if JSONSerialization.isValidJSONObject(value), let d = try? JSONSerialization.data(withJSONObject: value) {
            try? d.write(to: url(key), options: .atomic)
        }
    }

    func get(_ key: String, area: String, keys: Any?) -> [String: Any] {
        let items = load(key)[area] ?? [:]
        switch keys {
        case let k as String: return items[k].map { [k: $0] } ?? [:]
        case let ks as [String]: return items.filter { ks.contains($0.key) }
        case let defaults as [String: Any]:
            var out = defaults
            for (k, _) in defaults { if let v = items[k] { out[k] = v } }
            return out
        default: return items
        }
    }

    /// Returns chrome-style changes: { key: { oldValue, newValue } }.
    func set(_ key: String, area: String, items new: [String: Any]) -> [String: Any] {
        var all = load(key)
        var items = all[area] ?? [:]
        var changes: [String: Any] = [:]
        for (k, v) in new {
            var c: [String: Any] = ["newValue": v]
            if let old = items[k] { c["oldValue"] = old }
            changes[k] = c
            items[k] = v
        }
        all[area] = items
        save(key, all)
        return changes
    }

    func remove(_ key: String, area: String, keys: [String]) -> [String: Any] {
        var all = load(key)
        var items = all[area] ?? [:]
        var changes: [String: Any] = [:]
        for k in keys { if let old = items.removeValue(forKey: k) { changes[k] = ["oldValue": old] } }
        all[area] = items
        save(key, all)
        return changes
    }

    func clear(_ key: String, area: String) -> [String: Any] {
        let items = load(key)[area] ?? [:]
        return remove(key, area: area, keys: Array(items.keys))
    }

    func removeAll(_ key: String) {
        cache[key] = nil
        try? FileManager.default.removeItem(at: url(key))
    }
}

// MARK: - Messages from extension code (content scripts and menu pages)

@MainActor
final class ExtensionBridge: NSObject, WKScriptMessageHandlerWithReply {
    static let shared = ExtensionBridge()

    /// The open add-on menu (popup/options page), if any.
    weak var menuWebView: WKWebView?
    var menuKey: String?
    var onClose: (() -> Void)?
    var onNavigateMenu: ((String) -> Void)?

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) async -> (Any?, String?) {
        guard let body = message.body as? [String: Any], let op = body["op"] as? String, let key = body["id"] as? String else {
            return (nil, "bad message")
        }
        let area = body["area"] as? String ?? "local"
        let fromSpotify = message.webView === WebPlayer.shared.webView
        let store = ExtensionStorage.shared
        switch op {
        case "get":
            return (store.get(key, area: area, keys: body["keys"]), nil)
        case "set":
            let ch = store.set(key, area: area, items: body["items"] as? [String: Any] ?? [:])
            await broadcastChanges(key, ch, area)
            return (NSNull(), nil)
        case "remove":
            let ch = store.remove(key, area: area, keys: body["keys"] as? [String] ?? [])
            await broadcastChanges(key, ch, area)
            return (NSNull(), nil)
        case "clear":
            let ch = store.clear(key, area: area)
            await broadcastChanges(key, ch, area)
            return (NSNull(), nil)
        case "send":
            // menu page → content scripts in Spotify; content script → open menu page
            let msg = body["msg"] ?? NSNull()
            if fromSpotify {
                guard let menu = menuWebView, menuKey == key else { return (NSNull(), nil) }
                return (await Self.call(menu, "return await window.__lswExtMessage(id, msg);", ["id": key, "msg": msg]) ?? NSNull(), nil)
            }
            return (await Self.call(WebPlayer.shared.webView, "return window.__lswExtMessage ? await window.__lswExtMessage(id, msg) : null;",
                                    ["id": key, "msg": msg]) ?? NSNull(), nil)
        case "open":
            if let s = body["url"] as? String { open(s, key: key) }
            return (NSNull(), nil)
        case "options":
            if let page = AddonStore.shared.addon(key: key)?.options { onNavigateMenu?(page) }
            return (NSNull(), nil)
        case "reload":
            WebPlayer.shared.reloadPage()
            return (NSNull(), nil)
        case "close":
            onClose?()
            return (NSNull(), nil)
        default:
            return (NSNull(), nil)
        }
    }

    private func open(_ s: String, key: String) {
        if let u = URL(string: s), let host = u.host?.lowercased(), u.scheme?.hasPrefix("http") == true {
            if host.hasSuffix("spotify.com") { WebPlayer.shared.webView.load(URLRequest(url: u)); onClose?() }
            else { UIApplication.shared.open(u) }
        } else {
            onNavigateMenu?(s)          // a page inside the extension
        }
    }

    private func broadcastChanges(_ key: String, _ changes: [String: Any], _ area: String) async {
        guard !changes.isEmpty else { return }
        let js = "if (window.__lswExtChanged) window.__lswExtChanged(id, changes, area);"
        let args: [String: Any] = ["id": key, "changes": changes, "area": area]
        _ = await Self.call(WebPlayer.shared.webView, js, args)
        if let menu = menuWebView, menuKey == key { _ = await Self.call(menu, js, args) }
    }

    static func call(_ wv: WKWebView, _ body: String, _ args: [String: Any]) async -> Any? {
        await withCheckedContinuation { cont in
            wv.callAsyncJavaScript(body, arguments: args, in: nil, in: .page) { result in
                switch result {
                case .success(let v): cont.resume(returning: v)
                case .failure: cont.resume(returning: nil)
                }
            }
        }
    }

    // MARK: chrome.* for one extension (content-script and menu-page flavour)

    static func shim(for a: Addon, inPopup: Bool) -> String {
        let messages = (try? JSONSerialization.data(withJSONObject: a.messages ?? [:])).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        return shimTemplate
            .replacingOccurrences(of: "__ID__", with: a.key)
            .replacingOccurrences(of: "__POPUP__", with: inPopup ? "true" : "false")
            .replacingOccurrences(of: "__MANIFEST__", with: a.manifest ?? "{}")
            .replacingOccurrences(of: "__MESSAGES__", with: messages)
    }

    private static let shimTemplate = #"""
    (function(){
    var ID = '__ID__', POPUP = __POPUP__, MANIFEST = __MANIFEST__, MESSAGES = __MESSAGES__;
    var X = window.__lswExt = window.__lswExt || {};
    if (X[ID]) return;
    var h = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.lswext;
    function call(o){ o.id = ID; try { return h ? Promise.resolve(h.postMessage(o)) : Promise.resolve(undefined); } catch(e){ return Promise.resolve(undefined); } }
    function wrap(p, f){ if (typeof f === 'function') p.then(function(v){ try { f(v); } catch(e){ console.error(e); } }); return p; }
    function ev(){ var L = []; return { addListener: function(f){ if (L.indexOf(f) < 0) L.push(f); }, removeListener: function(f){ var i = L.indexOf(f); if (i >= 0) L.splice(i, 1); },
      hasListener: function(f){ return L.indexOf(f) >= 0; }, hasListeners: function(){ return L.length > 0; }, _all: function(){ return L.slice(); } }; }
    function lastFn(a){ var f = a[a.length - 1]; return typeof f === 'function' ? f : null; }
    function area(n){ return {
      get: function(k, f){ if (typeof k === 'function') { f = k; k = null; } return wrap(call({op: 'get', area: n, keys: k === undefined ? null : k}), f); },
      set: function(o, f){ return wrap(call({op: 'set', area: n, items: o || {}}), f); },
      remove: function(k, f){ return wrap(call({op: 'remove', area: n, keys: Array.isArray(k) ? k : [k]}), f); },
      clear: function(f){ return wrap(call({op: 'clear', area: n}), f); },
      getBytesInUse: function(k, f){ if (typeof k === 'function') f = k; return wrap(Promise.resolve(0), f); },
      setAccessLevel: function(){ return Promise.resolve(); }, onChanged: ev() }; }
    var onChanged = ev(), onMessage = ev();
    var storage = { local: area('local'), sync: area('sync'), session: area('session'), managed: area('managed'), onChanged: onChanged };
    function url(p){ return 'lswext://' + ID + '/' + String(p || '').replace(/^\//, ''); }
    var tab = { id: 1, index: 0, windowId: 1, active: true, highlighted: true, url: 'https://open.spotify.com/', title: 'Spotify', status: 'complete' };
    var api = {
      runtime: { id: ID, lastError: undefined, onMessage: onMessage, onInstalled: ev(), onStartup: ev(), onConnect: ev(), onMessageExternal: ev(), onSuspend: ev(),
        getURL: url, getManifest: function(){ return MANIFEST; }, getPlatformInfo: function(f){ return wrap(Promise.resolve({os: 'ios', arch: 'arm'}), f); },
        sendMessage: function(){ var a = Array.prototype.slice.call(arguments), f = lastFn(a);
          var m = (typeof a[0] === 'string' && a.length > 1 && typeof a[1] !== 'function') ? a[1] : a[0];
          return wrap(call({op: 'send', msg: m === undefined ? null : m}), f); },
        connect: function(){ return { name: '', postMessage: function(){}, disconnect: function(){}, onMessage: ev(), onDisconnect: ev() }; },
        openOptionsPage: function(f){ return wrap(call({op: 'options'}), f); },
        reload: function(){ call({op: 'reload'}); } },
      storage: storage,
      i18n: { getMessage: function(k, subs){ var m = MESSAGES[k] || MESSAGES[String(k).toLowerCase()] || '';
          if (subs != null) (Array.isArray(subs) ? subs : [subs]).forEach(function(v, i){ m = m.split('$' + (i + 1)).join(v); }); return m; },
        getUILanguage: function(){ return navigator.language; }, detectLanguage: function(t, f){ return wrap(Promise.resolve({languages: []}), f); } },
      tabs: { query: function(q, f){ return wrap(Promise.resolve([tab]), f); }, get: function(i, f){ return wrap(Promise.resolve(tab), f); },
        getCurrent: function(f){ return wrap(Promise.resolve(POPUP ? undefined : tab), f); },
        sendMessage: function(){ var a = Array.prototype.slice.call(arguments); return wrap(call({op: 'send', msg: a[1] === undefined ? null : a[1]}), lastFn(a)); },
        create: function(o, f){ return wrap(call({op: 'open', url: o && o.url}), f); },
        update: function(){ var a = arguments, o = typeof a[0] === 'object' ? a[0] : a[1]; return wrap(call({op: 'open', url: o && o.url}), lastFn(a)); },
        reload: function(){ return wrap(call({op: 'reload'}), lastFn(arguments)); }, onUpdated: ev(), onActivated: ev(), onRemoved: ev() },
      windows: { getCurrent: function(a, f){ if (typeof a === 'function') f = a; return wrap(Promise.resolve({id: 1, focused: true}), f); }, onFocusChanged: ev() },
      action: { setBadgeText: function(){}, setBadgeBackgroundColor: function(){}, setIcon: function(){}, setTitle: function(){}, setPopup: function(){}, onClicked: ev() },
      extension: { getURL: url, inIncognitoContext: false },
      permissions: { contains: function(p, f){ return wrap(Promise.resolve(true), f); }, request: function(p, f){ return wrap(Promise.resolve(true), f); } },
      alarms: { create: function(){}, clear: function(){}, clearAll: function(){}, onAlarm: ev() },
      contextMenus: { create: function(){}, update: function(){}, remove: function(){}, removeAll: function(){}, onClicked: ev() }
    };
    api.browserAction = api.action; api.pageAction = api.action;
    X[ID] = { api: api, onChanged: onChanged, onMessage: onMessage, storage: storage };
    if (!window.__lswExtChanged) {
      window.__lswExtChanged = function(id, changes, areaName){
        var e = window.__lswExt[id]; if (!e) return;
        e.onChanged._all().forEach(function(f){ try { f(changes, areaName); } catch(x){} });
        var a = e.storage[areaName]; if (a) a.onChanged._all().forEach(function(f){ try { f(changes); } catch(x){} });
      };
      window.__lswExtMessage = function(id, msg){
        var e = window.__lswExt[id]; if (!e) return Promise.resolve(null);
        return new Promise(function(res){
          var done = false, wait = false;
          function reply(v){ if (!done) { done = true; res(v === undefined ? null : v); } }
          e.onMessage._all().forEach(function(f){
            try { var r = f(msg, {id: id, tab: POPUP ? undefined : tab}, reply);
              if (r === true) wait = true; else if (r && typeof r.then === 'function') { wait = true; r.then(reply, function(){ reply(null); }); } } catch(x){}
          });
          if (!wait) setTimeout(function(){ reply(null); }, 0);
          setTimeout(function(){ reply(null); }, 4000);
        });
      };
    }
    if (POPUP) { window.chrome = api; window.browser = api; window.close = function(){ call({op: 'close'}); }; }
    })();
    """#
}

// MARK: - lswext://<add-on>/<path> → files from the installed extension package

@MainActor
final class ExtensionFiles: NSObject, WKURLSchemeHandler {
    static let shared = ExtensionFiles()

    func webView(_ webView: WKWebView, start urlSchemeTask: any WKURLSchemeTask) {
        guard let url = urlSchemeTask.request.url, let key = url.host else {
            urlSchemeTask.didFailWithError(URLError(.badURL))
            return
        }
        let path = url.path.isEmpty || url.path == "/" ? "index.html" : url.path
        guard let data = AddonStore.shared.extensionFile(key, path) else {
            urlSchemeTask.didFailWithError(URLError(.fileDoesNotExist))
            return
        }
        let headers = ["Content-Type": AddonParser.mime(path), "Access-Control-Allow-Origin": "*", "Content-Length": "\(data.count)"]
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: headers)!
        urlSchemeTask.didReceive(response)
        urlSchemeTask.didReceive(data)
        urlSchemeTask.didFinish()
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: any WKURLSchemeTask) {}
}
