"""HTTP API used by the desktop app now and the phone app later."""
from __future__ import annotations

import secrets
import socket
import time
from typing import Any, Dict, List, Optional

from fastapi import FastAPI, HTTPException, Request
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import JSONResponse
from pydantic import BaseModel

from . import config, db, explain, jobs, openings, security
from .engine import ENGINE, reclassify
from .review import REVIEW_VERSION

app = FastAPI(title="Chess trainer hub", version="0.1")
# Browser builds of the app (UI previews) are served from localhost on another port.
app.add_middleware(
    CORSMiddleware,
    allow_origin_regex=r"http://(localhost|127\.0\.0\.1)(:\d+)?",
    allow_methods=["*"],
    allow_headers=["*"],
)

@app.middleware("http")
async def auth(request: Request, call_next):
    """Same-PC calls are trusted; other devices need a device token. See security.py."""
    if request.method == "OPTIONS":
        return await call_next(request)      # CORS preflight; CORSMiddleware answers it
    public = request.url.path in ("/api/pair/claim", "/api/ping")
    if security.is_local(request):
        if not security.has_client_header(request):
            return JSONResponse({"detail": f"missing {security.CLIENT_HEADER} header"}, status_code=403)
    elif not public and not security.check_token(request.headers.get("X-Hub-Token")):
        return JSONResponse({"detail": "missing or wrong X-Hub-Token"}, status_code=401)
    return await call_next(request)


def _require_local(request: Request, what: str) -> None:
    if not security.is_local(request):
        raise HTTPException(403, f"{what} only from the app on this PC")


# ---------------- phone pairing ----------------
# The PC shows a 6-digit code (valid 10 minutes); the phone sends it once and gets its own token.

_pair: Dict[str, Any] = {"code": None, "expires": 0.0}
_pair_limit = security.PairLimiter()


def _lan_addresses() -> List[str]:
    addrs = set()
    try:
        for info in socket.getaddrinfo(socket.gethostname(), None, socket.AF_INET):
            ip = info[4][0]
            if not ip.startswith(("127.", "169.254.")):
                addrs.add(ip)
    except OSError:
        pass
    return sorted(addrs)


@app.get("/api/ping")
def ping() -> Dict[str, str]:
    return {"app": "gambit-hub"}


@app.post("/api/pair/start")
def pair_start(request: Request) -> Dict[str, Any]:
    _require_local(request, "pairing can be started")
    _pair.update(code=f"{secrets.randbelow(10**6):06d}", expires=time.time() + 600)
    _pair_limit.reset()
    return {"code": _pair["code"], "expires_in": 600, "addresses": _lan_addresses(), "port": 8765}


class PairClaim(BaseModel):
    code: str
    name: Optional[str] = None      # shown in the PC's device list, e.g. "Pixel 8"


@app.post("/api/pair/claim")
def pair_claim(req: PairClaim, request: Request) -> Dict[str, str]:
    client = request.client.host if request.client else ""
    if not _pair["code"] or time.time() > _pair["expires"]:
        raise HTTPException(410, "no active pairing code; start pairing on the PC")
    if _pair_limit.blocked(client):
        raise HTTPException(429, "too many wrong codes from this device; start pairing again on the PC")
    if not secrets.compare_digest(req.code.strip(), _pair["code"]):
        if _pair_limit.fail(client):
            _pair["code"] = None
        raise HTTPException(401, "wrong code")
    _pair["code"] = None
    return {"token": security.issue_token(req.name or "Phone")}


@app.get("/api/devices")
def devices(request: Request) -> List[Dict[str, Any]]:
    _require_local(request, "paired devices are listed")
    return security.list_devices()


@app.delete("/api/devices/{device_id}")
def revoke_device(device_id: str, request: Request) -> Dict[str, bool]:
    _require_local(request, "devices can be removed")
    if not security.revoke(device_id):
        raise HTTPException(404, "no such device")
    return {"ok": True}


@app.on_event("startup")
def startup() -> None:
    db.conn()
    openings.seed_courses()
    jobs.start()
    if db.stale_analysis_ids(REVIEW_VERSION):
        jobs.enqueue("regrade")      # grading rules changed: re-grade stored reviews, no engine
    from . import gambit
    gambit.fail_stale()


@app.on_event("shutdown")
def shutdown() -> None:
    ENGINE.close()


@app.get("/api/status")
def status() -> Dict[str, Any]:
    from .engine import book_positions
    return {
        "engine": {"available": ENGINE.available(), "name": ENGINE.name or None},
        "llm": explain.ollama_status(),
        "book_positions": len(book_positions()),
        "games": db.count_games(),
        "queued_jobs": jobs.pending(),
        "usernames": db.usernames(),
    }


@app.get("/api/settings")
def get_settings() -> Dict[str, Any]:
    return config.load_settings()


@app.put("/api/settings")
def put_settings(update: Dict[str, Any], request: Request) -> Dict[str, Any]:
    blocked = security.LOCAL_ONLY_SETTINGS & update.keys()
    if blocked and not security.is_local(request):
        raise HTTPException(403, f"{', '.join(sorted(blocked))} can only be changed on the PC")
    if update.get("stockfish_path"):
        from pathlib import Path
        p = Path(str(update["stockfish_path"]))
        if not p.is_file() or "stockfish" not in p.name.lower():
            raise HTTPException(400, "stockfish_path must be an existing Stockfish executable")
    return config.save_settings(update)


@app.post("/api/sync")
def sync() -> Dict[str, int]:
    return {"job_id": jobs.enqueue("sync")}


@app.get("/api/jobs")
def list_jobs(limit: int = 30):
    return db.recent_jobs(limit)


@app.get("/api/games")
def list_games(limit: int = 50, offset: int = 0, site: Optional[str] = None, time_class: Optional[str] = None,
               opening: Optional[str] = None):
    return {
        "total": db.count_games(site, time_class, opening),
        "games": db.list_games(limit, offset, site, time_class, opening),
        "stats": db.game_stats(site, time_class, opening),
    }


@app.get("/api/games/openings")
def game_openings():
    """Opening families present in the user's games, for the filter."""
    return {"openings": db.opening_families()}


@app.get("/api/games/{game_id}")
def get_game(game_id: str):
    game = db.get_game(game_id)
    if game is None:
        raise HTTPException(404, "game not found")
    analysis = db.get_analysis(game_id)
    if analysis is not None and analysis.get("version") != REVIEW_VERSION and analysis.get("raw"):
        analysis = reclassify(game["pgn"], analysis)   # rules changed: re-grade, no engine needed
        db.save_analysis(game_id, analysis)
    if analysis is not None:
        analysis = {k: v for k, v in analysis.items() if k != "raw"}
    return {"game": game, "analysis": analysis}


@app.post("/api/games/{game_id}/analyze")
def analyze(game_id: str):
    if db.get_game(game_id) is None:
        raise HTTPException(404, "game not found")
    if not ENGINE.available():
        raise HTTPException(503, "Stockfish not installed on the hub")
    return {"job_id": jobs.enqueue("analyze", game_id)}


@app.post("/api/analyze_recent")
def analyze_recent(limit: int = 10):
    if not ENGINE.available():
        raise HTTPException(503, "Stockfish not installed on the hub")
    ids = db.unanalyzed_game_ids(limit)
    return {"job_ids": [jobs.enqueue("analyze", gid) for gid in ids]}


class ExplainRequest(BaseModel):
    ply: int
    use_llm: bool = True
    refresh: bool = False


class EvalRequest(BaseModel):
    fen: str
    multipv: int = 3


@app.post("/api/eval")
def live_eval(req: EvalRequest):
    """Live Stockfish for a position (used when you try your own line in Game Review)."""
    from .engine import LIVE
    import chess
    try:
        chess.Board(req.fen)
    except ValueError as e:
        raise HTTPException(400, f"bad FEN: {e}")
    return LIVE.analyse(req.fen, max(1, min(5, req.multipv)))


@app.post("/api/games/{game_id}/explain")
def explain_move(game_id: str, req: ExplainRequest):
    analysis = db.get_analysis(game_id)
    if analysis is None:
        raise HTTPException(409, "game not analyzed yet")
    if analysis.get("version") != REVIEW_VERSION and analysis.get("raw"):
        analysis = reclassify(db.get_game(game_id)["pgn"], analysis)
        db.save_analysis(game_id, analysis)
    moves = analysis["moves"]
    if not 1 <= req.ply <= len(moves):
        raise HTTPException(400, "ply out of range")
    game = db.get_game(game_id)
    user_color = game["user_color"] if game else None
    move = moves[req.ply - 1]
    out = explain.explain(move, use_llm=False, user_color=user_color)
    backend = config.load_settings().get("coach_backend", "agy")
    if req.use_llm and backend != "local":
        from . import agent, agent_coach
        try:
            res = agent_coach.explain_move(game_id, req.ply, move, user_color, force=req.refresh)
            out.update(coach=res["text"], coach_backend=res["backend"])
            return out
        except agent.AgentError as e:
            out["agent_error"] = str(e)
    if req.use_llm:
        out.update(explain.explain(move, use_llm=True, user_color=user_color), coach_backend="local")
    return out


# ---------------- sacrifice journal / brilliant archive ----------------

@app.get("/api/journal")
def journal_list(filter: str = "all"):
    from . import journal
    try:
        return journal.entries(filter)
    except ValueError as e:
        raise HTTPException(400, str(e))


class JournalNote(BaseModel):
    note: Optional[str] = None
    starred: Optional[bool] = None


@app.put("/api/journal/{game_id}/{ply}")
def journal_save(game_id: str, ply: int, req: JournalNote):
    from . import journal
    try:
        return journal.save_note(game_id, ply, req.note, req.starred)
    except KeyError:
        raise HTTPException(404, "game, review or move not found")


# ---------------- opening trainer ----------------

def _rep_or_404(rep_id: int) -> Dict[str, Any]:
    rep = openings.get_repertoire(rep_id)
    if rep is None:
        raise HTTPException(404, "repertoire not found")
    return rep


@app.get("/api/openings")
def openings_overview():
    return openings.overview()


class NewRepertoire(BaseModel):
    name: str
    color: str
    description: str = ""
    pgn: Optional[str] = None


@app.post("/api/openings/repertoires")
def openings_create(req: NewRepertoire):
    try:
        rep_id = openings.create_repertoire(req.name, req.color, req.description)
        if req.pgn and req.pgn.strip():
            openings.import_pgn(rep_id, req.pgn)
    except ValueError as e:
        raise HTTPException(400, str(e))
    return {"id": rep_id}


@app.get("/api/openings/repertoires/{rep_id}")
def openings_detail(rep_id: int):
    _rep_or_404(rep_id)
    return openings.detail(rep_id)


class RepertoireUpdate(BaseModel):
    name: Optional[str] = None
    description: Optional[str] = None
    enabled: Optional[bool] = None


@app.put("/api/openings/repertoires/{rep_id}")
def openings_update(rep_id: int, req: RepertoireUpdate):
    _rep_or_404(rep_id)
    openings.update_repertoire(rep_id, req.name, req.description, req.enabled)
    return {"ok": True}


@app.delete("/api/openings/repertoires/{rep_id}")
def openings_delete(rep_id: int):
    rep = _rep_or_404(rep_id)
    if rep["builtin"]:
        raise HTTPException(400, "built-in courses can be switched off but not deleted")
    openings.delete_repertoire(rep_id)
    return {"ok": True}


@app.post("/api/openings/repertoires/{rep_id}/reset")
def openings_reset(rep_id: int):
    _rep_or_404(rep_id)
    openings.reset_progress(rep_id)
    return {"ok": True}


class PgnImport(BaseModel):
    pgn: str


@app.post("/api/openings/repertoires/{rep_id}/import")
def openings_import(rep_id: int, req: PgnImport):
    _rep_or_404(rep_id)
    try:
        res = openings.import_pgn(rep_id, req.pgn)
    except ValueError as e:
        raise HTTPException(400, str(e))
    return {"games": res["games"], "nodes": res["nodes"]}


class NewLine(BaseModel):
    sans: List[str]
    comment: Optional[str] = None


@app.post("/api/openings/repertoires/{rep_id}/lines")
def openings_add_line(rep_id: int, req: NewLine):
    _rep_or_404(rep_id)
    try:
        return openings.add_line(rep_id, req.sans, req.comment)
    except ValueError as e:
        raise HTTPException(400, str(e))


@app.delete("/api/openings/repertoires/{rep_id}/nodes/{node_id}")
def openings_delete_node(rep_id: int, node_id: int):
    _rep_or_404(rep_id)
    return {"deleted": openings.delete_node(rep_id, node_id)}


class NodeComment(BaseModel):
    comment: str


@app.put("/api/openings/repertoires/{rep_id}/nodes/{node_id}")
def openings_comment(rep_id: int, node_id: int, req: NodeComment):
    _rep_or_404(rep_id)
    openings.set_comment(rep_id, node_id, req.comment)
    return {"ok": True}


@app.get("/api/openings/next")
def openings_next(mode: str = "auto", rep_id: Optional[int] = None, leaf_id: Optional[int] = None):
    if mode not in ("auto", "review", "learn"):
        raise HTTPException(400, "mode must be auto, review or learn")
    return {"item": openings.next_item(rep_id, mode, leaf_id)}


class TrainResult(BaseModel):
    rep_id: int
    mode: str
    results: List[Dict[str, int]]
    ts: Optional[int] = None          # unix seconds the answers were given (offline replay)
    event_id: Optional[str] = None    # client-made id; a resend with the same id is ignored


@app.post("/api/openings/result")
def openings_result(req: TrainResult):
    _rep_or_404(req.rep_id)
    return openings.record(req.rep_id, req.mode, req.results, req.ts, req.event_id)


@app.get("/api/openings/repertoires/{rep_id}/coverage")
def openings_coverage(rep_id: int):
    _rep_or_404(rep_id)
    return openings.coverage(rep_id)


# ---------------- agent coach (OpenCode / agy + Stockfish) ----------------

@app.get("/api/agent")
def agent_status():
    from . import agent
    return agent.backends()


class BuildCourse(BaseModel):
    topic: str
    color: str
    name: Optional[str] = None


@app.post("/api/openings/build")
def openings_build(req: BuildCourse):
    from . import agent, agent_coach
    if req.color not in ("white", "black") or len(req.topic.strip()) < 3:
        raise HTTPException(400, "give a topic and a color")
    return {"job_id": agent.enqueue("build_course",
                                    lambda jid: agent_coach.build_course(jid, req.topic, req.color, req.name),
                                    req.topic[:80])}


class FillGap(BaseModel):
    sans: List[str]


@app.post("/api/openings/repertoires/{rep_id}/agent_fill")
def openings_agent_fill(rep_id: int, req: FillGap):
    from . import agent, agent_coach
    _rep_or_404(rep_id)
    return {"job_id": agent.enqueue("fill_gap", lambda jid: agent_coach.fill_gap(jid, rep_id, req.sans),
                                    " ".join(req.sans)[:80])}


@app.get("/api/explorer")
def get_explorer(fen: str, source: str = "masters"):
    from . import explorer
    try:
        return explorer.lookup(fen, source)
    except explorer.ExplorerError as e:
        raise HTTPException(400, str(e))


@app.get("/api/metrics")
def get_metrics(site: Optional[str] = None, time_class: Optional[str] = None, color: Optional[str] = None,
                since_days: Optional[int] = None, min_games: int = 5):
    from . import metrics
    return metrics.compute(site, time_class, color, since_days, max(1, min_games))


@app.get("/api/insights")
def get_insights():
    from . import agent, metrics
    data = agent.cache_get("insights")
    if data:
        # the coach's text is cached, but the openings table is always live and counts every game
        data.setdefault("stats", {})["openings"] = metrics.opening_table()
    return {"insights": data}


@app.post("/api/insights/refresh")
def refresh_insights():
    from . import agent, agent_coach
    return {"job_id": agent.enqueue("insights", agent_coach.insights)}


# ---------------- lifecycle ----------------

@app.post("/api/shutdown")
def shutdown_hub(request: Request):
    """The desktop app stops its hub when it closes. Only callers on this PC may."""
    _require_local(request, "the hub can be stopped")
    import os
    import threading

    def stop() -> None:
        try:
            ENGINE.close()          # don't leave Stockfish running
        finally:
            os._exit(0)

    threading.Timer(0.3, stop).start()  # answer first, then exit
    return {"ok": True}


# ---------------- Gambit: the chat agent ----------------

class GambitSend(BaseModel):
    text: str
    conv: Optional[str] = None
    context: Optional[Dict[str, Any]] = None   # {page, fen, game_id}: what is on the user's screen


@app.post("/api/gambit/send")
def gambit_send(req: GambitSend):
    from . import gambit
    if not req.text.strip():
        raise HTTPException(400, "say something")
    return gambit.send(req.text[:4000], req.conv, req.context)


@app.get("/api/gambit/conversations")
def gambit_conversations():
    from . import gambit
    return {"conversations": gambit.conversations()}


@app.get("/api/gambit/conversations/{conv}")
def gambit_messages(conv: str):
    from . import gambit
    return {"conv": conv, "messages": gambit.messages(conv)}


@app.delete("/api/gambit/conversations/{conv}")
def gambit_delete(conv: str):
    from . import gambit
    gambit.delete_conversation(conv)
    return {"ok": True}


# ---------------- AI insight on one game ----------------

@app.get("/api/games/{game_id}/insight")
def get_game_insight(game_id: str):
    from . import agent, agent_coach
    return {"insight": agent.cache_get(agent_coach.game_insight_key(game_id))}


@app.post("/api/games/{game_id}/insight")
def make_game_insight(game_id: str, refresh: bool = False):
    """AI read of one game. Runs the Stockfish review first only if the game was never reviewed."""
    from . import agent, agent_coach
    if db.get_game(game_id) is None:
        raise HTTPException(404, "game not found")
    if not refresh:
        hit = agent.cache_get(agent_coach.game_insight_key(game_id))
        if hit:
            return {"job_id": None, "insight": hit}
    if db.get_analysis(game_id) is None and not ENGINE.available():
        raise HTTPException(503, "Stockfish not installed on the hub")
    job_id = agent.enqueue("game_insight", lambda jid: agent_coach.game_insight(jid, game_id), ref=game_id)
    return {"job_id": job_id, "insight": None}


# ---------------- puzzles from your own mistakes ----------------

class PuzzleResult(BaseModel):
    rating: int
    ts: Optional[int] = None          # when it was answered (offline answers arrive later)
    event_id: Optional[str] = None    # client-made id; a resend with the same id is ignored
    checkpoint: Optional[dict] = None # Real Chess checkpoint: {found, total, skipped}; absent = off


class PuzzleCheck(BaseModel):
    uci: str


@app.get("/api/puzzles/next")
def puzzle_next(exclude: Optional[str] = None):
    from . import puzzles
    return puzzles.next_puzzle(exclude)


@app.get("/api/puzzles/all")
def puzzle_all():
    from . import puzzles
    return puzzles.all_puzzles()


@app.get("/api/puzzles/stats")
def puzzle_stats():
    from . import puzzles
    puzzles.build()
    return puzzles.stats()


@app.get("/api/puzzles/checkpoint")
def puzzle_checkpoint():
    from . import puzzles
    return puzzles.checkpoint_stats()


@app.post("/api/puzzles/{puzzle_id}/result")
def puzzle_result(puzzle_id: str, req: PuzzleResult):
    from . import puzzles
    try:
        return puzzles.submit(puzzle_id, req.rating, req.ts, req.event_id, req.checkpoint)
    except KeyError:
        raise HTTPException(404, "puzzle not found")


@app.post("/api/puzzles/{puzzle_id}/check")
def puzzle_check(puzzle_id: str, req: PuzzleCheck):
    """A move other than the stored answer: live Stockfish decides if it is nearly as good."""
    from . import puzzles
    try:
        return puzzles.check_move(puzzle_id, req.uci)
    except KeyError:
        raise HTTPException(404, "puzzle not found")
