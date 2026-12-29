// Shielded from the page: finds videos and games in every frame, drives them for BrowserA's own player.
(function(C){
  if (window.__ba) return;
  var H = window.webkit && webkit.messageHandlers && webkit.messageHandlers.ba; if (!H) return;
  var top = window === window.top, F = Math.random().toString(36).slice(2), K = 'ba-frame-7c1';
  function post(o){ o.f = F; try { H.postMessage(o); } catch(e){} }

  var css = document.createElement('style');
  css.textContent =
    '[data-ba-up]{transform:none!important;filter:none!important;backdrop-filter:none!important;perspective:none!important;contain:none!important;will-change:auto!important;clip-path:none!important;mask:none!important;overflow:visible!important;opacity:1!important;visibility:visible!important;z-index:2147483646!important;container-type:normal!important}' +
    '[data-ba-big]{position:fixed!important;inset:0!important;width:100vw!important;height:100vh!important;height:100dvh!important;max-width:none!important;max-height:none!important;min-width:0!important;min-height:0!important;margin:0!important;padding:0!important;border:0!important;border-radius:0!important;transform:none!important;translate:none!important;z-index:2147483647!important;background:#000!important;opacity:1!important;visibility:visible!important;display:block!important}' +
    'video[data-ba-big]{object-fit:var(--ba-fit,contain)!important}' +
    '[data-ba-mini]{position:fixed!important;right:12px!important;bottom:calc(110px + env(safe-area-inset-bottom))!important;left:auto!important;top:auto!important;width:min(52vw,340px)!important;height:auto!important;aspect-ratio:16/9!important;max-width:none!important;max-height:none!important;min-width:0!important;min-height:0!important;margin:0!important;transform:none!important;translate:none!important;border-radius:16px!important;box-shadow:0 10px 34px rgba(0,0,0,.55)!important;z-index:2147483647!important;background:#000!important;object-fit:cover!important}' +
    'html[data-ba-lock],html[data-ba-lock] body{overflow:hidden!important}' +
    'html[data-ba-glass],html[data-ba-glass] body,html[data-ba-glass] [data-ba-clear][data-ba-clear]{background-color:transparent!important;background-image:none!important}' +
    'html[data-ba-game],html[data-ba-game] body{overscroll-behavior:none!important;-webkit-user-select:none!important;user-select:none!important;-webkit-touch-callout:none!important;touch-action:none!important}' +
    'html[data-ba-game] canvas{-webkit-tap-highlight-color:transparent!important;touch-action:none!important}';
  function putCSS(){ var h = document.head || document.documentElement; if (h && !css.isConnected) h.appendChild(css); }

  // ---------- videos ----------
  var vids = new Set(), cur = null, watch = false, lastSent = '', lastT = 0, lastAt = 0;
  function rect(v){ return v.getBoundingClientRect(); }
  function real(v){ var r = rect(v); return v.isConnected && (r.width * r.height > 12000 || v.hasAttribute('data-ba-big') || v.hasAttribute('data-ba-mini')); }
  // a silent, looping clip is decoration; a running one with sound or length is a video
  function deco(v){ return (v.muted && v.loop) || (v.muted && isFinite(v.duration) && v.duration < 12 && !v.controls); }
  function pick(){
    var best = null, bs = -1;
    vids.forEach(function(v){
      if (!v.isConnected) { vids.delete(v); return; }
      if (!real(v) || deco(v) || (!v.currentSrc && !v.srcObject)) return;
      var r = rect(v), s = r.width * r.height + (v.paused ? 0 : 1e7) + (v === cur ? 1e4 : 0) + (v.muted ? 0 : 2e5);
      if (s > bs) { bs = s; best = v; }
    });
    return best;
  }
  function scan(root, depth){
    var l = root.querySelectorAll('video'), i;
    for (i = 0; i < l.length; i++) add(l[i]);
    if (depth > 3) return;
    var all = root.querySelectorAll('*');                 // players inside web components
    if (all.length < 6000) for (i = 0; i < all.length; i++) if (all[i].shadowRoot) scan(all[i].shadowRoot, depth + 1);
  }
  var EV = ['play', 'playing', 'pause', 'loadedmetadata', 'durationchange', 'seeked', 'ratechange', 'volumechange', 'ended', 'emptied', 'webkitpresentationmodechanged', 'enterpictureinpicture', 'leavepictureinpicture'];
  function add(v){
    if (vids.has(v)) return; vids.add(v);
    if (v.getRootNode() !== document) EV.forEach(function(e){ v.addEventListener(e, on); });
    v.addEventListener('timeupdate', function(){ if (v === cur) state(false); });
  }
  function on(e){ var v = e.target; if (!v || v.nodeName !== 'VIDEO') return; add(v); if (e.type === 'play' && !real(v)) setTimeout(function(){ state(true); }, 400); state(true); }
  EV.forEach(function(e){ document.addEventListener(e, on, true); });
  function pip(v){ return v.webkitPresentationMode === 'picture-in-picture' || document.pictureInPictureElement === v; }
  function title(){
    var m = navigator.mediaSession && navigator.mediaSession.metadata;
    return (m && m.title) || document.title || '';
  }
  function state(force){
    if (!C.video) return;
    var v = pick();
    if (v !== cur) { cur = v; force = true; }
    if (!v) { if (lastSent !== '-') { lastSent = '-'; post({k: 'v', has: false}); } return; }
    var now = Date.now(), d = v.duration, tr = [];
    if (!force && now - lastAt < (watch ? 900 : 4500)) return;
    for (var i = 0; i < v.textTracks.length && i < 40; i++) { var t = v.textTracks[i]; if (/subtitles|captions/.test(t.kind)) tr.push({i: i, l: t.label || t.language || ('#' + (i + 1)), on: t.mode === 'showing'}); }
    var m = navigator.mediaSession && navigator.mediaSession.metadata, art = m && m.artwork && m.artwork.length ? m.artwork[m.artwork.length - 1].src : (v.poster || '');
    var o = {k: 'v', has: true, on: !v.paused && !v.ended, t: v.currentTime || 0, d: isFinite(d) ? d || 0 : 0, live: d === Infinity, r: v.playbackRate, mu: v.muted, lp: v.loop,
             w: v.videoWidth, h: v.videoHeight, ti: title(), art: /^https?:/.test(art) ? art : '', pip: pip(v), cp: !!(v.webkitSupportsPresentationMode ? v.webkitSupportsPresentationMode('picture-in-picture') : document.pictureInPictureEnabled),
             tr: tr, au: !!(m && m.artist) ? m.artist : ''};
    var key = JSON.stringify([o.on, o.d, o.live, o.r, o.mu, o.lp, o.w, o.ti, o.pip, tr, o.art]);
    if (!force && key === lastSent && Math.abs(o.t - lastT - (o.on ? (now - lastAt) / 1000 * o.r : 0)) < 1.2 && !watch) return;
    lastSent = key; lastT = o.t; lastAt = now;
    post(o);
  }

  // ---------- big / mini: the video fills the web view, also from inside nested frames ----------
  var bigEl = null, ups = [];
  function clearBig(){
    if (bigEl) { bigEl.removeAttribute('data-ba-big'); bigEl.removeAttribute('data-ba-mini'); }
    ups.forEach(function(e){ e.removeAttribute('data-ba-up'); }); ups = []; bigEl = null;
    document.documentElement.removeAttribute('data-ba-lock');
  }
  function enlarge(el, mode){
    clearBig(); if (!el || !mode) return;
    putCSS(); bigEl = el; el.setAttribute(mode === 'mini' ? 'data-ba-mini' : 'data-ba-big', '');
    for (var p = el.parentNode; p && p !== document.documentElement; p = p.parentNode || p.host) {
      if (p.host && p.nodeType === 11) { if (!p.querySelector('style[data-ba]')) { var s = document.createElement('style'); s.setAttribute('data-ba', ''); s.textContent = css.textContent; p.appendChild(s); } p = p.host; }
      if (p.nodeType !== 1 || p === document.body) continue;
      p.setAttribute('data-ba-up', ''); ups.push(p);
    }
    if (mode !== 'mini') document.documentElement.setAttribute('data-ba-lock', '');
  }
  function tellParent(mode){ if (!top) parent.postMessage({[K]: mode || 'off'}, '*'); }
  addEventListener('message', function(e){
    var m = e.data && e.data[K]; if (!m) return;
    var fr = document.querySelectorAll('iframe'), hit = null;
    for (var i = 0; i < fr.length; i++) if (fr[i].contentWindow === e.source) hit = fr[i];
    if (!hit) return;
    e.stopImmediatePropagation();
    enlarge(hit, m === 'off' ? null : m); tellParent(m);
  }, true);

  // ---------- small version in the page while scrolling on ----------
  var spot = null, mini = false, io = 0, shut = null;
  function checkScroll(){
    io = 0;
    if (!C.mini || !cur) return;
    if (mini) {
      var s = spot && spot.getBoundingClientRect();
      if (!s || cur.ended || !cur.isConnected || (s.bottom > 60 && s.top < innerHeight - 60 && s.height > 0)) unMini();
      return;
    }
    if (bigEl || cur.paused || cur === shut || pip(cur) || deco(cur) || (cur.duration || 0) < 20 && cur.duration !== Infinity) return;
    var r = rect(cur);
    if (r.width < 200 || !(r.bottom < 10 || r.top > innerHeight - 10)) return;
    // the empty place stays as big as it was, so the page doesn't jump
    spot = document.createElement('div'); spot.style.cssText = 'width:' + r.width + 'px;height:' + r.height + 'px;pointer-events:none;' + (getComputedStyle(cur).position === 'absolute' ? 'position:absolute;top:0;left:0;' : '');
    cur.parentNode.insertBefore(spot, cur); mini = true; enlarge(cur, 'mini');
    post({k: 'inmini', on: true});
  }
  function unMini(){ if (!mini) return; mini = false; clearBig(); if (spot) spot.remove(); spot = null; post({k: 'inmini', on: false}); }
  addEventListener('scroll', function(){ if (!io && (cur || mini)) io = setTimeout(checkScroll, 180); }, {capture: true, passive: true});
  addEventListener('click', function(e){                       // tap on the small video → back to its place
    if (!mini || e.target !== cur) return;
    e.preventDefault(); e.stopImmediatePropagation();
    var s = spot; if (s) s.scrollIntoView({block: 'center', behavior: 'smooth'});
  }, true);

  window.__ba = function(c, a){
    var v = cur || pick();
    if (c === 'watch') { watch = !!a; if (a) state(true); return; }
    if (c === 'scan') { scan(document, 0); state(true); return; }
    if (c === 'glass') { glass(!!a); return; }
    if (c === 'game') { putCSS(); if (a) document.documentElement.setAttribute('data-ba-game', ''); else document.documentElement.removeAttribute('data-ba-game'); return; }
    if (c === 'keys') { keys(a); return; }
    if (c === 'nomini') { shut = cur; unMini(); if (cur) cur.pause(); return; }
    if (!v) return;
    switch (c) {
      case 'play': v.play(); break;
      case 'pause': v.pause(); break;
      case 'toggle': v.paused ? v.play() : v.pause(); break;
      case 'seek': v.currentTime = a; break;
      case 'skip': v.currentTime = Math.max(0, Math.min(isFinite(v.duration) ? v.duration - 0.2 : 1e12, v.currentTime + a)); break;
      case 'rate': v.defaultPlaybackRate = a; v.playbackRate = a; break;
      case 'mute': v.muted = !v.muted; break;
      case 'loop': v.loop = !v.loop; break;
      case 'fit': document.documentElement.style.setProperty('--ba-fit', a ? 'cover' : 'contain'); v.style.setProperty('--ba-fit', a ? 'cover' : 'contain'); break;
      case 'big': unMini(); if (a) { enlarge(v, 'big'); tellParent('big'); } else { clearBig(); tellParent(null); } break;
      case 'pip':
        var want = a === undefined || a === null ? !pip(v) : !!a;
        if (want === pip(v)) break;
        if (v.webkitSetPresentationMode) { v.disablePictureInPicture = false; v.webkitSetPresentationMode(want ? 'picture-in-picture' : 'inline'); }
        else if (want) v.requestPictureInPicture(); else document.exitPictureInPicture();
        break;
      case 'airplay': if (v.webkitShowPlaybackTargetPicker) v.webkitShowPlaybackTargetPicker(); break;
      case 'full': if (v.webkitEnterFullscreen) v.webkitEnterFullscreen(); break;
      case 'track': for (var i = 0; i < v.textTracks.length; i++) v.textTracks[i].mode = i === a ? 'showing' : 'disabled'; break;
    }
    setTimeout(function(){ state(true); }, 60);
  };

  // ---------- games ----------
  var gl = '', gameSent = '';
  document.addEventListener('ba-gl', function(e){ gl = String(e.detail || 'webgl|'); setTimeout(game, 900); setTimeout(game, 4000); });
  function game(){
    if (!C.game) return;
    var l = document.querySelectorAll('canvas'), big = 0;
    for (var i = 0; i < l.length; i++) { var r = rect(l[i]); big = Math.max(big, r.width * r.height / (innerWidth * innerHeight || 1)); }
    var s = big > 0.45 && gl ? gl : '';
    if (s !== gameSent) { gameSent = s; post({k: 'game', gl: s}); }
  }
  // on-screen gamepad → keyboard events, in this frame and the ones below
  var CODES = {ArrowUp: 38, ArrowDown: 40, ArrowLeft: 37, ArrowRight: 39, KeyW: 87, KeyA: 65, KeyS: 83, KeyD: 68, Space: 32, ShiftLeft: 16, KeyE: 69, KeyF: 70, KeyQ: 81, KeyR: 82, Enter: 13, Escape: 27};
  function keys(a){
    var code = a[0], down = a[1], key = code.indexOf('Key') === 0 ? code.slice(3).toLowerCase() : code === 'Space' ? ' ' : code === 'ShiftLeft' ? 'Shift' : code, n = CODES[code] || 0;
    var l = document.querySelectorAll('canvas'), t = document.activeElement && document.activeElement !== document.body ? document.activeElement : (l[0] || document.body || document);
    var ev = new KeyboardEvent(down ? 'keydown' : 'keyup', {key: key, code: code, bubbles: true, cancelable: true, composed: true, shiftKey: code === 'ShiftLeft' && down});
    try { Object.defineProperty(ev, 'keyCode', {get: function(){ return n; }}); Object.defineProperty(ev, 'which', {get: function(){ return n; }}); } catch(e){}
    t.dispatchEvent(ev);
  }

  // ---------- see-through pages ----------
  var glassOn = false, gt = 0;
  function glass(on){ glassOn = on; putCSS(); if (on) { document.documentElement.setAttribute('data-ba-glass', ''); clearBG(); } else document.documentElement.removeAttribute('data-ba-glass'); }
  function clearBG(){
    gt = 0; if (!glassOn || !document.body) return;
    var W = innerWidth, Hh = innerHeight, q = [document.body], n = 0;
    while (q.length && n < 700) {
      var e = q.shift(); n++;
      for (var c = e.firstElementChild; c; c = c.nextElementSibling) {
        var r = c.getBoundingClientRect();
        if (r.width < W * 0.85 || r.height < Hh * 0.4) continue;                // only layers that make up the page itself
        if (!c.hasAttribute('data-ba-clear')) { var p = getComputedStyle(c).position; if (p !== 'fixed' && !/^(IMG|VIDEO|CANVAS|IFRAME|PICTURE)$/.test(c.nodeName)) c.setAttribute('data-ba-clear', ''); }
        q.push(c);
      }
    }
  }

  // ---------- start ----------
  function icon(){
    if (!top) return;
    var l = document.querySelectorAll('link[rel~="apple-touch-icon" i],link[rel="apple-touch-icon-precomposed" i],link[rel~="icon" i]'), best = '', bs = -1;
    for (var i = 0; i < l.length; i++) {
      var s = parseInt((l[i].getAttribute('sizes') || '').split('x')[0], 10) || 0, u = l[i].href;
      if (/apple/i.test(l[i].rel)) s = Math.max(s, 170); if (/\.svg/i.test(u) || !/^https:/.test(u)) continue;
      if (s > 260) s = 100; if (s > bs) { bs = s; best = u; }
    }
    if (best) post({k: 'icon', u: best});
  }
  function boot(){
    putCSS(); scan(document, 0); state(true); icon(); game();
    if (C.glass) glass(true);
    var t = 0;
    new MutationObserver(function(l){
      if (glassOn && !gt) gt = setTimeout(clearBG, 350);
      if (t) return;
      for (var i = 0; i < l.length; i++) for (var j = 0; j < l[i].addedNodes.length; j++) {
        var n = l[i].addedNodes[j];
        if (n.nodeType === 1 && (n.nodeName === 'VIDEO' || (n.firstElementChild && n.querySelector('video,canvas')))) { t = setTimeout(function(){ t = 0; scan(document, 9); state(true); game(); }, 250); return; }
      }
    }).observe(document.documentElement, {childList: true, subtree: true});
  }
  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', boot); else boot();
  addEventListener('load', function(){ icon(); if (glassOn) clearBG(); setTimeout(function(){ scan(document, 0); state(true); game(); }, 1200); });
  addEventListener('pagehide', function(){ post({k: 'v', has: false}); if (gameSent) { gameSent = ''; post({k: 'game', gl: ''}); } });
  addEventListener('pageshow', function(e){ if (e.persisted) { lastSent = ''; state(true); game(); } });
})(__C__);
