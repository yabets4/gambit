"""Opening explorer: what strong players play in a position (Lichess explorer API).

masters  explorer.lichess.ovh/masters   open, OTB games of 2200+ players.
lichess  explorer.lichess.ovh/lichess   online games; needs a free Lichess token (settings.lichess_token).

Results are cached in agent_cache for a week so browsing the move tree stays fast and polite.
"""
from __future__ import annotations

import json
import time
from typing import Any, Dict

import chess
import requests

from . import db
from .config import USER_AGENT, load_settings

URL = "https://explorer.lichess.ovh/"
TTL = 7 * 24 * 3600


class ExplorerError(RuntimeError):
    pass


def lookup(fen: str, source: str = "masters") -> Dict[str, Any]:
    if source not in ("masters", "lichess"):
        raise ExplorerError("source must be masters or lichess")
    try:
        board = chess.Board(fen)
    except ValueError as e:
        raise ExplorerError(f"bad FEN: {e}")
    epd = board.epd()                       # move counters do not change the stats
    key = f"explorer:{source}:{epd}"
    row = db.conn().execute("SELECT data, created_at FROM agent_cache WHERE key = ?", (key,)).fetchone()
    if row and time.time() - (row["created_at"] or 0) < TTL:
        return json.loads(row["data"])

    headers = {"User-Agent": USER_AGENT}
    params: Dict[str, Any] = {"fen": board.fen(), "moves": 12, "topGames": 0}
    if source == "lichess":
        token = load_settings().get("lichess_token")
        if not token:
            raise ExplorerError("add a Lichess token in Settings to use the Lichess database")
        headers["Authorization"] = f"Bearer {token}"
        params.update(speeds="blitz,rapid,classical", ratings="1600,1800,2000,2200", recentGames=0)
    try:
        r = requests.get(URL + source, params=params, headers=headers, timeout=15)
    except requests.RequestException as e:
        raise ExplorerError(f"explorer unreachable: {e}")
    if r.status_code == 401:
        raise ExplorerError("Lichess refused the token: check it in Settings")
    if r.status_code == 429:
        raise ExplorerError("Lichess rate limit: wait a minute")
    if not r.ok:
        raise ExplorerError(f"explorer error {r.status_code}")
    d = r.json()
    out = {
        "source": source,
        "white": d.get("white", 0), "draws": d.get("draws", 0), "black": d.get("black", 0),
        "opening": (d.get("opening") or {}).get("name"),
        "moves": [
            {"san": m["san"], "uci": m["uci"], "white": m["white"], "draws": m["draws"], "black": m["black"],
             "rating": m.get("averageRating")}
            for m in d.get("moves", []) if m["white"] + m["draws"] + m["black"] > 0
        ],
    }
    c = db.conn()
    c.execute("INSERT OR REPLACE INTO agent_cache (key, data, created_at) VALUES (?, ?, ?)",
              (key, json.dumps(out), int(time.time())))
    c.commit()
    return out
