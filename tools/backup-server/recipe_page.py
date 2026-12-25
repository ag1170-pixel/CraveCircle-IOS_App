"""
The page a shared recipe link opens: https://import.cravecircle.cc/recipe/<id>.

With CraveCircle installed, iOS opens the app straight from the link (universal link, via
/.well-known/apple-app-site-association) and this page is never seen. Without the app, it shows
the dish (name, photo) and, once APP_STORE_ID is set, moves on to CraveCircle on the App Store
after 1.5 s (with Apple's Smart App Banner and a button as well). WhatsApp and
iMessage read the og: tags for the preview. Public on purpose: no key, nothing private shown,
only a recipe's title and cover, and only for recipes shared by link or public (database
function cravecircle.recipe_link_preview).
"""
from __future__ import annotations

import html
import json
import os
import re
import time
import urllib.parse
import urllib.request

RECIPE_ID = re.compile(r"^[A-Za-z0-9_-]{1,80}$")
_cache: dict[str, tuple[float, dict | None]] = {}
CACHE_SECONDS = 600


def app_ids() -> list[str]:
    return [a.strip() for a in os.environ.get("APP_IDS", "AGCD6X7P8Z.com.srmist.CraveCircle").split(",") if a.strip()]


def association() -> dict:
    """Which app opens /recipe/* links (Apple's apple-app-site-association)."""
    return {"applinks": {"details": [{"appIDs": app_ids(), "components": [{"/": "/recipe/*"}]}]}}


def preview(recipe_id: str) -> dict | None:
    """{"title", "thumbnail"} for a recipe shared by link or public, else None. Cached 10 min."""
    hit = _cache.get(recipe_id)
    if hit and time.time() - hit[0] < CACHE_SECONDS:
        return hit[1]
    base, key = os.environ.get("SUPABASE_URL", ""), os.environ.get("SUPABASE_ANON_KEY", "")
    found = None
    if base and key:
        req = urllib.request.Request(
            f"{base}/rest/v1/rpc/recipe_link_preview", method="POST",
            data=json.dumps({"p_id": recipe_id}).encode(),
            headers={"apikey": key, "Authorization": f"Bearer {key}", "Content-Type": "application/json",
                     "Content-Profile": "cravecircle", "Accept-Profile": "cravecircle",
                     # Cloudflare turns away Python's default agent (error 1010).
                     "User-Agent": "CraveCircle-LinkPage/1.0"})
        try:
            with urllib.request.urlopen(req, timeout=4) as r:
                rows = json.loads(r.read() or b"[]")
            row = rows[0] if isinstance(rows, list) and rows else (rows if isinstance(rows, dict) else None)
            if row and row.get("title"):
                found = {"title": row["title"], "thumbnail": row.get("thumbnail_url")}
        except Exception:
            found = None
    _cache[recipe_id] = (time.time(), found)
    return found


def page(recipe_id: str, info: dict | None) -> str:
    title = (info or {}).get("title") or "A recipe on CraveCircle"
    thumb = (info or {}).get("thumbnail") or ""
    if not thumb.startswith("https://"):
        thumb = ""
    store_id = os.environ.get("APP_STORE_ID", "").strip()          # App Store Connect > App Information > Apple ID
    store = f"https://apps.apple.com/app/id{store_id}" if store_id.isdigit() else ""
    e = html.escape
    open_url = f"cravecircle://recipe/{urllib.parse.quote(recipe_id)}"
    get_app = (f'<a class="btn ghost" href="{e(store)}">Get CraveCircle on the App Store</a>'
               f'<p class="soon" id="go">Taking you to the App Store…</p>'
               f'<script>setTimeout(function(){{location.href={json.dumps(store)}}},1500)</script>' if store else
               '<p class="soon">CraveCircle arrives on the App Store on 10 January 2027.</p>')
    banner = (f'<meta name="apple-itunes-app" content="app-id={e(store_id)}, app-argument={e(open_url)}">'
              if store else "")
    img = f'<img src="{e(thumb)}" alt="">' if thumb else '<div class="ph">🍳</div>'
    og_img = f'<meta property="og:image" content="{e(thumb)}">' if thumb else ""
    return f"""<!doctype html><html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>{e(title)} · CraveCircle</title>
<meta property="og:title" content="{e(title)}">
<meta property="og:description" content="Open it in CraveCircle: ingredients, steps and a shopping list.">
{og_img}
{banner}
<style>
:root{{color-scheme:light dark;--bg:#FAF7F2;--card:#fff;--ink:#1C1A17;--sub:#6B645A;--brand:#E8573A;--line:#E9E2D6}}
@media(prefers-color-scheme:dark){{:root{{--bg:#151311;--card:#1F1C19;--ink:#F3EEE7;--sub:#A69D90;--line:#2E2A25}}}}
*{{box-sizing:border-box}}body{{margin:0;background:var(--bg);color:var(--ink);font:17px/1.45 -apple-system,system-ui,sans-serif;
display:flex;min-height:100vh;align-items:center;justify-content:center;padding:24px}}
.card{{width:100%;max-width:420px;background:var(--card);border:1px solid var(--line);border-radius:28px;overflow:hidden}}
img,.ph{{width:100%;aspect-ratio:4/3;object-fit:cover;display:block;background:var(--line)}}
.ph{{display:flex;align-items:center;justify-content:center;font-size:64px}}
.body{{padding:22px}}h1{{font-size:26px;line-height:1.2;margin:0 0 6px}}p{{color:var(--sub);margin:0 0 18px}}
.btn{{display:block;text-align:center;text-decoration:none;font-weight:700;border-radius:999px;padding:15px;margin-top:10px}}
.primary{{background:var(--ink);color:var(--bg)}}.ghost{{border:1px solid var(--line);color:var(--ink)}}
.soon{{text-align:center;font-size:15px;margin:14px 0 0}}.brand{{color:var(--brand);font-weight:800;font-size:15px;margin-bottom:6px}}
</style></head><body><main class="card">{img}<div class="body">
<div class="brand">CraveCircle</div><h1>{e(title)}</h1>
<p>Someone shared a recipe with you. Open it in CraveCircle to see the ingredients and steps.</p>
<a class="btn primary" href="{e(open_url)}">Open in CraveCircle</a>{get_app}
</div></main></body></html>"""
