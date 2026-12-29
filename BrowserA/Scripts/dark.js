// Dark mode for every website, with the Dark Reader engine. Sites that are dark by themselves are left alone.
(function(C){
  var D = window.DarkReader, H = window.webkit && webkit.messageHandlers && webkit.messageHandlers.badark;
  if (!D || !H || window.__baDark) return;
  var host = location.hostname.replace(/^(www|m)\.(?=.+\.)/, ''), top = window === window.top, on = false, pre = null, fixes = null, theme = C.theme;
  // Shield only: styles from other servers, needed to darken them correctly
  D.setFetchMethod(function(u){ return H.postMessage({op: 'css', u: String(u)}).then(function(r){ if (r == null) throw new Error('blocked'); return new Response(r); }); });

  function lum(c){
    var m = /rgba?\(([\d.]+)[, ]+([\d.]+)[, ]+([\d.]+)(?:[,/ ]+([\d.]+))?/.exec(c || ''); if (!m || (m[4] !== undefined && +m[4] < 0.5)) return -1;
    return (0.2126 * m[1] + 0.7152 * m[2] + 0.0722 * m[3]) / 255;
  }
  // the page's own colours, without ours (no repaint in between, so nothing flickers)
  function isDark(){
    if (!document.body) return false;
    var mine = document.querySelectorAll('style.darkreader,#ba-dark-pre'), i, off = [];
    for (i = 0; i < mine.length; i++) if (mine[i].sheet && !mine[i].sheet.disabled) { mine[i].sheet.disabled = true; off.push(mine[i].sheet); }
    var W = innerWidth, l = lum(getComputedStyle(document.body).backgroundColor);
    if (l < 0) l = lum(getComputedStyle(document.documentElement).backgroundColor);
    if (l < 0) {                                         // page colour sits on a big wrapper
      var e = document.body, n = 0;
      while (l < 0 && n++ < 6) { var big = null; for (var c = e.firstElementChild; c; c = c.nextElementSibling) { var r = c.getBoundingClientRect(); if (r.width > W * 0.9 && r.height > innerHeight * 0.6) { big = c; break; } } if (!big) break; e = big; l = lum(getComputedStyle(e).backgroundColor); }
    }
    var text = lum(getComputedStyle(document.body).color);
    for (i = 0; i < off.length; i++) off[i].disabled = false;
    if (l < 0) return text > 0.6 && getComputedStyle(document.documentElement).colorScheme.indexOf('dark') >= 0;
    return l < 0.26;
  }
  function shade(){
    if (pre) return;
    pre = document.createElement('style'); pre.id = 'ba-dark-pre';
    pre.textContent = 'html{background-color:' + theme.darkSchemeBackgroundColor + '!important;color-scheme:dark}';
    (document.head || document.documentElement).appendChild(pre);
  }
  function start(){
    if (on) return; on = true;
    shade();
    H.postMessage({op: 'fix', h: location.hostname + location.pathname}).then(function(f){
      if (!on) return;
      fixes = f || undefined;
      D.enable(theme, fixes);
      setTimeout(function(){ if (pre) { pre.remove(); pre = null; } }, 400);
    }, function(){ if (on) D.enable(theme); });
  }
  function stop(){ on = false; if (pre) { pre.remove(); pre = null; } D.disable(); }
  function check(){ if (!on || !C.skip || C.force[host] === true) return; if (isDark()) { stop(); if (top) H.postMessage({op: 'dark', h: host}); } }
  window.__baDark = function(want, t, force){
    if (t) { theme = t; }
    if (force !== undefined) C.force[host] = force;
    if (want) { if (on) D.enable(theme, fixes); else start(); if (document.readyState !== 'loading') setTimeout(check, 50); } else stop();
  };
  var f = C.force[host];
  if (f === false || (f === undefined && (!C.on || C.known.indexOf(host) >= 0))) return;
  if (!/html/.test(document.contentType || 'text/html')) return;
  start();
  document.addEventListener('DOMContentLoaded', function(){ check(); setTimeout(check, 900); });
  addEventListener('load', function(){ check(); });
})(__C__);
