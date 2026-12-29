"""Test server for downloads: ranges, no ranges, connections that break off, unknown size."""
import os, random, re, socketserver, sys, time, zipfile
from http.server import BaseHTTPRequestHandler

d, port = sys.argv[1], int(sys.argv[2])
os.makedirs(d, exist_ok=True)
data = random.Random(1).randbytes(40_000_000)
open(d + "/big.bin", "wb").write(data)
with zipfile.ZipFile(d + "/t.zip", "w", zipfile.ZIP_DEFLATED) as z:
    z.writestr("ä ö.txt", "hallo"); z.write(d + "/big.bin", "x/big.bin"); z.writestr(zipfile.ZipInfo("stored.txt"), "stored")
with zipfile.ZipFile(d + "/evil.zip", "w") as z: z.writestr("../evil.txt", "no")
hits = {}

class H(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    def log_message(self, *a): pass
    def do_GET(self):
        p = self.path
        if p == "/missing": self.send_error(404); return
        rng, m = self.headers.get("Range"), None
        if rng and p in ("/range", "/flaky") and self.headers.get("If-Range", '"v1"') == '"v1"': m = re.match(r"bytes=(\d+)-(\d*)", rng)
        a, b = (int(m[1]), int(m[2]) if m[2] else len(data) - 1) if m else (0, len(data) - 1)
        self.send_response(206 if m else 200)
        if m: self.send_header("Content-Range", f"bytes {a}-{b}/{len(data)}")
        if p in ("/range", "/flaky"): self.send_header("ETag", '"v1"'); self.send_header("Accept-Ranges", "bytes")
        if p == "/chunked": self.send_header("Connection", "close"); self.close_connection = True
        else: self.send_header("Content-Length", str(b - a + 1))
        self.end_headers()
        stop = b + 1
        if p == "/flaky":
            hits[p] = hits.get(p, 0) + 1
            if hits[p] % 2: stop = min(stop, a + 1_500_000)
        for i in range(a, stop, 262144):
            try: self.wfile.write(data[i:min(stop, i + 262144)])
            except OSError: return
            if p == "/range": time.sleep(0.01)
        if stop < b + 1: self.close_connection = True; self.connection.close()

class S(socketserver.ThreadingTCPServer): allow_reuse_address = True; daemon_threads = True
print("ready", flush=True)
S(("127.0.0.1", port), H).serve_forever()
