"""Small website for the interface test."""
import sys
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
P = {
"/light": "<title>Light page</title><meta name=viewport content='width=device-width'><body style='background:#fff;color:#111;font:18px sans-serif'><h1>Light page</h1><p>Plain white page.</p><div style='background:#ffe;border:1px solid #ccc;padding:20px'>Box</div><div style='position:fixed;bottom:0;left:0;right:0;background:#d33;color:#fff;padding:12px'>fixed bottom bar</div>" + "<p>text</p>" * 60,
"/video": "<title>Video page</title><meta name=viewport content='width=device-width'><body style='background:#fff'><h2>Video</h2><video id=v controls muted playsinline autoplay width=100% src='https://media.w3.org/2010/05/sintel/trailer.mp4'></video>" + "<p>text</p>" * 60,
"/game": "<title>Game</title><meta name=viewport content='width=device-width'><style>html,body{margin:0;height:100%;overflow:hidden}canvas{position:fixed;inset:0;width:100vw;height:100vh}#k{position:fixed;left:20px;top:45%;color:#fff;font:20px monospace}</style><canvas id=c></canvas><div id=k>keys:</div><script type=module>import * as T from 'https://cdn.jsdelivr.net/npm/three@0.170/build/three.module.js';const r=new T.WebGLRenderer({canvas:c,antialias:true}),s=new T.Scene(),a=new T.PerspectiveCamera(60,1,.1,99);a.position.z=4;s.background=new T.Color(0x2255aa);const m=new T.Mesh(new T.TorusKnotGeometry(1,.35,200,32),new T.MeshNormalMaterial());s.add(m);function z(){r.setPixelRatio(devicePixelRatio);r.setSize(innerWidth,innerHeight,false);a.aspect=innerWidth/innerHeight;a.updateProjectionMatrix()}z();addEventListener('resize',z);addEventListener('keydown',e=>{k.textContent+=' '+e.code});r.setAnimationLoop(t=>{m.rotation.y=t/900;m.rotation.x=t/1500;r.render(s,a)});setInterval(()=>{document.title='Game '+innerWidth+'x'+innerHeight+'@'+devicePixelRatio},500)</script>",
"/file": "<title>File page</title><meta name=viewport content='width=device-width'><body style='background:#fff;font:22px sans-serif'><p><a href='/big.zip' download>Load the file</a></p>",
}
import io, zipfile, random, re
b = io.BytesIO()
with zipfile.ZipFile(b, "w") as z: z.writestr("a.txt", "hallo"); z.writestr("b.bin", random.Random(2).randbytes(24_000_000))
BIG = b.getvalue()
e = io.BytesIO()
with zipfile.ZipFile(e, "w", zipfile.ZIP_DEFLATED) as z:
    z.writestr("manifest.json", '{"manifest_version":3,"name":"Test extension","version":"1.0","permissions":["storage","tabs"],"host_permissions":["<all_urls>"],"action":{"default_popup":"popup.html"},"background":{"service_worker":"bg.js"},"content_scripts":[{"matches":["<all_urls>"],"js":["c.js"]}]}')
    z.writestr("lib.js", "self.word='background '")
    z.writestr("bg.js", "importScripts('lib.js');chrome.runtime.onMessage.addListener((m,s,r)=>{chrome.storage.local.set({n:1}).then(()=>chrome.storage.local.get('n')).then(v=>r(self.word+v.n));return true})")
    z.writestr("c.js", "const show=t=>{const d=document.createElement('h2');d.textContent='extension: '+t;document.body.prepend(d)};chrome.runtime.sendMessage('hi').then(a=>show('P '+a),e=>show('E '+e));setTimeout(()=>chrome.runtime.sendMessage('hi',a=>show('C '+a+' '+(chrome.runtime.lastError&&chrome.runtime.lastError.message))),2000)")
    z.writestr("popup.html", "<body style='font:20px sans-serif;padding:20px'><b>Popup works</b><script src=p.js></script>")
    z.writestr("p.js", "chrome.tabs.query({active:true,currentWindow:true}).then(t=>{const p=document.createElement('p');p.textContent='tab: '+(t[0]&&t[0].title);document.body.append(p)})")
FILES = {
    "/ext.zip": ("application/zip", e.getvalue()),
    "/style.user.css": ("text/css", b'/* ==UserStyle==\n@name Test style\n==/UserStyle== */\n@-moz-document domain("127.0.0.1") { h1 { color: #ff3bd4 !important; outline: 4px solid #ff3bd4 } }\n@-moz-document domain("example.com") { h1 { display: none !important } }'),
    "/yes.user.js": ("text/javascript", b"// ==UserScript==\n// @name Yes\n// @match http://127.0.0.1/*\n// ==/UserScript==\nconst h=document.createElement('h3');h.textContent='userscript ok';document.body.prepend(h)"),
    "/no.user.js": ("text/javascript", b"// ==UserScript==\n// @name No\n// @match https://example.com/*\n// ==/UserScript==\nconst h=document.createElement('h3');h.textContent='WRONG SITE';document.body.prepend(h)"),
}
class H(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    def do_GET(self):
        if self.path == "/big.zip":
            m = re.match(r"bytes=(\d+)-(\d*)", self.headers.get("Range") or "")
            a, e = (int(m[1]), int(m[2]) if m[2] else len(BIG) - 1) if m else (0, len(BIG) - 1)
            self.send_response(206 if m else 200)
            if m: self.send_header("Content-Range", f"bytes {a}-{e}/{len(BIG)}")
            self.send_header("ETag", '"x"'); self.send_header("Content-Type", "application/zip"); self.send_header("Content-Length", str(e - a + 1)); self.end_headers()
            try: self.wfile.write(BIG[a:e + 1])
            except OSError: pass
            return
        if self.path in FILES:
            t, d = FILES[self.path]
            self.send_response(200); self.send_header("Content-Type", t); self.send_header("Content-Length", str(len(d))); self.end_headers(); self.wfile.write(d); return
        h = P.get(self.path); c = 200 if h else 404
        d = ("<!doctype html>" + (h or "none")).encode()
        self.send_response(c); self.send_header("Content-Type", "text/html; charset=utf-8"); self.send_header("Content-Length", str(len(d))); self.end_headers(); self.wfile.write(d)
ThreadingHTTPServer(("127.0.0.1", int(sys.argv[1])), H).serve_forever()
