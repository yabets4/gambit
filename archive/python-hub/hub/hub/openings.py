"""Opening trainer: repertoire trees, lessons, spaced-repetition drills, coverage vs own games.

Model (chessreps style):
  * A repertoire is a move tree for one side. Every root-to-leaf path is a *line*.
  * Lines are grouped into chapters (one per PGN game) that form the lesson path.
  * Each of the user's moves is a *card* scheduled with FSRS once its line is learned.
  * A drill replays a whole line from move 1; opponent moves are played automatically and
    the user must find each of their moves. Due cards decide which line comes next.
"""
from __future__ import annotations

import hashlib
import io
import json
import re
from collections import defaultdict
from pathlib import Path
from typing import Any, Dict, Iterable, List, Optional, Tuple

import chess
import chess.pgn

from . import db, fsrs

COURSES_DIR = Path(__file__).resolve().parent / "courses"
TITLE_RE = re.compile(r"^\s*\[\[(.+?)\]\]\s*")
MY_LINES = "My lines"


def _now() -> int:
    return db.now()


def epd(board: chess.Board) -> str:
    return board.epd()


def user_moves_on(ply: int, color: str) -> bool:
    """True if the move at this ply (1 = White's first) is played by `color`."""
    return (ply % 2 == 1) == (color == "white")


# ---------------- repertoires ----------------

def create_repertoire(name: str, color: str, description: str = "", slug: Optional[str] = None,
                      builtin: bool = False) -> int:
    if color not in ("white", "black"):
        raise ValueError("color must be white or black")
    c = db.conn()
    cur = c.execute(
        "INSERT INTO repertoires (slug, name, color, description, builtin, created_at) VALUES (?,?,?,?,?,?)",
        (slug, name.strip() or "Repertoire", color, description, int(builtin), _now()))
    c.commit()
    return int(cur.lastrowid)


def get_repertoire(rep_id: int) -> Optional[Dict[str, Any]]:
    row = db.conn().execute("SELECT * FROM repertoires WHERE id = ?", (rep_id,)).fetchone()
    return dict(row) if row else None


def update_repertoire(rep_id: int, name: Optional[str] = None, description: Optional[str] = None,
                      enabled: Optional[bool] = None) -> None:
    c = db.conn()
    if name is not None:
        c.execute("UPDATE repertoires SET name = ? WHERE id = ?", (name.strip() or "Repertoire", rep_id))
    if description is not None:
        c.execute("UPDATE repertoires SET description = ? WHERE id = ?", (description, rep_id))
    if enabled is not None:
        c.execute("UPDATE repertoires SET enabled = ? WHERE id = ?", (int(enabled), rep_id))
    c.commit()


def delete_repertoire(rep_id: int) -> None:
    c = db.conn()
    c.execute("DELETE FROM rep_reviews WHERE rep_id = ?", (rep_id,))
    c.execute("DELETE FROM repertoires WHERE id = ?", (rep_id,))
    c.commit()


def _chapter(rep_id: int, title: str, intro: Optional[str] = None) -> int:
    c = db.conn()
    row = c.execute("SELECT id, intro FROM rep_chapters WHERE rep_id = ? AND title = ?", (rep_id, title)).fetchone()
    if row:
        if intro and intro != row["intro"]:
            c.execute("UPDATE rep_chapters SET intro = ? WHERE id = ?", (intro, row["id"]))
        return int(row["id"])
    ord_ = c.execute("SELECT COALESCE(MAX(ord), -1) + 1 FROM rep_chapters WHERE rep_id = ?", (rep_id,)).fetchone()[0]
    cur = c.execute("INSERT INTO rep_chapters (rep_id, ord, title, intro) VALUES (?,?,?,?)",
                    (rep_id, ord_, title, intro))
    return int(cur.lastrowid)


def _add_node(rep_id: int, parent_id: int, board: chess.Board, move: chess.Move, chapter_id: int,
              comment: Optional[str], source: str) -> int:
    """Insert (or find) the node for `move` played in `board`. `board` is not modified."""
    c = db.conn()
    uci = move.uci()
    row = c.execute("SELECT id, comment FROM rep_nodes WHERE rep_id = ? AND parent_id = ? AND uci = ?",
                    (rep_id, parent_id, uci)).fetchone()
    comment = (comment or "").strip() or None
    if row:
        if comment and (source == "course" or not row["comment"]) and comment != row["comment"]:
            c.execute("UPDATE rep_nodes SET comment = ? WHERE id = ?", (comment, row["id"]))
        return int(row["id"])
    san = board.san(move)
    after = board.copy(stack=False)
    after.push(move)
    cur = c.execute(
        """INSERT INTO rep_nodes (rep_id, parent_id, chapter_id, ply, san, uci, epd, comment, source)
           VALUES (?,?,?,?,?,?,?,?,?)""",
        (rep_id, parent_id, chapter_id, board.ply() + 1, san, uci, epd(after), comment, source))
    return int(cur.lastrowid)


def import_pgn(rep_id: int, pgn_text: str, source: str = "user",
               default_chapter: str = "Imported") -> Dict[str, Any]:
    """Merge every game (with all variations) of a PGN into the repertoire tree."""
    touched: set = set()
    games = 0
    stream = io.StringIO(pgn_text)
    while True:
        game = chess.pgn.read_game(stream)
        if game is None:
            break
        if game.errors:
            raise ValueError(f"PGN error in game {games + 1}: {game.errors[0]}")
        if game.board().fen() != chess.STARTING_FEN:
            raise ValueError("only lines from the normal starting position are supported")
        games += 1
        title = next((game.headers.get(h) for h in ("Chapter", "Event")
                      if game.headers.get(h) and game.headers.get(h) != "?"), default_chapter)
        chapter_id = _chapter(rep_id, title, (game.comment or "").strip() or None)

        def walk(node: chess.pgn.GameNode, parent_id: int) -> None:
            board = node.board()
            for child in node.variations:
                nid = _add_node(rep_id, parent_id, board, child.move, chapter_id, child.comment, source)
                touched.add(nid)
                walk(child, nid)

        walk(game, 0)
    if games == 0:
        raise ValueError("no games found in the PGN")
    db.conn().commit()
    return {"games": games, "nodes": len(touched), "touched": touched}


def add_line(rep_id: int, sans: List[str], comment: Optional[str] = None) -> Dict[str, Any]:
    """Add a line given as SAN moves from the start (used by the board editor)."""
    board = chess.Board()
    parent = 0
    c = db.conn()
    chapter_id = None
    added = 0
    for i, san in enumerate(sans):
        try:
            move = board.parse_san(san)
        except ValueError:
            raise ValueError(f"illegal move {san} at ply {i + 1}")
        row = c.execute("SELECT id, chapter_id FROM rep_nodes WHERE rep_id = ? AND parent_id = ? AND uci = ?",
                        (rep_id, parent, move.uci())).fetchone()
        if row:
            parent, chapter_id = int(row["id"]), row["chapter_id"]
        else:
            if chapter_id is None:
                chapter_id = _chapter(rep_id, MY_LINES)
            parent = _add_node(rep_id, parent, board, move, chapter_id,
                               comment if i == len(sans) - 1 else None, "user")
            added += 1
        board.push(move)
    c.commit()
    return {"node_id": parent, "added": added}


def delete_node(rep_id: int, node_id: int) -> int:
    """Delete a node and everything below it. Returns the number of nodes removed."""
    nodes = _nodes(rep_id)
    kids = _children(nodes)
    doomed, stack = [], [node_id]
    while stack:
        n = stack.pop()
        doomed.append(n)
        stack.extend(x["id"] for x in kids.get(n, []))
    c = db.conn()
    c.executemany("DELETE FROM rep_nodes WHERE id = ? AND rep_id = ?", [(n, rep_id) for n in doomed])
    c.execute("DELETE FROM rep_chapters WHERE rep_id = ? AND id NOT IN "
              "(SELECT DISTINCT chapter_id FROM rep_nodes WHERE rep_id = ? AND chapter_id IS NOT NULL)",
              (rep_id, rep_id))
    c.commit()
    return len(doomed)


def set_comment(rep_id: int, node_id: int, comment: str) -> None:
    c = db.conn()
    c.execute("UPDATE rep_nodes SET comment = ? WHERE id = ? AND rep_id = ?",
              (comment.strip() or None, node_id, rep_id))
    c.commit()


# ---------------- built-in courses ----------------

def seed_courses() -> None:
    """Create or refresh the built-in gambit courses from hub/hub/courses."""
    manifest = COURSES_DIR / "courses.json"
    if not manifest.exists():
        return
    c = db.conn()
    for course in json.loads(manifest.read_text(encoding="utf-8")):
        text = (COURSES_DIR / course["file"]).read_text(encoding="utf-8")
        h = hashlib.sha1(text.encode("utf-8")).hexdigest()
        row = c.execute("SELECT id, content_hash FROM repertoires WHERE slug = ?", (course["slug"],)).fetchone()
        if row and row["content_hash"] == h:
            continue
        if row:
            rep_id = int(row["id"])
            c.execute("UPDATE repertoires SET name = ?, color = ?, description = ? WHERE id = ?",
                      (course["name"], course["color"], course["description"], rep_id))
        else:
            rep_id = create_repertoire(course["name"], course["color"], course["description"],
                                       slug=course["slug"], builtin=True)
        res = import_pgn(rep_id, text, source="course")
        # Lines removed from the course file disappear (user-added lines stay).
        stale = [r["id"] for r in c.execute("SELECT id FROM rep_nodes WHERE rep_id = ? AND source = 'course'",
                                            (rep_id,)) if r["id"] not in res["touched"]]
        for nid in stale:
            if c.execute("SELECT 1 FROM rep_nodes WHERE id = ?", (nid,)).fetchone():
                delete_node(rep_id, nid)
        # Chapter order follows the file.
        for i, title in enumerate(_chapter_titles(text)):
            c.execute("UPDATE rep_chapters SET ord = ? WHERE rep_id = ? AND title = ?", (i, rep_id, title))
        c.execute("UPDATE repertoires SET content_hash = ? WHERE id = ?", (h, rep_id))
        c.commit()


def _chapter_titles(pgn_text: str) -> List[str]:
    out = []
    for m in re.finditer(r'^\[(?:Chapter|Event) "([^"]*)"\]', pgn_text, re.M):
        if m.group(1) not in out and m.group(1) != "?":
            out.append(m.group(1))
    return out


# ---------------- tree helpers ----------------

def _nodes(rep_id: int) -> List[Dict[str, Any]]:
    rows = db.conn().execute(
        """SELECT n.id, n.parent_id, n.chapter_id, n.ply, n.san, n.uci, n.epd, n.comment, n.source,
                  c.due, c.stability, c.difficulty, c.last_review, c.state, c.reps, c.lapses
           FROM rep_nodes n LEFT JOIN rep_cards c ON c.node_id = n.id
           WHERE n.rep_id = ? ORDER BY n.id""", (rep_id,)).fetchall()
    return [dict(r) for r in rows]


def _children(nodes: List[Dict[str, Any]]) -> Dict[int, List[Dict[str, Any]]]:
    kids: Dict[int, List[Dict[str, Any]]] = defaultdict(list)
    for n in nodes:
        kids[n["parent_id"]].append(n)
    return kids


def _split_title(comment: Optional[str]) -> Tuple[Optional[str], Optional[str]]:
    if not comment:
        return None, None
    m = TITLE_RE.match(comment)
    if not m:
        return None, comment
    rest = comment[m.end():].strip()
    return m.group(1).strip(), rest or None


def _move_text(path: List[Dict[str, Any]], start: int = 0) -> str:
    parts = []
    for i in range(start, len(path)):
        n = path[i]
        if n["ply"] % 2 == 1:
            parts.append(f"{(n['ply'] + 1) // 2}.{n['san']}")
        elif i == start:
            parts.append(f"{n['ply'] // 2}...{n['san']}")
        else:
            parts.append(n["san"])
    return " ".join(parts)


def _lines(rep: Dict[str, Any], nodes: List[Dict[str, Any]], now: int) -> List[Dict[str, Any]]:
    """Every root-to-leaf path in lesson order (chapter order, then tree order)."""
    kids = _children(nodes)
    chapters = {r["id"]: r for r in db.conn().execute(
        "SELECT id, ord, title FROM rep_chapters WHERE rep_id = ?", (rep["id"],))}
    color = rep["color"]
    out: List[Dict[str, Any]] = []

    def walk(parent_id: int, path: List[Dict[str, Any]]) -> None:
        children = kids.get(parent_id, [])
        if not children and path:
            leaf = path[-1]
            users = [n for n in path if user_moves_on(n["ply"], color)]
            title = None
            for n in path:
                t, _ = _split_title(n["comment"])
                title = t or title
            ch = chapters.get(leaf["chapter_id"]) or {"id": None, "ord": 999, "title": MY_LINES}
            out.append({
                "leaf_id": leaf["id"],
                "chapter_id": ch["id"],
                "chapter_ord": ch["ord"],
                "path": [n["id"] for n in path],
                "name": title or ("…" + _move_text(path, max(0, len(path) - 6))),
                "moves": _move_text(path),
                "length": len(path),
                "user_moves": len(users),
                "learned": bool(users) and all(n["due"] is not None for n in users),
                "due": sum(1 for n in users if n["due"] is not None and n["due"] <= now),
                "mature": bool(users) and all((n["stability"] or 0) >= 21 for n in users),
            })
            return
        for ch_node in children:
            walk(ch_node["id"], path + [ch_node])

    walk(0, [])
    for i, ln in enumerate(out):
        ln["order"] = i
    out.sort(key=lambda x: (x["chapter_ord"], x["order"]))
    return out


# ---------------- overview / detail ----------------

def _rep_stats(rep: Dict[str, Any], now: int) -> Dict[str, Any]:
    nodes = _nodes(rep["id"])
    lines = _lines(rep, nodes, now)
    user_nodes = [n for n in nodes if user_moves_on(n["ply"], rep["color"])]
    cards = [n for n in user_nodes if n["due"] is not None]
    return {
        "id": rep["id"], "name": rep["name"], "color": rep["color"],
        "description": rep["description"] or "", "builtin": bool(rep["builtin"]),
        "enabled": bool(rep["enabled"]),
        "lines": len(lines),
        "learned_lines": sum(1 for ln in lines if ln["learned"]),
        "mature_lines": sum(1 for ln in lines if ln["mature"]),
        "moves": len(user_nodes),
        "cards": len(cards),
        "due": sum(1 for n in cards if n["due"] <= now),
        "chapters": db.conn().execute("SELECT COUNT(*) FROM rep_chapters WHERE rep_id = ?",
                                      (rep["id"],)).fetchone()[0],
    }


def _day(ts: int) -> int:
    """Local calendar day number for streaks."""
    import time as _t
    lt = _t.localtime(ts)
    return int(_t.mktime((lt.tm_year, lt.tm_mon, lt.tm_mday, 0, 0, 0, 0, 0, -1)) // 86400)


def training_stats(now: Optional[int] = None) -> Dict[str, Any]:
    now = now or _now()
    c = db.conn()
    rows = c.execute("SELECT ts, rating, mode FROM rep_reviews WHERE ts >= ?", (now - 400 * 86400,)).fetchall()
    days = defaultdict(int)
    for r in rows:
        days[_day(r["ts"])] += 1
    today = _day(now)
    streak = 0
    d = today if days.get(today) else today - 1
    while days.get(d):
        streak += 1
        d -= 1
    recent = [r for r in rows if r["ts"] >= now - 30 * 86400 and r["mode"] == "review"]
    retention = (sum(1 for r in recent if r["rating"] >= 3) / len(recent) * 100) if recent else None
    forecast = []
    for i in range(7):
        end = now + (i + 1) * 86400
        start = now + i * 86400 if i else 0
        forecast.append(c.execute(
            "SELECT COUNT(*) FROM rep_cards k JOIN repertoires r ON r.id = k.rep_id "
            "WHERE r.enabled = 1 AND k.due > ? AND k.due <= ?", (start, end)).fetchone()[0])
    import time as _t
    heat = []
    for i in range(83, -1, -1):
        dn = today - i
        heat.append({"day": _t.strftime("%Y-%m-%d", _t.localtime(dn * 86400 + 43200)), "count": days.get(dn, 0)})
    return {
        "streak": streak,
        "reviewed_today": days.get(today, 0),
        "retention_30d": retention,
        "reviews_30d": len(recent),
        "forecast": forecast,
        "heatmap": heat,
    }


def overview() -> Dict[str, Any]:
    now = _now()
    reps = [dict(r) for r in db.conn().execute("SELECT * FROM repertoires ORDER BY builtin DESC, id")]
    stats = [_rep_stats(r, now) for r in reps]
    return {
        "repertoires": stats,
        "due": sum(s["due"] for s in stats if s["enabled"]),
        "new_lines": sum(s["lines"] - s["learned_lines"] for s in stats if s["enabled"]),
        "training": training_stats(now),
    }


def detail(rep_id: int) -> Dict[str, Any]:
    rep = get_repertoire(rep_id)
    if rep is None:
        raise KeyError(rep_id)
    now = _now()
    nodes = _nodes(rep_id)
    lines = _lines(rep, nodes, now)
    chapters = [dict(r) for r in db.conn().execute(
        "SELECT id, ord, title, intro FROM rep_chapters WHERE rep_id = ? ORDER BY ord", (rep_id,))]
    by_ch = defaultdict(list)
    for ln in lines:
        by_ch[ln["chapter_id"]].append({k: ln[k] for k in
                                        ("leaf_id", "name", "moves", "length", "learned", "due", "mature")})
    out_nodes = []
    for n in nodes:
        title, text = _split_title(n["comment"])
        out_nodes.append({
            "id": n["id"], "parent": n["parent_id"], "ply": n["ply"], "san": n["san"], "uci": n["uci"],
            "comment": text, "title": title, "user": user_moves_on(n["ply"], rep["color"]),
            "source": n["source"],
            "card": None if n["due"] is None else {
                "due": n["due"], "stability": round(n["stability"] or 0, 2), "state": n["state"],
                "reps": n["reps"], "lapses": n["lapses"],
                # the phone schedules cards itself while offline and needs the full FSRS state
                "difficulty": round(n["difficulty"] or 0, 4), "last_review": n["last_review"]},
        })
    return {
        "repertoire": _rep_stats(rep, now),
        "chapters": [{**ch, "lines": by_ch.get(ch["id"], [])} for ch in chapters if by_ch.get(ch["id"])],
        "nodes": out_nodes,
    }


# ---------------- training sessions ----------------

def _payload(rep: Dict[str, Any], nodes_by_id: Dict[int, Dict[str, Any]], line: Dict[str, Any],
             mode: str, now: int) -> Dict[str, Any]:
    path = [nodes_by_id[i] for i in line["path"]]
    chapter = db.conn().execute("SELECT title, intro FROM rep_chapters WHERE id = ?",
                                (line["chapter_id"],)).fetchone() if line["chapter_id"] else None
    moves = []
    for n in path:
        title, text = _split_title(n["comment"])
        user = user_moves_on(n["ply"], rep["color"])
        moves.append({
            "node_id": n["id"], "ply": n["ply"], "san": n["san"], "uci": n["uci"],
            "comment": text, "title": title, "user": user,
            "known": user and n["due"] is not None,
            "due": user and n["due"] is not None and n["due"] <= now,
        })
    return {
        "mode": mode,
        "rep_id": rep["id"], "rep_name": rep["name"], "color": rep["color"],
        "chapter": chapter["title"] if chapter else MY_LINES,
        "chapter_intro": chapter["intro"] if chapter else None,
        "leaf_id": line["leaf_id"], "name": line["name"], "moves": moves,
    }


def next_item(rep_id: Optional[int] = None, mode: str = "review",
              leaf_id: Optional[int] = None) -> Optional[Dict[str, Any]]:
    """Next line to train.

    mode 'review': the line that clears the most overdue cards.
    mode 'learn':  the first line not learned yet, in lesson order (or `leaf_id`).
    mode 'auto':   review if anything is due, else learn.
    """
    now = _now()
    if rep_id is not None:
        reps = [r for r in [get_repertoire(rep_id)] if r]
    else:
        reps = [dict(r) for r in db.conn().execute("SELECT * FROM repertoires WHERE enabled = 1 ORDER BY id")]
    if mode == "auto":
        return next_item(rep_id, "review") or next_item(rep_id, "learn")

    best: Optional[Tuple[Tuple, Dict[str, Any], Dict[str, Any], Dict[int, Dict[str, Any]]]] = None
    for rep in reps:
        nodes = _nodes(rep["id"])
        by_id = {n["id"]: n for n in nodes}
        lines = _lines(rep, nodes, now)
        if leaf_id is not None:
            for ln in lines:
                if ln["leaf_id"] == leaf_id:
                    return _payload(rep, by_id, ln, "review" if ln["learned"] and mode != "learn" else "learn", now)
            continue
        if mode == "learn":
            for ln in lines:
                if not ln["learned"] and ln["user_moves"]:
                    return _payload(rep, by_id, ln, "learn", now)
            continue
        for ln in lines:
            if not ln["learned"] or not ln["due"]:
                continue
            oldest = min(by_id[i]["due"] for i in ln["path"]
                         if user_moves_on(by_id[i]["ply"], rep["color"]) and by_id[i]["due"] is not None)
            key = (oldest // 3600, -ln["due"], ln["order"])   # most overdue hour first, then most due cards
            if best is None or key < best[0]:
                best = (key, ln, rep, by_id)
    if best is None:
        return None
    return _payload(best[2], best[3], best[1], "review", now)


def record(rep_id: int, mode: str, results: Iterable[Dict[str, Any]], ts: Optional[int] = None,
           event_id: Optional[str] = None) -> Dict[str, Any]:
    """Store answers: [{node_id, rating 1-4}]. Learning a line creates its cards.

    `ts` is when the answers were given (a phone may send them hours later); `event_id` makes a
    resend harmless.
    """
    real_now = _now()
    now = min(int(ts), real_now) if ts else real_now
    c = db.conn()
    rep = get_repertoire(rep_id)
    if rep is None:
        raise KeyError(rep_id)
    if event_id:
        if c.execute("SELECT 1 FROM applied_events WHERE id = ?", (event_id,)).fetchone():
            return {"updated": [], "duplicate": True}
        c.execute("INSERT INTO applied_events (id, applied_at) VALUES (?, ?)", (event_id, real_now))
    updated = []
    for r in results:
        node = c.execute("SELECT id, ply FROM rep_nodes WHERE id = ? AND rep_id = ?",
                         (int(r["node_id"]), rep_id)).fetchone()
        if node is None or not user_moves_on(node["ply"], rep["color"]):
            continue
        row = c.execute("SELECT * FROM rep_cards WHERE node_id = ?", (node["id"],)).fetchone()
        card = fsrs.Card() if row is None else fsrs.Card(
            due=row["due"], stability=row["stability"] or 0, difficulty=row["difficulty"] or 0,
            reps=row["reps"], lapses=row["lapses"], state=row["state"], last_review=row["last_review"])
        rating = int(r["rating"])
        if row is not None and mode == "learn" and row["due"] > now and rating >= 3:
            continue     # already-known move replayed while learning a sibling line
        new = fsrs.review(card, rating, now)
        c.execute(
            """INSERT OR REPLACE INTO rep_cards (node_id, rep_id, due, stability, difficulty, reps, lapses,
                   state, last_review) VALUES (?,?,?,?,?,?,?,?,?)""",
            (node["id"], rep_id, new.due, new.stability, new.difficulty, new.reps, new.lapses,
             new.state, new.last_review))
        c.execute("INSERT INTO rep_reviews (node_id, rep_id, ts, rating, mode) VALUES (?,?,?,?,?)",
                  (node["id"], rep_id, now, rating, mode))
        updated.append({"node_id": node["id"], "due": new.due, "stability": round(new.stability, 2)})
    c.commit()
    return {"updated": updated}


def reset_progress(rep_id: int) -> None:
    c = db.conn()
    c.execute("DELETE FROM rep_cards WHERE rep_id = ?", (rep_id,))
    c.commit()


# ---------------- coverage vs the user's own games ----------------

_TOKEN_STRIP = re.compile(r"\{[^}]*\}|\([^()]*\)|\$\d+|\d+\.(\.\.)?|1-0|0-1|1/2-1/2|\*")


def _first_sans(pgn: str, limit: int = 40) -> List[str]:
    body = pgn.split("\n\n", 1)[1] if "\n\n" in pgn else pgn
    prev = None
    while prev != body:                 # nested variations
        prev, body = body, re.sub(r"\([^()]*\)", " ", body)
    toks = _TOKEN_STRIP.sub(" ", body).split()
    return toks[:limit]


def _score(result: str, color: str) -> Optional[float]:
    if result == "1/2-1/2":
        return 0.5
    if result in ("1-0", "0-1"):
        return 1.0 if (result == "1-0") == (color == "white") else 0.0
    return None


def coverage(rep_id: int, limit_games: int = 2000) -> Dict[str, Any]:
    """Where your real games left this repertoire, by you (forgot) or by the opponent (gap)."""
    rep = get_repertoire(rep_id)
    if rep is None:
        raise KeyError(rep_id)
    color = rep["color"]
    nodes = _nodes(rep_id)
    # Position -> moves the repertoire has there (transpositions share a position).
    start_epd = epd(chess.Board())
    by_pos: Dict[str, Dict[str, str]] = defaultdict(dict)
    parent_epd = {0: start_epd}
    for n in nodes:                       # ids grow with depth, parents come first
        parent_epd[n["id"]] = n["epd"]
    for n in nodes:
        pe = parent_epd.get(n["parent_id"])
        if pe:
            by_pos[pe][n["uci"]] = n["san"]

    games = db.conn().execute(
        "SELECT id, pgn, result, end_time, white, black FROM games WHERE user_color = ? "
        "ORDER BY end_time DESC LIMIT ?", (color, limit_games)).fetchall()
    gaps: Dict[Tuple[str, str], Dict[str, Any]] = {}
    devs: Dict[Tuple[str, str], Dict[str, Any]] = {}
    in_book = followed_to_end = 0
    depth_sum = 0
    scores_in: List[float] = []
    scores_dev: List[float] = []
    for g in games:
        board = chess.Board()
        sans: List[str] = []
        depth = 0
        event = None
        for san in _first_sans(g["pgn"]):
            san = san.rstrip("!?")
            pos = epd(board)
            options = by_pos.get(pos)
            if not options:
                if depth > 0:
                    event = "end"
                break
            try:
                move = board.parse_san(san)
            except ValueError:
                break
            if move.uci() in options:
                board.push(move)
                sans.append(san)
                depth += 1
                continue
            mine = (board.turn == chess.WHITE) == (color == "white")
            key = (pos, move.uci())
            bucket = devs if mine else gaps
            item = bucket.get(key)
            if item is None:
                item = bucket[key] = {"moves": _move_text_sans(sans), "sans": list(sans), "played": san,
                                      "expected": sorted(options.values()), "count": 0, "points": 0.0,
                                      "games": []}
            item["count"] += 1
            sc = _score(g["result"], color)
            item["points"] += sc or 0
            if len(item["games"]) < 5:
                item["games"].append(g["id"])
            event = "dev" if mine else "gap"
            break
        if depth == 0 and event is None:
            continue
        in_book += 1
        depth_sum += depth
        sc = _score(g["result"], color)
        if event == "end":
            followed_to_end += 1
        if sc is not None:
            (scores_dev if event == "dev" else scores_in).append(sc)

    def fin(items: Dict[Tuple[str, str], Dict[str, Any]]) -> List[Dict[str, Any]]:
        out = sorted(items.values(), key=lambda x: -x["count"])[:40]
        for it in out:
            it["score"] = round(it.pop("points") / it["count"] * 100)
        return out

    return {
        "games": len(games),
        "in_book": in_book,
        "avg_depth": round(depth_sum / in_book, 1) if in_book else 0,
        "followed_to_end": followed_to_end,
        "score_in_book": round(sum(scores_in) / len(scores_in) * 100) if scores_in else None,
        "score_after_deviation": round(sum(scores_dev) / len(scores_dev) * 100) if scores_dev else None,
        "deviations": fin(devs),
        "gaps": fin(gaps),
    }


def _move_text_sans(sans: List[str]) -> str:
    parts = []
    for i, s in enumerate(sans):
        parts.append(f"{i // 2 + 1}.{s}" if i % 2 == 0 else s)
    return " ".join(parts)
