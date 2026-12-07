"""Gambit's tools: what the chat agent can look up in the user's own chess data, and the few
things it may start on the hub (sync games, review a game, build a course).

Each tool returns plain text written for a language model to read. The same functions back
`python gb.py <tool> ...` (the coding-agent sandbox) and the local Ollama fallback.
Read tools use the database directly; action tools call the running hub over localhost so the
work lands on the hub's own job queues.
"""
from __future__ import annotations

import json
from datetime import datetime
from typing import Any, Callable, Dict, List, Optional

from . import db

HUB_URL = "http://127.0.0.1:8765"

BAD = ("inaccuracy", "mistake", "blunder", "miss")
GOOD = ("brilliant", "great")


def _date(ts: Optional[int]) -> str:
    return datetime.fromtimestamp(ts).strftime("%Y-%m-%d") if ts else "?"


def _user_result(g: Dict[str, Any]) -> str:
    r, c = g.get("result"), g.get("user_color")
    if not c or not r:
        return r or "?"
    if r == "1/2-1/2":
        return "draw"
    return "win" if (r == "1-0") == (c == "white") else "loss"


def _user_acc(g: Dict[str, Any]) -> Optional[float]:
    c = g.get("user_color")
    if c not in ("white", "black"):
        return None
    return g.get(f"acc_{c}") or g.get(f"site_acc_{c}")


# ---------------- read tools ----------------

def me() -> str:
    """Who the user is: accounts, record, accuracy, ratings."""
    names = db.usernames()
    st = db.game_stats()
    row = db.conn().execute(
        """SELECT time_class, COUNT(*) AS n,
                  AVG(CASE user_color WHEN 'white' THEN white_elo ELSE black_elo END) AS elo
           FROM (SELECT * FROM games WHERE user_color IS NOT NULL ORDER BY end_time DESC LIMIT 200)
           GROUP BY time_class ORDER BY n DESC""").fetchall()
    lines = [f"accounts: chess.com={names.get('chesscom') or '-'} lichess={names.get('lichess') or '-'}",
             f"games stored: {db.count_games()}  (wins {st['wins'] or 0}, losses {st['losses'] or 0}, draws {st['draws'] or 0})",
             f"reviewed by Stockfish: {st['reviewed'] or 0}, average accuracy "
             f"{round(st['avg_acc'], 1) if st['avg_acc'] else '-'}"]
    for r in row:
        lines.append(f"recent {r['time_class']}: {r['n']} games, rating about {int(r['elo'] or 0)}")
    return "\n".join(lines)


def games(n: int = 10, query: str = "") -> str:
    """Recent games, newest first. `query` filters by opponent, opening, result or time class."""
    n = max(1, min(40, int(n)))
    rows = db.list_games(limit=400 if query else n)
    q = query.lower().strip()
    out = []
    for g in rows:
        opp = g["black"] if g.get("user_color") == "white" else g["white"]
        res = _user_result(g)
        hay = " ".join(str(x) for x in (opp, g.get("opening"), res, g.get("time_class"), g.get("site"))).lower()
        if q and q not in hay:
            continue
        acc = _user_acc(g)
        out.append(f"{g['id']} | {_date(g['end_time'])} | {g.get('time_class')} | you {g.get('user_color')} vs {opp} | "
                   f"{res} | {g.get('opening') or '?'} | acc {round(acc, 1) if acc else '-'}"
                   f"{'' if g.get('analyzed') else ' | not reviewed'}")
        if len(out) >= n:
            break
    if not out:
        return "no games match" if q else "no games stored yet: run `sync` first"
    return "id | date | speed | colour vs opponent | result | opening | accuracy\n" + "\n".join(out)


def game(game_id: str) -> str:
    """One game: players, result, accuracy and its key moments with the position before each."""
    g = db.get_game(game_id)
    if g is None:
        return f"no game with id {game_id}: use `games` to find ids"
    head = (f"{g['white']} ({g.get('white_elo')}) vs {g['black']} ({g.get('black_elo')}), {g.get('result')}, "
            f"{g.get('time_class')}, {_date(g.get('end_time'))}, opening: {g.get('opening') or '?'}, "
            f"user played {g.get('user_color')}")
    a = db.get_analysis(game_id)
    if a is None:
        return head + "\nnot reviewed by Stockfish yet: run `review " + game_id + "` to start it"
    acc = a.get("accuracy") or {}
    lines = [head, f"accuracy: white {acc.get('white')}, black {acc.get('black')}", "key moments:"]
    for m in a.get("moves", []):
        cls = str(m.get("class", "")).lower()
        if cls not in BAD + GOOD:
            continue
        who = "you" if m.get("color") == g.get("user_color") else "opponent"
        num = f"{(m['ply'] + 1) // 2}{'.' if m['color'] == 'white' else '...'}"
        best = f", best {m['best_san']}" if m.get("best_san") and cls in BAD else ""
        lines.append(f"- ply {m['ply']} {num}{m['san']} ({who}, {cls}{best}) fen before: {m['fen_before']}")
    return "\n".join(lines[:60])


def stats() -> str:
    """Patterns across the last 200 reviewed games: accuracy, move classes, errors by phase,
    openings, worst moves."""
    from . import agent_coach
    return json.dumps(agent_coach._stats(), indent=1)


def openings() -> str:
    """The user's repertoires (what they train) and how they score in each opening they play."""
    from . import metrics, openings as op
    ov = op.overview()
    lines = [f"cards due today: {ov['due']}, new lines waiting: {ov['new_lines']}", "repertoires:"]
    for r in ov["repertoires"]:
        lines.append(f"- [{r['id']}] {r['name']} ({r['color']}): {r['lines']} lines, {r['learned_lines']} learned, "
                     f"{r['due']} due{'' if r['enabled'] else ', paused'}")
    lines.append("how you score by opening (all games):")
    for o in metrics.opening_table():
        lines.append(f"- {o['opening']}: {o['games']} games, score {o['score']}%, accuracy {o['accuracy'] or '-'}")
    return "\n".join(lines)


def puzzles() -> str:
    """Puzzle training made from the user's own mistakes."""
    from . import puzzles as pz
    s = pz.stats()
    return (f"puzzles from your games: {s['total']} total, {s['new']} new, {s['due']} due now, "
            f"{s['learned']} learned, {s['solved_today']} solved today")


def journal(n: int = 8) -> str:
    """The sacrifice journal: the user's recent sacrifices and brilliant moves."""
    from . import journal as jn
    data = jn.entries("all")
    out = [f"counts: {data['counts']}"]
    for e in data["entries"][: max(1, min(20, int(n)))]:
        g = e["game"]
        out.append(f"- {e['game_id']} ply {e['ply']}: {e['move_number']}{'.' if e['color'] == 'white' else '...'}"
                   f"{e['san']} ({e['kind']}, {e['class']}) vs {g['black'] if g['user_color'] == 'white' else g['white']}"
                   f"{'  note: ' + e['note'] if e['note'] else ''}")
    return "\n".join(out)


def jobs(n: int = 8) -> str:
    """What the hub is doing or did recently (syncs, reviews, courses)."""
    rows = db.recent_jobs(max(1, min(20, int(n))))
    return "\n".join(f"#{j['id']} {j['kind']} {j['status']} {j.get('message') or ''}" for j in rows) or "no jobs"


# ---------------- action tools (through the running hub) ----------------

def _hub(method: str, path: str, body: Optional[Dict[str, Any]] = None) -> Dict[str, Any]:
    import requests
    r = requests.request(method, HUB_URL + path, json=body, timeout=20,
                         headers={"X-Gambit-Client": "gambit-tools"})
    if r.status_code >= 400:
        try:
            detail = r.json().get("detail")
        except ValueError:
            detail = r.text
        raise RuntimeError(f"hub refused: {detail}")
    return r.json()


def sync() -> str:
    """Download new games from chess.com and Lichess."""
    j = _hub("POST", "/api/sync")
    return f"sync started (job #{j['job_id']}); new games appear in a minute"


def review(game_id: str) -> str:
    """Start a full Stockfish review of one game."""
    if db.get_game(game_id) is None:
        return f"no game with id {game_id}"
    j = _hub("POST", f"/api/games/{game_id}/analyze")
    return f"review started (job #{j.get('job_id')}); it takes a few minutes"


def course(topic: str, color: str) -> str:
    """Build a new opening course (repertoire) on a topic, for white or black. Takes ~20 minutes."""
    if color not in ("white", "black"):
        return "color must be white or black"
    j = _hub("POST", "/api/openings/build", {"topic": topic, "color": color})
    return f"course build started (job #{j['job_id']}); it shows up under Openings when done"


# name -> (function, argument spec for help and Ollama)
TOOLS: Dict[str, Callable[..., str]] = {
    "me": me, "games": games, "game": game, "stats": stats, "openings": openings,
    "puzzles": puzzles, "journal": journal, "jobs": jobs,
    "sync": sync, "review": review, "course": course,
}

HELP = """python gb.py me                         who you are coaching: accounts, record, ratings
python gb.py games [n] ["query"]        recent games with ids (query: opponent, opening, win/loss, blitz...)
python gb.py game <id>                  one game: accuracy and key moments with FENs
python gb.py stats                      patterns across reviewed games (errors by phase, worst moves)
python gb.py openings                   repertoires and score by opening
python gb.py puzzles                    puzzle training status
python gb.py journal [n]                recent sacrifices and brilliant moves
python gb.py jobs                       what the hub is doing
python gb.py sync                       ACTION: download new games
python gb.py review <id>                ACTION: start a Stockfish review of a game
python gb.py course "<topic>" white|black   ACTION: build an opening course (~20 min)"""


def run(name: str, args: List[str]) -> str:
    fn = TOOLS.get(name)
    if fn is None:
        return "unknown tool. Tools:\n" + HELP
    try:
        if name in ("games", "journal", "jobs"):
            a: List[Any] = []
            if args:
                if args[0].isdigit():
                    a.append(int(args[0]))
                    a += args[1:2]
                elif name == "games":
                    a += [10, " ".join(args)]
            return fn(*a)
        return fn(*args)
    except TypeError:
        return f"wrong arguments for {name}. Tools:\n" + HELP
    except Exception as e:  # tools never crash the agent turn
        return f"{name} failed: {e}"
