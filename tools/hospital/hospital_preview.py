#!/usr/bin/env python3
"""Mac dev tool: the "get the source into the container" preview. Builds the real Swift engine, serves tools/hospital/hospital_preview.html on this
Mac only (127.0.0.1) and passes every change on the page to the engine. Usage: tools/hospital/hospital_preview.py   (Ctrl+C stops it)"""
import http.server, json, pathlib, subprocess, sys, threading, urllib.parse, webbrowser
HERE = pathlib.Path(__file__).resolve().parent
PORT = 8137
print("Building the engine...", flush=True)
engine = subprocess.Popen([str(HERE.parent / "tests/run_retrieval_selftest.sh"), "--serve"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
first = engine.stdout.readline()
if not first: sys.exit("The engine didn't build.")
lock = threading.Lock()
class Handler(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        url = urllib.parse.urlparse(self.path)
        if url.path == "/": return self.reply((HERE / "hospital_preview.html").read_bytes(), "text/html; charset=utf-8")
        if url.path == "/room": return self.reply(first.encode(), "application/json")
        if url.path == "/run":
            try: ask = {k: float(v[0]) for k, v in urllib.parse.parse_qs(url.query).items()}
            except ValueError: return self.send_error(400)
            with lock:
                engine.stdin.write(json.dumps(ask) + "\n"); engine.stdin.flush()
                return self.reply(engine.stdout.readline().encode(), "application/json")
        self.send_error(404)
    def reply(self, body, kind):
        self.send_response(200); self.send_header("Content-Type", kind); self.send_header("Cache-Control", "no-store"); self.end_headers(); self.wfile.write(body)
    def log_message(self, *a): pass
server = http.server.ThreadingHTTPServer(("127.0.0.1", PORT), Handler)
print(f"Open http://127.0.0.1:{PORT}", flush=True)
if "--no-open" not in sys.argv: webbrowser.open(f"http://127.0.0.1:{PORT}")
try: server.serve_forever()
except KeyboardInterrupt: pass
finally: engine.terminate()
