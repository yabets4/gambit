"""Stockfish wrapper and full-game analysis."""
from __future__ import annotations

import csv
import io
import threading
from pathlib import Path
from typing import Any, Callable, Dict, List, Optional, Set

from collections import OrderedDict
import chess
import chess.engine
import chess.pgn

from . import review
from .config import OPENINGS_DIR, find_stockfish, load_settings
from .review import CP_CLAMP, Line, PositionEval

MATE_CP = CP_CLAMP * 10


class Engine:
    """One long-lived Stockfish process, restarted if it dies (SF19 exits on bad input)."""

    def __init__(self) -> None:
        self._engine: Optional[chess.engine.SimpleEngine] = None
        self._lock = threading.Lock()
        self.name = ""

    def _ensure(self) -> chess.engine.SimpleEngine:
        if self._engine is None:
            settings = load_settings()
            path = find_stockfish(settings)
            if not path:
                raise RuntimeError("Stockfish not found. Put it in hub/engines/ or set stockfish_path.")
            eng = chess.engine.SimpleEngine.popen_uci(path)
            eng.configure({"Threads": int(settings["engine_threads"]), "Hash": int(settings["engine_hash_mb"])})
            self.name = eng.id.get("name", "Stockfish")
            self._engine = eng
        return self._engine

    def available(self) -> bool:
        return bool(find_stockfish(load_settings()))

    def analyse(self, board: chess.Board, nodes: int, multipv: int) -> PositionEval:
        if board.is_game_over():
            if board.is_checkmate():
                return PositionEval(lines=[], terminal_cp=-MATE_CP)   # side to move is mated
            return PositionEval(lines=[], terminal_cp=0)
        with self._lock:
            for attempt in range(2):
                try:
                    infos = self._ensure().analyse(board, chess.engine.Limit(nodes=nodes), multipv=multipv)
                    break
                except (chess.engine.EngineTerminatedError, chess.engine.EngineError):
                    self.close()
                    if attempt == 1:
                        raise
        lines = []
        for info in infos:
            if "pv" not in info or not info["pv"]:
                continue
            score = info["score"].pov(board.turn)
            mate = score.mate()
            cp = score.score(mate_score=MATE_CP)
            lines.append(Line(move=info["pv"][0], cp=review.clamp_cp(cp), mate=mate, pv=list(info["pv"])))
        return PositionEval(lines=lines)

    def close(self) -> None:
        if self._engine is not None:
            try:
                self._engine.quit()
            except Exception:
                pass
            self._engine = None


ENGINE = Engine()


class LiveEngine:
    """Stockfish for interactive analysis (try a line in Game Review). Own process and lock."""

    def __init__(self) -> None:
        self._engine: Optional[chess.engine.SimpleEngine] = None
        self._lock = threading.Lock()
        self._cache: "OrderedDict[str, Dict[str, Any]]" = OrderedDict()

    def _ensure(self) -> chess.engine.SimpleEngine:
        if self._engine is None:
            self._engine = chess.engine.SimpleEngine.popen_uci(find_stockfish(load_settings()))
            self._engine.configure({"Threads": 2, "Hash": 128})
        return self._engine

    def analyse(self, fen: str, multipv: int = 3, seconds: float = 1.0) -> Dict[str, Any]:
        board = chess.Board(fen)
        key = f"{board.epd()}|{multipv}"
        with self._lock:
            if key in self._cache:
                self._cache.move_to_end(key)
                return self._cache[key]
            out = self._analyse(board, multipv, seconds)
            self._cache[key] = out
            if len(self._cache) > 2000:
                self._cache.popitem(last=False)
            return out

    def _analyse(self, board: chess.Board, multipv: int, seconds: float) -> Dict[str, Any]:
        if board.is_game_over():
            mated = board.is_checkmate()
            cp = (-CP_CLAMP if board.turn == chess.WHITE else CP_CLAMP) if mated else 0
            return {"white_cp": cp, "white_mate": 0 if mated else None, "lines": [],
                    "game_over": board.result(claim_draw=True)}
        for attempt in range(2):
            try:
                infos = self._ensure().analyse(board, chess.engine.Limit(time=seconds), multipv=multipv)
                break
            except (chess.engine.EngineTerminatedError, chess.engine.EngineError):
                if self._engine is not None:
                    try:
                        self._engine.quit()
                    except Exception:
                        pass
                self._engine = None
                if attempt == 1:
                    raise
        infos = infos if isinstance(infos, list) else [infos]
        lines = []
        for info in infos:
            pv = info.get("pv") or []
            if not pv:
                continue
            w = info["score"].white()
            lines.append({
                "uci": pv[0].uci(),
                "san": board.san(pv[0]),
                "white_cp": review.clamp_cp(w.score(mate_score=MATE_CP)),
                "white_mate": w.mate(),
                "pv_san": review.pv_to_san(board, pv, limit=10),
            })
        best = lines[0] if lines else {"white_cp": 0, "white_mate": None}
        return {"white_cp": best["white_cp"], "white_mate": best["white_mate"], "lines": lines,
                "depth": infos[0].get("depth") if infos else None, "game_over": None}


LIVE = LiveEngine()

# ---------------- opening book (lichess-org/chess-openings, CC0) ----------------

_book: Optional[Set[str]] = None


def book_positions() -> Set[str]:
    """EPDs of every named opening position. Empty set if the TSVs are not downloaded."""
    global _book
    if _book is None:
        epds: Set[str] = set()
        for tsv in sorted(Path(OPENINGS_DIR).glob("*.tsv")):
            with tsv.open(encoding="utf-8") as f:
                for row in csv.DictReader(f, delimiter="\t"):
                    game = chess.pgn.read_game(io.StringIO(row.get("pgn", "")))
                    if game is None:
                        continue
                    b = game.board()
                    for mv in game.mainline_moves():
                        b.push(mv)
                        epds.add(b.epd())
        if not epds:
            return epds          # not downloaded yet: look again next time
        _book = epds
    return _book


# ---------------- full game ----------------

def _parse(pgn_text: str):
    game = chess.pgn.read_game(io.StringIO(pgn_text))
    if game is None:
        raise ValueError("cannot parse PGN")
    board = game.board()
    moves = list(game.mainline_moves())
    if not moves:
        raise ValueError("game has no moves")
    boards: List[chess.Board] = [board.copy()]
    for mv in moves:
        board.push(mv)
        boards.append(board.copy())
    return moves, boards


def _evals_to_json(evals: List[PositionEval]) -> List[Dict]:
    return [{"t": e.terminal_cp,
             "l": [[l.move.uci(), l.cp, l.mate, [m.uci() for m in l.pv[:10]]] for l in e.lines]}
            for e in evals]


def _evals_from_json(raw: List[Dict]) -> List[PositionEval]:
    out = []
    for e in raw:
        lines = [Line(move=chess.Move.from_uci(u), cp=cp, mate=mate, pv=[chess.Move.from_uci(m) for m in pv])
                 for u, cp, mate, pv in e["l"]]
        out.append(PositionEval(lines=lines, terminal_cp=e["t"]))
    return out


def analyse_game(pgn_text: str, progress: Callable[[float], None]) -> Dict:
    settings = load_settings()
    nodes, multipv = int(settings["review_nodes"]), int(settings["review_multipv"])
    moves, boards = _parse(pgn_text)
    # Evaluate every position once (position i = before move i; last = final position).
    evals: List[PositionEval] = []
    for i, b in enumerate(boards):
        evals.append(ENGINE.analyse(b, nodes, multipv if i < len(moves) else 1))
        progress((i + 1) / len(boards))
    data = build_review(moves, boards, evals)
    data.update({"engine": ENGINE.name, "nodes": nodes, "multipv": multipv})
    return data


def reclassify(pgn_text: str, old: Dict) -> Dict:
    """Re-grade a stored review with the current rules, without running the engine."""
    moves, boards = _parse(pgn_text)
    data = build_review(moves, boards, _evals_from_json(old["raw"]))
    for k in ("engine", "nodes", "multipv"):
        data[k] = old.get(k)
    return data


def repertoire_positions() -> Set[str]:
    """EPDs of every move in the user's own repertoires, so deliberate gambit sacrifices
    they study (e.g. the Alien Gambit Nxf7) count as book, not as blunders."""
    try:
        from . import db
        return {r[0] for r in db.conn().execute("SELECT DISTINCT epd FROM rep_nodes WHERE epd IS NOT NULL")}
    except Exception:
        return set()


def build_review(moves: List[chess.Move], boards: List[chess.Board], evals: List[PositionEval]) -> Dict:
    book = book_positions() | repertoire_positions()
    in_book = True
    reviews: List[review.MoveReview] = []
    prev_class: Optional[str] = None
    for i, mv in enumerate(moves):
        b = boards[i]
        if in_book:
            nxt = boards[i + 1]
            in_book = bool(book) and nxt.epd() in book
        cls, loss, ep_best, ep_played = review.classify_move(
            b, mv, evals[i], evals[i + 1], moves[i - 1] if i else None, prev_class, in_book)
        best = evals[i].lines[0] if evals[i].lines else None
        after_lines = evals[i + 1].lines
        nb = boards[i + 1]
        reviews.append(review.MoveReview(
            ply=i + 1,
            color="white" if b.turn == chess.WHITE else "black",
            san=b.san(mv), uci=mv.uci(), fen_before=b.fen(), cls=cls,
            ep_loss=loss, ep_best=ep_best, ep_played=ep_played,
            best_uci=best.move.uci() if best else None,
            best_san=b.san(best.move) if best else None,
            best_pv_san=review.pv_to_san(b, best.pv) if best else [],
            reply_pv_san=review.pv_to_san(nb, after_lines[0].pv) if after_lines else [],
            sacrifice=review.sacrifice_size(b, mv, include_pawns=True),
        ))
        prev_class = cls

    # Eval after each move from White's side, for accuracy and the eval graph.
    # white_mates: mate distance from White's side (+3 = White mates in 3, -2 = Black mates in 2,
    # 0 = the game ended in checkmate; the sign of white_cps says who won). None = no forced mate.
    white_cps: List[int] = []
    white_mates: List[Optional[int]] = []
    for i in range(1, len(boards)):
        cp = evals[i].best_cp
        white = boards[i].turn == chess.WHITE
        white_cps.append(review.clamp_cp(cp if white else -cp))
        e = evals[i]
        if e.terminal_cp is not None:
            white_mates.append(0 if boards[i].is_checkmate() else None)
        elif e.lines and e.lines[0].mate is not None:
            m = e.lines[0].mate
            white_mates.append(m if white else -m)
        else:
            white_mates.append(None)
    for i, r in enumerate(reviews):
        before = review.win_pct(white_cps[i - 1] if i else 15)
        after = review.win_pct(white_cps[i])
        r.accuracy = review.move_accuracy(before, after) if r.color == "white" \
            else review.move_accuracy(100 - before, 100 - after)

    accuracy = review.game_accuracy(white_cps, white_starts=boards[0].turn == chess.WHITE)
    counts: Dict[str, Dict[str, int]] = {"white": {}, "black": {}}
    for r in reviews:
        counts[r.color][r.cls] = counts[r.color].get(r.cls, 0) + 1

    return {
        "version": review.REVIEW_VERSION,
        "raw": _evals_to_json(evals),
        "book_loaded": bool(book),
        "start_fen": boards[0].fen(),
        "moves": [r.to_json() for r in reviews],
        "white_cps": white_cps,
        "white_mates": white_mates,
        "accuracy": accuracy,
        "counts": counts,
    }
