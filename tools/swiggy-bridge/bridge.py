#!/usr/bin/env python3
"""
CraveCircle <-> Swiggy MCP bridge (prototype for Swiggy Food for Thought 2.0).

Runs on the Mac next to the iOS Simulator. The app sends its grocery list here; the bridge
signs in to the user's own Swiggy account (OAuth 2.1 + PKCE, phone + OTP typed by the user in
the browser) and calls Swiggy's MCP servers:

    Instamart  search_products -> update_cart -> get_cart   (builds a real cart, never checks out)
    Food       search_menu                                  (order the dish nearby)
    Dineout    search_restaurants_dineout                   (eat it with your Circle)

Checkout and payment always stay in the Swiggy app with the user. Nothing here places an order.

Standard library only. Usage:
    python3 tools/swiggy-bridge/bridge.py            # live when signed in, demo otherwise
    python3 tools/swiggy-bridge/bridge.py --demo     # sample data only, no network calls
Then open http://localhost:8787/login once to sign in to Swiggy.

Tokens are stored in ~/.cravecircle-swiggy/ (mode 600) and are never printed or sent to the app.
"""

import argparse
import base64
import hashlib
import json
import os
import secrets
import sys
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

BASE = "https://mcp.swiggy.com"
PORT = 8787
REDIRECT_URI = f"http://localhost:{PORT}/callback"
STATE_DIR = os.path.expanduser("~/.cravecircle-swiggy")
TOKENS_FILE = os.path.join(STATE_DIR, "tokens.json")
CLIENT_FILE = os.path.join(STATE_DIR, "client.json")
MAX_ITEMS = 30                       # keep tool calls modest (Swiggy asks for reasonable volume)
UA = "CraveCircle-Prototype-Bridge/0.1"

# Default location for Dineout searches (SRM Kattankulathur campus). Override with --lat/--lng.
CAMPUS = {"lat": 12.8231, "lng": 80.0442}


# ---------------------------------------------------------------------------------------------
# Small helpers
# ---------------------------------------------------------------------------------------------

def _save_private(path, data):
    os.makedirs(STATE_DIR, mode=0o700, exist_ok=True)
    with open(path, "w") as f:
        json.dump(data, f)
    os.chmod(path, 0o600)


def _load(path):
    try:
        with open(path) as f:
            return json.load(f)
    except (OSError, ValueError):
        return None


def _http_json(method, url, body=None, headers=None, timeout=30):
    """Returns (status, headers, text). Never raises on HTTP errors."""
    data = None if body is None else json.dumps(body).encode()
    h = {"User-Agent": UA, "Accept": "application/json"}
    if body is not None:
        h["Content-Type"] = "application/json"
    h.update(headers or {})
    req = urllib.request.Request(url, data=data, method=method, headers=h)
    try:
        with urllib.request.urlopen(req, timeout=timeout) as r:
            return r.status, dict(r.headers), r.read().decode("utf-8", "replace")
    except urllib.error.HTTPError as e:
        return e.code, dict(e.headers or {}), e.read().decode("utf-8", "replace")


def _log(msg):
    print(time.strftime("%H:%M:%S"), msg, flush=True)


# ---------------------------------------------------------------------------------------------
# OAuth 2.1 + PKCE with Dynamic Client Registration
# ---------------------------------------------------------------------------------------------

class SwiggyAuth:
    def __init__(self):
        self.meta = None
        self.pending = {}            # state -> code_verifier
        self.lock = threading.Lock()

    def metadata(self):
        if self.meta:
            return self.meta
        status, _, text = _http_json("GET", f"{BASE}/.well-known/oauth-authorization-server")
        meta = json.loads(text) if status == 200 else {}
        self.meta = {
            "authorization_endpoint": meta.get("authorization_endpoint", f"{BASE}/auth/authorize"),
            "token_endpoint": meta.get("token_endpoint", f"{BASE}/auth/token"),
            "registration_endpoint": meta.get("registration_endpoint", f"{BASE}/auth/register"),
        }
        return self.meta

    def client_id(self):
        client = _load(CLIENT_FILE)
        if client and client.get("redirect_uri") == REDIRECT_URI and client.get("client_id"):
            return client["client_id"]
        body = {
            "client_name": "CraveCircle prototype (Food for Thought 2.0)",
            "redirect_uris": [REDIRECT_URI],
            "grant_types": ["authorization_code", "refresh_token"],
            "response_types": ["code"],
            "token_endpoint_auth_method": "none",
            "scope": "mcp:tools",
        }
        status, _, text = _http_json("POST", self.metadata()["registration_endpoint"], body)
        if status not in (200, 201):
            raise RuntimeError(f"Swiggy client registration failed (HTTP {status}): {text[:300]}")
        cid = json.loads(text)["client_id"]
        _save_private(CLIENT_FILE, {"client_id": cid, "redirect_uri": REDIRECT_URI})
        return cid

    def login_url(self):
        verifier = secrets.token_urlsafe(64)
        challenge = base64.urlsafe_b64encode(hashlib.sha256(verifier.encode()).digest()).rstrip(b"=").decode()
        state = secrets.token_urlsafe(16)
        with self.lock:
            self.pending[state] = verifier
        q = urllib.parse.urlencode({
            "response_type": "code",
            "client_id": self.client_id(),
            "redirect_uri": REDIRECT_URI,
            "code_challenge": challenge,
            "code_challenge_method": "S256",
            "state": state,
            "scope": "mcp:tools",
        })
        return f"{self.metadata()['authorization_endpoint']}?{q}"

    def finish_login(self, code, state):
        with self.lock:
            verifier = self.pending.pop(state, None)
        if not verifier:
            raise RuntimeError("Login expired or state mismatch. Open /login again.")
        body = {"grant_type": "authorization_code", "code": code,
                "code_verifier": verifier, "redirect_uri": REDIRECT_URI,
                "client_id": self.client_id()}
        status, _, text = _http_json("POST", self.metadata()["token_endpoint"], body)
        if status != 200:
            raise RuntimeError(f"Token exchange failed (HTTP {status}): {text[:300]}")
        self._store(json.loads(text))

    def _store(self, tok):
        tok["obtained_at"] = int(time.time())
        _save_private(TOKENS_FILE, tok)

    def access_token(self):
        tok = _load(TOKENS_FILE)
        if not tok:
            return None
        if time.time() > tok.get("obtained_at", 0) + tok.get("expires_in", 0) - 300:
            return self.refresh()
        return tok.get("access_token")

    def refresh(self):
        tok = _load(TOKENS_FILE)
        if not tok or not tok.get("refresh_token"):
            return None
        body = {"grant_type": "refresh_token", "refresh_token": tok["refresh_token"],
                "client_id": self.client_id()}
        status, _, text = _http_json("POST", self.metadata()["token_endpoint"], body)
        if status != 200:
            _log(f"Token refresh failed (HTTP {status}); sign in again at /login")
            try:
                os.remove(TOKENS_FILE)
            except OSError:
                pass
            return None
        new = json.loads(text)
        self._store(new)
        return new.get("access_token")

    def signed_in(self):
        return bool(_load(TOKENS_FILE))


# ---------------------------------------------------------------------------------------------
# Minimal MCP client (streamable HTTP, JSON-RPC)
# ---------------------------------------------------------------------------------------------

class MCPError(Exception):
    pass


class MCPServer:
    def __init__(self, auth, path):
        self.auth, self.url = auth, f"{BASE}/{path}"
        self.session_id = None
        self.next_id = 1
        self.lock = threading.Lock()

    def _post(self, payload, retry_auth=True):
        token = self.auth.access_token()
        if not token:
            raise MCPError("Not signed in to Swiggy. Open http://localhost:8787/login")
        headers = {"Authorization": f"Bearer {token}",
                   "Accept": "application/json, text/event-stream",
                   "MCP-Protocol-Version": "2025-06-18"}
        if self.session_id:
            headers["Mcp-Session-Id"] = self.session_id
        status, resp_headers, text = _http_json("POST", self.url, payload, headers, timeout=45)
        if status == 401 and retry_auth and self.auth.refresh():
            return self._post(payload, retry_auth=False)
        if status == 429:
            wait = int(resp_headers.get("Retry-After", "2") or 2)
            time.sleep(min(wait, 10))
            return self._post(payload, retry_auth=False)
        if status >= 400:
            raise MCPError(f"Swiggy MCP HTTP {status}: {text[:300]}")
        sid = resp_headers.get("Mcp-Session-Id") or resp_headers.get("mcp-session-id")
        if sid:
            self.session_id = sid
        return _parse_rpc(text)

    def _ensure_session(self):
        if self.session_id is not None:
            return
        self._post({"jsonrpc": "2.0", "id": 0, "method": "initialize", "params": {
            "protocolVersion": "2025-06-18", "capabilities": {},
            "clientInfo": {"name": "cravecircle-bridge", "version": "0.1"}}})
        try:
            self._post({"jsonrpc": "2.0", "method": "notifications/initialized"})
        except MCPError:
            pass                                   # some servers return 202 with no body
        if self.session_id is None:
            self.session_id = ""                    # stateless server: don't initialize again

    def call(self, tool, arguments):
        with self.lock:
            self._ensure_session()
            self.next_id += 1
            msg = self._post({"jsonrpc": "2.0", "id": self.next_id, "method": "tools/call",
                              "params": {"name": tool, "arguments": arguments}})
        if msg is None:
            raise MCPError(f"{tool}: empty response")
        if "error" in msg:
            raise MCPError(f"{tool}: {msg['error'].get('message', msg['error'])}")
        result = msg.get("result", {})
        data = result.get("structuredContent")
        if result.get("isError") or (isinstance(data, dict) and data.get("success") is False):
            err = (data or {}).get("error", {}).get("message") if isinstance(data, dict) else None
            raise MCPError(f"{tool}: {err or _first_text(result) or 'failed'}")
        if isinstance(data, dict) and "data" in data:
            return data["data"]
        return data if data is not None else {}


def _parse_rpc(text):
    text = text.strip()
    if not text:
        return None
    if text.startswith("{"):
        return json.loads(text)
    last = None                                    # server-sent events: keep the last JSON-RPC message
    for line in text.splitlines():
        if line.startswith("data:"):
            chunk = line[5:].strip()
            if chunk.startswith("{"):
                msg = json.loads(chunk)
                if "result" in msg or "error" in msg:
                    last = msg
    return last


def _first_text(result):
    for c in result.get("content", []) or []:
        if c.get("type") == "text":
            return c.get("text", "")[:200]
    return ""


# ---------------------------------------------------------------------------------------------
# The three journeys the app needs
# ---------------------------------------------------------------------------------------------

class Swiggy:
    def __init__(self, auth):
        self.auth = auth
        self.im = MCPServer(auth, "im")
        self.food = MCPServer(auth, "food")
        self.dineout = MCPServer(auth, "dineout")
        self.address_id = None

    def _address(self, server):
        data = server.call("get_addresses", {})
        addresses = data.get("addresses", [])
        if not addresses:
            raise MCPError("Add a delivery address in the Swiggy app first.")
        default = (data.get("resolution") or {}).get("defaultAddressId")
        chosen = next((a for a in addresses if a["id"] == default), addresses[0])
        return chosen

    def instamart_cart(self, names):
        address = self._address(self.im)
        lines, not_found, cart_items = [], [], []
        skipped = names[MAX_ITEMS:]
        for name in names[:MAX_ITEMS]:
            found = self.im.call("search_products", {"query": name, "addressId": address["id"]})
            pick = None
            for product in found.get("products", []):
                if not (product.get("inStock") and product.get("isAvail")):
                    continue
                pick = next((v for v in product.get("variations", []) if v.get("isInStockAndAvailable")), None)
                if pick:
                    break
            if not pick:
                not_found.append(name)
                continue
            cart_items.append({"spinId": pick["spinId"], "skuId": pick["skuId"], "quantity": 1})
            lines.append({"query": name, "spinId": pick["spinId"]})
        if not cart_items:
            return {"mode": "live", "address": address.get("addressLine", ""), "lines": [],
                    "notFound": not_found, "skipped": skipped, "bill": [], "toPay": None,
                    "warnings": ["Nothing matched on Instamart."]}
        cart = self.im.call("update_cart", {"items": cart_items, "selectedAddressId": address["id"]})
        by_spin = {i["spinId"]: i for i in cart.get("items", [])}
        out_lines = []
        for line in lines:
            item = by_spin.get(line["spinId"])
            if not item:
                not_found.append(line["query"])
                continue
            out_lines.append({
                "query": line["query"],
                "name": item.get("itemName", line["query"]),
                "variant": item.get("itemVariant", ""),
                "quantity": item.get("quantity", 1),
                "price": item.get("discountedFinalPrice", item.get("mrp", 0)),
                "mrp": item.get("mrp", 0),
                "imageUrl": item.get("imageUrl"),
            })
        warnings = [w for w in (cart.get("addressWarning"),
                                (cart.get("cartWarning") or {}).get("message")) if w]
        bill = cart.get("billBreakdown") or {}
        return {
            "mode": "live",
            "address": address.get("addressLine", ""),
            "lines": out_lines,
            "notFound": not_found,
            "skipped": skipped,
            "bill": bill.get("lineItems", []),
            "toPay": (bill.get("toPay") or {}).get("value") or cart.get("cartTotalAmount"),
            "warnings": warnings,
        }

    def food_search(self, query):
        address = self._address(self.food)
        data = self.food.call("search_menu", {"query": query, "addressId": address["id"]})
        items = []
        for it in data.get("items", [])[:6]:
            items.append({"name": it.get("name", ""), "restaurant": it.get("restaurant_name", ""),
                          "price": it.get("price"), "rating": str(it.get("rating") or ""),
                          "isVeg": it.get("isVeg"), "imageUrl": it.get("imageUrl")})
        return {"mode": "live", "query": query, "items": items}

    def dineout_search(self, query, lat, lng):
        data = self.dineout.call("search_restaurants_dineout",
                                 {"query": query, "latitude": lat, "longitude": lng, "limit": 6})
        places = []
        for r in data.get("restaurants", [])[:6]:
            offers = [o.get("offerTitle") for o in (r.get("offers") or []) if o.get("offerTitle")]
            places.append({"name": r.get("name", ""), "area": r.get("locality") or r.get("area", ""),
                           "cuisine": ", ".join(r.get("cuisine") or []),
                           "rating": (r.get("rating") or {}).get("value", ""),
                           "costForTwo": r.get("costForTwo", ""), "distance": r.get("distance", ""),
                           "offer": offers[0] if offers else None, "imageUrl": r.get("imageUrl")})
        return {"mode": "live", "query": query, "places": places}


# ---------------------------------------------------------------------------------------------
# Demo data: clearly marked, used when not signed in or with --demo
# ---------------------------------------------------------------------------------------------

def _demo_price(name):
    h = int(hashlib.sha1(name.encode()).hexdigest(), 16)
    return 25 + (h % 23) * 5                       # stable Rs 25-135 per item


def demo_cart(names):
    lines = []
    for n in names[:MAX_ITEMS]:
        p = _demo_price(n)
        lines.append({"query": n, "name": n.title(), "variant": "1 pack", "quantity": 1,
                      "price": p, "mrp": p + 10, "imageUrl": None})
    total = sum(l["price"] for l in lines)
    fee = 0 if total >= 199 else 30
    return {"mode": "demo", "address": "Sample address (demo)", "lines": lines, "notFound": [],
            "skipped": names[MAX_ITEMS:],
            "bill": [{"label": "Item total", "value": f"₹{total}"},
                     {"label": "Delivery fee", "value": "FREE" if fee == 0 else f"₹{fee}"}],
            "toPay": f"₹{total + fee}", "warnings": ["Demo prices. Sign in to Swiggy on the bridge for a live cart."]}


def demo_food(query):
    return {"mode": "demo", "query": query, "items": [
        {"name": query.title(), "restaurant": "Sample Kitchen (demo)", "price": 189, "rating": "4.3",
         "isVeg": None, "imageUrl": None},
        {"name": f"{query.title()} Combo", "restaurant": "Campus Bites (demo)", "price": 249, "rating": "4.1",
         "isVeg": None, "imageUrl": None}]}


def demo_dineout(query):
    return {"mode": "demo", "query": query, "places": [
        {"name": "Sample Bistro (demo)", "area": "Near campus", "cuisine": query.title(), "rating": "4.4",
         "costForTwo": "₹600 for two", "distance": "2.1 km", "offer": "Flat 15% off (demo)", "imageUrl": None}]}


# ---------------------------------------------------------------------------------------------
# HTTP server for the app
# ---------------------------------------------------------------------------------------------

class Handler(BaseHTTPRequestHandler):
    bridge = None          # set in main()

    def log_message(self, fmt, *args):          # quiet default logging; never logs headers/tokens
        pass

    def _send(self, status, payload, content_type="application/json"):
        body = payload if isinstance(payload, bytes) else json.dumps(payload).encode()
        self.send_response(status)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def _html(self, status, text):
        self._send(status, f"<html><body style='font-family:-apple-system;padding:40px'>{text}</body></html>".encode(),
                   "text/html; charset=utf-8")

    def _body(self):
        n = int(self.headers.get("Content-Length") or 0)
        if n <= 0:
            return {}
        try:
            return json.loads(self.rfile.read(n))
        except ValueError:
            return {}

    def do_GET(self):
        b = self.bridge
        url = urllib.parse.urlparse(self.path)
        if url.path == "/status":
            live = not b.demo_only and b.auth.signed_in()
            return self._send(200, {"mode": "live" if live else "demo", "signedIn": b.auth.signed_in(),
                                    "loginUrl": f"http://localhost:{PORT}/login"})
        if url.path == "/login":
            if b.demo_only:
                return self._html(400, "Bridge is running with --demo. Restart without it to sign in.")
            try:
                target = b.auth.login_url()
            except Exception as e:                 # registration can fail if Swiggy rejects the client
                _log(f"Login could not start: {e}")
                return self._html(502, f"Could not start Swiggy sign-in: {e}")
            self.send_response(302)
            self.send_header("Location", target)
            self.end_headers()
            return
        if url.path == "/callback":
            q = urllib.parse.parse_qs(url.query)
            if "error" in q:
                return self._html(400, f"Swiggy sign-in was cancelled: {q['error'][0]}")
            try:
                b.auth.finish_login(q.get("code", [""])[0], q.get("state", [""])[0])
            except Exception as e:
                _log(f"Login failed: {e}")
                return self._html(400, f"Sign-in failed: {e}")
            _log("Signed in to Swiggy.")
            return self._html(200, "<h2>Signed in to Swiggy.</h2><p>You can close this tab and go back to CraveCircle.</p>")
        return self._send(404, {"error": "not found"})

    def do_POST(self):
        b = self.bridge
        path = urllib.parse.urlparse(self.path).path
        body = self._body()
        live = not b.demo_only and b.auth.signed_in()
        try:
            if path == "/instamart/cart":
                names = [n.strip() for n in body.get("items", []) if isinstance(n, str) and n.strip()]
                names = list(dict.fromkeys(names))              # de-duplicate, keep order
                if not names:
                    return self._send(400, {"error": "No items."})
                _log(f"Instamart cart for {len(names)} item(s) [{'live' if live else 'demo'}]")
                return self._send(200, b.swiggy.instamart_cart(names) if live else demo_cart(names))
            if path == "/food/search":
                q = (body.get("query") or "").strip()
                if not q:
                    return self._send(400, {"error": "No query."})
                _log(f"Food search '{q}' [{'live' if live else 'demo'}]")
                return self._send(200, b.swiggy.food_search(q) if live else demo_food(q))
            if path == "/dineout/search":
                q = (body.get("query") or "").strip()
                if not q:
                    return self._send(400, {"error": "No query."})
                _log(f"Dineout search '{q}' [{'live' if live else 'demo'}]")
                return self._send(200, b.swiggy.dineout_search(q, b.lat, b.lng) if live else demo_dineout(q))
        except MCPError as e:
            _log(f"Swiggy error: {e}")
            return self._send(502, {"error": str(e)})
        except Exception as e:                                   # keep the bridge alive for the demo
            _log(f"Unexpected error: {type(e).__name__}: {e}")
            return self._send(500, {"error": "Something went wrong on the bridge."})
        return self._send(404, {"error": "not found"})


class Bridge:
    def __init__(self, demo_only, lat, lng):
        self.demo_only, self.lat, self.lng = demo_only, lat, lng
        self.auth = SwiggyAuth()
        self.swiggy = Swiggy(self.auth)


def main():
    ap = argparse.ArgumentParser(description="CraveCircle <-> Swiggy MCP bridge (prototype)")
    ap.add_argument("--demo", action="store_true", help="sample data only, never call Swiggy")
    ap.add_argument("--lat", type=float, default=CAMPUS["lat"], help="Dineout search latitude")
    ap.add_argument("--lng", type=float, default=CAMPUS["lng"], help="Dineout search longitude")
    args = ap.parse_args()
    Handler.bridge = Bridge(args.demo, args.lat, args.lng)
    server = ThreadingHTTPServer(("127.0.0.1", PORT), Handler)
    mode = "DEMO ONLY" if args.demo else ("live (signed in)" if Handler.bridge.auth.signed_in() else
                                         f"demo until you sign in at http://localhost:{PORT}/login")
    _log(f"CraveCircle Swiggy bridge on http://localhost:{PORT} - {mode}")
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass


if __name__ == "__main__":
    sys.exit(main())
