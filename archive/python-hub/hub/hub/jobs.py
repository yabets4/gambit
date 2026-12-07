"""Single background worker: imports and analyses run one at a time (one engine)."""
from __future__ import annotations

import queue
import threading
import traceback
from typing import Optional, Tuple

from . import db, importers
from .engine import analyse_game

_q: "queue.Queue[Tuple[int, str, Optional[str]]]" = queue.Queue()
_started = False


def enqueue(kind: str, game_id: Optional[str] = None) -> int:
    job_id = db.create_job(kind, game_id)
    _q.put((job_id, kind, game_id))
    return job_id


def pending() -> int:
    return _q.qsize()


def _run_sync(job_id: int) -> None:
    names = db.usernames()
    total = 0
    if names["chesscom"]:
        since = db.latest_end_time("chesscom")
        total += db.upsert_games(importers.chesscom_games(
            names["chesscom"], since, lambda m: db.update_job(job_id, message=m)))
    if names["lichess"]:
        since = db.latest_end_time("lichess")
        total += db.upsert_games(importers.lichess_games(
            names["lichess"], since, lambda m: db.update_job(job_id, message=m)))
    db.update_job(job_id, status="done", progress=1, message=f"{total} new games")


def _run_analyze(job_id: int, game_id: str) -> None:
    game = db.get_game(game_id)
    if game is None:
        raise ValueError(f"unknown game {game_id}")
    data = analyse_game(game["pgn"], lambda p: db.update_job(job_id, progress=round(p, 3)))
    db.save_analysis(game_id, data)
    try:   # turn this game's mistakes into puzzles right away
        from . import puzzles
        puzzles.build()
    except Exception:
        traceback.print_exc()
    acc = data["accuracy"]
    db.update_job(job_id, status="done", progress=1,
                  message=f"accuracy W {acc['white']} / B {acc['black']}")


def _run_regrade(job_id: int) -> None:
    """Re-grade every review stored under older rules from its saved evals (no engine)."""
    from .engine import reclassify
    from .review import REVIEW_VERSION
    ids = db.stale_analysis_ids(REVIEW_VERSION)
    done = 0
    for i, game_id in enumerate(ids):
        game, data = db.get_game(game_id), db.get_analysis(game_id)
        if game is not None and data is not None and data.get("version") != REVIEW_VERSION:
            try:
                db.save_analysis(game_id, reclassify(game["pgn"], data))
                done += 1
            except Exception:
                traceback.print_exc()   # one bad game must not stop the rest
        if i % 10 == 0:
            db.update_job(job_id, progress=round((i + 1) / len(ids), 3))
    db.update_job(job_id, status="done", progress=1, message=f"{done} reviews re-graded")


def _worker() -> None:
    while True:
        job_id, kind, game_id = _q.get()
        db.update_job(job_id, status="running")
        try:
            if kind == "sync":
                _run_sync(job_id)
            elif kind == "analyze" and game_id:
                _run_analyze(job_id, game_id)
            elif kind == "regrade":
                _run_regrade(job_id)
            else:
                raise ValueError(f"unknown job {kind}")
        except Exception as e:  # keep the worker alive, report the error on the job
            traceback.print_exc()
            db.update_job(job_id, status="error", message=f"{type(e).__name__}: {e}")
        finally:
            _q.task_done()


def start() -> None:
    global _started
    if not _started:
        db.fail_stale_jobs()
        threading.Thread(target=_worker, name="hub-worker", daemon=True).start()
        _started = True
