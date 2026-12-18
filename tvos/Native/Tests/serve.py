"""Serve only the reference artwork and synthetic videos on the local Mac."""
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
import re

root = Path(__file__).resolve().parents[3] / "artifacts/tvos-handoff-0.6.9"
files = {"/" + str(f.relative_to(root)): f for folder in ("Fire-TV-Review", "tvOS-Subtitle-Tests")
         for f in (root / folder).iterdir() if f.suffix in (".png", ".mkv", ".srt")}


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        file = files.get(self.path)
        if not file:
            self.send_error(404)
            return
        data = file.read_bytes()
        span = re.fullmatch(r"bytes=(\d+)-(\d*)", self.headers.get("Range", ""))
        start, end = 0, len(data) - 1
        if span:
            start = int(span[1])
            end = min(end, int(span[2] or end))
            if start > end:
                self.send_error(416)
                return
        self.send_response(206 if span else 200)
        if span:
            self.send_header("Content-Range", f"bytes {start}-{end}/{len(data)}")
        self.send_header("Accept-Ranges", "bytes")
        self.send_header("Content-Length", str(end - start + 1))
        self.send_header("Content-Type", {".png": "image/png", ".mkv": "video/x-matroska",
                                          ".srt": "application/x-subrip"}[file.suffix])
        self.end_headers()
        self.wfile.write(data[start:end+1])


if __name__ == "__main__":
    ThreadingHTTPServer(("127.0.0.1", 39869), Handler).serve_forever()
