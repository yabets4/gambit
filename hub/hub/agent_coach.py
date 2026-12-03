"""What the agent coach does: explain moves, build opening courses, fill repertoire gaps, insights.

Every chess claim the agent makes is double-checked here too: PGN must parse, the user's moves
must not lose more than CHECK_CP versus Stockfish, and failed lines go back to the agent once
or twice with the exact problems before anything is saved.
"""
from __future__ import annotations

import io
import json
import re
from collections import Counter, defaultdict
from typing import Any, Dict, List, Optional, Tuple

import chess
import chess.engine
import chess.pgn

from . import agent, db, explain, metrics, openings
from .config import find_stockfish, load_settings

CHECK_CP = 90          # a repertoire move may lose at most this much vs Stockfish's best
GAMBIT_CP = 130        # ...or this much when the move gives up material (a real gambit)
FIX_ROUNDS = 2


# ---------------- Stockfish double-check ----------------

class Checker:
    """A private Stockfish (the review worker owns the shared one)."""

    def __init__(self, nodes: int = 250_000):
        self.eng = chess.engine.SimpleEngine.popen_uci(find_stockfish(load_settings()))
        self.eng.configure({"Threads": 2, "Hash": 128})
        self.nodes = nodes
        self.cache: Dict[str, int] = {}

    def cp(self, board: chess.Board) -> int:
        key = board.epd()
        if key not in self.cache:
            info = self.eng.analyse(board, chess.engine.Limit(nodes=self.nodes))
            self.cache[key] = info["score"].white().score(mate_score=10000)
        return self.cache[key]

    def close(self) -> None:
        self.eng.quit()


def _material(board: chess.Board, color: chess.Color) -> int:
    vals = {chess.PAWN: 1, chess.KNIGHT: 3, chess.BISHOP: 3, chess.ROOK: 5, chess.QUEEN: 9}
    return sum(v * len(board.pieces(p, color)) for p, v in vals.items())


def check_pgn(pgn: str, color: str, checker: Checker,
              must_start: Optional[List[str]] = None) -> Tuple[List[str], List[str]]:
    """Return (good games as PGN text, problems in plain words)."""
    good, problems = [], []
    stream = io.StringIO(pgn)
    n = 0
    seen: Dict[str, str] = {}
    sign = 1 if color == "white" else -1
    user = chess.WHITE if color == "white" else chess.BLACK
    while True:
        try:
            game = chess.pgn.read_game(stream)
        except Exception as e:
            problems.append(f"PGN could not be read: {e}")
            break
        if game is None:
            break
        n += 1
        title = game.headers.get("Event", "?")
        if game.errors:
            problems.append(f"Game {n} ({title}): illegal or unreadable move: {game.errors[0]}")
            continue
        moves = list(game.mainline_moves())
        if len(moves) < 4:
            problems.append(f"Game {n} ({title}): too short")
            continue
        board = game.board()
        sans = []
        bad = None
        for mv in moves:
            san = board.san(mv)
            if must_start is not None and len(sans) < len(must_start) and san != must_start[len(sans)]:
                bad = f"must start with {' '.join(must_start)}"
                break
            if board.turn == user:
                key = board.epd()
                if key in seen and seen[key] != san:
                    bad = f"two different moves for you in the same position ({seen[key]} and {san} after {_moves(sans)})"
                    break
                seen[key] = san
                before = checker.cp(board)
                mat = _material(board, user)
                board.push(mv)
                after = checker.cp(board)
                drop = (before - after) * sign
                limit = GAMBIT_CP if _material(board, user) < mat or board.is_check() else CHECK_CP
                if drop > limit:
                    bad = (f"{_num(len(sans))}{san} after {_moves(sans) or 'the start'} loses {drop / 100:.1f} pawns "
                           f"versus Stockfish's best (eval {before * sign / 100:+.1f} -> {after * sign / 100:+.1f} for you)")
                    break
            else:
                board.push(mv)
            sans.append(san)
        if bad:
            problems.append(f"Game {n} ({title}): {bad}")
        else:
            good.append(str(game))
    if n == 0:
        problems.append("no PGN games found")
    return good, problems


def _num(i: int) -> str:
    return f"{i // 2 + 1}." if i % 2 == 0 else f"{i // 2 + 1}..."


def _moves(sans: List[str]) -> str:
    return " ".join((f"{i // 2 + 1}.{s}" if i % 2 == 0 else s) for i, s in enumerate(sans))


def _extract(text: str, lang: str) -> Optional[str]:
    blocks = re.findall(rf"```{lang}\s*\n(.*?)```", text, re.S | re.I)
    if blocks:
        return blocks[-1].strip()
    if lang == "pgn" and "[Event" in text:
        return text[text.index("[Event"):].strip()
    if lang == "json":
        m = re.search(r"\{.*\}", text, re.S)
        return m.group(0) if m else None
    return None


def _player_level() -> str:
    row = db.conn().execute(
        "SELECT AVG(CASE user_color WHEN 'white' THEN white_elo ELSE black_elo END) FROM "
        "(SELECT * FROM games WHERE user_color IS NOT NULL ORDER BY end_time DESC LIMIT 100)").fetchone()
    return f"about {int(row[0])} rated" if row and row[0] else "club level"


PGN_RULES = """PGN format rules (strict):
- One PGN game per line. Header: [Event "<chapter title>"]. Chapters group related lines; reuse the same title.
- Before the first move of each chapter's first game, one comment {...} with the chapter's plan in 1-2 sentences.
- Mark each line's name at the move where it branches: {[[Name of line]] short idea}.
- Short comments {...} on key moves: the idea in plain words. No evaluations like "+0.3" in comments.
- Standard algebraic notation, full move numbers, result "*". No variations in parentheses: write each line as its own game.
- Put the finished PGN in one ```pgn fenced block at the very end of your answer."""


# ---------------- 1. explain a reviewed move ----------------

def explain_move(game_id: str, ply: int, move: Dict[str, Any], user_color: Optional[str],
                 force: bool = False) -> Dict[str, Any]:
    key = f"explain:{game_id}:{ply}"
    if not force:
        hit = agent.cache_get(key)
        if hit:
            return hit
    packet = explain.fact_packet(move, user_color)
    facts = "\n".join(f"- {f}" for f in packet["facts"])
    who = "the user" if packet["is_user"] else "the user's opponent"
    prompt = f"""You are coaching an aggressive club player ({_player_level()}) who plays {user_color or 'both sides'}.
Explain one move from their game review. The move was played by {who}.

Position before the move (FEN): {move['fen_before']}
Move played: {move['san']}  (Stockfish class: {move['class']})
Stockfish's best move: {move.get('best_san') or move['san']}
Facts already computed by Stockfish:
{facts}

Use `python sf.py` to check the position yourself (try `check` on the played move and `play` to test
the ideas you want to mention). Then write the explanation:
- 3 to 5 sentences, speaking to the player as "you", from their side of the board.
- What the move does, what it misses or allows (the concrete reason, verified), and the better idea.
- Finish with one short takeaway they can reuse in other games.
- Mention only moves and tactics you verified with sf.py. Plain text, no headings, no evals in numbers."""
    res = agent.ask(prompt, timeout=240)
    out = {"text": res["text"].strip(), "backend": res["backend"], "seconds": res["seconds"],
           "tool_calls": len(res["tools"])}
    agent.cache_put(key, out)
    return out


# ---------------- 2. build a course from "what I want to learn" ----------------

def build_course(job_id: int, topic: str, color: str, name: Optional[str] = None) -> None:
    say = lambda m, p=None: db.update_job(job_id, message=m, progress=p)  # noqa: E731
    say("researching the opening", 0.05)
    prompt = f"""Build an opening course I can memorise with spaced repetition.

What I want to learn: {topic}
I play: {color}. My level: {_player_level()}. I like aggressive, attacking chess and gambits.

How to work (you have about 20 minutes and roughly 40 sf.py calls in total, so be efficient):
1. Research the opening: 2-4 web searches for its main ideas, typical plans, traps and main lines.
2. Use `python sf.py explorer "<fen>"` at the key branching points to see which replies the opponent
   chooses most often. Do not call it on every move.
3. Spot-check my non-obvious moves with `python sf.py check` or `lines`. The hub re-checks EVERY move
   with Stockfish afterwards and sends back any line that loses more than about 0.9 pawns (1.3 for a
   deliberate gambit sacrifice), so do not verify book moves one by one.
4. Choose ONE move for me in each position (a repertoire), and cover the opponent's main replies
   (about 5%+ of games) for the first 8 moves.
5. Stop researching in time and write the PGN. An answer with fewer lines beats no answer.

Size: 8 to 16 lines in 2 to 5 chapters, each line 12 to 24 plies (half-moves), from move 1.
Include the 1-2 most common traps (for me or against me) as their own short lines.

{PGN_RULES}"""
    res = agent.ask(prompt, timeout=1500, web=True)
    pgn = _extract(res["text"], "pgn")
    if not pgn:
        raise RuntimeError("the agent did not return a PGN")
    checker = Checker()
    try:
        for round_ in range(FIX_ROUNDS + 1):
            say(f"checking every move with Stockfish (round {round_ + 1})", 0.5 + 0.15 * round_)
            good, problems = check_pgn(pgn, color, checker)
            if not problems or round_ == FIX_ROUNDS:
                break
            say(f"asking the agent to fix {len(problems)} problem(s)", 0.55 + 0.15 * round_)
            fix = f"""You built this opening course PGN (I play {color}, topic: {topic}). Stockfish rejected some lines:

{chr(10).join('- ' + p for p in problems[:25])}

Fix each problem: replace the bad move with a sound one (check it with `python sf.py check` or `lines`), and
adjust the rest of that line so it stays legal and sensible. Keep every good line unchanged.
Return the complete corrected course.

{PGN_RULES}

Current PGN:
```pgn
{pgn}
```"""
            try:
                fixed = agent.ask(fix, timeout=600, web=False)
            except agent.AgentError as e:
                # Keep the lines that already passed instead of losing the whole course.
                if not good:
                    raise
                say(f"fix step failed ({e}); keeping {len(good)} checked line(s)", 0.9)
                break
            res = fixed
            pgn = _extract(res["text"], "pgn") or pgn
    finally:
        checker.close()
    if not good:
        raise RuntimeError("no line passed the Stockfish check: " + "; ".join(problems[:3]))
    title = name or topic.strip()[:60]
    rep_id = openings.create_repertoire(
        title if len(title) > 3 else f"{color.title()}: {topic}", color,
        f"Built by the coach ({res['backend']}) from: {topic}")
    openings.import_pgn(rep_id, "\n\n".join(good), default_chapter=title)
    msg = f"rep:{rep_id} — {len(good)} lines"
    if problems:
        msg += f", {len(problems)} dropped after Stockfish check"
    db.update_job(job_id, status="done", progress=1, message=msg)


# ---------------- 3. fill a gap found in your games ----------------

def fill_gap(job_id: int, rep_id: int, sans: List[str]) -> None:
    rep = openings.get_repertoire(rep_id)
    if rep is None:
        raise ValueError("repertoire not found")
    board = chess.Board()
    for s in sans:
        board.push_san(s)
    db.update_job(job_id, message="looking for the best answer", progress=0.1)
    prompt = f"""My opening repertoire ({rep['name']}, I play {rep['color']}) has no answer here.
Moves so far: {_moves(sans)}
Position (FEN): {board.fen()}

Find my best practical reply for an aggressive club player ({_player_level()}): check `python sf.py lines`
and `python sf.py explorer`, then build 1 to 3 short lines (6 to 12 more plies each) covering the
opponent's most common answers. Every one of my moves must be verified with sf.py.
Each line must start from move 1 with exactly these moves: {_moves(sans)}

{PGN_RULES}"""
    res = agent.ask(prompt, timeout=480)
    pgn = _extract(res["text"], "pgn")
    if not pgn:
        raise RuntimeError("the agent did not return a PGN")
    checker = Checker()
    try:
        good, problems = check_pgn(pgn, rep["color"], checker, must_start=sans)
    finally:
        checker.close()
    if not good:
        raise RuntimeError("no line passed the Stockfish check: " + "; ".join(problems[:3]))
    openings.import_pgn(rep_id, "\n\n".join(good), default_chapter="Coach additions")
    db.update_job(job_id, status="done", progress=1,
                  message=f"rep:{rep_id} — added {len(good)} line(s)" + (f", {len(problems)} rejected" if problems else ""))


# ---------------- 4. insights across your reviewed games ----------------

def _stats() -> Dict[str, Any]:
    c = db.conn()
    rows = c.execute(
        """SELECT g.id, g.user_color, g.result, g.time_class, g.opening, a.data
           FROM games g JOIN analyses a ON a.game_id = g.id
           WHERE g.user_color IS NOT NULL ORDER BY g.end_time DESC LIMIT 200""").fetchall()
    by_open: Dict[str, Dict[str, Any]] = defaultdict(lambda: {"games": 0, "points": 0.0, "acc": []})
    phase_errors = Counter()
    classes = Counter()
    worst: List[Tuple[float, Dict[str, Any]]] = []
    accs = []
    for r in rows:
        d = json.loads(r["data"])
        color = r["user_color"]
        acc = d["accuracy"][color]
        accs.append(acc)
        fam = metrics.family(r["opening"])
        sc = openings._score(r["result"], color)
        o = by_open[fam]
        o["games"] += 1
        o["points"] += sc or 0
        o["acc"].append(acc)
        for m in d["moves"]:
            if m["color"] != color:
                continue
            classes[m["class"]] += 1
            if m["class"] in ("mistake", "blunder", "miss"):
                ph = "opening" if m["ply"] <= 20 else explain.phase(chess.Board(m["fen_before"]))
                phase_errors[ph] += 1
                worst.append((m.get("ep_loss", 0), {"game": r["id"], "fen": m["fen_before"], "played": m["san"],
                                                    "best": m.get("best_san"), "class": m["class"], "ply": m["ply"]}))
    worst.sort(key=lambda x: -x[0])
    openings_tbl = sorted(
        ({"opening": k, "games": v["games"], "score": round(100 * v["points"] / v["games"]),
          "accuracy": round(sum(v["acc"]) / len(v["acc"]), 1)} for k, v in by_open.items() if v["games"] >= 3),
        key=lambda x: -x["games"])[:12]
    return {
        "reviewed_games": len(rows),
        "avg_accuracy": round(sum(accs) / len(accs), 1) if accs else None,
        "move_classes": dict(classes),
        "errors_by_phase": dict(phase_errors),
        "openings": openings_tbl,
        "worst_moves": [w for _, w in worst[:6]],
    }


def insights(job_id: int) -> None:
    stats = _stats()
    if stats["reviewed_games"] < 3:
        raise RuntimeError("review at least 3 games first")
    db.update_job(job_id, message=f"studying {stats['reviewed_games']} reviewed games", progress=0.1)
    prompt = f"""You are the personal coach of an aggressive club player ({_player_level()}).
Here are statistics from their {stats['reviewed_games']} most recent Stockfish-reviewed games (JSON):

{json.dumps(stats, indent=1)}

Look at the worst moves with `python sf.py check` / `play` to understand what went wrong (pattern, not
just this game). Then answer with ONLY a JSON object in a ```json fenced block:
{{
  "summary": "2-3 sentences: the big picture",
  "strengths": ["...", "..."],
  "weaknesses": ["... (with the evidence from the numbers)", "..."],
  "plan": [{{"title": "short", "detail": "what to train this week and how"}}],
  "positions": [{{"fen": "<one of the worst_moves FENs>", "lesson": "what to learn from it, verified"}}]
}}
3-4 strengths/weaknesses, 3-5 plan items, 2-4 positions. Speak to the player as "you"."""
    res = agent.ask(prompt, timeout=600)
    raw = _extract(res["text"], "json")
    try:
        data = json.loads(raw or "")
    except ValueError:
        raise RuntimeError("the agent did not return valid JSON")
    data["stats"] = stats
    data["backend"] = res["backend"]
    data["created_at"] = db.now()
    agent.cache_put("insights", data)
    db.update_job(job_id, status="done", progress=1, message="insights ready")


# ---------------- 5. AI insight on one game (Stockfish review first) ----------------

def game_insight_key(game_id: str) -> str:
    return f"game_insight:{game_id}"


def _wait_for_review(job_id: int, game_id: str) -> Dict[str, Any]:
    """Return the game's Stockfish review, running it first only if it was never done."""
    import time
    from . import jobs
    analysis = db.get_analysis(game_id)
    if analysis is not None:
        return analysis
    db.update_job(job_id, message="Stockfish is reviewing the game first", progress=0.05)
    review_id = jobs.enqueue("analyze", game_id)
    while True:
        time.sleep(2)
        row = db.conn().execute("SELECT status, message FROM jobs WHERE id = ?", (review_id,)).fetchone()
        if row is None or row["status"] == "error":
            raise RuntimeError(f"Stockfish review failed: {row['message'] if row else 'job lost'}")
        if row["status"] == "done":
            analysis = db.get_analysis(game_id)
            if analysis is None:
                raise RuntimeError("Stockfish review finished but saved nothing")
            return analysis


_SAN_RE = re.compile(r"(?<![\w-])(?:O-O(?:-O)?|[KQRBN][a-h]?[1-8]?x?[a-h][1-8]|[a-h]x[a-h][1-8]|[a-h][1-8](?:=[QRBN])?)(?![\w-])")


def _strip_moves(text: str) -> str:
    """Drop sentences that name a move or square: the player cannot see those on a board."""
    parts = re.split(r"(?<=[.!?])\s+", str(text).strip())
    kept = [p for p in parts if not _SAN_RE.search(p)]
    return " ".join(kept).strip()


def _ground_insight(data: Dict[str, Any], moves: List[Dict[str, Any]]) -> None:
    """Attach the real position to each turning point and keep move names out of the other text."""
    by_ply = {m["ply"]: m for m in moves}
    points = []
    for t in data.get("turning_points") or []:
        try:
            m = by_ply.get(int(t.get("ply")))
        except (TypeError, ValueError):
            m = None
        if m is None:
            continue          # a moment that is not in the game: never show it
        points.append({"ply": m["ply"], "color": m["color"], "san": m["san"], "uci": m.get("uci"),
                       "class": m.get("class"), "best_san": m.get("best_san"), "best_uci": m.get("best_uci"),
                       "fen": m["fen_before"], "lesson": str(t.get("lesson") or "")})
    data["turning_points"] = points
    for k in ("summary", "takeaway"):
        if data.get(k):
            data[k] = _strip_moves(data[k])
    for k in ("strengths", "improve"):
        data[k] = [s for s in (_strip_moves(x) for x in data.get(k) or []) if s]


def game_insight(job_id: int, game_id: str) -> None:
    game = db.get_game(game_id)
    if game is None:
        raise RuntimeError("game not found")
    analysis = _wait_for_review(job_id, game_id)
    db.update_job(job_id, message="coach is studying the review", progress=0.4)
    user = game.get("user_color")
    moves = analysis["moves"]
    # Full game as annotated movetext: every move with its Stockfish class and White's win chance after it.
    parts = []
    for m in moves:
        ep = m.get("ep_played")
        white_ep = None if ep is None else (ep if m.get("color") == "white" else 1 - ep)
        note = m.get("class", "?")
        if white_ep is not None:
            note += f", White {white_ep * 100:.0f}%"
        if str(m.get("class", "")).lower() in ("inaccuracy", "mistake", "blunder", "miss") and m.get("best_san"):
            note += f", best was {m['best_san']}"
        num = f"{(m['ply'] + 1) // 2}." if m.get("color") == "white" else f"{(m['ply'] + 1) // 2}..."
        parts.append(f"{num} {m['san']} {{{note}}}")
    movetext = " ".join(parts)
    key_moves = [
        {k: m.get(k) for k in ("ply", "color", "san", "class", "best_san", "fen_before", "ep_loss")}
        for m in moves
        if str(m.get("class", "")).lower() in ("brilliant", "great", "miss", "inaccuracy", "mistake", "blunder")
    ][:30]
    head = {
        "white": game.get("white"), "black": game.get("black"),
        "white_elo": game.get("white_elo"), "black_elo": game.get("black_elo"), "result": game.get("result"),
        "user_color": user, "opening": game.get("opening"), "time_class": game.get("time_class"),
        "accuracy": analysis.get("accuracy"),
    }
    prompt = f"""You are the personal coach of an aggressive club player ({_player_level()}) who played {user or 'one side'}.
Here is one of their games with a full Stockfish review.

Game info (JSON):
{json.dumps(head, indent=1)}

Every move, with its Stockfish class and White's winning chance right after it
(a big swing in that % is a turning point):
{movetext}

Key moments with the position before the move (JSON; ep_loss = expected points lost, 0..1):
{json.dumps(key_moves, indent=1)}

Check the 2-4 most important moments with `python sf.py check` / `play` before you write.

How to write (strict):
- Talk about the GAME, not move lists: the plans, the pawn structure, king safety, who had the
  initiative, when and why the game turned, and the habits it shows.
- Do NOT name moves or squares in "summary", "strengths", "improve" or "takeaway". Describe ideas in
  words ("you castled long into a pawn storm", "you traded your good bishop").
- Moves appear ONLY in "turning_points", and only moves from the list above. Each turning point is
  shown to the player on a board with your move and the best move drawn as arrows, so the lesson
  can refer to them.

Answer with ONLY a JSON object in a ```json fenced block:
{{
  "summary": "2-3 sentences: the story of the game and why it was won or lost",
  "turning_points": [{{"ply": <int from the list>, "lesson": "what went wrong at this moment and the better idea, verified"}}],
  "strengths": ["..."],
  "improve": ["..."],
  "takeaway": "one sentence to remember next game"
}}
2-4 turning points, 1-3 strengths, 1-3 things to improve. Speak to the player as "you"."""
    res = agent.ask(prompt, timeout=600)
    raw = _extract(res["text"], "json")
    try:
        data = json.loads(raw or "")
    except ValueError:
        raise RuntimeError("the agent did not return valid JSON")
    _ground_insight(data, moves)
    data["backend"] = res["backend"]
    data["created_at"] = db.now()
    agent.cache_put(game_insight_key(game_id), data)
    db.update_job(job_id, status="done", progress=1, message="game insight ready")
