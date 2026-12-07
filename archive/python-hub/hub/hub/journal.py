"""Sacrifice journal and brilliant-move archive.

Entries are derived from stored reviews, so nothing has to be kept in sync: a move is in the
journal when it is one of the user's own moves and either

- graded Brilliant, or
- a piece sacrifice (net 2+ points offered) that was sound (Good or better), was forcing (a
  check or a capture, the shape of Bxh7+ or Nxf7), or left a playable game (>= 30% expected
  score). A piece simply left hanging with nothing for it is a blunder, not a sacrifice, or
- a pawn sacrifice (gambit) graded Good or better.

Book and forced moves are left out: a gambit from your own repertoire would otherwise fill the
journal with the same move every game. The user's note and star live in `journal_notes`; a
starred or noted move stays in the journal even if a re-grade no longer qualifies it.
"""
from __future__ import annotations

import json
from typing import Any, Dict, Iterable, List, Optional, Tuple

import chess

from . import db, review

SOUND = {"brilliant", "great", "best", "excellent", "good"}
FILTERS = ("all", "brilliant", "sacrifice", "starred")


def _sacrifice(m: Dict[str, Any]) -> int:
    """Stored sacrifice size, computed for reviews made before it was stored."""
    if "sacrifice" in m:
        return int(m["sacrifice"] or 0)
    try:
        board = chess.Board(m["fen_before"])
        return review.sacrifice_size(board, chess.Move.from_uci(m["uci"]), include_pawns=True)
    except (KeyError, ValueError):
        return 0


def _forcing(m: Dict[str, Any]) -> bool:
    san = m.get("san", "")
    return "x" in san or "+" in san or "#" in san


def kind_of(m: Dict[str, Any]) -> Optional[str]:
    """'brilliant', 'sacrifice' or None for one reviewed move (any colour)."""
    cls = m.get("class")
    if cls in ("book", "forced"):
        return None
    if cls == "brilliant":
        return "brilliant"
    size = _sacrifice(m)
    if size >= 2 and (cls in SOUND or _forcing(m) or float(m.get("ep_played", 0)) >= 0.30):
        return "sacrifice"
    if size == 1 and cls in SOUND:
        return "sacrifice"
    return None


def _current_analysis(game: Dict[str, Any], data: Dict[str, Any]) -> Dict[str, Any]:
    """Re-grade a review stored under older rules, as opening it in the app would."""
    if data.get("version") != review.REVIEW_VERSION and data.get("raw"):
        from .engine import reclassify
        data = reclassify(game["pgn"], data)
        db.save_analysis(game["id"], data)
    return data


def _notes() -> Dict[Tuple[str, int], Dict[str, Any]]:
    rows = db.conn().execute("SELECT game_id, ply, note, starred, updated_at FROM journal_notes").fetchall()
    return {(r["game_id"], r["ply"]): dict(r) for r in rows}


def _rows() -> Iterable[Tuple[Dict[str, Any], Dict[str, Any]]]:
    rows = db.conn().execute(
        """SELECT g.*, a.data FROM games g JOIN analyses a ON a.game_id = g.id
           WHERE g.user_color IS NOT NULL ORDER BY g.end_time DESC"""
    ).fetchall()
    for r in rows:
        game = {k: r[k] for k in r.keys() if k != "data"}
        yield game, json.loads(r["data"])


def _entry(game: Dict[str, Any], m: Dict[str, Any], kind: Optional[str],
           note: Optional[Dict[str, Any]]) -> Dict[str, Any]:
    ply = int(m["ply"])
    return {
        "game_id": game["id"],
        "ply": ply,
        "move_number": (ply + 1) // 2,
        "color": m["color"],
        "kind": kind or "saved",          # 'saved' = starred/noted, no longer qualifies
        "san": m["san"], "uci": m["uci"], "fen_before": m["fen_before"],
        "class": m["class"],
        "sacrifice": _sacrifice(m),
        "sound": m["class"] in SOUND,
        "ep_before": m.get("ep_best"), "ep_played": m.get("ep_played"), "ep_loss": m.get("ep_loss"),
        "best_san": m.get("best_san"), "best_pv_san": m.get("best_pv_san") or [],
        "reply_pv_san": m.get("reply_pv_san") or [],
        "note": (note or {}).get("note", ""),
        "starred": bool((note or {}).get("starred", 0)),
        "game": {k: game.get(k) for k in ("white", "black", "white_elo", "black_elo", "result",
                                          "user_color", "end_time", "opening", "eco", "url",
                                          "site", "time_class")},
    }


def entries(filter: str = "all") -> Dict[str, Any]:
    """Journal entries, newest game first, and the count behind each filter."""
    if filter not in FILTERS:
        raise ValueError(f"filter must be one of {', '.join(FILTERS)}")
    notes = _notes()
    out: List[Dict[str, Any]] = []
    for game, data in _rows():
        data = _current_analysis(game, data)
        for m in data.get("moves", []):
            if m.get("color") != game["user_color"]:
                continue
            note = notes.get((game["id"], int(m["ply"])))
            kind = kind_of(m)
            kept = note is not None and (note["starred"] or note["note"].strip())
            if kind is None and not kept:
                continue
            out.append(_entry(game, m, kind, note))
    counts = {
        "all": len(out),
        "brilliant": sum(e["kind"] == "brilliant" for e in out),
        "sacrifice": sum(e["kind"] == "sacrifice" for e in out),
        "starred": sum(e["starred"] for e in out),
        "noted": sum(bool(e["note"].strip()) for e in out),
    }
    if filter != "all":
        out = [e for e in out if (e["starred"] if filter == "starred" else e["kind"] == filter)]
    return {"entries": out, "counts": counts}


def save_note(game_id: str, ply: int, note: Optional[str] = None,
              starred: Optional[bool] = None) -> Dict[str, Any]:
    """Set the note and/or star on one move. Raises KeyError if the game or move does not exist."""
    game = db.get_game(game_id)
    data = db.get_analysis(game_id)
    if game is None or data is None or not 1 <= ply <= len(data.get("moves", [])):
        raise KeyError((game_id, ply))
    c = db.conn()
    now = db.now()
    c.execute(
        """INSERT INTO journal_notes (game_id, ply, note, starred, created_at, updated_at)
           VALUES (?, ?, ?, ?, ?, ?)
           ON CONFLICT (game_id, ply) DO UPDATE SET
             note = COALESCE(?, note), starred = COALESCE(?, starred), updated_at = ?""",
        (game_id, ply, note or "", int(bool(starred)), now, now,
         note, None if starred is None else int(starred), now),
    )
    c.commit()
    row = c.execute("SELECT note, starred FROM journal_notes WHERE game_id = ? AND ply = ?",
                    (game_id, ply)).fetchone()
    return {"game_id": game_id, "ply": ply, "note": row["note"], "starred": bool(row["starred"])}
