import Foundation
import UIKit
import WebKit

/// Reads the library straight from Spotify's own web page (the desktop layout with the "Bibliothek" sidebar
/// and the "Lieblingssongs" list) in a hidden web view that shares the Spotify login. No developer key and
/// no API limits: what you see in Spotify Web is what gets loaded.
@MainActor
final class WebLibraryScraper: NSObject {
    static let shared = WebLibraryScraper()
    private var web: WKWebView?

    struct Found: Decodable {
        let id: String, type: String, name: String, sub: String, img: String
    }
    private struct Step: Decodable {
        let items: [Found]
        let end: Bool
    }

    // MARK: Page script

    private static let script = #"""
    (function(){
      if (window.__lswLib) return;
      var seen = {}, kind = '', stuck = 0, lastTop = -1;
      function txt(e){ return ((e && e.textContent) || '').replace(/\s+/g, ' ').trim(); }
      function idOf(h){ return (h.split('?')[0].split('/').filter(Boolean).pop() || ''); }
      function typeOf(h){ var m = /^\/(playlist|artist|album|show|track)\//.exec(h); return m ? m[1] : ''; }
      function src(img){
        var s = img ? (img.currentSrc || img.src || '') : '';
        return /^https?:/.test(s) ? s : '';
      }
      function leafLines(row){
        var out = [], els = row.querySelectorAll('*');
        for (var i = 0; i < els.length; i++) {
          if (els[i].children.length) continue;
          var t = txt(els[i]);
          if (t && out.indexOf(t) < 0) out.push(t);
        }
        return out;
      }
      function sideAnchors(){
        var as = document.querySelectorAll('a[href^="/playlist/"],a[href^="/artist/"],a[href^="/album/"],a[href^="/show/"]'), out = [];
        for (var i = 0; i < as.length; i++) {
          var r = as[i].getBoundingClientRect();
          if (r.width > 0 && r.height > 0 && r.left < 560 && as[i].closest('#Desktop_LeftSidebar_Id,[data-testid="rootlist"],nav,aside,[role="grid"],[role="list"],ul')) out.push(as[i]);
        }
        return out;
      }
      function rowOf(a){
        var e = a;
        for (var d = 0; d < 6 && e.parentElement; d++) {
          e = e.parentElement;
          if (e.querySelector('img') && leafLines(e).length >= 2) return e;
        }
        return a.parentElement || a;
      }
      function scroller(from){
        var e = from;
        while (e && e !== document.body) {
          if (e.scrollHeight > e.clientHeight + 20) {
            var o = getComputedStyle(e).overflowY;
            if (o === 'auto' || o === 'scroll' || e.hasAttribute('data-overlayscrollbars-viewport')) return e;
          }
          e = e.parentElement;
        }
        return document.scrollingElement;
      }
      function collectSide(){
        var out = [], as = sideAnchors();
        for (var i = 0; i < as.length; i++) {
          var a = as[i], h = a.getAttribute('href') || '', t = typeOf(h), id = idOf(h);
          if (!t || !id || seen[t + id]) continue;
          var row = rowOf(a), lines = leafLines(row), name = txt(a) || lines[0] || '';
          if (!name) continue;
          var sub = '';
          for (var k = 0; k < lines.length; k++) if (lines[k] !== name && lines[k].length > 1) { sub = lines[k]; break; }
          seen[t + id] = 1;
          out.push({id: id, type: t, name: name, sub: sub, img: src(row.querySelector('img'))});
        }
        return out;
      }
      function trackRows(){ return document.querySelectorAll('[data-testid="tracklist-row"]'); }
      function collectTracks(){
        var out = [], rows = trackRows();
        for (var i = 0; i < rows.length; i++) {
          var row = rows[i], a = row.querySelector('a[href^="/track/"]');
          if (!a) continue;
          var id = idOf(a.getAttribute('href') || '');
          if (!id || seen[id]) continue;
          var arts = row.querySelectorAll('a[href^="/artist/"]'), names = [];
          for (var k = 0; k < arts.length; k++) { var n = txt(arts[k]); if (n && names.indexOf(n) < 0) names.push(n); }
          seen[id] = 1;
          out.push({id: id, type: 'track', name: txt(a), sub: names.join(', '), img: src(row.querySelector('img'))});
        }
        return out;
      }
      window.__lswLib = {
        readySide: function(){ return sideAnchors().length >= 1; },
        readyTracks: function(){ return trackRows().length >= 1; },
        begin: function(k){ kind = k; seen = {}; stuck = 0; lastTop = -1; },
        step: function(){
          var items = kind === 'side' ? collectSide() : collectTracks();
          var first = kind === 'side' ? sideAnchors()[0] : trackRows()[0];
          var end = true;
          if (first) {
            var sc = scroller(first);
            sc.scrollTop = sc.scrollTop + Math.max(200, sc.clientHeight * 0.85);
            var atEnd = sc.scrollTop + sc.clientHeight >= sc.scrollHeight - 4;
            if (items.length === 0 && (atEnd || sc.scrollTop === lastTop)) stuck++; else stuck = 0;
            lastTop = sc.scrollTop;
            end = stuck >= 3;
          }
          return JSON.stringify({items: items, end: end});
        }
      };
    })();
    """#

    // MARK: Hidden web view

    private func makeWeb() -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .default()                   // the Spotify login
        cfg.mediaTypesRequiringUserActionForPlayback = .all
        cfg.defaultWebpagePreferences.preferredContentMode = .desktop
        let w = WKWebView(frame: CGRect(x: -4000, y: 0, width: 1320, height: 1000), configuration: cfg)
        w.customUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Safari/605.1.15"
        w.isUserInteractionEnabled = false
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        if let win = scenes.compactMap(\.keyWindow).first ?? scenes.first?.windows.first {
            win.insertSubview(w, at: 0)                     // in a window, so it lays out and loads like a real page
        }
        return w
    }

    private func eval(_ js: String) async -> String? {
        guard let web else { return nil }
        let out = try? await web.evaluateJavaScript(js)
        if let s = out as? String { return s }
        if let b = out as? Bool { return b ? "true" : "false" }
        return nil
    }

    private func waitFor(_ call: String, seconds: Double) async -> Bool {
        let until = Date().addingTimeInterval(seconds)
        while Date() < until {
            _ = await eval(Self.script)
            if await eval(call) == "true" { return true }
            try? await Task.sleep(nanoseconds: 350_000_000)
        }
        return false
    }

    private func scroll(_ kind: String, progress: ([Found]) -> Void) async {
        _ = await eval("window.__lswLib.begin('\(kind)'); 0")
        var all: [Found] = []
        for _ in 0..<600 {
            guard let json = await eval("window.__lswLib.step()"), let d = json.data(using: .utf8),
                  let step = try? JSONDecoder().decode(Step.self, from: d) else { break }
            if !step.items.isEmpty { all += step.items; progress(all) }
            if step.end { break }
            try? await Task.sleep(nanoseconds: 180_000_000)
        }
    }

    /// `progress` is called with the sections found so far.
    func run(progress: @escaping ([String: [LibraryItem]]) -> Void) async -> [String: [LibraryItem]] {
        let w = makeWeb()
        web = w
        defer { w.removeFromSuperview(); web = nil }

        var out: [String: [LibraryItem]] = [:]
        func item(_ f: Found, _ subtitle: String) -> LibraryItem {
            LibraryItem(id: f.id, uri: "spotify:\(f.type):\(f.id)", name: f.name, subtitle: subtitle, image: f.img.isEmpty ? nil : f.img)
        }

        // 1) sidebar: playlists, artists, albums
        w.load(URLRequest(url: URL(string: "https://open.spotify.com/")!))
        if await waitFor("window.__lswLib.readySide()", seconds: 30) {
            await scroll("side") { found in
                var pl: [LibraryItem] = [], ar: [LibraryItem] = [], al: [LibraryItem] = []
                for f in found {
                    switch f.type {
                    case "playlist":
                        let owner = f.sub.split(separator: "•").last.map { $0.trimmingCharacters(in: .whitespaces) } ?? "Playlist"
                        pl.append(item(f, owner.isEmpty ? "Playlist" : owner))
                    case "artist": ar.append(item(f, L("Artist", "Künstler")))
                    case "album":
                        let by = f.sub.split(separator: "•").last.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
                        al.append(item(f, by))
                    default: break
                    }
                }
                out[LibrarySection.playlists.rawValue] = pl
                out[LibrarySection.artists.rawValue] = ar
                out[LibrarySection.albums.rawValue] = al
                progress(out)
            }
        }

        // 2) liked songs
        w.load(URLRequest(url: URL(string: "https://open.spotify.com/collection/tracks")!))
        if await waitFor("window.__lswLib.readyTracks()", seconds: 30) {
            await scroll("tracks") { found in
                out[LibrarySection.songs.rawValue] = found.map { item($0, $0.sub) }
                progress(out)
            }
        }
        return out
    }
}
