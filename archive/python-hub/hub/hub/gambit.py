"""Gambit: the chat agent you talk to.

Gambit runs on the coding agent picked in Settings (Antigravity or OpenCode) inside its own
sandbox (data/gambit_work). Its tools are the same two scripts the hub allows and nothing else:

  python sf.py ...   Stockfish (evaluate, compare moves, play out lines, master games)
  python gb.py ...   the user's own data (games, reviews, stats, openings, puzzles, journal)
                     and three actions (sync games, review a game, build a course)

Each reply is a job on Gambit's own worker, so a long course build on the coach worker never
blocks the chat. The app polls the conversation and sees the reply grow: every tool call shows
up as a step while the agent works. When no coding agent works, Gambit falls back to the local
Ollama model with a data summary and no tools, and says so.

Replies may embed boards and game links that the app draws:
  [board: <fen> | e2e4 g8f6]    a board, with optional arrows (UCI)
  [game: <game id>]             a card that opens that game's review
Invalid FENs and unknown games are removed before the reply is saved.
"""
from __future__ import annotations

import json
import queue
import re
import sys
import threading
import time
import traceback
import uuid
from pathlib import Path
from typing import Any, Dict, List, Optional, Tuple

import chess

from . import agent, db, gambit_tools
from .config import DATA_DIR, HUB_DIR, load_settings

WORK = DATA_DIR / "gambit_work"

SCHEMA = """
CREATE TABLE IF NOT EXISTS gambit_messages (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    conv TEXT NOT NULL,
    role TEXT NOT NULL,              -- 'user' | 'gambit'
    text TEXT NOT NULL DEFAULT '',
    steps TEXT NOT NULL DEFAULT '[]',
    status TEXT NOT NULL DEFAULT 'done',   -- 'thinking' | 'done' | 'error'
    backend TEXT,
    context TEXT,
    created_at INTEGER,
    updated_at INTEGER
);
CREATE INDEX IF NOT EXISTS gambit_conv ON gambit_messages (conv, id);
"""

AGENTS_MD = """# Gambit

You are Gambit, the personal chess coach inside the user's training app. The user is an
aggressive club player who loves gambits and attacking chess. You talk with them in a chat.

## Your tools (shell commands, one per call)

Stockfish:
  python sf.py eval  "<fen>"                 evaluation + best line
  python sf.py lines "<fen>" [n]             top n moves with lines
  python sf.py play  "<fen>" <san> [san...]  play moves, see the new FEN and eval
  python sf.py check "<fen>" <san>           how much a move loses vs the best
  python sf.py legal "<fen>"                 legal moves
  python sf.py explorer "<fen>"              what masters played here

The user's own data:
{gb_help}

## Rules
- Look things up instead of guessing: their games, ratings and stats are one command away.
- Never trust your own chess calculation. Check every concrete claim with sf.py first.
- Evaluations from sf.py are from White's side in pawns.
- Run ONE command per shell call. No chaining, no other programs, no file edits: the hub refuses them.
- Use an ACTION tool only when the user asks for it (or clearly agrees), and say you started it.

## How to answer
- Talk like a sharp, friendly coach: short paragraphs, "you", concrete, no filler. Markdown is fine
  (bold, bullet lists). No headings unless the answer is long.
- To show a position, put it on its own line as  [board: <fen> | <uci arrows>]  e.g.
  [board: rnbqkbnr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNBQKBNR w KQkq - 0 2 | g1f3]
  Arrows are optional (best move first). Use boards whenever a position matters.
- To point at one of their games, put  [game: <id>]  on its own line; the app shows a card that opens it.
"""


def _init() -> None:
    db.conn().executescript(SCHEMA)


def ensure_workdir() -> None:
    agent._write_sandbox(WORK, False)
    py = HUB_DIR / ".venv" / "Scripts" / "python.exe"
    if not py.exists():
        py = Path(sys.executable)
    (WORK / "gb.py").write_text(
        '"""Gambit data tools. Run: python gb.py (no args) for help."""\n'
        "import subprocess, sys\n"
        f"sys.exit(subprocess.call([{str(py)!r}, {str(HUB_DIR / 'hub' / 'agent_tools' / 'gb.py')!r}, *sys.argv[1:]]))\n",
        encoding="utf-8")
    (WORK / "AGENTS.md").write_text(AGENTS_MD.replace("{gb_help}", "  " + gambit_tools.HELP.replace("\n", "\n  ")),
                                    encoding="utf-8")


# ---------------- storage ----------------

def _row(r) -> Dict[str, Any]:
    d = dict(r)
    d["steps"] = json.loads(d.get("steps") or "[]")
    d["context"] = json.loads(d["context"]) if d.get("context") else None
    return d


def _add(conv: str, role: str, text: str, status: str = "done", context: Optional[Dict[str, Any]] = None) -> int:
    _init()
    c = db.conn()
    cur = c.execute(
        "INSERT INTO gambit_messages (conv, role, text, status, context, created_at, updated_at) VALUES (?,?,?,?,?,?,?)",
        (conv, role, text, status, json.dumps(context) if context else None, db.now(), db.now()))
    c.commit()
    return int(cur.lastrowid)


def _update(msg_id: int, **fields: Any) -> None:
    if "steps" in fields:
        fields["steps"] = json.dumps(fields["steps"])
    fields["updated_at"] = db.now()
    sets = ", ".join(f"{k} = ?" for k in fields)
    c = db.conn()
    c.execute(f"UPDATE gambit_messages SET {sets} WHERE id = ?", (*fields.values(), msg_id))
    c.commit()


def messages(conv: str) -> List[Dict[str, Any]]:
    _init()
    rows = db.conn().execute("SELECT * FROM gambit_messages WHERE conv = ? ORDER BY id", (conv,)).fetchall()
    return [_row(r) for r in rows]


def conversations(limit: int = 30) -> List[Dict[str, Any]]:
    _init()
    rows = db.conn().execute(
        """SELECT conv, MIN(id) AS first_id, MAX(updated_at) AS updated_at, COUNT(*) AS n,
                  (SELECT text FROM gambit_messages m2 WHERE m2.conv = m.conv AND role = 'user' ORDER BY id LIMIT 1) AS title
           FROM gambit_messages m GROUP BY conv ORDER BY updated_at DESC LIMIT ?""", (limit,)).fetchall()
    return [{"conv": r["conv"], "title": (r["title"] or "New chat")[:80], "updated_at": r["updated_at"],
             "messages": r["n"]} for r in rows]


def delete_conversation(conv: str) -> None:
    _init()
    c = db.conn()
    c.execute("DELETE FROM gambit_messages WHERE conv = ?", (conv,))
    c.commit()


def fail_stale() -> None:
    """Replies left 'thinking' by a hub restart can never finish."""
    _init()
    c = db.conn()
    c.execute("UPDATE gambit_messages SET status = 'error', text = CASE WHEN text = '' THEN "
              "'The hub restarted before I finished. Ask me again.' ELSE text END WHERE status = 'thinking'")
    c.commit()


# ---------------- steps: what the agent is doing, in plain words ----------------

_STEP_WORDS = {
    "eval": "Asked Stockfish for the evaluation", "lines": "Compared the top moves with Stockfish",
    "play": "Played the line out with Stockfish", "check": "Checked a move with Stockfish",
    "legal": "Listed the legal moves", "explorer": "Looked up master games",
    "me": "Looked at your profile", "games": "Looked through your games", "game": "Opened a game review",
    "stats": "Studied your reviewed games", "openings": "Checked your repertoires", "puzzles": "Checked your puzzles",
    "journal": "Opened your sacrifice journal", "jobs": "Checked what the hub is doing",
    "sync": "Started a game sync", "review": "Started a Stockfish review", "course": "Started building a course",
}


def describe(command: str) -> Tuple[str, str]:
    """(tool, label) for a shell command the agent ran."""
    m = re.match(r"^\s*(?:python|py)(?:\.exe)?\s+(sf|gb)\.py\s+(\w+)", command or "")
    if not m:
        return "other", "Tried a command the hub does not allow"
    return f"{m.group(1)}.{m.group(2)}", _STEP_WORDS.get(m.group(2), f"Ran {m.group(2)}")


# ---------------- reply clean-up ----------------

_BOARD = re.compile(r"\[board:\s*([^\]|]+?)\s*(?:\|\s*([^\]]*))?\]")
_GAME = re.compile(r"\[game:\s*([^\]]+?)\s*\]")


def ground(text: str) -> str:
    """Keep only boards with a legal FEN (and legal arrows) and links to games that exist."""
    def board(m: "re.Match[str]") -> str:
        fen = m.group(1).strip()
        try:
            b = chess.Board(fen)
        except ValueError:
            return ""
        arrows = []
        for a in (m.group(2) or "").split():
            try:
                chess.Move.from_uci(a.strip())     # any squares: arrows can show plans, not just moves
                arrows.append(a.strip())
            except ValueError:
                pass
        return f"[board: {b.fen()}" + (f" | {' '.join(arrows[:4])}" if arrows else "") + "]"

    def game(m: "re.Match[str]") -> str:
        gid = m.group(1).strip()
        return f"[game: {gid}]" if db.get_game(gid) else ""

    return _GAME.sub(game, _BOARD.sub(board, text)).strip()


# ---------------- one turn ----------------

def _prompt(conv: str, reply_id: int) -> str:
    history = [m for m in messages(conv) if m["id"] < reply_id and m["status"] != "error"][-12:]
    parts = []
    for m in history[:-1]:
        who = "User" if m["role"] == "user" else "Gambit"
        parts.append(f"{who}: {m['text'][:1500]}")
    last = history[-1] if history else {"text": "", "context": None}
    ctx = last.get("context") or {}
    ctx_lines = []
    if ctx.get("page"):
        ctx_lines.append(f"The user is on the app's {ctx['page']} page.")
    if ctx.get("fen"):
        ctx_lines.append(f"Position on their screen (FEN): {ctx['fen']}")
    if ctx.get("game_id"):
        ctx_lines.append(f"Game open on their screen: {ctx['game_id']}")
    earlier = ("Conversation so far:\n" + "\n\n".join(parts) + "\n\n") if parts else ""
    return (f"Follow AGENTS.md (you are Gambit). Today is {time.strftime('%Y-%m-%d')}.\n\n{earlier}"
            + ("\n".join(ctx_lines) + "\n\n" if ctx_lines else "")
            + f"User: {last['text']}\n\nReply as Gambit.")


def _local(conv: str, reply_id: int) -> str:
    """No coding agent: the Ollama model answers from a data summary, without tools."""
    import requests
    s = load_settings()
    summary = "\n\n".join([gambit_tools.me(), gambit_tools.games(8), gambit_tools.puzzles()])
    prompt = _prompt(conv, reply_id)
    r = requests.post(s["ollama_url"].rstrip("/") + "/api/chat", json={
        "model": s["ollama_model"], "stream": False, "keep_alive": "15m",
        "messages": [
            {"role": "system", "content": "You are Gambit, a friendly chess coach. You cannot run Stockfish right now, "
                                          "so do not state concrete evaluations or tactics as fact. Here is the user's data:\n\n" + summary},
            {"role": "user", "content": prompt},
        ]}, timeout=240)
    r.raise_for_status()
    return r.json()["message"]["content"].strip()


def _run(conv: str, reply_id: int) -> None:
    steps: List[Dict[str, Any]] = []
    last_text = [0.0]

    def on_step(p: Dict[str, Any]) -> None:
        tool, label = describe(p.get("command", ""))
        steps.append({"tool": tool, "label": label, "command": p.get("command", "")[:200],
                      "allowed": bool(p.get("allowed")), "at": db.now()})
        _update(reply_id, steps=steps)

    def on_text(text: str) -> None:
        if time.time() - last_text[0] > 0.6:     # stream partial text without hammering the DB
            last_text[0] = time.time()
            _update(reply_id, text=text)

    backend = load_settings().get("coach_backend", "agy")
    try:
        if backend not in agent.BACKENDS:
            raise agent.AgentError("no coding agent selected")
        ensure_workdir()
        text, _ = agent._run_acp(backend, _prompt(conv, reply_id), 420, WORK, False, on_step, on_text)
        _update(reply_id, text=ground(text), status="done", backend=backend, steps=steps)
    except agent.AgentError as e:
        try:
            text = _local(conv, reply_id)
            note = f"\n\n_{backend if backend in agent.BACKENDS else 'Coding agent'} unavailable ({e}); " \
                   f"answered by the local model without Stockfish._"
            _update(reply_id, text=ground(text) + note, status="done", backend="local", steps=steps)
        except Exception as e2:
            _update(reply_id, status="error", steps=steps,
                    text=f"I couldn't think this one through: {e}. The local model failed too ({e2}). "
                         "Check the coach in Settings.")


# ---------------- worker ----------------

_q: "queue.Queue[Tuple[str, int]]" = queue.Queue()
_started = False
_lock = threading.Lock()


def send(text: str, conv: Optional[str] = None, context: Optional[Dict[str, Any]] = None) -> Dict[str, Any]:
    conv = conv or uuid.uuid4().hex[:12]
    user_id = _add(conv, "user", text.strip(), context=context)
    reply_id = _add(conv, "gambit", "", status="thinking")
    _q.put((conv, reply_id))
    _start()
    return {"conv": conv, "user_id": user_id, "reply_id": reply_id}


def _worker() -> None:
    while True:
        conv, reply_id = _q.get()
        try:
            _run(conv, reply_id)
        except Exception as e:
            traceback.print_exc()
            _update(reply_id, status="error", text=f"Something broke on the hub: {type(e).__name__}: {e}"[:500])
        finally:
            _q.task_done()


def _start() -> None:
    global _started
    with _lock:
        if not _started:
            threading.Thread(target=_worker, name="gambit-worker", daemon=True).start()
            _started = True
