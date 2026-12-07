"""SQLite store. The hub is the single source of truth that every device syncs from."""
from __future__ import annotations

import json
import sqlite3
import threading
import time
from typing import Any, Dict, Iterable, List, Optional, Tuple

from .config import DB_PATH, load_settings

_local = threading.local()

SCHEMA = """
CREATE TABLE IF NOT EXISTS games (
    id TEXT PRIMARY KEY,            -- '<site>:<site game id>'
    site TEXT NOT NULL,             -- 'chesscom' | 'lichess'
    url TEXT,
    pgn TEXT NOT NULL,
    white TEXT, black TEXT,
    white_elo INTEGER, black_elo INTEGER,
    result TEXT,                    -- '1-0' | '0-1' | '1/2-1/2'
    user_color TEXT,                -- 'white' | 'black' | NULL
    time_class TEXT,                -- bullet | blitz | rapid | classical | daily
    time_control TEXT,
    end_time INTEGER,               -- unix seconds
    eco TEXT, opening TEXT,
    site_acc_white REAL,            -- accuracy reported by the site, for calibration
    site_acc_black REAL,
    imported_at INTEGER
);
CREATE INDEX IF NOT EXISTS games_end_time ON games(end_time DESC);

CREATE TABLE IF NOT EXISTS analyses (
    game_id TEXT PRIMARY KEY REFERENCES games(id) ON DELETE CASCADE,
    version INTEGER NOT NULL,
    acc_white REAL, acc_black REAL,
    data TEXT NOT NULL,             -- JSON, see review.py
    created_at INTEGER
);

CREATE TABLE IF NOT EXISTS jobs (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    kind TEXT NOT NULL,             -- 'sync' | 'analyze'
    game_id TEXT,
    status TEXT NOT NULL,           -- queued | running | done | error
    progress REAL DEFAULT 0,
    message TEXT,
    created_at INTEGER, updated_at INTEGER
);

-- ---------- opening trainer ----------
CREATE TABLE IF NOT EXISTS repertoires (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    slug TEXT UNIQUE,               -- built-in courses only
    name TEXT NOT NULL,
    color TEXT NOT NULL,            -- side the user plays: 'white' | 'black'
    description TEXT,
    builtin INTEGER DEFAULT 0,
    enabled INTEGER DEFAULT 1,      -- included in "review all"
    content_hash TEXT,
    created_at INTEGER
);
CREATE TABLE IF NOT EXISTS rep_chapters (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    rep_id INTEGER NOT NULL REFERENCES repertoires(id) ON DELETE CASCADE,
    ord INTEGER NOT NULL,
    title TEXT NOT NULL,
    intro TEXT
);
CREATE TABLE IF NOT EXISTS rep_nodes (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    rep_id INTEGER NOT NULL REFERENCES repertoires(id) ON DELETE CASCADE,
    parent_id INTEGER NOT NULL,     -- 0 = first move of the game
    chapter_id INTEGER,
    ply INTEGER NOT NULL,           -- 1 = White's first move
    san TEXT NOT NULL,
    uci TEXT NOT NULL,
    epd TEXT NOT NULL,              -- position after the move (no move counters)
    comment TEXT,
    source TEXT DEFAULT 'user',     -- 'course' nodes are refreshed when the course file changes
    UNIQUE (rep_id, parent_id, uci)
);
CREATE INDEX IF NOT EXISTS rep_nodes_parent ON rep_nodes(rep_id, parent_id);
CREATE TABLE IF NOT EXISTS rep_cards (
    node_id INTEGER PRIMARY KEY REFERENCES rep_nodes(id) ON DELETE CASCADE,
    rep_id INTEGER NOT NULL,
    due INTEGER NOT NULL,
    stability REAL, difficulty REAL,
    reps INTEGER DEFAULT 0, lapses INTEGER DEFAULT 0,
    state INTEGER DEFAULT 0,
    last_review INTEGER
);
CREATE INDEX IF NOT EXISTS rep_cards_due ON rep_cards(rep_id, due);
CREATE TABLE IF NOT EXISTS rep_reviews (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    node_id INTEGER, rep_id INTEGER,
    ts INTEGER NOT NULL,
    rating INTEGER NOT NULL,
    mode TEXT                       -- 'learn' | 'review'
);
CREATE INDEX IF NOT EXISTS rep_reviews_ts ON rep_reviews(ts);

-- offline writes from a phone carry a client-made id; seeing one twice must change nothing
CREATE TABLE IF NOT EXISTS applied_events (
    id TEXT PRIMARY KEY,
    applied_at INTEGER
);

-- sacrifice journal / brilliant archive: the user's own words on a move. Kept apart from
-- analyses so a re-grade never wipes them; a starred or noted move stays in the journal even
-- if a later grading no longer calls it a sacrifice.
CREATE TABLE IF NOT EXISTS journal_notes (
    game_id TEXT NOT NULL REFERENCES games(id) ON DELETE CASCADE,
    ply INTEGER NOT NULL,           -- 1 = White's first move
    note TEXT NOT NULL DEFAULT '',
    starred INTEGER NOT NULL DEFAULT 0,
    created_at INTEGER, updated_at INTEGER,
    PRIMARY KEY (game_id, ply)
);

-- answers from the coding-agent coach, so each is paid for once
CREATE TABLE IF NOT EXISTS agent_cache (
    key TEXT PRIMARY KEY,
    data TEXT NOT NULL,
    created_at INTEGER
);
"""


def conn() -> sqlite3.Connection:
    c = getattr(_local, "conn", None)
    if c is None:
        DB_PATH.parent.mkdir(parents=True, exist_ok=True)
        c = sqlite3.connect(str(DB_PATH), check_same_thread=False)
        c.row_factory = sqlite3.Row
        c.execute("PRAGMA journal_mode=WAL")
        c.execute("PRAGMA foreign_keys=ON")
        c.executescript(SCHEMA)
        _local.conn = c
    return c


def now() -> int:
    return int(time.time())


# ---------- games ----------

def upsert_games(rows: Iterable[Dict[str, Any]]) -> int:
    c = conn()
    count = 0
    for r in rows:
        c.execute(
            """INSERT INTO games (id, site, url, pgn, white, black, white_elo, black_elo, result,
                   user_color, time_class, time_control, end_time, eco, opening,
                   site_acc_white, site_acc_black, imported_at)
               VALUES (:id, :site, :url, :pgn, :white, :black, :white_elo, :black_elo, :result,
                   :user_color, :time_class, :time_control, :end_time, :eco, :opening,
                   :site_acc_white, :site_acc_black, :imported_at)
               ON CONFLICT(id) DO UPDATE SET
                   site_acc_white = COALESCE(excluded.site_acc_white, games.site_acc_white),
                   site_acc_black = COALESCE(excluded.site_acc_black, games.site_acc_black)""",
            {**r, "imported_at": now()},
        )
        count += 1
    c.commit()
    return count


def latest_end_time(site: str) -> int:
    row = conn().execute("SELECT MAX(end_time) AS t FROM games WHERE site = ?", (site,)).fetchone()
    return int(row["t"] or 0)


def _filters(site: Optional[str], time_class: Optional[str],
             opening: Optional[str] = None) -> Tuple[str, List[Any]]:
    where, args = [], []
    if site:
        where.append("g.site = ?"); args.append(site)
    if time_class:
        where.append("g.time_class = ?"); args.append(time_class)
    if opening:
        # Opening family: "Sicilian Defense" matches itself and "Sicilian Defense: Najdorf ...".
        where.append("(g.opening = ? OR g.opening LIKE ? ESCAPE '\\')")
        args.append(opening)
        args.append(opening.replace("\\", "\\\\").replace("%", "\\%").replace("_", "\\_") + ":%")
    return ("WHERE " + " AND ".join(where)) if where else "", args


def opening_families() -> List[Dict[str, Any]]:
    """Opening families the user has games in, most played first."""
    rows = conn().execute(
        """SELECT CASE WHEN instr(opening, ':') > 0 THEN substr(opening, 1, instr(opening, ':') - 1)
                       ELSE opening END AS name, COUNT(*) AS games
           FROM games WHERE opening IS NOT NULL AND opening <> ''
           GROUP BY name ORDER BY games DESC, name"""
    ).fetchall()
    return [dict(r) for r in rows]


def list_games(limit: int = 50, offset: int = 0, site: Optional[str] = None,
               time_class: Optional[str] = None, opening: Optional[str] = None) -> List[Dict[str, Any]]:
    where, args = _filters(site, time_class, opening)
    rows = conn().execute(
        f"""SELECT g.id, g.site, g.url, g.white, g.black, g.white_elo, g.black_elo, g.result,
                  g.user_color, g.time_class, g.time_control, g.end_time, g.eco, g.opening,
                  g.site_acc_white, g.site_acc_black,
                  a.acc_white, a.acc_black, (a.game_id IS NOT NULL) AS analyzed
           FROM games g LEFT JOIN analyses a ON a.game_id = g.id
           {where}
           ORDER BY g.end_time DESC LIMIT ? OFFSET ?""",
        (*args, limit, offset),
    ).fetchall()
    return [dict(r) for r in rows]


def count_games(site: Optional[str] = None, time_class: Optional[str] = None,
                opening: Optional[str] = None) -> int:
    where, args = _filters(site, time_class, opening)
    return int(conn().execute(f"SELECT COUNT(*) FROM games g {where}", args).fetchone()[0])


def game_stats(site: Optional[str] = None, time_class: Optional[str] = None,
               opening: Optional[str] = None) -> Dict[str, Any]:
    """Record and accuracy from the user's side, for the summary strip."""
    where, args = _filters(site, time_class, opening)
    row = conn().execute(
        f"""SELECT
              SUM(CASE WHEN (g.result='1-0' AND g.user_color='white') OR (g.result='0-1' AND g.user_color='black') THEN 1 ELSE 0 END) AS wins,
              SUM(CASE WHEN (g.result='0-1' AND g.user_color='white') OR (g.result='1-0' AND g.user_color='black') THEN 1 ELSE 0 END) AS losses,
              SUM(CASE WHEN g.result='1/2-1/2' AND g.user_color IS NOT NULL THEN 1 ELSE 0 END) AS draws,
              COUNT(a.game_id) AS reviewed,
              AVG(CASE g.user_color WHEN 'white' THEN a.acc_white WHEN 'black' THEN a.acc_black END) AS avg_acc,
              AVG(CASE g.user_color WHEN 'white' THEN g.site_acc_white WHEN 'black' THEN g.site_acc_black END) AS avg_site_acc
           FROM games g LEFT JOIN analyses a ON a.game_id = g.id {where}""",
        args,
    ).fetchone()
    return {k: row[k] for k in row.keys()}


def get_game(game_id: str) -> Optional[Dict[str, Any]]:
    row = conn().execute("SELECT * FROM games WHERE id = ?", (game_id,)).fetchone()
    return dict(row) if row else None


def unanalyzed_game_ids(limit: int) -> List[str]:
    """Games with no review, or with a review too old to re-grade (version 1 had no raw evals)."""
    rows = conn().execute(
        """SELECT g.id FROM games g LEFT JOIN analyses a ON a.game_id = g.id
           WHERE a.game_id IS NULL OR a.version < 2 ORDER BY g.end_time DESC LIMIT ?""",
        (limit,),
    ).fetchall()
    return [r["id"] for r in rows]


# ---------- analyses ----------

def save_analysis(game_id: str, data: Dict[str, Any]) -> None:
    c = conn()
    c.execute(
        """INSERT OR REPLACE INTO analyses (game_id, version, acc_white, acc_black, data, created_at)
           VALUES (?, ?, ?, ?, ?, ?)""",
        (game_id, data["version"], data["accuracy"]["white"], data["accuracy"]["black"],
         json.dumps(data), now()),
    )
    c.commit()


def stale_analysis_ids(version: int) -> List[str]:
    """Reviews graded under older rules that can be re-graded from their stored evals."""
    rows = conn().execute(
        "SELECT game_id FROM analyses WHERE version != ? AND json_extract(data, '$.raw') IS NOT NULL",
        (version,),
    ).fetchall()
    return [r["game_id"] for r in rows]


def get_analysis(game_id: str) -> Optional[Dict[str, Any]]:
    row = conn().execute("SELECT data FROM analyses WHERE game_id = ?", (game_id,)).fetchone()
    return json.loads(row["data"]) if row else None


# ---------- jobs ----------

def create_job(kind: str, game_id: Optional[str] = None) -> int:
    c = conn()
    cur = c.execute(
        "INSERT INTO jobs (kind, game_id, status, created_at, updated_at) VALUES (?, ?, 'queued', ?, ?)",
        (kind, game_id, now(), now()),
    )
    c.commit()
    return int(cur.lastrowid)


def update_job(job_id: int, status: Optional[str] = None, progress: Optional[float] = None,
               message: Optional[str] = None) -> None:
    sets, args = ["updated_at = ?"], [now()]
    if status is not None:
        sets.append("status = ?"); args.append(status)
    if progress is not None:
        sets.append("progress = ?"); args.append(progress)
    if message is not None:
        sets.append("message = ?"); args.append(message)
    args.append(job_id)
    c = conn()
    c.execute(f"UPDATE jobs SET {', '.join(sets)} WHERE id = ?", args)
    c.commit()


def recent_jobs(limit: int = 30) -> List[Dict[str, Any]]:
    rows = conn().execute("SELECT * FROM jobs ORDER BY id DESC LIMIT ?", (limit,)).fetchall()
    return [dict(r) for r in rows]


def fail_stale_jobs() -> None:
    """Jobs left 'running' or 'queued' by a previous hub process can never finish."""
    c = conn()
    c.execute("UPDATE jobs SET status = 'error', message = 'hub restarted' "
              "WHERE status IN ('queued', 'running')")
    c.commit()


def usernames() -> Dict[str, str]:
    s = load_settings()
    return {"chesscom": s.get("chesscom_username", ""), "lichess": s.get("lichess_username", "")}
