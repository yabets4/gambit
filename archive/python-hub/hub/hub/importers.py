"""Import the user's own games from chess.com and Lichess (public APIs, no login)."""
from __future__ import annotations

import json
import time
from typing import Any, Callable, Dict, Iterator, List, Optional

import requests

from .config import USER_AGENT

HEADERS = {"User-Agent": USER_AGENT}
Progress = Callable[[str], None]


def _result_from_chesscom(white_result: str, black_result: str) -> str:
    if white_result == "win":
        return "1-0"
    if black_result == "win":
        return "0-1"
    return "1/2-1/2"


def _pgn_header(pgn: str, name: str) -> Optional[str]:
    tag = f'[{name} "'
    start = pgn.find(tag)
    if start < 0:
        return None
    start += len(tag)
    end = pgn.find('"]', start)
    return pgn[start:end] if end > start else None


def _get(url: str, **kwargs: Any) -> requests.Response:
    """GET with one polite retry on HTTP 429, as both sites ask."""
    for attempt in range(2):
        r = requests.get(url, headers={**HEADERS, **kwargs.pop("headers", {})}, timeout=60, **kwargs)
        if r.status_code == 429 and attempt == 0:
            time.sleep(61)
            continue
        r.raise_for_status()
        return r
    raise RuntimeError("unreachable")


# ---------------- chess.com ----------------

def chesscom_games(username: str, since: int, progress: Progress) -> Iterator[Dict[str, Any]]:
    """Yield games that ended after `since` (unix s). Archives are fetched one at a time."""
    user = username.lower()
    archives: List[str] = _get(f"https://api.chess.com/pub/player/{user}/games/archives").json()["archives"]
    # Archive URLs end in /YYYY/MM. Skip whole months that ended before `since`.
    for i, url in enumerate(archives):
        y, m = (int(p) for p in url.rstrip("/").split("/")[-2:])
        month_end = time.mktime((y + (m == 12), (m % 12) + 1, 1, 0, 0, 0, 0, 0, -1))
        if month_end < since:
            continue
        progress(f"chess.com archive {y}-{m:02d} ({i + 1}/{len(archives)})")
        for g in _get(url).json().get("games", []):
            if g.get("rules") != "chess" or not g.get("pgn"):
                continue
            if int(g.get("end_time", 0)) <= since:
                continue
            w, b = g["white"], g["black"]
            acc = g.get("accuracies") or {}
            pgn = g["pgn"]
            user_color = "white" if w["username"].lower() == user else (
                "black" if b["username"].lower() == user else None)
            eco_url = _pgn_header(pgn, "ECOUrl") or ""
            yield {
                "id": "chesscom:" + g["url"].rstrip("/").split("/")[-1],
                "site": "chesscom",
                "url": g["url"],
                "pgn": pgn,
                "white": w["username"], "black": b["username"],
                "white_elo": w.get("rating"), "black_elo": b.get("rating"),
                "result": _result_from_chesscom(w.get("result", ""), b.get("result", "")),
                "user_color": user_color,
                "time_class": g.get("time_class"),
                "time_control": g.get("time_control"),
                "end_time": int(g.get("end_time", 0)),
                "eco": _pgn_header(pgn, "ECO"),
                "opening": eco_url.rsplit("/", 1)[-1].replace("-", " ") if eco_url else None,
                "site_acc_white": acc.get("white"),
                "site_acc_black": acc.get("black"),
            }


# ---------------- Lichess ----------------

def lichess_games(username: str, since: int, progress: Progress) -> Iterator[Dict[str, Any]]:
    params = {
        "pgnInJson": "true", "clocks": "true", "opening": "true", "accuracy": "true",
        "evals": "false", "perfType": "ultraBullet,bullet,blitz,rapid,classical,correspondence",
    }
    if since:
        params["since"] = str(since * 1000 + 1)
    progress("Lichess export")
    with requests.get(f"https://lichess.org/api/games/user/{username}", params=params,
                      headers={**HEADERS, "Accept": "application/x-ndjson"},
                      stream=True, timeout=120) as r:
        if r.status_code == 429:
            raise RuntimeError("Lichess rate limit hit; try again in a minute")
        r.raise_for_status()
        n = 0
        for line in r.iter_lines():
            if not line:
                continue
            g = json.loads(line)
            if g.get("variant") != "standard" or not g.get("pgn"):
                continue
            players = g.get("players", {})
            w, b = players.get("white", {}), players.get("black", {})
            wname = (w.get("user") or {}).get("name", "AI" if w.get("aiLevel") else "?")
            bname = (b.get("user") or {}).get("name", "AI" if b.get("aiLevel") else "?")
            winner = g.get("winner")
            result = "1-0" if winner == "white" else "0-1" if winner == "black" else "1/2-1/2"
            clock = g.get("clock")
            n += 1
            if n % 50 == 0:
                progress(f"Lichess export: {n} games")
            yield {
                "id": "lichess:" + g["id"],
                "site": "lichess",
                "url": f"https://lichess.org/{g['id']}",
                "pgn": g["pgn"],
                "white": wname, "black": bname,
                "white_elo": w.get("rating"), "black_elo": b.get("rating"),
                "result": result,
                "user_color": "white" if wname.lower() == username.lower() else (
                    "black" if bname.lower() == username.lower() else None),
                "time_class": g.get("speed"),
                "time_control": f"{clock['initial']}+{clock['increment']}" if clock else None,
                "end_time": int(g.get("lastMoveAt", g.get("createdAt", 0)) // 1000),
                "eco": (g.get("opening") or {}).get("eco"),
                "opening": (g.get("opening") or {}).get("name"),
                "site_acc_white": (w.get("analysis") or {}).get("accuracy"),
                "site_acc_black": (b.get("analysis") or {}).get("accuracy"),
            }
