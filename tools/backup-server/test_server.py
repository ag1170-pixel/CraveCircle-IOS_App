"""Backup server tests: python3 -m unittest tools/backup-server/test_server.py (no network)."""

import json
import os
import sys
import threading
import unittest
import urllib.error
import urllib.request
from http.server import ThreadingHTTPServer

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import server  # noqa: E402


class ServerCase(unittest.TestCase):
    """Starts the server once per test class; holds no tests itself."""
    @classmethod
    def setUpClass(cls):
        server.translate.translate_texts = lambda texts, target: [f"<{target}>{t}" for t in texts]
        os.environ["YTDLP"] = ""
        server.shutil.which = lambda name: None          # no yt-dlp on this machine
        cls.httpd = ThreadingHTTPServer(("127.0.0.1", 0), server.Handler)
        cls.base = f"http://127.0.0.1:{cls.httpd.server_address[1]}"
        threading.Thread(target=cls.httpd.serve_forever, daemon=True).start()

    @classmethod
    def tearDownClass(cls):
        cls.httpd.shutdown()

    def call(self, path, body=None):
        data = json.dumps(body).encode() if body is not None else None
        req = urllib.request.Request(self.base + path, data=data, headers={"Content-Type": "application/json"})
        try:
            with urllib.request.urlopen(req, timeout=5) as r:
                return r.status, json.loads(r.read())
        except urllib.error.HTTPError as e:
            return e.code, json.loads(e.read())


class BackupServer(ServerCase):
    def test_health(self):
        self.assertEqual(self.call("/health"), (200, {"ok": True, "server": "backup"}))

    def test_translate_keeps_order_and_count(self):
        status, body = self.call("/translate-text", {"texts": ["1 onion", "", "toast"], "target_language": "hi"})
        self.assertEqual(status, 200)
        self.assertEqual(body["texts"], ["<hi>1 onion", "<hi>", "<hi>toast"])

    def test_translate_rejects_bad_input(self):
        self.assertEqual(self.call("/translate-text", {"texts": "not a list"})[0], 400)
        self.assertEqual(self.call("/translate-text", {"texts": ["x"] * 501})[0], 400)

    def test_download_only_reel_links(self):
        self.assertEqual(self.call("/reels/download", {"url": "file:///etc/passwd"})[0], 400)
        self.assertEqual(self.call("/reels/download", {"url": "https://evil.example.com/x"})[0], 400)

    def test_without_ytdlp_it_says_unavailable(self):
        # 503 makes the app try another server, or keep the reel and import it later.
        status, _ = self.call("/reels/download", {"url": "https://www.instagram.com/reel/ABC/"})
        self.assertEqual(status, 503)

    def test_media_cannot_leave_its_folder(self):
        self.assertEqual(self.call("/media/../../etc/passwd")[0], 404)
        self.assertEqual(self.call("/media/nothing.m4a")[0], 404)



class KeyGateTests(ServerCase):
    """On the internet the server must not be an open video downloader (homelab, 2026-12-25)."""

    def setUp(self):
        os.environ["IMPORT_API_KEY"] = "test-key"

    def tearDown(self):
        os.environ.pop("IMPORT_API_KEY", None)

    def keyed(self, path, body, key):
        req = urllib.request.Request(self.base + path, data=json.dumps(body).encode(),
                                     headers={"Content-Type": "application/json", "X-Api-Key": key})
        try:
            with urllib.request.urlopen(req, timeout=5) as r:
                return r.status
        except urllib.error.HTTPError as e:
            return e.code

    def test_health_stays_open_for_the_watchdog(self):
        self.assertEqual(self.call("/health")[0], 200)

    def test_no_key_or_wrong_key_is_refused(self):
        self.assertEqual(self.call("/reels/download", {"url": "https://www.instagram.com/reel/ABC/"})[0], 401)
        self.assertEqual(self.call("/media/x.mp4")[0], 401)
        self.assertEqual(self.keyed("/translate-text", {"texts": ["a"]}, "wrong"), 401)

    def test_right_key_goes_through(self):
        self.assertEqual(self.keyed("/translate-text", {"texts": ["a"]}, "test-key"), 200)


class RateLimitTests(unittest.TestCase):
    def test_each_person_gets_a_fair_share(self):
        server._recent.clear()
        n = server.DOWNLOADS_PER_WINDOW
        self.assertTrue(all(server.allow_download("1.1.1.1", now=100 + i) for i in range(n)))
        self.assertFalse(server.allow_download("1.1.1.1", now=200), "one more in the window is refused")
        self.assertTrue(server.allow_download("2.2.2.2", now=200), "someone else is not affected")
        self.assertTrue(server.allow_download("1.1.1.1", now=100 + server.WINDOW_SECONDS + 1), "allowed again later")


class SharedLinkTests(ServerCase):
    """A shared recipe link opens without a key (2026-12-25: it showed "missing or wrong key")."""

    def setUp(self):
        os.environ["IMPORT_API_KEY"] = "test-key"
        server.recipe_page.preview = lambda rid: {"title": "Paneer <b>Bhurji</b>", "thumbnail": "https://x/y.jpg"} if rid == "r1" else None

    def tearDown(self):
        os.environ.pop("IMPORT_API_KEY", None)

    def get(self, path):
        try:
            with urllib.request.urlopen(self.base + path, timeout=5) as r:
                return r.status, r.read().decode()
        except urllib.error.HTTPError as e:
            return e.code, e.read().decode()

    def test_recipe_page_is_public_and_escaped(self):
        status, body = self.get("/recipe/r1")
        self.assertEqual(status, 200)
        self.assertIn("Paneer &lt;b&gt;Bhurji&lt;/b&gt;", body)
        self.assertIn('href="cravecircle://recipe/r1"', body)
        self.assertIn('og:image" content="https://x/y.jpg"', body)

    def test_with_an_app_store_id_the_page_goes_to_the_app_store(self):
        os.environ["APP_STORE_ID"] = "1234567890"
        try:
            body = self.get("/recipe/r1")[1]
        finally:
            os.environ.pop("APP_STORE_ID", None)
        self.assertIn("https://apps.apple.com/app/id1234567890", body)
        self.assertIn('apple-itunes-app" content="app-id=1234567890', body)
        self.assertIn("location.href", body)

    def test_before_launch_it_says_when(self):
        body = self.get("/recipe/r1")[1]
        self.assertIn("10 January 2027", body)
        self.assertNotIn("location.href", body)

    def test_unknown_or_private_recipe_still_offers_the_app(self):
        status, body = self.get("/recipe/private-123")
        self.assertEqual(status, 200)
        self.assertIn("A recipe on CraveCircle", body)

    def test_odd_ids_are_refused(self):
        self.assertEqual(self.get("/recipe/..%2F..%2Fetc")[0], 404)

    def test_app_association_names_our_app(self):
        status, body = self.get("/.well-known/apple-app-site-association")
        self.assertEqual(status, 200)
        self.assertIn("com.srmist.CraveCircle", body)
        self.assertIn("/recipe/*", body)

    def test_everything_else_still_needs_the_key(self):
        self.assertEqual(self.get("/media/x.mp4")[0], 401)


class VideoFormatTests(unittest.TestCase):
    def test_picture_only_streams_are_allowed_and_h264_comes_first(self):
        # YouTube Shorts often have no file with picture and sound together (2026-12-25).
        self.assertIn("bestvideo[vcodec^=avc1][height<=720]", server.VIDEO_FORMAT)
        self.assertLess(server.VIDEO_FORMAT.index("vcodec^=avc1"), server.VIDEO_FORMAT.index("/best[ext=mp4]/best"))

if __name__ == "__main__":
    unittest.main()
