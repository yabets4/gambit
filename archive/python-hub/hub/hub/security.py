"""Who may call the hub, and the paired-device tokens.

Rules (see server.auth):
- A call is *local* only when it comes from loopback, names a loopback host in `Host`, and did
  not pass through a proxy. A web page that rebinds its own domain to 127.0.0.1 still sends its
  own name in `Host`, so it is not local.
- Local calls that change something must send `X-Gambit-Client`. Browsers cannot add that header
  to a cross-site request without a CORS preflight, which the hub only allows for localhost
  origins, so other websites cannot trigger syncs, shutdowns or settings changes.
- Every other call needs a device token (`X-Hub-Token`). Each paired device gets its own token;
  only its SHA-256 is stored, and the PC can revoke it.
"""
from __future__ import annotations

import hashlib
import json
import secrets
import threading
import time
from typing import Any, Dict, List, Optional

from starlette.requests import Request

from . import config

LOCAL_HOSTS = {"127.0.0.1", "::1", "localhost"}
CLIENT_HEADER = "X-Gambit-Client"
SAFE_METHODS = {"GET", "HEAD", "OPTIONS"}
PROXY_HEADERS = ("x-forwarded-for", "forwarded", "x-real-ip")

# Settings a remote device may not change: the hub runs `stockfish_path` and fetches `ollama_url`.
LOCAL_ONLY_SETTINGS = {"stockfish_path", "ollama_url"}

DEVICES_PATH = config.DATA_DIR / "devices.json"
_lock = threading.Lock()


def _host_name(host_header: str) -> str:
    """'127.0.0.1:8765' -> '127.0.0.1', '[::1]:8765' -> '::1', 'Example.com' -> 'example.com'."""
    h = host_header.strip().lower()
    if h.startswith("["):
        return h[1:h.find("]")] if "]" in h else h
    return h.rsplit(":", 1)[0] if h.count(":") == 1 else h


def is_local(request: Request) -> bool:
    client = request.client.host if request.client else ""
    if client not in LOCAL_HOSTS:
        return False
    if any(request.headers.get(h) for h in PROXY_HEADERS):
        return False
    return _host_name(request.headers.get("host", "")) in LOCAL_HOSTS


def has_client_header(request: Request) -> bool:
    return request.method in SAFE_METHODS or bool(request.headers.get(CLIENT_HEADER))


# ---------------- device tokens ----------------

def _hash(token: str) -> str:
    return hashlib.sha256(token.encode("utf-8")).hexdigest()


def _load() -> List[Dict[str, Any]]:
    if DEVICES_PATH.exists():
        try:
            return json.loads(DEVICES_PATH.read_text(encoding="utf-8"))
        except (OSError, ValueError):
            return []
    return []


def _save(devices: List[Dict[str, Any]]) -> None:
    DEVICES_PATH.parent.mkdir(parents=True, exist_ok=True)
    DEVICES_PATH.write_text(json.dumps(devices, indent=2), encoding="utf-8")


def _migrate_legacy() -> None:
    """The old single token.txt becomes one device, so phones paired before keep working."""
    if not config.TOKEN_PATH.exists():
        return
    token = config.TOKEN_PATH.read_text(encoding="utf-8").strip()
    devices = _load()
    if token and not any(d["hash"] == _hash(token) for d in devices):
        devices.append({"id": secrets.token_hex(6), "name": "Paired before this update",
                        "hash": _hash(token), "created": int(time.time()), "last_seen": None})
        _save(devices)
    config.TOKEN_PATH.unlink()


def issue_token(name: str) -> str:
    token = secrets.token_urlsafe(24)
    with _lock:
        _migrate_legacy()
        devices = _load()
        devices.append({"id": secrets.token_hex(6), "name": (name or "Device").strip()[:60],
                        "hash": _hash(token), "created": int(time.time()), "last_seen": None})
        _save(devices)
    return token


def check_token(token: Optional[str]) -> bool:
    if not token:
        return False
    h = _hash(token)
    with _lock:
        _migrate_legacy()
        devices = _load()
        for d in devices:
            if secrets.compare_digest(d["hash"], h):
                now = int(time.time())
                if not d.get("last_seen") or now - d["last_seen"] > 60:   # don't write on every call
                    d["last_seen"] = now
                    _save(devices)
                return True
    return False


def list_devices() -> List[Dict[str, Any]]:
    with _lock:
        _migrate_legacy()
        return [{k: d.get(k) for k in ("id", "name", "created", "last_seen")} for d in _load()]


def revoke(device_id: str) -> bool:
    with _lock:
        devices = _load()
        kept = [d for d in devices if d["id"] != device_id]
        if len(kept) == len(devices):
            return False
        _save(kept)
        return True


# ---------------- pairing attempts ----------------

class PairLimiter:
    """Wrong codes are counted per client address, so one device guessing cannot lock out the
    real phone. A global cap still ends the code if many addresses guess."""

    PER_CLIENT = 5
    GLOBAL = 30

    def __init__(self) -> None:
        self.reset()

    def reset(self) -> None:
        self.by_client: Dict[str, int] = {}
        self.total = 0

    def blocked(self, client: str) -> bool:
        return self.by_client.get(client, 0) >= self.PER_CLIENT

    def fail(self, client: str) -> bool:
        """Record a wrong code. True when the code must be thrown away (global cap reached)."""
        self.by_client[client] = self.by_client.get(client, 0) + 1
        self.total += 1
        return self.total >= self.GLOBAL
