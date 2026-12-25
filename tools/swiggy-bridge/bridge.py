#!/usr/bin/env python3
"""
CraveCircle <-> Swiggy MCP bridge (prototype for Swiggy Food for Thought 2.0).

The app sends its grocery list here; the bridge calls Swiggy's MCP servers with THAT USER'S own
Swiggy sign-in (OAuth 2.1 + PKCE; phone + OTP typed by the user on Swiggy's page):

    Instamart  search_products -> update_cart -> get_cart   (builds a real cart, never checks out)
    Food       search_menu                                  (order the dish nearby)
    Dineout    search_restaurants_dineout                   (eat it with your Circle)

Checkout and payment always stay in the Swiggy app with the user. Nothing here places an order.

Every user signs in with their own Swiggy account:
    1. The app keeps a random device secret and sends it as X-Swiggy-User. The bridge only
       stores sha256 of it, as the name of that user's token file.
    2. POST /connect returns a Swiggy sign-in URL. The app opens it in a web sign-in sheet.
    3. Swiggy sends the user to <public-url>/callback; the bridge swaps the code for tokens,
       saves them for that user, and redirects to cravecircle://swiggy/connected.
    4. Cart, food and dineout calls then run with that user's tokens. No sign-in: 401
       {"code": "swiggy_not_connected"} and the app asks the user to connect.

Standard library only. Usage:
    python3 tools/swiggy-bridge/bridge.py            # local: sign-in returns to localhost
    python3 tools/swiggy-bridge/bridge.py --demo     # sample data only, no network calls
Homelab: ~/stacks/cravecircle-swiggy runs it with --host 0.0.0.0 --public-url
https://import.cravecircle.cc/swiggy and BRIDGE_KEY set. Swiggy only lets whitelisted clients use
a public callback; until CraveCircle is whitelisted (Swiggy Builders Club) add
--signin-via-localhost, which works from a Simulator on a Mac running
`ssh -L 8787:127.0.0.1:8787 homelab`. Tokens live in <state>/users/ (mode 600)
and are never printed or sent to the app.
"""

import argparse
import base64
import hashlib
import hmac
import json
import math
import os
import re
import secrets
import socket
import sys
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
from concurrent.futures import Future, ThreadPoolExecutor
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import amounts  # noqa: E402  (next to this file)
import matcher  # noqa: E402  (next to this file)

BASE = "https://mcp.swiggy.com"
PORT = 8787
REDIRECT_URI = f"http://localhost:{PORT}/callback"     # <public-url>/callback; set in main()
STATE_DIR = os.path.expanduser("~/.cravecircle-swiggy")
USERS_DIR = os.path.join(STATE_DIR, "users")           # one token file per user, named by key hash
CLIENT_FILE = os.path.join(STATE_DIR, "client.json")
SEARCH_FILE = os.path.join(STATE_DIR, "search-cache.json")
SNAP_DIR = os.path.join(STATE_DIR, "snapshots")         # per user: the last real cart Swiggy answered with
CARTS_DIR = os.path.join(STATE_DIR, "carts")           # per user: which cart lines CraveCircle put there
APP_RETURN = "cravecircle://swiggy/connected"          # where the sign-in sheet hands back to the app
MAX_ITEMS = 30                       # keep tool calls modest (Swiggy asks for reasonable volume)
UA = "CraveCircle-Prototype-Bridge/0.1"

# Default location for Dineout searches (SRM Kattankulathur campus). Override with --lat/--lng.
CAMPUS = {"lat": 12.8231, "lng": 80.0442}


# ---------------------------------------------------------------------------------------------
# Small helpers
# ---------------------------------------------------------------------------------------------

def _save_private(path, data):
    os.makedirs(os.path.dirname(path), mode=0o700, exist_ok=True)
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
    # A failed name lookup ("[Errno -3] Try again": the homelab's DNS blinks now and then) means
    # nothing reached Swiggy, so it's safe to ask again. Anything else is passed up as before.
    for attempt in range(3):
        try:
            with urllib.request.urlopen(req, timeout=timeout) as r:
                return r.status, dict(r.headers), r.read().decode("utf-8", "replace")
        except urllib.error.HTTPError as e:
            return e.code, dict(e.headers or {}), e.read().decode("utf-8", "replace")
        except urllib.error.URLError as e:
            if not isinstance(e.reason, socket.gaierror) or attempt == 2:
                raise
            _log(f"Couldn't look up {urllib.parse.urlparse(url).hostname} ({e.reason}); trying again.")
            time.sleep(1 + attempt)


def _minutes(sla):
    """Swiggy SLA like {"value": "12", "unit": "MINS"} -> 12. None when unknown."""
    try:
        value = int(float((sla or {}).get("value")))
    except (TypeError, ValueError):
        return None
    unit = str((sla or {}).get("unit", "")).lower()
    return value * 60 if unit.startswith("h") else value


def _log(msg):
    print(time.strftime("%H:%M:%S"), msg, flush=True)


# ---------------------------------------------------------------------------------------------
# OAuth 2.1 + PKCE with Dynamic Client Registration
# ---------------------------------------------------------------------------------------------

class SwiggyOAuth:
    """What every user shares: Swiggy's OAuth endpoints, our one registered client, and sign-ins
    in progress (state -> PKCE verifier and whose sign-in it is)."""
    LOGIN_TTL = 15 * 60

    def __init__(self):
        self.meta = None
        self.pending = {}            # state -> (code_verifier, user_key, expires_at)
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
            "client_name": "CraveCircle",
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

    def login_url(self, user_key):
        verifier = secrets.token_urlsafe(64)
        challenge = base64.urlsafe_b64encode(hashlib.sha256(verifier.encode()).digest()).rstrip(b"=").decode()
        state = secrets.token_urlsafe(24)
        now = time.time()
        with self.lock:
            self.pending = {k: v for k, v in self.pending.items() if v[2] > now}   # drop stale ones
            self.pending[state] = (verifier, user_key, now + self.LOGIN_TTL)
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
        """Swap the code for tokens and save them for whoever started this sign-in."""
        with self.lock:
            verifier, user_key, expires = self.pending.pop(state, (None, None, 0))
        if not verifier or expires < time.time():
            raise RuntimeError("Sign-in expired. Start again from the app.")
        body = {"grant_type": "authorization_code", "code": code,
                "code_verifier": verifier, "redirect_uri": REDIRECT_URI,
                "client_id": self.client_id()}
        status, _, text = _http_json("POST", self.metadata()["token_endpoint"], body)
        if status != 200:
            raise RuntimeError(f"Token exchange failed (HTTP {status}): {text[:200]}")
        tok = json.loads(text)
        tok["client_id"] = self.client_id()          # refresh must use the client that signed in
        SwiggyAuth(self, user_key).store(tok)
        return user_key


def user_key_for(secret):
    """The app's device secret -> the name we file that user's tokens under. Only the hash is
    kept, so the token files on disk can't be used to call the bridge as that user."""
    if not isinstance(secret, str) or not re.fullmatch(r"[A-Za-z0-9_-]{32,128}", secret):
        return None
    return hashlib.sha256(secret.encode()).hexdigest()[:40]


class SwiggyAuth:
    """One user's Swiggy tokens: read, refreshed when close to expiry, or forgotten."""

    def __init__(self, oauth, user_key):
        self.oauth, self.user_key = oauth, user_key
        self.path = os.path.join(USERS_DIR, f"{user_key}.json")
        self.refresh_lock = threading.Lock()
        self.backoff = Backoff()           # this account's own cool-down; Backoff.SHARED is the short pause everyone shares

    def store(self, tok):
        tok["obtained_at"] = int(time.time())
        _save_private(self.path, tok)

    def access_token(self):
        tok = _load(self.path)
        if not tok:
            return None
        if time.time() > tok.get("obtained_at", 0) + tok.get("expires_in", 0) - 300:
            return self.refresh()
        return tok.get("access_token")

    def refresh(self):
        # One refresh at a time: searches run in parallel, and a refresh token works only once.
        # A second caller finds the token another thread just refreshed and uses it.
        with self.refresh_lock:
            tok = _load(self.path)
            if tok and time.time() - tok.get("obtained_at", 0) < 60:
                return tok.get("access_token")
            if not tok or not tok.get("refresh_token"):
                return None
            body = {"grant_type": "refresh_token", "refresh_token": tok["refresh_token"],
                    "client_id": tok.get("client_id") or self.oauth.client_id()}
            status, _, text = _http_json("POST", self.oauth.metadata()["token_endpoint"], body)
            if status != 200:
                # Swiggy's docs: 400 invalid_grant (or 401) means the sign-in is over, so they must
                # connect again. A 429 or 5xx is passing trouble: keep the tokens, try later.
                if status in (400, 401):
                    _log(f"Token refresh refused (HTTP {status}) for user {self.user_key[:8]}; they must connect again")
                    self.forget()
                    return None
                _log(f"Token refresh failed (HTTP {status}) for user {self.user_key[:8]}; keeping the sign-in, trying later")
                raise TryLater("Swiggy couldn't refresh the sign-in just now. Trying again shortly.", 120)
            new = json.loads(text)
            new.setdefault("client_id", tok.get("client_id"))
            self.store(new)
            return new.get("access_token")

    def signed_in(self):
        return bool(_load(self.path))

    def forget(self):
        try:
            os.remove(self.path)
        except OSError:
            pass


# ---------------------------------------------------------------------------------------------
# Minimal MCP client (streamable HTTP, JSON-RPC)
# ---------------------------------------------------------------------------------------------

class MCPError(Exception):
    pass


class NoAddress(MCPError):
    """The person's Swiggy account has no delivery address yet: nothing to fill a cart for."""


class NotConnected(MCPError):
    """This user hasn't signed in to Swiggy yet (or their sign-in ran out)."""
    def __init__(self):
        super().__init__("Connect your Swiggy account first.")


class SwiggyRefused(MCPError):
    """Swiggy's front door (CloudFront) answers 403 with a web page to every call carrying our
    sign-in (since 2026-12-24): CraveCircle isn't an approved Swiggy app yet. Not a network blip:
    retrying won't help, so the app says so and keeps the list."""
    def __init__(self):
        super().__init__("Swiggy isn't accepting CraveCircle carts right now.")


class SwiggyAccess:
    """Last time Swiggy answered a call, and last time it refused one. /health shows it, and the
    homelab Watchdog alerts on "refused" (owner call 2026-12-25)."""
    lock = threading.Lock()
    last_ok = None
    last_refused = None

    @classmethod
    def answered(cls):
        with cls.lock:
            cls.last_ok = time.time()

    @classmethod
    def refused(cls):
        with cls.lock:
            cls.last_refused = time.time()

    PAUSE_SEC = 1800

    @classmethod
    def paused(cls, now=None):
        """True for 30 minutes after a refusal: we don't ask Swiggy again (owner, 2026-12-25:
        no repeated requests to Swiggy). Then one call tries; an answer ends the pause."""
        now = time.time() if now is None else now
        with cls.lock:
            no, ok = cls.last_refused, cls.last_ok
        return bool(no) and (not ok or no > ok) and now - no < cls.PAUSE_SEC

    @classmethod
    def snapshot(cls):
        with cls.lock:
            ok, no = cls.last_ok, cls.last_refused
        if no and (not ok or no > ok):
            state = "refused"
        elif ok:
            state = "ok"
        else:
            state = "unknown"                  # nobody has filled a cart since the bridge started
        return {"state": state, "lastOkAt": int(ok) if ok else None, "lastRefusedAt": int(no) if no else None}


class TryLater(MCPError):
    """Passing trouble (rate limit, network blip): the app should retry after `wait` seconds."""
    def __init__(self, message, wait):
        super().__init__(message)
        self.wait = int(wait)


class RateLimited(TryLater):
    """Swiggy said 429. We back off and stop calling it until the wait is over."""
    def __init__(self, wait):
        super().__init__(f"Swiggy is busy right now. Trying again in {int(wait)} s.", wait)


class CallLog:
    """How many calls each Swiggy account has made, to learn Swiggy's real limit (it publishes
    none and its 429 says nothing). Every request that reaches Swiggy is noted with its answer;
    the last 2 hours are kept on disk so a restart doesn't lose them. Times only, nothing else."""
    KEEP = 2 * 60 * 60
    WINDOWS = ((1, "1 min"), (5, "5 min"), (15, "15 min"), (60, "60 min"))
    logs = {}
    registry_lock = threading.Lock()

    def __init__(self, user_key):
        self.user = user_key[:8]
        self.path = os.path.join(STATE_DIR, "calls", f"{user_key}.json")
        self.lock = threading.Lock()
        saved = _load(self.path) or {}
        now = time.time()
        self.calls = [c for c in saved.get("calls", []) if now - c[0] < self.KEEP]   # [time, status]
        self.total = 0                                     # calls since the bridge started

    @classmethod
    def for_user(cls, user_key):
        with cls.registry_lock:
            if user_key not in cls.logs:
                cls.logs[user_key] = cls(user_key)
            return cls.logs[user_key]

    def note(self, status):
        with self.lock:
            now = time.time()
            self.calls = [c for c in self.calls if now - c[0] < self.KEEP] + [[now, status]]
            self.total += 1
            try:
                _save_private(self.path, {"calls": self.calls})
            except OSError:
                pass

    def counts(self):
        now = time.time()
        with self.lock:
            return {label: sum(1 for c in self.calls if now - c[0] < minutes * 60)
                    for minutes, label in self.WINDOWS}

    def summary(self):
        return " · ".join(f"{label}: {n}" for label, n in self.counts().items())

    def limited(self):
        """Called on a 429: what this account had done when Swiggy said stop."""
        with self.lock:
            limits = [c[0] for c in self.calls[:-1] if c[1] == 429]
            last = limits[-1] if limits else None
            since = sum(1 for c in self.calls[:-1] if last is None or c[0] > last)
        gap = f"{since} since the last limit {time.strftime('%H:%M', time.localtime(last))}" if last \
            else f"{since} in the last 2 h, no earlier limit"
        _log(f"Swiggy limited user {self.user}. Calls including this one: {self.summary()} ({gap}).")


class Backoff:
    """Shared by every user. Until Swiggy whitelists CraveCircle, every sign-in gets the same
    shared client id ("swiggy-mcp"), and the limit follows it: a brand-new account was refused on
    its very first call, and two accounts were refused within a second of each other. So one 429
    pauses all users' Swiggy calls. Swiggy sends no Retry-After: wait 60 s, doubling on repeat
    429s up to 10 minutes. While waiting, calls fail at once without reaching Swiggy (each
    probe of a rate limit only keeps it in place) and the app says "busy, we'll retry"."""

    def __init__(self):
        self.lock = threading.Lock()
        self.until = 0.0
        self.step = 0

    def check(self):
        # Short pause shared by everyone, then this account's own longer cool-down.
        left = max(self.until, Backoff.SHARED.until) - time.time()
        if left > 0:
            raise RateLimited(left)

    FIRST, CAP = 300, 1800        # an account's pause: 5 min, doubling to 30 min

    def hit(self, retry_after=None):
        """Swiggy's docs: honour Retry-After. It sent none to us (an empty 429 from its gateway),
        and probing a limit only prolongs it, so back off hard: this account waits 5 min,
        doubling on each repeat to 30 min. Other accounts only share a short 60 s pause."""
        with self.lock:
            wait = retry_after if retry_after else min(self.FIRST * (2 ** self.step), self.CAP)
            self.step += 1
            self.until = time.time() + wait
        if self is not Backoff.SHARED:
            Backoff.SHARED.until = max(Backoff.SHARED.until, time.time() + 60)
        _log(f"Swiggy rate limit (429). Pausing this account for {wait} s (others for 60 s).")
        raise RateLimited(wait)

    def ok(self):
        # A good answer clears the escalation only after a quiet spell, so one lucky call
        # between 429s doesn't bring back the short waits.
        if self.step and time.time() - self.until > 3600:
            with self.lock:
                self.step = 0


Backoff.SHARED = Backoff()


class _Limiter:
    """One queue for every Swiggy call, from every user and every cart (they all leave from one
    server address, so the pace is shared even though each user has their own account). Each call books the next
    free time slot (first come, first served), so a 26-item cart is a steady trickle rather than
    a burst, and two people filling carts at once share the pace instead of doubling it.

    The pace adapts (AIMD, as TCP does): each answered call raises it a little, a 429 halves it.
    It settles just under whatever Swiggy allows without us having to know the number. If the
    queue is already longer than `max_wait`, the call is refused with "try later" instead of
    holding a request open for minutes."""
    lock = threading.Lock()
    # Gentle on purpose: Swiggy's limit looks like a budget over a few minutes, not a per-second
    # cap (two cold 26-item carts three minutes apart got a 429). Searches are cached, so only new
    # items cost a call; the cart fills in the background, so a slower pace costs nobody a wait.
    rate = 0.5                      # calls per second
    MIN_RATE, MAX_RATE, STEP = 0.1, 1.0, 0.02
    next_slot = 0.0

    @classmethod
    def acquire(cls, max_wait=45):
        with cls.lock:
            now = time.time()
            slot = max(now, cls.next_slot)
            if slot - now > max_wait:
                raise TryLater("Lots of carts are filling right now. Trying again shortly.", slot - now)
            cls.next_slot = slot + 1.0 / cls.rate
        delay = slot - time.time()
        if delay > 0:
            time.sleep(delay)

    @classmethod
    def answered(cls):
        with cls.lock:
            cls.rate = min(cls.MAX_RATE, cls.rate + cls.STEP)

    @classmethod
    def throttled(cls):
        with cls.lock:
            cls.rate = max(cls.MIN_RATE, cls.rate / 2)
            cls.next_slot = time.time()        # the backoff below does the waiting now



class MCPServer:
    def __init__(self, auth, path):
        self.auth, self.url = auth, f"{BASE}/{path}"
        self.session_id = None
        self.next_id = 1
        self.lock = threading.Lock()

    # Swiggy runs "stateless JSON mode" (its protocol docs): no session id is issued and every
    # request stands alone. Once one handshake has shown that, nobody repeats it: it cost two
    # Swiggy calls per server, per worker thread, per restart, and 429s often landed on it.
    STATELESS = set()

    def _post(self, payload, retry_auth=True):
        if SwiggyAccess.paused():                  # Swiggy refused us minutes ago: don't ask again yet
            raise SwiggyRefused()
        self.auth.backoff.check()                  # this account is cooling down from a 429
        _Limiter.acquire()                         # wait our turn in the shared queue
        self.auth.backoff.check()                  # a 429 may have landed while we queued
        token = self.auth.access_token()
        if not token:
            raise NotConnected()
        headers = {"Authorization": f"Bearer {token}",
                   "Accept": "application/json, text/event-stream",
                   "MCP-Protocol-Version": "2025-06-18"}
        if self.session_id:
            headers["Mcp-Session-Id"] = self.session_id
        # 20 s: a stalled Swiggy call should end in "try again", not a spinner that never stops.
        try:
            status, resp_headers, text = _http_json("POST", self.url, payload, headers, timeout=20)
            CallLog.for_user(self.auth.user_key).note(status)
        except (urllib.error.URLError, TimeoutError, OSError) as e:
            _log(f"Couldn't reach Swiggy: {type(e).__name__}: {getattr(e, 'reason', e)}")
            raise TryLater(f"Couldn't reach Swiggy ({type(e).__name__}). Trying again shortly.", 60)
        if status == 401 and retry_auth and self.auth.refresh():
            return self._post(payload, retry_auth=False)
        if status == 429:
            # What Swiggy said, to tell a real rate limit from an account-level block.
            # Never log auth or cookie headers.
            seen = {k: v for k, v in (resp_headers or {}).items()
                    if k.lower() not in ("set-cookie", "cookie", "authorization")}
            _log(f"429 from Swiggy ({payload.get('method')}): {' '.join(text.split())[:300]!r} headers={seen}")
            CallLog.for_user(self.auth.user_key).limited()
            _Limiter.throttled()
            ra = next((v for k, v in (resp_headers or {}).items() if k.lower() == "retry-after"), None)
            self.auth.backoff.hit(int(ra) if ra and str(ra).isdigit() else None)   # raises; never loop on a rate limit
        if status == 403:
            SwiggyAccess.refused()
            raise SwiggyRefused()
        if status >= 400:
            raise MCPError(f"Swiggy MCP HTTP {status}: {text[:300]}")
        SwiggyAccess.answered()
        self.auth.backoff.ok()
        _Limiter.answered()
        sid = resp_headers.get("Mcp-Session-Id") or resp_headers.get("mcp-session-id")
        if sid:
            self.session_id = sid
        return _parse_rpc(text, payload.get("id"))

    def _ensure_session(self):
        if self.session_id is not None:
            return
        if self.url in MCPServer.STATELESS:
            self.session_id = ""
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
            MCPServer.STATELESS.add(self.url)

    def call(self, tool, arguments):
        with self.lock:                                  # session + id only; requests run in parallel
            self._ensure_session()
            self.next_id += 1
            request_id = self.next_id
        msg = self._post({"jsonrpc": "2.0", "id": request_id, "method": "tools/call",
                          "params": {"name": tool, "arguments": arguments}})
        if msg is not None and msg.get("id") not in (None, request_id):
            # Never use another request's answer (a search for "ginger" must not return onions).
            raise MCPError(f"{tool}: reply was for a different request")
        if msg is None:
            raise MCPError(f"{tool}: empty response")
        if "error" in msg:
            raise MCPError(f"{tool}: {msg['error'].get('message', msg['error'])}")
        result = msg.get("result", {})
        data = result.get("structuredContent")
        cart = data.get("data") if isinstance(data, dict) else None
        if isinstance(cart, dict) and isinstance(cart.get("items"), list) and cart.get("cartWarning"):
            # "Some items have limited stock and their quantities were adjusted": Swiggy flags the
            # call as failed but the cart is there. Keep it; its cartWarning is shown as a note.
            return cart
        if result.get("isError") or (isinstance(data, dict) and data.get("success") is False):
            err = (data or {}).get("error", {}).get("message") if isinstance(data, dict) else None
            raise MCPError(f"{tool}: {err or _first_text(result) or 'failed'}")
        if isinstance(data, dict) and "data" in data:
            return data["data"]
        return data if data is not None else {}


def _parse_rpc(text, want_id=None):
    """The JSON-RPC reply in a response body; with want_id, only the reply to that request."""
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
                if ("result" in msg or "error" in msg) and (want_id is None or msg.get("id") == want_id):
                    last = msg
    return last


def _first_text(result):
    for c in result.get("content", []) or []:
        if c.get("type") == "text":
            return c.get("text", "")[:200]
    return ""


# ---------------------------------------------------------------------------------------------
# Matching what the recipe needs to the packs Instamart sells
# ---------------------------------------------------------------------------------------------

# Grams or millilitres per unit. Spoons and cups count 1 ml as about 1 g: only used to choose
# how many packs cover a recipe, never shown as a weight.
_UNITS = {"g": 1, "gm": 1, "gms": 1, "gram": 1, "grams": 1, "kg": 1000, "kgs": 1000,
          "ml": 1, "l": 1000, "ltr": 1000, "litre": 1000, "litres": 1000, "liter": 1000, "liters": 1000,
          "cup": 240, "cups": 240, "tbsp": 15, "tablespoon": 15, "tablespoons": 15,
          "tsp": 5, "teaspoon": 5, "teaspoons": 5}
_NUMBER = r"(\d+\s+\d+/\d+|\d+/\d+|\d+(?:\.\d+)?)"     # "1 1/4", "1/4", "1.25"


def _number(text):
    text = text.strip()
    if " " in text:                                   # mixed fraction: "1 1/4" -> 1.25
        whole, frac = text.split(None, 1)
        rest = _number(frac)
        return float(whole) + rest if rest is not None else None
    if "/" in text:
        top, bottom = text.split("/")
        return float(top) / float(bottom) if float(bottom) else None
    return float(text)


def _same_food_key(name):
    """Lines that are the same food ("cream", "heavy cream", "fresh cream"; "1/4 cup cream
    cheese" and "1 cup softened cream cheese") share a key, so they become one cart line."""
    ing = matcher.Ingredient(name)
    if not ing.food:
        return ("as-is", name.strip().lower())
    return (frozenset(ing.required), frozenset(ing.any_of or ()))


def _merge_same_food(names, needs):
    """One line per food, its amounts added up: two dishes that need cream cheese get more
    packs of one cream cheese, never a second brand. Returns (names, needs) like the input."""
    groups, order = {}, []
    for name in names:
        key = _same_food_key(name)
        if key not in groups:
            groups[key] = (name, [])
            order.append(key)
        if needs.get(name):
            groups[key][1].append(needs[name])
    merged_names, merged_needs = [], {}
    for key in order:
        name, amounts = groups[key]
        merged_names.append(name)
        if amounts:
            merged_needs[name] = _add_amounts(amounts)
    return merged_names, merged_needs


def _add_amounts(amounts):
    """'1/4 cup' + '1 cup' -> '300 g' (spoons and cups count 1 ml as about 1 g). Amounts that
    aren't weights or volumes are kept side by side ('2 + 3 cloves'). An estimate in the sum
    keeps the word "about"."""
    if len(amounts) == 1:
        return amounts[0]
    values = [_base_amount(a) for a in amounts]
    if all(values):
        about = "about " if any(a.lower().startswith("about") for a in amounts) else ""
        return f"{about}{round(sum(values))} g"
    seen = []
    for a in amounts:
        if a.lower() not in (s.lower() for s in seen):
            seen.append(a)
    return " + ".join(seen)


def servings_count(scale, cap=10):
    """Packs for a food that can't be weighed: one pack at the dish's own servings, more as the
    servings grow (2.75 -> 3, 1.25 -> 1), never fewer than one and never past `cap`."""
    return max(1, min(cap, math.floor(scale + 0.5)))


def estimate_need(name, need, people=None):
    """What one food needs, as text the pack chooser can read, so the cart grows with the people:
    - a weight or volume ("300g", "1 cup") stays as the recipe wrote it;
    - a count becomes grams ("4 tomatoes" -> "about 400 g", "3 cloves" garlic -> "about 15 g");
    - a dish with no amount for it ("tomato", for 6 people) gets a typical amount per person
      ("about 360 g"), for everyday foods only (see amounts.py).
    Anything else comes back unchanged, and the cart takes one pack, as before."""
    total, estimated = 0.0, False
    if need:
        for part in need.split(" + "):
            grams = _base_amount(part)
            if grams is None:
                grams = amounts.count_grams(name, part, _number)
                if grams is None:
                    return need
                estimated = True
            total += grams
    if people:
        per = amounts.per_person_grams(name)
        if per:
            total += per * people
            estimated = True
    if not total or not estimated:
        return need
    return f"about {round(total)} g"


def _base_amount(text):
    """'300g' -> 300, '1.5 kg' -> 1500, '2 x 200 ml' -> 400, '200 g x 2' -> 400, '1/2 cup' -> 120.
    None when it isn't a weight or volume ('5', '3 cloves', '1 medium')."""
    if not isinstance(text, str) or not text.strip():
        return None
    t = text.lower()
    m = re.search(_NUMBER + r"\s*x\s*" + _NUMBER + r"\s*([a-z]+)", t)
    if m and m.group(3) in _UNITS:
        return _number(m.group(1)) * _number(m.group(2)) * _UNITS[m.group(3)]
    m = re.search(_NUMBER + r"\s*([a-z]+)\s*x\s*" + _NUMBER + r"\b", t)      # Instamart: "200 g x 2"
    if m and m.group(2) in _UNITS:
        return _number(m.group(1)) * _UNITS[m.group(2)] * _number(m.group(3))
    for m in re.finditer(_NUMBER + r"\s*([a-z]+)\b", t):
        if m.group(2) in _UNITS:
            value = _number(m.group(1))
            return value * _UNITS[m.group(2)] if value else None
    return None


def _cart_quantity(item, asked=None):
    """How many of a line the Swiggy cart holds. Its reply has carried the count under more than
    one name; when it gives none, the count we asked for, not 1."""
    for key in ("quantity", "itemQuantity", "cartQuantity", "selectedQuantity", "count"):
        try:
            value = int(item.get(key))
        except (TypeError, ValueError):
            continue
        if value > 0:
            return value
    return asked or 1


_SIZE_KEYS = ("quantityDescription", "quantity", "packSize", "weight", "variantName",
              "displayName", "itemVariant", "skuQuantity")


def _pack_size(variation):
    """A variation's pack size in g/ml, read from whichever text field carries it."""
    for key in _SIZE_KEYS:
        size = _base_amount(variation.get(key)) if isinstance(variation.get(key), str) else None
        if size:
            return size
    for value in variation.values():
        size = _base_amount(value) if isinstance(value, str) else None
        if size:
            return size
    return None


def _pack_unit(variation):
    """"ml" for a pack sold by volume ("500 ml", "1 l"), else "g"."""
    text = (variation.get("quantityDescription") or "").lower()
    return "ml" if re.search(r"\d\s*(ml|l|ltr|litre|liter)s?\b", text) else "g"


def _offer_price(variation):
    price = variation.get("price") or {}
    value = price.get("offerPrice") or price.get("mrp")
    try:
        return float(value) if value is not None else None
    except (TypeError, ValueError):
        return None


def choose_pack(variations, need, cap=10, piece=None):
    """Pick the in-stock variation and count that covers `need` for the least money, with the
    least left over on a tie. A pack sold by count ("6 pcs") counts as pieces x `piece` grams.
    Without a readable need or pack size: the smallest in-stock pack, x1."""
    stock = [v for v in variations if v.get("isInStockAndAvailable")]
    if not stock:
        return None, 0
    wanted = _base_amount(need)

    def size_of(v):
        size = _pack_size(v)
        if size is None and piece:
            pieces = amounts.pack_pieces(v)
            size = pieces * piece if pieces else None
        return size

    options = []
    for v in stock:
        size = size_of(v)
        if not wanted or not size:
            continue
        count = min(cap, max(1, math.ceil(wanted / size - 1e-9)))
        price = _offer_price(v)
        options.append(((price if price is not None else float("inf")) * count, size * count, v, count))
    if not options:
        # Can't compare amounts ("1 medium" onion, "2"): one of the cheapest pack, smallest on a
        # tie. The cheapest is never the 3 kg sack, and it keeps the three modes in price order.
        return min(stock, key=lambda v: (_offer_price(v) or float("inf"), _pack_size(v) or float("inf"))), 1
    _, _, best, count = min(options, key=lambda o: (o[0], o[1]))
    return best, count


PREMIUM_WORDS = ("organic", "premium", "a2", "cold pressed", "cold-pressed", "extra virgin",
                 "artisanal", "imported", "farm fresh", "pure", "natural", "handpicked", "single origin")


def _quality(product):
    """Best-quality ranking (Swiggy gives no ratings): premium words in the name first, then the
    higher grade by price per g/ml among the product's in-stock packs."""
    name = (product.get("displayName") or "").lower()
    premium = sum(word in name for word in PREMIUM_WORDS)
    per_unit = 0.0
    for v in product.get("variations") or []:
        size, price = _pack_size(v), _offer_price(v)
        if v.get("isInStockAndAvailable") and size and price:
            per_unit = max(per_unit, price / size)
    return (premium, per_unit)


def _distinct(products):
    """Each product once (Instamart search sometimes repeats one), by its packs' ids."""
    seen, out = set(), []
    for p in products:
        key = tuple(sorted(str(v.get("spinId")) for v in p.get("variations") or [])) or (p.get("displayName"),)
        if key not in seen:
            seen.add(key)
            out.append(p)
    return out


def _same_food_pool(found):
    """What all three modes choose from, so they line up (2026-12-25: "Save money + quality" looked
    at more products than "Save money" and could come out cheaper). The same food, names within
    0.2 of the closest, each product once, at most 6."""
    top = found[0][0]
    return _distinct([p for score, p in found if score >= top - 0.2])[:6]


def _balanced_pool(pool):
    """Save money + quality: drop the lowest-quality third of the products (at least one), so
    the cheapest of the rest wins. With only two, keep the better one unless it costs more than
    1.5x per g/ml. All the same grade: everything stays (plain cheapest). Always a subset of
    the Save money pool and always keeps the best-quality product, so its price sits between."""
    ranked = sorted(pool, key=_quality, reverse=True)
    grades = [_quality(p) for p in ranked]
    if len(ranked) < 2 or grades[0] == grades[-1]:
        return ranked
    if len(ranked) == 2:
        better, cheaper = grades[0][1], grades[1][1]
        return ranked[:1] if cheaper and better <= 1.5 * cheaper else ranked
    drop = max(1, round(len(ranked) / 3))             # 3 -> 1, 4 -> 1, 5 -> 2, 6 -> 2
    return ranked[:len(ranked) - drop]


def best_match(products, query, need, mode="value"):
    """The product, pack and count to buy for one ingredient: the same food or nothing (see
    matcher.py: every food word of the ingredient on the product, no other food on it, nothing
    non-veg for a veg ingredient). All modes start from the same products (_same_food_pool):
    "value" (Save money) the pack and count that covers `need` for the least money;
    "balanced" (Save money + quality) the same after dropping the lowest-quality third;
    "quality" (Best quality) the best-quality product, then its cheapest pack that covers `need`.
    So Save money <= Save money + quality <= Best quality in price, every time.
    Returns (variation, count) or (None, 0)."""
    ing = query if isinstance(query, matcher.Ingredient) else matcher.Ingredient(query)
    found = matcher.candidates(products, ing)
    if not found:
        return None, 0
    pool = _same_food_pool(found)
    if mode == "quality":
        pool = [max(pool, key=_quality)]
    elif mode == "balanced":
        pool = _balanced_pool(pool)
    return choose_pack([v for p in pool for v in p.get("variations") or []], need,
                       piece=amounts.piece_grams(ing.search))


# ---------------------------------------------------------------------------------------------
# The three journeys the app needs
# ---------------------------------------------------------------------------------------------

class Swiggy:
    """One user's Swiggy: their tokens, MCP sessions, address and cart notes. The search cache is
    shared by everyone (class level): (addressId, query) -> (products, time). Choosing a pack for
    a new amount or switching Save money / Best quality re-uses it, and a search already in
    flight is joined (one Swiggy call however many ask). Keyed by address because stock and
    prices depend on the store that delivers there."""
    searches = {}
    inflight = {}
    search_lock = threading.Lock()

    def __init__(self, auth):
        self.auth = auth
        self.im = MCPServer(auth, "im")
        self.food = MCPServer(auth, "food")
        self.dineout = MCPServer(auth, "dineout")
        self.address = None          # the Instamart address the current cart is for
        self.queries = {}            # spinId -> the grocery name it was found for
        self.etas = {}               # spinId -> delivery minutes from search
        self.needs = {}              # spinId -> what the recipe needs ("300g"), shown on the line
        self.address_at = 0.0        # when the address was last fetched
        self.packs = {}              # spinId -> pack size in g/ml and its unit, for "2 x 200 g = 400 g"
        # The lines CraveCircle put in this person's Swiggy cart (spinIds), on disk so a restart
        # doesn't mistake them for things the person added. Everything else in the cart is theirs.
        self.ours_path = os.path.join(CARTS_DIR, f"{auth.user_key}.json")
        self.address_path = os.path.join(CARTS_DIR, f"{auth.user_key}.address.json")
        # Two workers, each on its own MCP session (replies on one shared session can arrive for the
        # wrong request). The pace itself is set by _Limiter, not by the worker count.
        self.search_pool = ThreadPoolExecutor(max_workers=2, thread_name_prefix="search")
        self._local = threading.local()
        self.state_lock = threading.Lock()

    def _saved_address_id(self):
        path = getattr(self, "address_path", None)
        if not path:
            return None
        return (_load(path) or {}).get("addressId")

    def _remember_address_id(self, address_id):
        path = getattr(self, "address_path", None)
        if path and address_id:
            _save_private(path, {"addressId": address_id})

    def _address(self, server, preferred_id=None):
        data = server.call("get_addresses", {})
        addresses = data.get("addresses", [])
        if not addresses:
            raise NoAddress("Add a delivery address in Swiggy first.")
        default = (data.get("resolution") or {}).get("defaultAddressId")
        want = preferred_id or self._saved_address_id()
        chosen = (
            next((a for a in addresses if a.get("id") == want), None)
            if want else None
        ) or next((a for a in addresses if a.get("id") == default), addresses[0])
        return chosen

    def list_addresses(self):
        """All saved Swiggy delivery addresses for this user, plus which one CraveCircle uses."""
        data = self.im.call("get_addresses", {})
        addresses = [a for a in data.get("addresses", []) if a.get("id")]
        if not addresses:
            raise NoAddress("Add a delivery address in Swiggy first.")
        default = (data.get("resolution") or {}).get("defaultAddressId")
        want = self._saved_address_id()
        chosen = (
            next((a for a in addresses if a["id"] == want), None)
            if want else None
        ) or next((a for a in addresses if a["id"] == default), addresses[0])
        self.address = chosen
        self.address_at = time.time()
        return {
            "addresses": [
                {
                    "id": a["id"],
                    "label": (a.get("annotation") or a.get("addressTag") or a.get("tag") or "").strip(),
                    "addressLine": a.get("addressLine", ""),
                    "isDefault": a["id"] == default,
                }
                for a in addresses
            ],
            "selectedId": chosen["id"],
        }

    # The list is built from remembered searches; only the cart itself is live. Products and
    # offers change slowly, and update_cart answers with today's prices and drops anything out of
    # stock (that search is then forgotten so the next cart looks again). A repeat order costs
    # 1-2 Swiggy calls instead of one per ingredient, which keeps every user under the shared limit.
    SEARCH_TTL = 24 * 60 * 60
    ADDRESS_TTL = 10 * 60

    def _search(self, query):
        """Swiggy's products for a query: from the shared cache, or by joining a search already in
        flight, or (only then) by one new call."""
        key = (self.address["id"], query.strip().lower())
        with self.search_lock:
            hit = self.searches.get(key)
            if hit and time.time() - hit[1] < self.SEARCH_TTL:
                return hit[0]
            waiting = self.inflight.get(key)
            if waiting is None:
                waiting = self.inflight[key] = Future()
                owner = True
            else:
                owner = False
        if not owner:
            return waiting.result()
        try:
            server = getattr(self._local, "im", None)
            if server is None:
                server = self._local.im = MCPServer(self.auth, "im")
            products = server.call("search_products", {"query": query, "addressId": self.address["id"]}).get("products", [])
            with self.search_lock:
                self.searches[key] = (products, time.time())
                self._save_searches()
            waiting.set_result(products)
            return products
        except BaseException as e:
            waiting.set_exception(e)
            raise
        finally:
            with self.search_lock:
                self.inflight.pop(key, None)

    def _forget_search(self, name):
        if not name or not self.address:
            return
        key = (self.address["id"], matcher.Ingredient(name).search.strip().lower())
        with self.search_lock:
            if self.searches.pop(key, None) is not None:
                self._save_searches()

    @classmethod
    def load_searches(cls):
        """Remembered searches survive a restart (a restart shouldn't cost a burst of Swiggy calls)."""
        saved = _load(SEARCH_FILE) or {}
        now = time.time()
        for key, (products, at) in saved.items():
            if now - at < cls.SEARCH_TTL and "|" in key:
                address, query = key.split("|", 1)
                cls.searches[(address, query)] = (products, at)

    @classmethod
    def _save_searches(cls):
        """Called with search_lock held. Product listings only: no tokens, no user."""
        now = time.time()
        fresh = {f"{a}|{q}": v for (a, q), v in cls.searches.items() if now - v[1] < cls.SEARCH_TTL}
        try:
            _save_private(SEARCH_FILE, fresh)
        except OSError as e:
            _log(f"Couldn't save the search cache: {e}")

    def _match(self, name, need, mode="value"):
        """Pick what to buy for one ingredient. The search may be cached; the choice is local."""
        ing = matcher.Ingredient(name)
        if not ing.food:                 # the cart is food only: not even searched
            return None, 0
        return best_match(self._search(ing.search), ing, need, mode)

    def instamart_cart(self, names, needs=None, mode="value", people=None, scale=None, address_id=None):
        """Search each name (paced by _Limiter, recent searches reused), pick the best-matching product and
        the pack and count that covers what the recipe needs, then set the cart in one update.
        `people`: for a food the recipe gives no amount for, how many people it is cooked for.
        `scale`: for that same food, the servings cooked over the dish's own servings (4 -> 11 is
        2.75). When the food can't be weighed (a spice, a food with no typical amount), the pack
        found for it is bought that many times, so the cart still grows with the people."""
        needs, people, scale = needs or {}, people or {}, scale or {}
        estimated = {n: estimate_need(n, needs.get(n), people.get(n)) for n in names}
        scales = {}
        for n in names:
            if scale.get(n):
                key = _same_food_key(n)
                scales[key] = scales.get(key, 0) + scale[n]
        names, needs = _merge_same_food(names, {n: v for n, v in estimated.items() if v})
        with self.state_lock:
            if address_id and address_id != self._saved_address_id():
                self._remember_address_id(address_id)
                self.address = None
                self.address_at = 0.0
            if not self.address or time.time() - self.address_at > self.ADDRESS_TTL or (address_id and self.address.get("id") != address_id):
                self.address = self._address(self.im, preferred_id=address_id)
                self.address_at = time.time()
            not_found, items, picked = [], [], {}
            skipped = names[MAX_ITEMS:]
            wanted = names[:MAX_ITEMS]
            results = list(self.search_pool.map(lambda n: self._match(n, needs.get(n), mode), wanted))
            for name, (pick, count) in zip(wanted, results):
                if not pick:
                    not_found.append(name)
                    continue
                times = scales.get(_same_food_key(name))
                if times and _base_amount(needs.get(name)) is None:
                    count = servings_count(times)
                items.append({"spinId": pick["spinId"], "skuId": pick["skuId"], "quantity": count})
                picked[pick["spinId"]] = (name, pick)
                self.queries[pick["spinId"]] = name
                if needs.get(name):
                    self.needs[pick["spinId"]] = needs[name]
                size = _pack_size(pick)
                if size:
                    unit = _pack_unit(pick)
                    self.packs[pick["spinId"]] = (size, unit)
                minutes = _minutes(pick.get("sla"))
                if minutes:
                    self.etas[pick["spinId"]] = minutes
            _log(f"  Asked for: {', '.join(wanted)}")
            if not items:
                return self._empty(not_found, skipped, "Nothing matched on Instamart.")
            # Two different words that still landed on the same product: one line, counts added.
            by_product = {}
            for item in items:
                if item["spinId"] in by_product:
                    by_product[item["spinId"]]["quantity"] += item["quantity"]
                else:
                    by_product[item["spinId"]] = item
            ours = set(by_product)
            # What the person put in their Swiggy cart themselves stays: update_cart replaces the
            # whole cart, so their lines go back in as they were. If the list wants the same
            # product, the larger count wins (never both added up: they may have bought it for this).
            for line in self._their_lines():
                mine = by_product.get(line["spinId"])
                if mine:
                    mine["quantity"] = max(mine["quantity"], line["quantity"])
                else:
                    by_product[line["spinId"]] = line
            def top_up(cart, sent):
                extra, notes = self._top_up(cart, sent, picked, needs, mode)
                ours.update(i["spinId"] for i in extra)          # lines we added are ours to rebuild
                return extra, notes
            result = self._apply(list(by_product.values()), not_found, skipped, top_up)
            self._remember_ours(ours)
            return result

    def _top_up(self, cart, sent, picked, needs, mode):
        """Swiggy had fewer of a pack than asked ("That's all we have in stock"): cover the rest
        from the next best match for the same food (another brand or pack size), from the search
        already made. Returns (extra cart items, {spinId: note} for lines still short)."""
        asked = {i["spinId"]: i["quantity"] for i in sent}
        in_cart = set(asked)
        extra, notes = [], {}
        for item in cart.get("items", []):
            spin = item.get("spinId")
            want = asked.get(spin)
            got = _cart_quantity(item, want)
            if spin not in picked or not want or got >= want:
                continue
            name, pick = picked[spin]
            stock = f"Only {got} in stock"
            ing = matcher.Ingredient(name)
            wanted, size = _base_amount(needs.get(name)), _pack_size(pick)
            rest = wanted - got * size if wanted and size else None
            others = [dict(p, variations=[v for v in p.get("variations") or [] if v.get("spinId") not in in_cart])
                      for p in self._search(ing.search)]
            alt, count = best_match(others, ing, f"{round(rest)} g" if rest else None, mode)
            if not alt or (rest is not None and rest <= 0):
                notes[spin] = stock
                continue
            if rest is None:
                count = want - got
            extra.append({"spinId": alt["spinId"], "skuId": alt["skuId"], "quantity": count})
            in_cart.add(alt["spinId"])
            self.queries[alt["spinId"]] = name
            if rest is not None:
                self.needs[spin] = f"{round(got * size)} g"           # this line covers what Swiggy has
                self.needs[alt["spinId"]] = f"about {round(rest)} g"   # the new one, the rest
            alt_size = _pack_size(alt)
            if alt_size:
                unit = _pack_unit(alt)
                self.packs[alt["spinId"]] = (alt_size, unit)
            notes[spin] = stock
            _log(f"  Topped up {name}: +{count} x {alt.get('displayName') or alt['spinId']}")
        return extra, notes

    def _their_lines(self):
        """Lines in the person's Swiggy cart that CraveCircle didn't put there (one get_cart call).
        With no record yet (the first cart since this was added), nothing counts as theirs, so a
        cart CraveCircle built earlier is not doubled. Unreadable cart: none, and say so."""
        record = _load(self.ours_path)
        if record is None:
            return []
        ours = set(record.get("ours") or [])
        try:
            cart = self.im.call("get_cart", {})
        except MCPError as e:
            _log(f"Couldn't read the Swiggy cart to keep the person's own items: {e}")
            return []
        lines = []
        for item in cart.get("items") or []:
            spin, sku = item.get("spinId"), item.get("skuId")
            if spin and sku and spin not in ours:
                lines.append({"spinId": spin, "skuId": sku, "quantity": max(1, int(item.get("quantity") or 1))})
        return lines

    def _remember_ours(self, spins):
        _save_private(self.ours_path, {"ours": sorted(spins)})

    def instamart_peek(self):
        """What Swiggy really holds right now (one get_cart call): the app compares it with the
        cart it is showing, so a cart that never reached Swiggy is rebuilt, not trusted."""
        cart = self.im.call("get_cart", {})
        spins = [i.get("spinId") for i in cart.get("items") or [] if i.get("spinId")]
        return {"spinIds": spins, "count": len(spins)}

    def instamart_update(self, items, address_id=None):
        """The +/- buttons: the whole cart with new quantities (0 removes a line)."""
        with self.state_lock:
            if address_id and (not self.address or self.address.get("id") != address_id):
                self._remember_address_id(address_id)
                self.address = self._address(self.im, preferred_id=address_id)
                self.address_at = time.time()
            if not self.address:
                raise MCPError("Build the cart from your grocery list first.")
            clean = [{"spinId": i["spinId"], "skuId": i["skuId"], "quantity": int(i["quantity"])}
                     for i in items if i.get("spinId") and i.get("skuId") and int(i.get("quantity", 0)) > 0]
            record = _load(self.ours_path)
            if record is not None:                 # a line taken out is no longer ours to rebuild
                left = {i["spinId"] for i in clean}
                self._remember_ours(s for s in record.get("ours") or [] if s in left)
            if not clean:
                self.im.call("clear_cart", {})
                return self._empty([], [], "Your cart is empty.")
            return self._apply(clean, [], [])

    def _empty(self, not_found, skipped, warning):
        return {"mode": "live", "addressId": (self.address or {}).get("id"),
                "address": (self.address or {}).get("addressLine", ""), "eta": None,
                "lines": [], "notFound": not_found, "skipped": skipped, "bill": [], "toPay": None,
                "warnings": [warning]}

    def _apply(self, items, not_found, skipped, top_up=None):
        cart = self.im.call("update_cart", {"items": items, "selectedAddressId": self.address["id"]})
        notes = {}
        if top_up:
            extra, notes = top_up(cart, items)
            if extra:
                held = {i.get("spinId"): _cart_quantity(i) for i in cart.get("items", [])}
                items = [dict(i, quantity=min(i["quantity"], held.get(i["spinId"], i["quantity"]))) for i in items] + extra
                cart = self.im.call("update_cart", {"items": items, "selectedAddressId": self.address["id"]})
        asked = {i["spinId"]: i["quantity"] for i in items}
        # Diagnostics for "sheet shows 10, Swiggy holds 5": what was sent against what Swiggy kept.
        if not_found:
            _log(f"  No Instamart match for: {', '.join(map(str, not_found))}")
        kept = {i.get("spinId") for i in cart.get("items", [])}
        dropped = [self.queries.get(s, s) for s in asked if s not in kept]
        _log(f"  Sent {len(asked)} line(s), Swiggy cart has {len(kept)}"
             f"{'; not in cart: ' + ', '.join(map(str, dropped)) if dropped else ''}"
             f"; out of stock {len(cart.get('removedOutOfStockItems') or [])},"
             f" unserviceable {len(cart.get('unserviceableItems') or [])},"
             f" reduced {len(cart.get('reducedQuantityItems') or [])}")
        lines = []
        unavailable = []
        for item in cart.get("items", []):
            spin = item.get("spinId")
            if _line_unavailable(item):
                # Swiggy keeps it in the cart but flags it (store closed, no stock): showing it at
                # a price of 0 would read as a free item.
                unavailable.append(item.get("itemName", ""))
                continue
            quantity = _cart_quantity(item, asked.get(spin))
            if spin in asked and quantity != asked[spin]:
                fields = ", ".join(sorted(k for k in item if "quant" in k.lower() or "count" in k.lower()))
                _log(f"  Asked Swiggy for {asked[spin]} x {item.get('itemName', spin)}, cart has {quantity}"
                     f" (max {item.get('maxQuantity')}: {item.get('maxQuantityMessage') or '-'};"
                     f" count fields: {fields or 'none'})")
            lines.append({
                "query": self.queries.get(spin, item.get("itemName", "")),
                "spinId": spin,
                "skuId": item.get("skuId"),
                "name": item.get("itemName", ""),
                "variant": item.get("itemVariant", ""),
                "need": self.needs.get(spin),
                # For "Need 300g · 2 x 200 g = 400 g": the pack in g/ml and the need in the same
                # unit (spoons and cups count 1 ml as about 1 g). Nil when either can't be read.
                "packAmount": (self.packs.get(spin) or (None,))[0],
                "packUnit": (self.packs.get(spin) or (None, None))[1],
                "needAmount": _base_amount(self.needs.get(spin)),
                "quantity": quantity,
                "maxQuantity": item.get("maxQuantity"),
                "stockNote": notes.get(spin),       # "Only 1 in stock", when Swiggy had fewer than asked
                "price": item.get("discountedFinalPrice", item.get("mrp", 0)),
                "mrp": item.get("mrp", 0),
                "imageUrl": item.get("imageUrl"),
            })
        not_found.extend(n for n in unavailable if n)
        for gone in (cart.get("removedOutOfStockItems") or []) + (cart.get("unserviceableItems") or []):
            name = self.queries.get(gone.get("spinId"), gone.get("itemName", ""))
            not_found.append(name)
            self._forget_search(name)    # the remembered listing is stale for this one: search afresh next time
        capped = [f"{c.get('itemName', 'An item')}: up to {c.get('cappedQuantity')}"
                  for c in cart.get("reducedQuantityItems") or []]
        warnings = [w for w in (cart.get("addressWarning"),
                                (cart.get("cartWarning") or {}).get("message")) if w] + capped
        etas = [self.etas[l["spinId"]] for l in lines if l["spinId"] in self.etas]
        bill = cart.get("billBreakdown") or {}
        return {
            "mode": "live",
            "addressId": self.address.get("id"),
            "address": self.address.get("addressLine", ""),
            "eta": f"{max(etas)} mins" if etas else None,
            "lines": lines,
            "notFound": list(dict.fromkeys(n for n in not_found if n)),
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


class DemoCart:
    """Sample cart with the same shape as the live one, so the screens work without Swiggy."""

    def __init__(self):
        self.lines = {}
        self.lock = threading.Lock()

    def build(self, names, needs=None):
        needs = needs or {}
        with self.lock:
            self.lines = {}
            for n in names[:MAX_ITEMS]:
                p = _demo_price(n)
                spin = "demo-" + hashlib.sha1(n.encode()).hexdigest()[:10]
                # No pack size in demo: the line shows what the recipe needs, not an invented pack.
                self.lines[spin] = {"query": n, "spinId": spin, "skuId": spin, "name": n.title(),
                                    "variant": None, "need": needs.get(n), "quantity": 1, "maxQuantity": 5,
                                    "price": p, "mrp": p + 10, "imageUrl": None}
            return self._view(skipped=names[MAX_ITEMS:])

    def update(self, items):
        with self.lock:
            wanted = {i.get("spinId"): int(i.get("quantity", 0)) for i in items}
            for spin in list(self.lines):
                q = wanted.get(spin, 0)
                if q <= 0:
                    del self.lines[spin]
                else:
                    self.lines[spin]["quantity"] = min(q, 5)
            return self._view(skipped=[])

    def _view(self, skipped):
        lines = list(self.lines.values())
        total = sum(l["price"] * l["quantity"] for l in lines)
        fee = 0 if total >= 199 or total == 0 else 30
        return {"mode": "demo", "address": "Sample address (demo)", "eta": "12 mins" if lines else None,
                "lines": lines, "notFound": [], "skipped": skipped,
                "bill": [{"label": "Item total", "value": f"₹{total}"},
                         {"label": "Delivery fee", "value": "FREE" if fee == 0 else f"₹{fee}"}] if lines else [],
                "toPay": f"₹{total + fee}" if lines else None,
                "warnings": ["Demo prices. Sign in to Swiggy on the bridge for a live cart."]}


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
        try:
            self.end_headers()
            self.wfile.write(body)
        except (BrokenPipeError, ConnectionResetError):
            pass                                   # the app stopped waiting (sheet closed); nothing to do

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

    def _authorized(self):
        """When a key is set (homelab), every app route needs it in X-Bridge-Key."""
        key = self.bridge.key
        return not key or hmac.compare_digest(self.headers.get("X-Bridge-Key", ""), key)

    def _user(self):
        """Who is asking: the hash of the app's device secret (X-Swiggy-User), or None."""
        return user_key_for(self.headers.get("X-Swiggy-User", ""))

    def _back_to_app(self, error=None):
        """End the sign-in sheet: the app's web sign-in session closes on this redirect."""
        target = APP_RETURN + (f"?error={urllib.parse.quote(error)}" if error else "")
        self.send_response(302)
        self.send_header("Location", target)
        self.send_header("Content-Length", "0")
        self.end_headers()

    def do_GET(self):
        b = self.bridge
        url = urllib.parse.urlparse(self.path)
        if url.path == "/health":
            # No key: says only whether Swiggy is answering, for the homelab Watchdog.
            return self._send(200, {"ok": True, "swiggy": SwiggyAccess.snapshot()})
        if url.path == "/status":
            if not self._authorized():
                return self._send(401, {"error": "Missing or wrong bridge key."})
            user = self._user()
            connected = bool(user) and SwiggyAuth(b.oauth, user).signed_in()
            status = {"mode": "demo" if b.demo_only else "live", "connected": connected}
            if connected:
                status["calls"] = CallLog.for_user(user).counts()   # Swiggy calls in the last 1/5/15/60 min
            return self._send(200, status)
        if url.path == "/addresses":
            if not self._authorized():
                return self._send(401, {"error": "Missing or wrong bridge key."})
            if b.demo_only:
                return self._send(200, {
                    "addresses": [{"id": "demo-home", "label": "Home", "addressLine": "Demo address (no live Swiggy)", "isDefault": True}],
                    "selectedId": "demo-home",
                })
            user = self._user()
            if not (user and SwiggyAuth(b.oauth, user).signed_in()):
                return self._send(401, {"error": "Connect your Swiggy account first.", "code": "swiggy_not_connected"})
            try:
                return self._send(200, b.swiggy_for(user).list_addresses())
            except NoAddress as e:
                return self._send(409, {"error": str(e), "code": "no_address"})
            except NotConnected:
                b.disconnect(user)
                return self._send(401, {"error": "Connect your Swiggy account again.", "code": "swiggy_not_connected"})
            except MCPError as e:
                _log(f"Swiggy error listing addresses: {e}")
                return self._send(502, {"error": str(e)})
        if url.path == "/callback":
            # Public on purpose (Swiggy's redirect can't carry our key). Only a `state` this bridge
            # handed out in the last 15 minutes is accepted, once.
            q = urllib.parse.parse_qs(url.query)
            if "error" in q:
                return self._back_to_app("cancelled")
            try:
                user = b.oauth.finish_login(q.get("code", [""])[0], q.get("state", [""])[0])
            except Exception as e:
                _log(f"Sign-in failed: {e}")
                return self._back_to_app("failed")
            with b.users_lock:
                b.users.pop(user, None)                  # fresh sessions with the new tokens
            _log(f"User {user[:8]} connected their Swiggy account.")
            return self._back_to_app()
        return self._send(404, {"error": "not found"})

    def do_POST(self):
        b = self.bridge
        path = urllib.parse.urlparse(self.path).path
        if not self._authorized():
            return self._send(401, {"error": "Missing or wrong bridge key."})
        body = self._body()
        user = self._user()
        if path == "/connect":
            if b.demo_only:
                return self._send(400, {"error": "The bridge is in demo mode."})
            if not user:
                return self._send(400, {"error": "Missing X-Swiggy-User."})
            try:
                return self._send(200, {"loginUrl": b.oauth.login_url(user)})
            except Exception as e:
                _log(f"Sign-in could not start: {e}")
                return self._send(502, {"error": "Couldn't start Swiggy sign-in. Try again."})
        if path == "/disconnect":
            if user:
                b.disconnect(user)
                _log(f"User {user[:8]} disconnected their Swiggy account.")
            return self._send(200, {"connected": False})
        live = not b.demo_only
        if live and not (user and SwiggyAuth(b.oauth, user).signed_in()):
            return self._send(401, {"error": "Connect your Swiggy account first.", "code": "swiggy_not_connected"})
        sw = b.swiggy_for(user) if live else None
        calls = CallLog.for_user(user) if live else None
        calls_before = calls.total if calls else 0
        try:
            if path == "/instamart/cart":
                # Items are names ("ginger") or {"name": "ginger", "need": "100g", "people": 4};
                # "people" is how many the dish is for, when the recipe gives no amount;
                # "scale" is those servings over the dish's own (4 -> 11 is 2.75).
                needs, people, scale = {}, {}, {}
                for entry in body.get("items", []):
                    name, need = (entry, None) if isinstance(entry, str) else \
                        ((entry.get("name"), entry.get("need")) if isinstance(entry, dict) else (None, None))
                    if isinstance(name, str) and name.strip() and name.strip() not in needs:
                        needs[name.strip()] = need.strip() if isinstance(need, str) and need.strip() else None
                        persons = entry.get("people") if isinstance(entry, dict) else None
                        if isinstance(persons, int) and not isinstance(persons, bool) and 0 < persons <= 100:
                            people[name.strip()] = persons
                        times = entry.get("scale") if isinstance(entry, dict) else None
                        if isinstance(times, (int, float)) and not isinstance(times, bool) and 0 < times <= 50:
                            scale[name.strip()] = float(times)
                names = list(needs)                             # de-duplicated, in order
                if not names:
                    return self._send(400, {"error": "No items."})
                _log(f"Instamart cart for {len(names)} item(s), {body.get('mode') or 'value'}, user {user[:8] if user else '-'} [{'live' if live else 'demo'}]")
                mode = body.get("mode") if body.get("mode") in ("quality", "balanced") else "value"   # "value" = lowest price
                address_id = body.get("addressId") if isinstance(body.get("addressId"), str) else None
                address_id = address_id.strip() or None if address_id else None
                if not live:
                    return self._send(200, b.demo.build(names, needs))
                try:
                    built = sw.instamart_cart(names, needs, mode, people, scale, address_id=address_id)
                except TryLater:
                    # Swiggy is limiting this account. For the same list, show the last real cart
                    # Swiggy answered with, plainly marked as a replay (the app treats it as a
                    # sample: no "Open Swiggy cart", never recorded as built).
                    replay = snapshot_load(user, names, mode)
                    if replay:
                        _log("  Swiggy is limiting this account: showing the saved real cart as a replay")
                        return self._send(200, replay)
                    raise
                snapshot_save(user, names, mode, built)
                return self._send(200, built)
            if path == "/instamart/peek":
                return self._send(200, sw.instamart_peek() if live else {"spinIds": [], "count": 0, "demo": True})
            if path == "/instamart/update":
                items = [i for i in body.get("items", []) if isinstance(i, dict)]
                _log(f"Instamart update, {len(items)} line(s) [{'live' if live else 'demo'}]")
                return self._send(200, sw.instamart_update(items, address_id=(body.get("addressId").strip() or None) if isinstance(body.get("addressId"), str) else None) if live else b.demo.update(items))
            if path == "/food/search":
                q = (body.get("query") or "").strip()
                if not q:
                    return self._send(400, {"error": "No query."})
                _log(f"Food search '{q}' [{'live' if live else 'demo'}]")
                return self._send(200, sw.food_search(q) if live else demo_food(q))
            if path == "/dineout/search":
                q = (body.get("query") or "").strip()
                if not q:
                    return self._send(400, {"error": "No query."})
                _log(f"Dineout search '{q}' [{'live' if live else 'demo'}]")
                return self._send(200, sw.dineout_search(q, b.lat, b.lng) if live else demo_dineout(q))
        except NotConnected:
            b.disconnect(user)                           # sign-in ran out and couldn't refresh
            return self._send(401, {"error": "Connect your Swiggy account again.", "code": "swiggy_not_connected"})
        except TryLater as e:
            _log(f"Asked the app to try again in {e.wait:.0f} s: {e}")
            return self._send(503, {"error": str(e), "retryAfter": e.wait})
        except NoAddress as e:
            return self._send(409, {"error": str(e), "code": "no_address"})
        except SwiggyRefused as e:
            _log(f"Swiggy refused the call (403 from its front door): {path}")
            return self._send(403, {"error": str(e), "code": "swiggy_refused"})
        except MCPError as e:
            _log(f"Swiggy error: {e}")
            return self._send(502, {"error": str(e)})
        except Exception as e:                                   # keep the bridge alive for the demo
            _log(f"Unexpected error: {type(e).__name__}: {e}")
            return self._send(500, {"error": "Something went wrong on the bridge."})
        finally:
            if calls and calls.total > calls_before:
                _log(f"  {path} used {calls.total - calls_before} Swiggy call(s). "
                     f"User {user[:8]} so far: {calls.summary()}")
        return self._send(404, {"error": "not found"})


def _line_unavailable(item):
    """A cart line Swiggy marks as not purchasable right now, or one priced at 0."""
    if item.get("isInStockAndAvailable") is False:
        return True
    price = item.get("discountedFinalPrice", item.get("mrp"))
    try:
        return price is not None and float(price) <= 0
    except (TypeError, ValueError):
        return False


def _snap_path(user):
    return os.path.join(SNAP_DIR, f"{user}.json")


def _snap_sig(names, mode):
    return hashlib.sha1((mode + "|" + "|".join(sorted(n.strip().lower() for n in names))).encode()).hexdigest()


def snapshot_save(user, names, mode, cart):
    """Keep the last real cart for this list, so a rate limit doesn't leave the sheet empty."""
    if not user or cart.get("mode") != "live" or not cart.get("lines"):
        return
    try:
        _save_private(_snap_path(user), {"sig": _snap_sig(names, mode), "at": int(time.time()), "cart": cart})
    except OSError:
        pass


def snapshot_load(user, names, mode):
    """That cart as a replay, or None when the saved one is for another list (or none exists)."""
    snap = _load(_snap_path(user)) if user else None
    if not snap or snap.get("sig") != _snap_sig(names, mode) or not isinstance(snap.get("cart"), dict):
        return None
    stamp = time.strftime("%d %b, %H:%M", time.localtime(snap.get("at", 0)))
    cart = dict(snap["cart"])
    cart["mode"] = "replay"
    cart["warnings"] = [f"Replay of your real cart from {stamp}. Swiggy is limiting requests right now, so nothing was sent to Swiggy."] + list(cart.get("warnings") or [])
    return cart


class Bridge:
    def __init__(self, demo_only, lat, lng, key):
        self.demo_only, self.lat, self.lng, self.key = demo_only, lat, lng, key
        self.oauth = SwiggyOAuth()
        self.users = {}              # user_key -> Swiggy (sessions, address, cart notes)
        self.users_lock = threading.Lock()
        self.demo = DemoCart()

    def swiggy_for(self, user_key):
        with self.users_lock:
            sw = self.users.get(user_key)
            if sw is None:
                sw = self.users[user_key] = Swiggy(SwiggyAuth(self.oauth, user_key))
            return sw

    def disconnect(self, user_key):
        SwiggyAuth(self.oauth, user_key).forget()
        with self.users_lock:
            self.users.pop(user_key, None)


def main():
    global PORT, REDIRECT_URI
    ap = argparse.ArgumentParser(description="CraveCircle <-> Swiggy MCP bridge (prototype)")
    ap.add_argument("--demo", action="store_true", help="sample data only, never call Swiggy")
    ap.add_argument("--lat", type=float, default=CAMPUS["lat"], help="Dineout search latitude")
    ap.add_argument("--lng", type=float, default=CAMPUS["lng"], help="Dineout search longitude")
    ap.add_argument("--host", default="127.0.0.1", help="bind address (0.0.0.0 inside the homelab container)")
    ap.add_argument("--port", type=int, default=PORT, help="port (sign-in redirect uses it too)")
    ap.add_argument("--signin-via-localhost", action="store_true",
                    help="send users back to http://localhost:<port>/callback after Swiggy sign-in. "
                         "Swiggy allows that for any client; the public callback needs Swiggy to "
                         "whitelist us first (Swiggy Builders Club). Works where localhost reaches "
                         "this bridge: on this machine, or a Simulator on a Mac with an SSH tunnel.")
    ap.add_argument("--public-url", default=None,
                    help="where users reach this bridge, e.g. https://import.cravecircle.cc/swiggy "
                         "(Swiggy sends them back to <public-url>/callback)")
    args = ap.parse_args()
    PORT = args.port
    base_url = f"http://localhost:{PORT}" if args.signin_via_localhost or not args.public_url else args.public_url
    REDIRECT_URI = base_url.rstrip("/") + "/callback"
    key = os.environ.get("BRIDGE_KEY", "").strip()
    Swiggy.load_searches()
    Handler.bridge = Bridge(args.demo, args.lat, args.lng, key)
    server = ThreadingHTTPServer((args.host, PORT), Handler)
    mode = "DEMO ONLY" if args.demo else f"live, each user signs in (returns to {REDIRECT_URI})"
    _log(f"CraveCircle Swiggy bridge on {args.host}:{PORT} - {mode}" + (" - key required" if key else ""))
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass


if __name__ == "__main__":
    sys.exit(main())
