"""Account metrics for the Deep Analysis page: openings, phases, contexts, mistakes, gambits.

Everything is computed from stored games (results, ratings, openings) and, where a game has been
reviewed, from its analysis. Nothing here runs the engine.
"""
import json
import re
import time
from collections import defaultdict
from typing import Any, Dict, List, Optional

from . import db

_MOVES = re.compile(r"\s*\.{3}.*$|\s+\d+\.{1,3}.*$")   # "Game 3...exd4", "Game...4.Nxd4"
_ROOT_WORDS = {"Game", "Defense", "Defence", "Opening", "Gambit", "Attack", "System", "Countergambit"}
# chess.com and Lichess name the same family differently
_ALIASES = {"Giuoco Piano Game": "Italian Game", "Kings Pawn Opening": "Kings Pawn Game",
            "Queens Pawn Opening": "Queens Pawn Game"}
_BAD = ("inaccuracy", "mistake", "blunder", "miss")
_PHASES = (("opening", 1, 20), ("middlegame", 21, 70), ("endgame", 71, 10_000))


def family(name: Optional[str]) -> str:
    """Opening family: 'Sicilian Defense: Najdorf 5.Nc3' and 'Italian Game 4.O O Nf6' collapse to the root."""
    if not name:
        return "Unknown"
    n = name.split(":", 1)[0]
    n = _MOVES.sub("", n).replace("'", "").replace("’", "").strip()   # Lichess "King's", chess.com "Kings"
    words = n.split()
    for i, w in enumerate(words):
        if w in _ROOT_WORDS:
            n = " ".join(words[: i + 1])
            break
    return _ALIASES.get(n, n) or "Unknown"


def _score(game: Dict[str, Any]) -> Optional[float]:
    r, c = game["result"], game["user_color"]
    if c not in ("white", "black") or r not in ("1-0", "0-1", "1/2-1/2"):
        return None
    if r == "1/2-1/2":
        return 0.5
    return 1.0 if (r == "1-0") == (c == "white") else 0.0


def _wdl(rows: List[Dict[str, Any]]) -> Dict[str, Any]:
    n = len(rows)
    w = sum(1 for g in rows if g["score"] == 1.0)
    d = sum(1 for g in rows if g["score"] == 0.5)
    accs = [g["acc"] for g in rows if g["acc"] is not None]
    ep10 = [g["ep10"] for g in rows if g["ep10"] is not None]
    sa = [g["site_acc"] for g in rows if g["site_acc"] is not None]
    return {
        "games": n, "wins": w, "draws": d, "losses": n - w - d,
        "score": round(100 * sum(g["score"] for g in rows) / n, 1) if n else 0.0,
        "accuracy": round(sum(accs) / len(accs), 1) if accs else None,
        "reviewed": len(accs),
        "site_accuracy": round(sum(sa) / len(sa), 1) if sa else None,
        "ep10": round(100 * sum(ep10) / len(ep10), 1) if ep10 else None,
    }


def _load(site: Optional[str], time_class: Optional[str], color: Optional[str],
          since_days: Optional[int]) -> List[Dict[str, Any]]:
    where, args = [], []
    if site:
        where.append("g.site = ?"); args.append(site)
    if time_class:
        where.append("g.time_class = ?"); args.append(time_class)
    if color in ("white", "black"):
        where.append("g.user_color = ?"); args.append(color)
    if since_days:
        where.append("g.end_time >= ?"); args.append(int(time.time()) - since_days * 86400)
    sql = ("SELECT g.id, g.site, g.result, g.user_color, g.time_class, g.time_control, g.end_time, g.opening, g.eco, g.pgn, "
           "g.white_elo, g.black_elo, g.site_acc_white, g.site_acc_black, a.acc_white, a.acc_black, a.data "
           "FROM games g LEFT JOIN analyses a ON a.game_id = g.id "
           + ("WHERE " + " AND ".join(where) if where else "") + " ORDER BY g.end_time")
    out = []
    for r in db.conn().execute(sql, args).fetchall():
        g = dict(r)
        g["score"] = _score(g)
        if g["score"] is None:
            continue
        mine = g["user_color"]
        g["elo"] = g["white_elo"] if mine == "white" else g["black_elo"]
        g["acc"] = g["acc_white"] if mine == "white" else g["acc_black"]
        g["site_acc"] = g["site_acc_white"] if mine == "white" else g["site_acc_black"]
        g["family"] = family(g["opening"])
        g["ep10"] = None
        g["moves"] = []
        if g["data"]:
            try:
                moves = json.loads(g["data"]).get("moves", [])
            except ValueError:
                moves = []
            g["moves"] = [m for m in moves if m.get("color") == mine]
            early = [m for m in g["moves"] if m["ply"] <= 20]
            if early:
                g["ep10"] = early[-1]["ep_played"]
        g.pop("data")
        _attach_clocks(g)
        g.pop("pgn")
        out.append(g)
    return out


def _month(ts: Optional[int]) -> str:
    return time.strftime("%Y-%m", time.gmtime(ts or 0))


def _opening_rows(games: List[Dict[str, Any]], min_games: int) -> List[Dict[str, Any]]:
    groups: Dict[tuple, List[Dict[str, Any]]] = defaultdict(list)
    for g in games:
        groups[(g["family"], g["user_color"])].append(g)
    rows = []
    for (fam, color), gs in groups.items():
        if len(gs) < min_games:
            continue
        row = {"name": fam, "color": color, **_wdl(gs)}
        half = len(gs) // 2
        if half >= 3:   # trend: recent half vs earlier half, games already ordered by time
            old, new = _wdl(gs[:half])["score"], _wdl(gs[half:])["score"]
            row["trend"] = round(new - old, 1)
        else:
            row["trend"] = None
        row["last_played"] = gs[-1]["end_time"]
        rows.append(row)
    rows.sort(key=lambda r: (-r["games"], r["name"]))
    return rows


def _phases(games: List[Dict[str, Any]]) -> List[Dict[str, Any]]:
    out = []
    for name, lo, hi in _PHASES:
        accs, bad, n = [], 0, 0
        for g in games:
            for m in g["moves"]:
                if lo <= m["ply"] <= hi and m["class"] not in ("book", "forced"):
                    accs.append(m["accuracy"]); n += 1
                    bad += m["class"] in ("mistake", "blunder", "miss")
        out.append({"phase": name, "moves": n,
                    "accuracy": round(sum(accs) / len(accs), 1) if accs else None,
                    "big_errors_per_100": round(100 * bad / n, 1) if n else None})
    return out


def _mistakes(games: List[Dict[str, Any]]) -> Dict[str, Any]:
    reviewed = [g for g in games if g["moves"]]
    counts: Dict[str, int] = defaultdict(int)
    for g in reviewed:
        for m in g["moves"]:
            counts[m["class"]] += 1
    n = len(reviewed)
    per_game = {k: round(counts[k] / n, 2) if n else 0.0
                for k in ("brilliant", "great", "inaccuracy", "mistake", "miss", "blunder")}
    return {"reviewed": n, "per_game": per_game, "totals": dict(counts)}


def _group(games: List[Dict[str, Any]], key) -> List[Dict[str, Any]]:
    groups: Dict[str, List[Dict[str, Any]]] = defaultdict(list)
    for g in games:
        groups[key(g)].append(g)
    return sorted(({"name": k, **_wdl(v)} for k, v in groups.items() if k),
                  key=lambda r: -r["games"])


def _monthly(games: List[Dict[str, Any]]) -> List[Dict[str, Any]]:
    groups: Dict[str, List[Dict[str, Any]]] = defaultdict(list)
    for g in games:
        groups[_month(g["end_time"])].append(g)
    out = []
    for month in sorted(groups):
        gs = groups[month]
        elos = [g["elo"] for g in gs if g["elo"]]
        out.append({"month": month, **_wdl(gs), "elo": round(sum(elos) / len(elos)) if elos else None})
    return out


# ---------- time pressure ----------

_CLK = re.compile(r"\[%clk\s+(\d+):(\d+):(\d+(?:\.\d+)?)\]")
_TERM = re.compile(r'\[Termination "([^"]*)"\]')
LOW_CLOCK = 0.10      # under 10% of the starting clock counts as time trouble
FAST_SECONDS = 2.0    # a move made this fast is a snap move
CHECKPOINT_MOVES = (20, 30, 40)


def parse_time_control(tc: Optional[str]) -> Optional[tuple]:
    """'600' or '180+2' -> (initial s, increment s). Daily ('1/86400') and unknown -> None."""
    if not tc or "/" in tc or tc == "-":
        return None
    try:
        base, _, inc = tc.partition("+")
        initial = float(base)
        return (initial, float(inc or 0)) if initial > 0 else None
    except ValueError:
        return None


def parse_clocks(pgn: str) -> List[float]:
    """Clock left after each ply, in seconds, in game order."""
    return [int(h) * 3600 + int(m) * 60 + float(sec) for h, m, sec in _CLK.findall(pgn or "")]


def lost_on_time(pgn: str) -> bool:
    """The game ended on the clock (either side). Lichess: 'Time forfeit'; chess.com: '... won on time'."""
    m = _TERM.search(pgn or "")
    t = (m.group(1) if m else "").lower()
    return "time forfeit" in t or "on time" in t


def _attach_clocks(g: Dict[str, Any]) -> None:
    """The user's clock after each of their moves, and seconds spent on each."""
    g["clock"] = None
    tc = parse_time_control(g.get("time_control"))
    if tc is None:
        return
    clocks = parse_clocks(g.get("pgn") or "")
    if len(clocks) < 2:
        return
    initial, inc = tc
    start = 0 if g["user_color"] == "white" else 1
    left = clocks[start::2]
    spent, prev = [], initial
    for c in left:
        spent.append(max(0.0, prev - c + inc))
        prev = c
    g["clock"] = {"initial": initial, "left": left, "spent": spent,
                  "on_time": lost_on_time(g.get("pgn") or "")}


def _per100(bad: int, n: int) -> Optional[float]:
    return round(100 * bad / n, 1) if n else None


def _time(games: List[Dict[str, Any]]) -> Dict[str, Any]:
    timed = [g for g in games if g.get("clock")]
    out: Dict[str, Any] = {"games": len(timed)}
    if not timed:
        return out
    # clock left at moves 20/30/40, as a share of the starting clock
    left = []
    for n in CHECKPOINT_MOVES:
        vals = [g["clock"]["left"][n - 1] / g["clock"]["initial"] for g in timed if len(g["clock"]["left"]) >= n]
        left.append({"move": n, "games": len(vals),
                     "pct": round(100 * sum(vals) / len(vals), 1) if vals else None})
    out["left"] = left

    # games decided on the clock
    on_time = [g for g in timed if g["clock"]["on_time"]]
    losses = [g for g in timed if g["score"] == 0.0]
    out["flag_losses"] = sum(1 for g in on_time if g["score"] == 0.0)
    out["flag_wins"] = sum(1 for g in on_time if g["score"] == 1.0)
    out["losses"] = len(losses)

    # score in games where the user fell into time trouble vs games where they did not
    def low(g):
        return any(c < LOW_CLOCK * g["clock"]["initial"] for c in g["clock"]["left"])
    trouble = [g for g in timed if low(g)]
    calm = [g for g in timed if not low(g)]
    out["trouble"] = {"games": len(trouble), "score": _wdl(trouble)["score"] if trouble else None}
    out["calm"] = {"games": len(calm), "score": _wdl(calm)["score"] if calm else None}

    # error rate by clock state and by move speed, in reviewed games only
    buckets = {"low": [0, 0], "normal": [0, 0], "fast": [0, 0], "slow": [0, 0]}
    reviewed = 0
    for g in timed:
        if not g["moves"]:
            continue
        reviewed += 1
        clk, idx = g["clock"], {}
        for m in g["moves"]:
            idx[(m["ply"] - 1) // 2] = m   # user's move number (0-based) -> move
        for i, m in idx.items():
            if i >= len(clk["left"]) or m["class"] in ("book", "forced"):
                continue
            bad = m["class"] in ("mistake", "blunder", "miss")
            before = clk["left"][i - 1] if i > 0 else clk["initial"]
            b = buckets["low" if before < LOW_CLOCK * clk["initial"] else "normal"]
            b[0] += 1; b[1] += bad
            b = buckets["fast" if clk["spent"][i] < FAST_SECONDS else "slow"]
            b[0] += 1; b[1] += bad
    out["reviewed"] = reviewed
    out["errors"] = {k: {"moves": n, "per_100": _per100(bad, n)} for k, (n, bad) in buckets.items()}

    # per time control: how often the clock decides it
    rows = []
    groups: Dict[str, List[Dict[str, Any]]] = defaultdict(list)
    for g in timed:
        groups[g["time_class"] or "?"].append(g)
    for name, gs in groups.items():
        at30 = [g["clock"]["left"][29] / g["clock"]["initial"] for g in gs if len(g["clock"]["left"]) >= 30]
        rows.append({"name": name, "games": len(gs),
                     "flag_losses": sum(1 for g in gs if g["clock"]["on_time"] and g["score"] == 0.0),
                     "trouble_pct": round(100 * sum(1 for g in gs if low(g)) / len(gs), 1),
                     "left30": round(100 * sum(at30) / len(at30), 1) if at30 else None})
    rows.sort(key=lambda r: -r["games"])
    out["by_time_class"] = rows
    return out


def opening_table(limit: int = 12, min_games: int = 3) -> List[Dict[str, Any]]:
    """Every game the user played, grouped by opening family (both colors). Accuracy only from
    reviewed games, so it can be missing."""
    groups: Dict[str, List[Dict[str, Any]]] = defaultdict(list)
    for g in _load(None, None, None, None):
        groups[g["family"]].append(g)
    rows = []
    for fam, gs in groups.items():
        if len(gs) < min_games or fam == "Unknown":
            continue
        w = _wdl(gs)
        rows.append({"opening": fam, "games": w["games"], "score": round(w["score"]),
                     "accuracy": w["accuracy"], "reviewed": w["reviewed"]})
    rows.sort(key=lambda r: -r["games"])
    return rows[:limit]


def compute(site: Optional[str] = None, time_class: Optional[str] = None, color: Optional[str] = None,
            since_days: Optional[int] = None, min_games: int = 5) -> Dict[str, Any]:
    games = _load(site, time_class, color, since_days)
    gambit = [g for g in games if "gambit" in (g["opening"] or "").lower()]
    other = [g for g in games if "gambit" not in (g["opening"] or "").lower()]
    return {
        "total": _wdl(games) if games else None,
        "min_games": min_games,
        "openings": _opening_rows(games, min_games),
        "phases": _phases(games),
        "mistakes": _mistakes(games),
        "by_time_class": _group(games, lambda g: g["time_class"]),
        "by_site": _group(games, lambda g: g["site"]),
        "by_color": _group(games, lambda g: g["user_color"]),
        "monthly": _monthly(games),
        "time": _time(games),
        "gambits": {"gambit": _wdl(gambit) if gambit else None, "other": _wdl(other) if other else None,
                    "top": _opening_rows(gambit, max(2, min_games // 2))[:8]},
    }
