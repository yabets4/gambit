"""Puzzles built from the user's own mistakes in reviewed games, scheduled with FSRS.

A puzzle is the position before one of the user's blunders, mistakes or misses. The answer is
Stockfish's best move from the review; another move also counts when live Stockfish says it is
nearly as good (see `check_move`).
"""
from __future__ import annotations

import json
from typing import Any, Dict, Optional

from . import db, fsrs

CLASSES = ("blunder", "mistake", "miss")
ALT_CP = 40           # another move is accepted when it loses at most this much vs the best line

SCHEMA = """
CREATE TABLE IF NOT EXISTS puzzles (
    id TEXT PRIMARY KEY,            -- '<game_id>#<ply>'
    game_id TEXT NOT NULL,
    ply INTEGER NOT NULL,
    fen TEXT NOT NULL,              -- position before the user's move
    color TEXT NOT NULL,            -- side the user plays in this puzzle
    played_san TEXT,                -- what the user played in the game
    cls TEXT,                       -- blunder | mistake | miss
    ep_loss REAL,
    solution_uci TEXT NOT NULL,
    solution_san TEXT NOT NULL,
    line_json TEXT,                 -- Stockfish's best line, starting with the solution
    created_at INTEGER,
    due INTEGER DEFAULT 0,
    stability REAL DEFAULT 0, difficulty REAL DEFAULT 0,
    reps INTEGER DEFAULT 0, lapses INTEGER DEFAULT 0,
    state INTEGER DEFAULT 0,
    last_review INTEGER
);
CREATE INDEX IF NOT EXISTS puzzles_due ON puzzles(state, due);
CREATE TABLE IF NOT EXISTS puzzle_sources (
    game_id TEXT PRIMARY KEY,       -- analyses already turned into puzzles
    created_at INTEGER
);
CREATE TABLE IF NOT EXISTS puzzle_reviews (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    puzzle_id TEXT NOT NULL,
    ts INTEGER NOT NULL,
    rating INTEGER NOT NULL
);
"""

_ready = False


def _conn():
    global _ready
    c = db.conn()
    if not _ready:
        c.executescript(SCHEMA)
        # Real Chess checkpoint: before solving, the user lists the opponent's checks and captures.
        # NULL cp_total = the checkpoint was off for that answer.
        cols = {r["name"] for r in c.execute("PRAGMA table_info(puzzle_reviews)")}
        for col in ("cp_found", "cp_total", "cp_skipped"):
            if col not in cols:
                c.execute(f"ALTER TABLE puzzle_reviews ADD COLUMN {col} INTEGER")
        c.commit()
        _ready = True
    return c


def build() -> int:
    """Turn reviews not seen yet into puzzles. Cheap when nothing is new. Returns puzzles added."""
    c = _conn()
    rows = c.execute(
        """SELECT a.game_id, a.data, a.created_at, g.user_color FROM analyses a
           JOIN games g ON g.id = a.game_id
           LEFT JOIN puzzle_sources s ON s.game_id = a.game_id AND s.created_at = a.created_at
           WHERE s.game_id IS NULL""").fetchall()
    added = 0
    for r in rows:
        user = r["user_color"]
        data = json.loads(r["data"])
        for m in data.get("moves", []):
            if user is None or m.get("color") != user:
                continue
            if str(m.get("class", "")).lower() not in CLASSES:
                continue
            if not m.get("best_uci") or not m.get("best_san") or m.get("best_uci") == m.get("uci"):
                continue
            line = m.get("best_pv_san") or [m["best_san"]]
            cur = c.execute(
                """INSERT OR IGNORE INTO puzzles (id, game_id, ply, fen, color, played_san, cls, ep_loss,
                       solution_uci, solution_san, line_json, created_at)
                   VALUES (?,?,?,?,?,?,?,?,?,?,?,?)""",
                (f"{r['game_id']}#{m['ply']}", r["game_id"], m["ply"], m["fen_before"], user, m.get("san"),
                 str(m.get("class")).lower(), m.get("ep_loss"), m["best_uci"], m["best_san"],
                 json.dumps(line[:10]), db.now()))
            added += cur.rowcount
        c.execute("INSERT OR REPLACE INTO puzzle_sources (game_id, created_at) VALUES (?, ?)",
                  (r["game_id"], r["created_at"]))
    c.commit()
    return added


def stats() -> Dict[str, Any]:
    c = _conn()
    now = db.now()
    row = c.execute(
        """SELECT COUNT(*) AS total,
                  SUM(state = 0) AS fresh,
                  SUM(state != 0 AND due <= ?) AS due,
                  SUM(state = 2) AS learned
           FROM puzzles""", (now,)).fetchone()
    solved_today = c.execute(
        "SELECT COUNT(*) FROM puzzle_reviews WHERE ts >= ? AND rating >= 3", (now - now % 86400,)).fetchone()[0]
    return {"total": row["total"] or 0, "new": row["fresh"] or 0, "due": row["due"] or 0,
            "learned": row["learned"] or 0, "solved_today": solved_today}


def _item(row) -> Dict[str, Any]:
    g = db.get_game(row["game_id"]) or {}
    opponent = g.get("black") if row["color"] == "white" else g.get("white")
    return {
        "id": row["id"], "game_id": row["game_id"], "ply": row["ply"], "fen": row["fen"], "color": row["color"],
        "played_san": row["played_san"], "class": row["cls"], "ep_loss": row["ep_loss"],
        "solution_uci": row["solution_uci"], "solution_san": row["solution_san"],
        "line_san": json.loads(row["line_json"] or "[]"), "is_new": row["state"] == 0,
        "opponent": opponent, "end_time": g.get("end_time"), "opening": g.get("opening"),
    }


def next_puzzle(exclude: Optional[str] = None) -> Dict[str, Any]:
    """Due reviews first (oldest due first), then new puzzles (worst mistakes, newest games first)."""
    build()
    c = _conn()
    now = db.now()
    ex = exclude or ""
    row = c.execute("SELECT * FROM puzzles WHERE state != 0 AND due <= ? AND id != ? ORDER BY due LIMIT 1",
                    (now, ex)).fetchone()
    if row is None:
        row = c.execute(
            """SELECT p.* FROM puzzles p JOIN games g ON g.id = p.game_id
               WHERE p.state = 0 AND p.id != ?
               ORDER BY CASE p.cls WHEN 'blunder' THEN 0 WHEN 'miss' THEN 1 ELSE 2 END, g.end_time DESC
               LIMIT 1""", (ex,)).fetchone()
    return {"puzzle": _item(row) if row else None, "stats": stats()}


def submit(puzzle_id: str, rating: int, ts: Optional[int] = None, event_id: Optional[str] = None,
           checkpoint: Optional[Dict[str, Any]] = None) -> Dict[str, Any]:
    """Record one answer. A phone sends answers made offline later with their own time and an
    event id; a resend with the same id changes nothing."""
    c = _conn()
    row = c.execute("SELECT * FROM puzzles WHERE id = ?", (puzzle_id,)).fetchone()
    if row is None:
        raise KeyError(puzzle_id)
    real_now = db.now()
    if event_id:
        if c.execute("SELECT 1 FROM applied_events WHERE id = ?", (event_id,)).fetchone():
            return {"due": row["due"], "stats": stats(), "duplicate": True}
        c.execute("INSERT INTO applied_events (id, applied_at) VALUES (?, ?)", (event_id, real_now))
    # an offline answer is scheduled at the time it was made, never in the future or before the last one
    now = real_now if ts is None else max(min(int(ts), real_now), row["last_review"] or 0)
    card = fsrs.Card(due=row["due"], stability=row["stability"] or 0, difficulty=row["difficulty"] or 0,
                     reps=row["reps"], lapses=row["lapses"], state=row["state"], last_review=row["last_review"])
    new = fsrs.review(card, int(rating), now)
    c.execute("""UPDATE puzzles SET due=?, stability=?, difficulty=?, reps=?, lapses=?, state=?, last_review=?
                 WHERE id = ?""",
              (new.due, new.stability, new.difficulty, new.reps, new.lapses, new.state, new.last_review, puzzle_id))
    cp = checkpoint or {}
    c.execute("INSERT INTO puzzle_reviews (puzzle_id, ts, rating, cp_found, cp_total, cp_skipped) VALUES (?, ?, ?, ?, ?, ?)",
              (puzzle_id, now, int(rating),
               cp.get("found") if checkpoint else None,
               cp.get("total") if checkpoint else None,
               (1 if cp.get("skipped") else 0) if checkpoint else None))
    c.commit()
    return {"due": new.due, "stats": stats()}


def all_puzzles() -> Dict[str, Any]:
    """Every puzzle with its schedule and last answer: the phone keeps this copy for offline use,
    and the app lists finished puzzles from it."""
    build()
    c = _conn()
    last = {r["puzzle_id"]: (r["rating"], r["ts"]) for r in c.execute(
        "SELECT puzzle_id, rating, ts FROM puzzle_reviews WHERE id IN (SELECT MAX(id) FROM puzzle_reviews GROUP BY puzzle_id)")}
    games = {r["id"]: dict(r) for r in c.execute(
        "SELECT id, white, black, end_time, opening FROM games WHERE id IN (SELECT DISTINCT game_id FROM puzzles)")}
    out = []
    for row in c.execute("SELECT * FROM puzzles"):
        g = games.get(row["game_id"], {})
        item = {
            "id": row["id"], "game_id": row["game_id"], "ply": row["ply"], "fen": row["fen"], "color": row["color"],
            "played_san": row["played_san"], "class": row["cls"], "ep_loss": row["ep_loss"],
            "solution_uci": row["solution_uci"], "solution_san": row["solution_san"],
            "line_san": json.loads(row["line_json"] or "[]"), "is_new": row["state"] == 0,
            "opponent": g.get("black") if row["color"] == "white" else g.get("white"),
            "end_time": g.get("end_time"), "opening": g.get("opening"),
            "card": {"due": row["due"], "stability": row["stability"], "difficulty": row["difficulty"],
                     "reps": row["reps"], "lapses": row["lapses"], "state": row["state"],
                     "last_review": row["last_review"]},
        }
        if row["id"] in last:
            item["last_rating"], item["last_ts"] = last[row["id"]]
        out.append(item)
    return {"puzzles": out, "stats": stats()}


def check_move(puzzle_id: str, uci: str) -> Dict[str, Any]:
    """Is a move other than the stored answer still good enough? Asks live Stockfish."""
    from .engine import LIVE
    c = _conn()
    row = c.execute("SELECT fen, color, solution_uci FROM puzzles WHERE id = ?", (puzzle_id,)).fetchone()
    if row is None:
        raise KeyError(puzzle_id)
    if uci == row["solution_uci"]:
        return {"ok": True, "best": True}
    res = LIVE.analyse(row["fen"], 5)
    lines = res.get("lines") or []
    sign = 1 if row["color"] == "white" else -1

    def score(line) -> int:
        mate = line.get("white_mate")
        if mate is not None:
            return sign * (100000 - abs(mate)) * (1 if mate > 0 else -1)
        return sign * int(line.get("white_cp") or 0)

    if not lines:
        return {"ok": False, "best": False}
    best = max(score(l) for l in lines)
    mine = next((l for l in lines if l.get("uci") == uci), None)
    ok = mine is not None and best - score(mine) <= ALT_CP
    return {"ok": ok, "best": False, "san": mine.get("san") if mine else None}


def checkpoint_stats() -> Dict[str, Any]:
    """Does scanning the opponent's checks and captures first help? First-try solve rate per group."""
    c = _conn()

    def group(where: str) -> Dict[str, Any]:
        row = c.execute(f"SELECT COUNT(*) AS n, SUM(rating >= 3) AS ok FROM puzzle_reviews WHERE {where}").fetchone()
        n = row["n"] or 0
        return {"answers": n, "first_try": round(100 * (row["ok"] or 0) / n, 1) if n else None}

    scan = c.execute("""SELECT SUM(cp_found) AS f, SUM(cp_total) AS t FROM puzzle_reviews
                        WHERE cp_total IS NOT NULL AND cp_skipped = 0""").fetchone()
    return {
        "off": group("cp_total IS NULL"),
        "skipped": group("cp_total IS NOT NULL AND cp_skipped = 1"),
        "full": group("cp_total IS NOT NULL AND cp_skipped = 0 AND cp_found >= cp_total"),
        "partial": group("cp_total IS NOT NULL AND cp_skipped = 0 AND cp_found < cp_total"),
        "found_pct": round(100 * scan["f"] / scan["t"], 1) if scan["t"] else None,
    }
