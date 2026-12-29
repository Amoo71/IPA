// Shielded from the page: finds login forms, fills them and notices new passwords.
(function(C){
  if (window.__baForms) return;
  var H = window.webkit && webkit.messageHandlers && webkit.messageHandlers.baform; if (!H) return;
  if (location.protocol !== 'https:' && location.hostname !== 'localhost') return;        // never on unencrypted pages
  var filled = false, last = null, sent = '', userT = '';
  function post(o){ try { H.postMessage(o); } catch(e){} }
  function vis(e){
    if (!e || e.disabled || e.readOnly) return false;
    var r = e.getBoundingClientRect(), s = getComputedStyle(e);
    if (r.width < 30 || r.height < 10 || s.visibility === 'hidden' || s.display === 'none') return false;
    // hidden traps: see-through parents or fields pushed off the page
    for (var p = e, n = 0; p && n < 12; p = p.parentElement, n++) if (+getComputedStyle(p).opacity < 0.1) return false;
    return r.right > 0 && r.left < innerWidth + 50 && r.bottom + scrollY > 0;
  }
  function all(sel){ return Array.prototype.filter.call(document.querySelectorAll(sel), vis); }
  function hint(e){ return ((e.name || '') + ' ' + (e.id || '') + ' ' + (e.autocomplete || '') + ' ' + (e.placeholder || '') + ' ' + (e.getAttribute('aria-label') || '')).toLowerCase(); }
  function isNew(e){ return e.autocomplete === 'new-password' || /new|neu|confirm|repeat|wiederhol|bestätig|create|signup|register/.test(hint(e)); }
  function isUser(e){ return /^(text|email|tel|)$/.test(e.type) && /user|email|e-mail|login|account|benutzer|nutzer|kunden|identifier|phone|telefon|mitglied/.test(hint(e)) && !/search|suche|code|otp|captcha/.test(hint(e)); }
  function isCode(e){ return e.autocomplete === 'one-time-code' || (/^(text|tel|number|)$/.test(e.type) && /otp|one-time|2fa|totp|verification.?code|authenticator|sicherheitscode/.test(hint(e))); }
  function userFor(pw){
    var scope = (pw && pw.form) || document, l = Array.prototype.filter.call(scope.querySelectorAll('input'), function(e){ return /^(text|email|tel|)$/.test(e.type) && vis(e) && !isCode(e); });
    var u = l.filter(isUser)[0]; if (u || !pw) return u || null;
    var before = l.filter(function(e){ return e.compareDocumentPosition(pw) & 4; }); return before[before.length - 1] || null;
  }
  function find(){
    var pws = all('input[type="password"]'), cur = pws.filter(function(e){ return !isNew(e); })[0] || (pws.length === 1 ? pws[0] : null), nw = pws.filter(isNew);
    if (pws.length > 1 && !nw.length) nw = pws.slice(1);
    var fresh = pws.length > 0 && (nw.length === pws.length || pws.length > 1);
    var u = userFor(cur || pws[0]); if (!pws.length && !u) u = all('input').filter(function(e){ return isUser(e) && (/username|email|webauthn/.test(e.autocomplete) || /login|signin|sign-in|anmeld|auth|account/i.test(location.href)); })[0] || null;
    return {pw: cur, all: pws, fresh: fresh, user: u, code: all('input').filter(isCode)[0] || null};
  }
  function look(){
    var f = find(), s = [!!f.pw || f.all.length > 0, f.fresh, !!f.user, !!f.code].join();
    if (s === sent) return; sent = s;
    post({k: 'form', pw: f.all.length > 0, fresh: f.fresh, user: !!f.user, code: !!f.code});
  }
  function type(e, v){
    if (!e || e.value === v) return;
    var d = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value');
    e.focus({preventScroll: true}); d.set.call(e, v);                       // the way React & co. notice it
    e.dispatchEvent(new InputEvent('input', {bubbles: true, inputType: 'insertText', data: v}));
    e.dispatchEvent(new Event('change', {bubbles: true}));
  }
  window.__baForms = function(c, a){
    var f = find();
    if (c === 'fill') {
      if (a.auto && filled) return false; filled = true;
      if (a.u && f.user && (!a.auto || !f.user.value || !f.pw)) type(f.user, a.u);
      if (a.p) { if (f.fresh && a.gen) f.all.forEach(function(e){ type(e, a.p); }); else if (f.pw && (!a.auto || !f.pw.value)) type(f.pw, a.p); }
      if (document.activeElement && a.auto) document.activeElement.blur();
      return true;
    }
    if (c === 'code' && f.code) { type(f.code, a); return true; }
    return false;
  };
  function remember(){
    var f = find(), pw = f.all.filter(function(e){ return e.value; });
    if (f.user && f.user.value) userT = f.user.value;
    if (!pw.length) return;
    last = {u: (f.user && f.user.value) || userT, p: (pw[pw.length - 1] || pw[0]).value, fresh: f.fresh, at: Date.now()};
  }
  var told = '', toldAt = 0;
  function send(){
    remember(); if (!last || last.p.length < 3 || Date.now() - last.at > 60000) return;
    var k = last.u + '\n' + last.p; if (k !== told || Date.now() - toldAt > 5000) { told = k; toldAt = Date.now(); post({k: 'login', u: last.u, p: last.p, fresh: last.fresh}); }     // click + submit = one login
    last = null;
  }
  document.addEventListener('submit', send, true);
  document.addEventListener('click', function(e){ var b = e.target.closest && e.target.closest('button,input[type=submit],[role=button],a'); if (b) { remember(); if (last && (b.type === 'submit' || /log ?in|sign ?in|anmeld|einlogg|weiter|continue|next|registr|sign ?up|konto|submit/i.test(b.textContent || b.value || ''))) send(); } }, true);
  document.addEventListener('keydown', function(e){ if (e.key === 'Enter' && e.target && e.target.nodeName === 'INPUT') setTimeout(send, 0); }, true);
  document.addEventListener('change', remember, true);
  document.addEventListener('focusin', function(e){ var t = e.target; if (t && t.nodeName === 'INPUT') { var f = find(); if (t === f.user || f.all.indexOf(t) >= 0 || t === f.code) post({k: 'focus', fresh: f.fresh, code: t === f.code}); } }, true);
  addEventListener('pagehide', function(){ if (last && Date.now() - last.at < 4000) send(); });
  var t = 0;
  function soon(){ if (!t) t = setTimeout(function(){ t = 0; look(); }, 350); }
  function boot(){ look(); new MutationObserver(soon).observe(document.documentElement, {childList: true, subtree: true, attributes: true, attributeFilter: ['type', 'style', 'class', 'hidden']}); }
  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', boot); else boot();
  addEventListener('load', soon);
})(__C__);
