// Runs in the page itself, before anything else: device emulation, game optimisations, add-on styles, passkeys.
(function(C){
  if (window.__baPage) return;
  try { Object.defineProperty(window, '__baPage', {value: 1}); } catch(e){ return; }
  var host = location.hostname.replace(/^(www|m)\.(?=.+\.)/, ''), top = window === window.top;
  var S = (C.sites && C.sites[host]) || {}, D = S.d || C.def || {};
  function def(o, k, v){ try { Object.defineProperty(o, k, {get: function(){ return v; }, configurable: true}); } catch(e){} }

  // --- Desktop modes ---
  if (D.p) def(Navigator.prototype, 'platform', D.p);
  if (D.v) def(Navigator.prototype, 'vendor', D.v);
  if (D.touch === false) def(Navigator.prototype, 'maxTouchPoints', 0);
  if (D.ch) {
    var brands = [{brand: D.edge ? 'Microsoft Edge' : 'Google Chrome', version: String(D.ch)}, {brand: 'Chromium', version: String(D.ch)}, {brand: 'Not)A;Brand', version: '24'}];
    def(Navigator.prototype, 'userAgentData', {brands: brands, mobile: D.os === 'Android', platform: D.os,
      getHighEntropyValues: function(){ return Promise.resolve({brands: brands, fullVersionList: brands, mobile: D.os === 'Android', platform: D.os, platformVersion: D.os === 'Android' ? '16.0.0' : '19.0.0', architecture: 'x86', bitness: '64', model: ''}); },
      toJSON: function(){ return {brands: brands, mobile: D.os === 'Android', platform: D.os}; }});
    if (!window.chrome) try { window.chrome = {runtime: undefined, app: {}, csi: function(){}, loadTimes: function(){}}; } catch(e){}
  }
  if (D.w && top) {
    var want = 'width=' + D.w + ', minimum-scale=0.1, maximum-scale=6, user-scalable=yes';
    var fixVP = function(m){ if (m.content !== want) m.content = want; };
    var ownVP = function(){
      var h = document.head || document.documentElement;
      if (!h || document.querySelector('meta[name="viewport" i]')) return;
      var m = document.createElement('meta'); m.name = 'viewport'; m.content = want; h.appendChild(m);
    };
    ownVP();
    new MutationObserver(function(l){
      for (var i = 0; i < l.length; i++) {
        if (l[i].type === 'attributes') { if (/^viewport$/i.test(l[i].target.name || '')) fixVP(l[i].target); continue; }
        for (var j = 0; j < l[i].addedNodes.length; j++) { var n = l[i].addedNodes[j]; if (n.nodeName === 'META' && /^viewport$/i.test(n.name || '')) fixVP(n); }
      }
    }).observe(document, {childList: true, subtree: true, attributes: true, attributeFilter: ['content']});
    document.addEventListener('DOMContentLoaded', function(){ ownVP(); var l = document.querySelectorAll('meta[name="viewport" i]'); for (var i = 0; i < l.length; i++) fixVP(l[i]); });
  }

  // --- Games: WebGL / WebGPU / three.js ---
  // Pages on an iPhone render at 3× (nine pixels per point). Capping that is the biggest win for three.js & co.
  var cap = S.cap || 0;
  if (cap && window.devicePixelRatio > cap) def(window, 'devicePixelRatio', cap);
  function tell(kind){ try { document.dispatchEvent(new CustomEvent('ba-gl', {detail: kind + '|' + (window.__THREE__ || '')})); } catch(e){} }
  function patch(P){
    if (!P || !P.prototype || !P.prototype.getContext) return;
    var o = P.prototype.getContext;
    P.prototype.getContext = function(t, a){
      var gl = /webgl/.test(t);
      if (gl) {
        a = Object.assign({}, a || {});
        a.powerPreference = 'high-performance';                       // the fast GPU path
        if (a.failIfMajorPerformanceCaveat) a.failIfMajorPerformanceCaveat = false;
        if (S.game && C.noAA) a.antialias = false;
      }
      var c = gl ? o.call(this, t, a) : o.apply(this, arguments);
      if (c && C.game && (gl || t === 'webgpu')) tell(t === 'webgpu' ? 'webgpu' : 'webgl');
      return c;
    };
  }
  patch(window.HTMLCanvasElement);
  patch(window.OffscreenCanvas);
  if (navigator.gpu && navigator.gpu.requestAdapter) {
    var ra = navigator.gpu.requestAdapter;
    try { GPU.prototype.requestAdapter = function(o){ return ra.call(this, Object.assign({powerPreference: 'high-performance'}, o || {})); }; } catch(e){}
  }

  // --- Add-ons: does a match pattern cover this page? ---
  function hit(p){
    var u = location.href;
    if (p === '<all_urls>' || p === '*') return /^https?:/.test(u);
    if (p.length > 2 && p[0] === '/' && p[p.length - 1] === '/') { try { return new RegExp(p.slice(1, -1)).test(u); } catch(e){ return false; } }
    var r = p.replace(/[.+?^${}()|[\]\\]/g, '\\$&').replace(/^\*:\/\//, 'https?://').replace(/^http\*:/, 'https?:').replace(/:\/\/\*\\\./, '://([^/]+\\.)?').replace(/\*/g, '.*');
    // a pattern without a port is for every port
    try { r = new RegExp('^' + r + '$', 'i'); return r.test(u) || (!!location.port && r.test(u.replace(':' + location.port, ''))); } catch(e){ return false; }
  }
  Object.defineProperty(window, '__baMatch', {value: function(m, x){ return (!m.length || m.some(hit)) && !x.some(hit); }});
  function test(t){
    var u = location.href, v = t[1];
    if (t[0] === 'url') return u === v || u.replace(/#.*$/, '') === v;
    if (t[0] === 'prefix') return u.indexOf(v) === 0;
    if (t[0] === 'domain') return location.hostname === v || location.hostname.slice(-v.length - 1) === '.' + v;
    if (t[0] === 're') { try { return new RegExp('^(?:' + v + ')$').test(u); } catch(e){ return false; } }
    return true;
  }
  var sheet = null;
  function css(styles){
    var out = '';
    (styles || []).forEach(function(s){ if (s.m && !s.m.some(hit)) return; s.p.forEach(function(p){ if (!p.t.length || p.t.some(test)) out += p.c + '\n'; }); });
    if (C.accent && top) out += ':root{accent-color:' + C.accent + '}::selection{background:' + C.accent + '66}';
    if (!out && !sheet) return;
    if (!sheet) { sheet = document.createElement('style'); sheet.id = 'ba-addons'; }
    sheet.textContent = out;
    var put = function(){ var h = document.head || document.documentElement; if (h && sheet.parentNode !== h) h.appendChild(sheet); };
    put();
    document.addEventListener('DOMContentLoaded', put);
  }
  css(C.styles);
  Object.defineProperty(window, '__baCSS', {value: css});

  // --- Passkeys: kept in BrowserA's own vault (Apple's need a special permission for browsers) ---
  var pk = window.webkit && webkit.messageHandlers && webkit.messageHandlers.bapk;
  if (C.passkeys && pk && window.isSecureContext && window.PublicKeyCredential === undefined || C.passkeys && pk && window.isSecureContext && C.pkAlways) {
    var post = pk.postMessage.bind(pk);
    var b64 = function(b){ b = b instanceof ArrayBuffer ? new Uint8Array(b) : new Uint8Array(b.buffer, b.byteOffset, b.byteLength); var s = ''; for (var i = 0; i < b.length; i++) s += String.fromCharCode(b[i]); return btoa(s); };
    var buf = function(s){ s = atob(s); var b = new Uint8Array(s.length); for (var i = 0; i < s.length; i++) b[i] = s.charCodeAt(i); return b.buffer; };
    var url = function(s){ return s.replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, ''); };
    var PKC = window.PublicKeyCredential && window.PublicKeyCredential.prototype && !C.pkAlways ? window.PublicKeyCredential : function PublicKeyCredential(){ throw new TypeError('Illegal constructor'); };
    var Att = window.AuthenticatorAttestationResponse || function AuthenticatorAttestationResponse(){}, Ass = window.AuthenticatorAssertionResponse || function AuthenticatorAssertionResponse(){};
    var make = function(proto, props){ var o = Object.create(proto); Object.keys(props).forEach(function(k){ Object.defineProperty(o, k, {value: props[k], enumerable: true}); }); return o; };
    var wrap = function(r, reg){
      var resp = reg
        ? make(Att.prototype, {clientDataJSON: buf(r.client), attestationObject: buf(r.att), getAuthenticatorData: function(){ return buf(r.auth); }, getPublicKey: function(){ return r.spki ? buf(r.spki) : null; }, getPublicKeyAlgorithm: function(){ return r.alg; }, getTransports: function(){ return ['internal', 'hybrid']; }})
        : make(Ass.prototype, {clientDataJSON: buf(r.client), authenticatorData: buf(r.auth), signature: buf(r.sig), userHandle: r.user ? buf(r.user) : null});
      var ext = reg ? {credProps: {rk: true}} : {};
      var c = make(PKC.prototype, {id: url(r.id), rawId: buf(r.id), type: 'public-key', authenticatorAttachment: 'platform', response: resp, getClientExtensionResults: function(){ return ext; }});
      Object.defineProperty(c, 'toJSON', {value: function(){
        var j = {id: c.id, rawId: c.id, type: c.type, authenticatorAttachment: 'platform', clientExtensionResults: ext};
        j.response = reg ? {clientDataJSON: url(r.client), attestationObject: url(r.att), authenticatorData: url(r.auth), publicKeyAlgorithm: r.alg, transports: ['internal', 'hybrid']}
                         : {clientDataJSON: url(r.client), authenticatorData: url(r.auth), signature: url(r.sig), userHandle: r.user ? url(r.user) : undefined};
        if (reg && r.spki) j.response.publicKey = url(r.spki);
        return j;
      }});
      return c;
    };
    var count = 0;
    var ask = function(msg, signal){
      msg.n = Date.now() + '.' + (++count);
      if (signal && signal.aborted) return Promise.reject(signal.reason || new DOMException('Aborted', 'AbortError'));
      return new Promise(function(ok, no){
        if (signal) signal.addEventListener('abort', function(){ post({op: 'cancel', n: msg.n}); no(signal.reason || new DOMException('Aborted', 'AbortError')); });
        post(msg).then(function(r){ r && !r.error ? ok(r) : no(new DOMException((r && r.text) || 'The operation was not allowed.', (r && r.error) || 'NotAllowedError')); },
                       function(){ no(new DOMException('The operation was not allowed.', 'NotAllowedError')); });
      });
    };
    var CC = navigator.credentials || {}, oc = CC.create && CC.create.bind(CC), og = CC.get && CC.get.bind(CC);
    var list = function(l){ return (l || []).map(function(c){ return b64(c.id); }); };
    var create = function(o){
      if (!o || !o.publicKey) return oc ? oc(o) : Promise.reject(new DOMException('Not supported', 'NotSupportedError'));
      var p = o.publicKey;
      return ask({op: 'create', rp: (p.rp && p.rp.id) || '', rpName: (p.rp && p.rp.name) || '', user: b64(p.user.id), name: p.user.name || '', display: p.user.displayName || '', challenge: b64(p.challenge),
                  algs: (p.pubKeyCredParams || []).map(function(a){ return a.alg; }), exclude: list(p.excludeCredentials)}, o.signal).then(function(r){ return wrap(r, true); });
    };
    var get = function(o){
      if (!o || !o.publicKey) return og ? og(o) : Promise.resolve(null);
      var p = o.publicKey;
      return ask({op: 'get', rp: p.rpId || '', challenge: b64(p.challenge), allow: list(p.allowCredentials), quiet: o.mediation === 'conditional'}, o.signal).then(function(r){ return wrap(r, false); });
    };
    try {
      if (navigator.credentials) { Object.defineProperty(navigator.credentials, 'create', {value: create, configurable: true}); Object.defineProperty(navigator.credentials, 'get', {value: get, configurable: true}); }
      else def(Navigator.prototype, 'credentials', {create: create, get: get, store: function(){ return Promise.resolve(); }, preventSilentAccess: function(){ return Promise.resolve(); }});
      PKC.isUserVerifyingPlatformAuthenticatorAvailable = function(){ return Promise.resolve(true); };
      PKC.isConditionalMediationAvailable = function(){ return Promise.resolve(true); };
      PKC.getClientCapabilities = function(){ return Promise.resolve({conditionalGet: true, passkeyPlatformAuthenticator: true, userVerifyingPlatformAuthenticator: true}); };
      var fromURL = function(s){ s = s.replace(/-/g, '+').replace(/_/g, '/'); while (s.length % 4) s += '='; return buf(s); };
      var ids = function(l){ return (l || []).map(function(c){ return Object.assign({}, c, {id: fromURL(c.id)}); }); };
      PKC.parseCreationOptionsFromJSON = function(o){ return Object.assign({}, o, {challenge: fromURL(o.challenge), user: Object.assign({}, o.user, {id: fromURL(o.user.id)}), excludeCredentials: ids(o.excludeCredentials)}); };
      PKC.parseRequestOptionsFromJSON = function(o){ return Object.assign({}, o, {challenge: fromURL(o.challenge), allowCredentials: ids(o.allowCredentials)}); };
      Object.defineProperty(window, 'PublicKeyCredential', {value: PKC, configurable: true, writable: true});
      if (!window.AuthenticatorAttestationResponse) window.AuthenticatorAttestationResponse = Att;
      if (!window.AuthenticatorAssertionResponse) window.AuthenticatorAssertionResponse = Ass;
    } catch(e){}
  }
})(__C__);
