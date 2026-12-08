"""Local-only Range fixture; never accesses Bilibili or real user audio."""

import collections
import http.server
import json
import pathlib
import re
import sys
import threading
import time


root = pathlib.Path(sys.argv[1])
counts = collections.Counter()
lock = threading.Lock()


class Handler(http.server.BaseHTTPRequestHandler):
    def log_message(self, *_args):
        pass

    def do_GET(self):
        if self.path == "/stats":
            with lock:
                data = json.dumps(dict(counts)).encode()
            self.send_response(200)
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)
            return
        name = self.path.removeprefix("/")
        path = root / (name if name in ("tail.m4a", "fragmented.m4a") else "audio.m4a")
        size = path.stat().st_size
        match = re.fullmatch(r"bytes=(\d+)-(\d*)", self.headers.get("Range", ""))
        start = int(match[1]) if match else 0
        end = min(size - 1, int(match[2])) if match and match[2] else size - 1
        if self.path == "/no-range.m4a":
            start, end, match = 0, size - 1, None
        if start > end or start >= size:
            self.send_error(416)
            return
        with lock:
            counts[f"{self.path}:{start}"] += 1
            attempt = counts[f"{self.path}:{start}"]
        status = re.fullmatch(r"/status-(403|412|503)\.m4a", self.path)
        if status:
            self.send_error(int(status[1]))
            return
        if self.path == "/flaky.m4a" and start == 262144 and attempt == 1:
            self.send_error(503)
            return
        time.sleep(0.12)
        self.send_response(206 if match else 200)
        self.send_header("Content-Type", "audio/mp4")
        self.send_header("Content-Length", str(end - start + 1))
        self.send_header("Accept-Ranges", "bytes")
        if match:
            self.send_header("Content-Range", f"bytes {start}-{end}/{size}")
        self.end_headers()
        try:
            with path.open("rb") as media:
                media.seek(start)
                remaining = end - start + 1
                while remaining:
                    data = media.read(min(65536, remaining))
                    if not data:
                        break
                    self.wfile.write(data)
                    remaining -= len(data)
        except (BrokenPipeError, ConnectionResetError):
            pass


server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler)
print(server.server_address[1], flush=True)
server.serve_forever()
