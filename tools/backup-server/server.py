"""
CraveCircle stand-in server: serves the app when the homelab doesn't answer.

Runs on Aditya's Mac (or any always-free VM) behind https://backup.cravecircle.cc. The app tries
the homelab first and uses this only when the homelab is down (APIClient server list).

Routes, same shapes as the homelab:
  GET  /health                 -> {"ok": true, "server": "backup"}
  POST /translate-text         -> {"texts": [...]}           (tools/translator/translate.py, glossary included)
  POST /reels/download         -> {"media_id", "title", "caption", "author", "thumbnail", "download_url"}
  GET  /media/<file>           -> the downloaded audio/video (deleted after an hour)

Listening to the reel and writing the recipe happen on the phone, so no Whisper here.
Needs yt-dlp for /reels/download (YTDLP=/path/to/yt-dlp; optional COOKIES_FILE for Instagram).

Run:  python3 tools/backup-server/server.py            (127.0.0.1:8099, PORT / HOST to change)
Key:  IMPORT_API_KEY set -> every route but /health needs header X-Api-Key (the app sends it).
      Always set it when the server is reachable from the internet (homelab import.cravecircle.cc).
Test: python3 -m unittest tools/backup-server/test_server.py
"""

from __future__ import annotations

import hmac
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "translator"))
sys.path.insert(0, HERE)   # recipe_page.py; python3 -I (how the homelab runs it) skips the script's folder

import translate  # noqa: E402
import recipe_page  # noqa: E402  (next to this file)

MEDIA_DIR = os.environ.get("MEDIA_DIR") or os.path.join(tempfile.gettempdir(), "cravecircle-backup-media")
MEDIA_TTL = 3600
SAFE_NAME = re.compile(r"^[A-Za-z0-9_-]{1,80}\.(m4a|mp4|webm|mp3|aac|opus)$")
ALLOWED_HOSTS = ("instagram.com", "youtube.com", "youtu.be", "tiktok.com", "facebook.com", "fb.watch")


DOWNLOADS_PER_WINDOW = int(os.environ.get("DOWNLOADS_PER_WINDOW", "30"))
WINDOW_SECONDS = 600
_recent: dict[str, list[float]] = {}
_recent_lock = threading.Lock()


def allow_download(client: str, now: float | None = None) -> bool:
    """At most DOWNLOADS_PER_WINDOW reel downloads per person per 10 minutes. The app's key can be
    pulled out of the app, so this keeps the server from being anyone's free video downloader."""
    now = time.time() if now is None else now
    with _recent_lock:
        hits = [t for t in _recent.get(client, []) if now - t < WINDOW_SECONDS]
        if len(hits) >= DOWNLOADS_PER_WINDOW:
            _recent[client] = hits
            return False
        hits.append(now)
        _recent[client] = hits
        if len(_recent) > 5000:                     # forget idle callers
            for k in [k for k, v in _recent.items() if not v or now - v[-1] >= WINDOW_SECONDS]:
                del _recent[k]
        return True


def key_ok(sent: str | None) -> bool:
    """No IMPORT_API_KEY configured: open (local use). Configured: the header must match."""
    want = os.environ.get("IMPORT_API_KEY") or ""
    if not want:
        return True
    return hmac.compare_digest((sent or "").encode(), want.encode())


def ytdlp_path() -> str | None:
    return os.environ.get("YTDLP") or shutil.which("yt-dlp") or shutil.which("yt-dlp_macos")


def allowed_link(url: str) -> bool:
    m = re.match(r"^https?://([^/?#]+)", url or "")
    if not m:
        return False
    host = m.group(1).lower().split(":")[0]
    return any(host == h or host.endswith("." + h) for h in ALLOWED_HOSTS)


VIDEO_FORMAT = ("best[ext=mp4][height<=720]/bestvideo[vcodec^=avc1][height<=720]"
                "/bestvideo[ext=mp4][height<=720]/bestvideo[vcodec^=avc1]/best[ext=mp4]/best")


def download(url: str, audio_only: bool) -> dict:
    """Fetch a reel with yt-dlp into MEDIA_DIR. Raises RuntimeError with a short reason."""
    tool = ytdlp_path()
    if not tool:
        raise RuntimeError("unavailable")          # -> 503: the app tries another server or waits
    os.makedirs(MEDIA_DIR, exist_ok=True)
    # The picture is for reading on-screen text and the cover, so a video-only stream is fine:
    # many YouTube Shorts have no file with picture and sound together (found 2026-12-25).
    # H.264 (avc1) first: the phone decodes it everywhere; at most 720p keeps it small.
    fmt = "bestaudio[ext=m4a]/bestaudio/best" if audio_only else VIDEO_FORMAT
    cmd = [tool, "--no-playlist", "--no-progress", "-f", fmt,
           "-o", os.path.join(MEDIA_DIR, "%(id)s.%(ext)s"), "--print-json", url]
    cookies = os.environ.get("COOKIES_FILE")
    if cookies and os.path.exists(cookies):
        cmd[1:1] = ["--cookies", cookies]
    done = subprocess.run(cmd, capture_output=True, text=True, timeout=180)
    if done.returncode != 0:
        raise RuntimeError("download failed")
    info = json.loads(done.stdout.strip().splitlines()[-1])
    path = info.get("_filename") or info.get("filename") or ""
    for item in info.get("requested_downloads") or []:
        path = item.get("filepath") or path
    name = os.path.basename(path)
    if not SAFE_NAME.match(name) or not os.path.exists(os.path.join(MEDIA_DIR, name)):
        raise RuntimeError("download failed")
    return {
        "media_id": str(info.get("id") or name.split(".")[0]),
        "title": info.get("title"),
        "caption": info.get("description"),
        "author": info.get("uploader") or info.get("channel"),
        "thumbnail": info.get("thumbnail"),
        "download_url": "/media/" + name,
    }


def clean_media() -> None:
    if not os.path.isdir(MEDIA_DIR):
        return
    cutoff = time.time() - MEDIA_TTL
    for name in os.listdir(MEDIA_DIR):
        p = os.path.join(MEDIA_DIR, name)
        try:
            if os.path.getmtime(p) < cutoff:
                os.remove(p)
        except OSError:
            pass


class Handler(BaseHTTPRequestHandler):
    server_version = "CraveCircleBackup/1"

    def log_message(self, fmt, *args):            # one short line, no request bodies
        sys.stderr.write("%s %s\n" % (time.strftime("%H:%M:%S"), fmt % args))

    def _json(self, status: int, body: dict) -> None:
        data = json.dumps(body, ensure_ascii=False).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def _body(self) -> dict:
        n = int(self.headers.get("Content-Length") or 0)
        if n <= 0 or n > 1_000_000:
            return {}
        try:
            return json.loads(self.rfile.read(n))
        except ValueError:
            return {}

    def do_GET(self):
        path = self.path.split("?")[0]
        if path == "/health":
            return self._json(200, {"ok": True, "server": "backup"})
        # Public on purpose (shared recipe links): no key, nothing private (recipe_page.py).
        if path == "/.well-known/apple-app-site-association":
            return self._json(200, recipe_page.association())
        if path.startswith("/recipe/"):
            rid = path[len("/recipe/"):].strip("/")
            if not recipe_page.RECIPE_ID.match(rid):
                return self._json(404, {"error": "not found"})
            body = recipe_page.page(rid, recipe_page.preview(rid)).encode()
            self.send_response(200)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.send_header("Cache-Control", "public, max-age=300")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
            return None
        if not key_ok(self.headers.get("X-Api-Key")):
            return self._json(401, {"error": "missing or wrong key"})
        if path.startswith("/media/"):
            name = path[len("/media/"):]
            full = os.path.join(MEDIA_DIR, name)
            if not SAFE_NAME.match(name) or not os.path.exists(full):
                return self._json(404, {"error": "not found"})
            size = os.path.getsize(full)
            self.send_response(200)
            self.send_header("Content-Type", "video/mp4" if name.endswith(".mp4") else "audio/mp4")
            self.send_header("Content-Length", str(size))
            self.end_headers()
            with open(full, "rb") as f:
                shutil.copyfileobj(f, self.wfile)
            return None
        return self._json(404, {"error": "not found"})

    def do_POST(self):
        path = self.path.split("?")[0]
        if not key_ok(self.headers.get("X-Api-Key")):
            return self._json(401, {"error": "missing or wrong key"})
        body = self._body()
        if path == "/translate-text":
            texts = body.get("texts")
            if not isinstance(texts, list) or len(texts) > 500 or not all(isinstance(t, str) for t in texts):
                return self._json(400, {"error": "texts must be a list of strings"})
            return self._json(200, {"texts": translate.translate_texts(texts, body.get("target_language"))})
        if path == "/reels/download":
            url = str(body.get("url") or "")
            if not allowed_link(url):
                return self._json(400, {"error": "not a supported link"})
            # Behind Cloudflare the caller's address is in CF-Connecting-IP.
            client = self.headers.get("CF-Connecting-IP") or self.client_address[0]
            if not allow_download(client):
                return self._json(429, {"error": "too many downloads, try again in a few minutes"})
            clean_media()
            try:
                return self._json(200, download(url, bool(body.get("audio_only", True))))
            except RuntimeError as e:
                return self._json(503 if str(e) == "unavailable" else 422, {"error": str(e)})
            except subprocess.TimeoutExpired:
                return self._json(504, {"error": "timed out"})
        return self._json(404, {"error": "not found"})


def main() -> None:
    port = int(os.environ.get("PORT", "8099"))
    host = os.environ.get("HOST", "127.0.0.1")
    server = ThreadingHTTPServer((host, port), Handler)
    sys.stderr.write(f"CraveCircle backup server on {host}:{port} (yt-dlp: {ytdlp_path() or 'missing'})\n")
    server.serve_forever()


if __name__ == "__main__":
    main()
