"""Game Review math: win chances, move classification, accuracy.

Sources (see reports/Personal chess trainer app plan.md):
- Expected-points bands: chess.com help "How are moves classified?"
  Best 0, Excellent <=0.02, Good <=0.05, Inaccuracy <=0.10, Mistake <=0.20, Blunder >0.20.
- Blunder must lose material or allow mate (chess.com update, Nov 2022), else Mistake.
- Win% curve and accuracy formulas: Lichess scalachess eval.scala and lila AccuracyPercent.scala.
- Brilliant / Great tests: adapted from Chesskit and freechess open-source clones.

All functions here are pure: they take engine output, not an engine.
"""
from __future__ import annotations

import math
from dataclasses import dataclass, field
from typing import Dict, List, Optional, Sequence, Tuple

import chess

REVIEW_VERSION = 7 # bump when classification rules change; old reviews get re-graded
#                      3: adds white_mates (mate-in-N per position) for the eval bar
#                      6: legal-move SEE (pins/checks), pawn gambits, missed mates, stricter Best
#                      7: per-move `sacrifice` size for the sacrifice journal
CP_CLAMP = 1000
LICHESS_K = 0.00368208
PIECE_VALUE = {chess.PAWN: 1, chess.KNIGHT: 3, chess.BISHOP: 3, chess.ROOK: 5, chess.QUEEN: 9, chess.KING: 0}

CLASSES = ["brilliant", "great", "best", "excellent", "good", "book", "forced",
           "inaccuracy", "mistake", "miss", "blunder"]


# ---------------- win chances ----------------

def clamp_cp(cp: int) -> int:
    return max(-CP_CLAMP, min(CP_CLAMP, cp))


def win_pct(cp: int, k: float = LICHESS_K) -> float:
    """Win% (0..100) for the side the cp is measured from (Lichess formula)."""
    cp = clamp_cp(cp)
    return 50 + 50 * (2 / (1 + math.exp(-k * cp)) - 1)


def expected_points(cp: int, k: float = LICHESS_K) -> float:
    """Expected points 0..1. k is a hook for rating-aware calibration (phase 4)."""
    return win_pct(cp, k) / 100


# ---------------- engine data containers ----------------

@dataclass
class Line:
    move: chess.Move
    cp: int                      # from the side to move, mate mapped to +-CP_CLAMP*10 then clamped
    mate: Optional[int]          # moves to mate from side to move (+ = side to move mates)
    pv: List[chess.Move] = field(default_factory=list)


@dataclass
class PositionEval:
    lines: List[Line]            # MultiPV, best first; empty if game over
    terminal_cp: Optional[int] = None   # set when position is game over (mate/stalemate)

    @property
    def best_cp(self) -> int:
        if self.terminal_cp is not None:
            return self.terminal_cp
        return self.lines[0].cp if self.lines else 0


# ---------------- material helpers ----------------

def material_balance(board: chess.Board, color: chess.Color) -> int:
    total = 0
    for piece_type, value in PIECE_VALUE.items():
        total += value * (len(board.pieces(piece_type, color)) - len(board.pieces(piece_type, not color)))
    return total


def balance_along(board: chess.Board, moves: Sequence[chess.Move], color: chess.Color,
                  max_plies: int = 6) -> Tuple[int, int, bool]:
    """Play `moves` on a copy. Return (start balance, settled end balance, ended in mate for color).

    The end balance is read only at quiet points: `color` to move and its next move in the line
    is not a capture (no recapture pending). A line cut mid-exchange then does not mislead.
    """
    b = board.copy(stack=False)
    start = material_balance(b, color)
    settled = start
    mate_for_color = False
    line = list(moves[:max_plies])
    for i, mv in enumerate(line):
        if mv not in b.legal_moves:
            break
        b.push(mv)
        if b.is_checkmate():
            mate_for_color = b.turn != color
            settled = material_balance(b, color)
            break
        if b.turn == color:
            nxt = line[i + 1] if i + 1 < len(line) else None
            if nxt is None or nxt not in b.legal_moves or not b.is_capture(nxt):
                settled = material_balance(b, color)
    return start, settled, mate_for_color


def _cheapest_capture(board: chess.Board, square: chess.Square) -> Optional[Tuple[int, chess.Move]]:
    """Cheapest legal capture onto `square` for the side to move, as (attacker value, move)."""
    best: Optional[Tuple[int, chess.Move]] = None
    for mv in board.generate_legal_captures(to_mask=chess.BB_SQUARES[square]):
        if mv.promotion is not None and mv.promotion != chess.QUEEN:
            continue
        value = PIECE_VALUE[board.piece_type_at(mv.from_square)] or 100
        if best is None or value < best[0]:
            best = (value, mv)
    return best


def see(board: chess.Board, square: chess.Square) -> int:
    """Static exchange evaluation: material the side to move wins by capturing on `square`
    with its cheapest attackers in turn (0 if capturing does not pay).

    Plays real legal moves, so pinned pieces, captures that leave the king in check, a king
    taking a defended piece and x-ray attackers behind the first capturer are all handled.
    """
    target = board.piece_at(square)
    if target is None:
        return 0
    b = board.copy(stack=False)
    gains: List[int] = []          # gains[i] = material won by the i-th capture in the swap
    on_square = PIECE_VALUE[target.piece_type] or 100
    while True:
        cap = _cheapest_capture(b, square)
        if cap is None:
            break
        attacker_value, mv = cap
        gain = on_square
        if mv.promotion is not None:
            gain += PIECE_VALUE[chess.QUEEN] - 1
            attacker_value = PIECE_VALUE[chess.QUEEN]
        gains.append(gain)
        on_square = attacker_value
        b.push(mv)
    # Back up through the swap list: each side may stop capturing when it no longer pays.
    score = 0
    for g in reversed(gains):
        score = max(0, g - score)
    return score


def sacrifice_size(board: chess.Board, move: chess.Move, include_pawns: bool = False) -> int:
    """Net material the mover gives up with `move` (0 if none), counting what the move captured.

    Looks at the moved piece and every other piece of the mover that the move leaves en prise,
    and counts only material that was not already lost before the move: a piece that was
    attacked where it stood and steps onto another attacked square is not a fresh sacrifice.
    Pawns count only with `include_pawns` (gambits); Brilliant needs a real piece.
    """
    mover = board.turn
    captured = board.piece_at(move.to_square)
    if board.is_en_passant(move):
        captured_value = 1
    else:
        captured_value = PIECE_VALUE[captured.piece_type] if captured else 0
    if move.promotion:
        captured_value += PIECE_VALUE[move.promotion] - 1   # only a pawn was invested
    after = board.copy(stack=False)
    after.push(move)
    worst = 0
    for s in chess.SquareSet(after.occupied_co[mover]):
        piece = after.piece_at(s)
        if piece is None or piece.piece_type == chess.KING:
            continue
        if piece.piece_type == chess.PAWN and not include_pawns:
            continue
        loss = see(after, s)  # opponent is to move in `after`
        if not loss:
            continue
        origin = move.from_square if s == move.to_square else s
        already = see_for_opponent(board, origin, mover)
        worst = max(worst, loss - already)
    return max(0, worst - captured_value)


def see_for_opponent(board: chess.Board, square: chess.Square, mover: chess.Color) -> int:
    """SEE on `square` as if the opponent of `mover` were to move."""
    b = board.copy(stack=False)
    b.turn = not mover
    b.ep_square = None
    return see(b, square)


def gives_mate(board: chess.Board, move: chess.Move, after: "PositionEval",
               same: Optional["Line"]) -> bool:
    """True if `move` mates now or keeps a forced mate for the mover."""
    if same is not None and same.mate is not None:
        return same.mate > 0
    b = board.copy(stack=False)
    b.push(move)
    if b.is_checkmate():
        return True
    reply = after.lines[0] if after.lines else None
    return reply is not None and reply.mate is not None and reply.mate < 0


def hanging_pieces(board: chess.Board, color: chess.Color) -> List[chess.Square]:
    """Non-pawn pieces of `color` that can be won: undefended, or attacked by something cheaper."""
    result = []
    for sq in chess.SquareSet(board.occupied_co[color]):
        piece = board.piece_at(sq)
        if piece is None or piece.piece_type in (chess.PAWN, chess.KING):
            continue
        attackers = board.attackers(not color, sq)
        if not attackers:
            continue
        defenders = board.attackers(color, sq)
        cheapest = min(PIECE_VALUE[board.piece_at(a).piece_type] or 100 for a in attackers)
        if not defenders or cheapest < PIECE_VALUE[piece.piece_type]:
            result.append(sq)
    return result


# ---------------- classification ----------------

@dataclass
class MoveReview:
    ply: int
    color: str
    san: str
    uci: str
    fen_before: str
    cls: str
    ep_loss: float
    ep_best: float
    ep_played: float
    best_uci: Optional[str]
    best_san: Optional[str]
    best_pv_san: List[str]
    reply_pv_san: List[str]      # opponent's best continuation after the played move
    accuracy: float = 100.0
    sacrifice: int = 0           # net material offered, pawns included (sacrifice journal)

    def to_json(self) -> Dict:
        return {
            "ply": self.ply, "color": self.color, "san": self.san, "uci": self.uci,
            "fen_before": self.fen_before, "class": self.cls,
            "ep_loss": round(self.ep_loss, 4), "ep_best": round(self.ep_best, 4),
            "ep_played": round(self.ep_played, 4),
            "best_uci": self.best_uci, "best_san": self.best_san,
            "best_pv_san": self.best_pv_san, "reply_pv_san": self.reply_pv_san,
            "accuracy": round(self.accuracy, 1),
            "sacrifice": self.sacrifice,
        }


def band(loss: float) -> str:
    if loss <= 0.0:
        return "best"
    if loss <= 0.02:
        return "excellent"
    if loss <= 0.05:
        return "good"
    if loss <= 0.10:
        return "inaccuracy"
    if loss <= 0.20:
        return "mistake"
    return "blunder"


def pv_to_san(board: chess.Board, moves: Sequence[chess.Move], limit: int = 8) -> List[str]:
    b = board.copy(stack=False)
    out = []
    for mv in moves[:limit]:
        if mv not in b.legal_moves:
            break
        out.append(b.san(mv))
        b.push(mv)
    return out


def classify_move(
    board: chess.Board,
    move: chess.Move,
    before: PositionEval,
    after: PositionEval,
    prev_move: Optional[chess.Move],
    prev_class: Optional[str],
    in_book: bool,
) -> Tuple[str, float, float, float]:
    """Return (class, ep_loss, ep_best, ep_played) for `move` played in `board`."""
    mover = board.turn
    legal_count = board.legal_moves.count()
    best = before.lines[0] if before.lines else None
    ep_best = expected_points(before.best_cp)

    # Score of the played move from the mover's side. Prefer the MultiPV line for the same
    # move (same search) over the next position's eval, which can differ by search noise.
    same = next((l for l in before.lines if l.move == move), None)
    played_cp = same.cp if same is not None else -after.best_cp
    ep_played = expected_points(played_cp)
    is_top = best is not None and best.move == move
    loss = 0.0 if is_top else max(0.0, ep_best - ep_played)

    if in_book:
        return "book", loss, ep_best, ep_played
    if legal_count == 1:
        return "forced", loss, ep_best, ep_played

    second = before.lines[1] if len(before.lines) > 1 else None
    ep_second = expected_points(second.cp) if second is not None else None
    # Best alternative to the move actually played.
    alt = second if is_top else best
    ep_alt = expected_points(alt.cp) if alt is not None else None

    if loss <= 0.02:
        # Brilliant: a sound sacrifice of at least a minor piece's worth (net >= 2 points),
        # taken or declined, while not losing and not already completely winning.
        already_won = ep_alt is not None and ep_alt >= 0.97
        if ep_played >= 0.45 and not already_won and sacrifice_size(board, move) >= 2:
            return "brilliant", loss, ep_best, ep_played

        is_recapture = (prev_move is not None and board.is_capture(move)
                        and move.to_square == prev_move.to_square)
        # Great is rare on chess.com: the only move that keeps the result, or the one move that
        # punishes a real error. Not when every reasonable move already wins.
        gap = (ep_played - ep_alt) if ep_alt is not None else 0.0
        decisive = ep_alt is not None and ep_alt < 0.85
        only_move = is_top and gap >= 0.15
        punishes = prev_class in ("mistake", "blunder", "miss") and is_top and gap >= 0.10
        if not is_recapture and decisive and (only_move or punishes):
            return "great", loss, ep_best, ep_played

    cls = band(loss)
    # "Best" is the engine's move, or one its own MultiPV search scored exactly as high. A move
    # outside the MultiPV whose next-position eval happens to match (search noise) is Excellent.
    if cls == "best" and not is_top and (same is None or best is None or same.cp < best.cp):
        cls = "excellent"

    # Missed mate: a short forced mate was on the board and the move gives it up, however
    # winning the position stays. chess.com counts these as Misses.
    best_mate = best.mate if best is not None and best.mate is not None and best.mate > 0 else None
    if best_mate is not None and best_mate <= 3 and not gives_mate(board, move, after, same):
        return "miss", loss, ep_best, ep_played

    # Miss: opponent just erred, the best reply kept us winning, our move threw it back.
    if prev_class in ("inaccuracy", "mistake", "blunder", "miss") \
            and cls in ("inaccuracy", "mistake", "blunder") \
            and ep_best >= 0.70 and ep_played <= 0.60:
        return "miss", loss, ep_best, ep_played

    # Opening gambit: an early pawn or minor-piece sacrifice that keeps a playable game (opens
    # the king, gains tempi) is a plan, not an error. Engines undervalue it because they ignore
    # how hard it is to defend. A blunder (> 0.20 expected points) is never excused this way.
    if (cls in ("inaccuracy", "mistake") and board.fullmove_number <= 12 and ep_played >= 0.30
            and 1 <= sacrifice_size(board, move, include_pawns=True) <= 3):
        return "good", loss, ep_best, ep_played

    if cls == "blunder":
        b_after = board.copy(stack=False)
        b_after.push(move)
        reply = after.lines[0] if after.lines else None
        allows_mate = reply is not None and reply.mate is not None and reply.mate > 0
        start, end, _ = balance_along(b_after, reply.pv if reply else [], mover)
        loses_material = end < material_balance(board, mover)
        if not (allows_mate or loses_material):
            cls = "mistake"
    return cls, loss, ep_best, ep_played


# ---------------- accuracy (Lichess) ----------------

def move_accuracy(win_before: float, win_after: float) -> float:
    """Per-move accuracy from the mover's win% before and after (0..100 each)."""
    if win_after >= win_before:
        return 100.0
    diff = win_before - win_after
    raw = 103.1668100711649 * math.exp(-0.04354415386753951 * diff) - 3.166924740191411
    return max(0.0, min(100.0, raw + 1))


def _stdev(xs: Sequence[float]) -> float:
    m = sum(xs) / len(xs)
    return math.sqrt(sum((x - m) ** 2 for x in xs) / len(xs))


def game_accuracy(white_cps: Sequence[int], white_starts: bool = True) -> Dict[str, Optional[float]]:
    """Lichess game accuracy. `white_cps` = eval after each move, from White's side."""
    if not white_cps:
        return {"white": None, "black": None}
    wins = [win_pct(15)] + [win_pct(cp) for cp in white_cps]   # 15 = Lichess initial eval
    window = max(2, min(8, len(white_cps) // 10))
    windows = [wins[:window]] * max(0, min(window, len(wins)) - 2)
    windows += [wins[i:i + window] for i in range(0, len(wins) - window + 1)]
    weights = [max(0.5, min(12.0, _stdev(w))) for w in windows]

    per: Dict[str, List[Tuple[float, float]]] = {"white": [], "black": []}
    for i in range(len(wins) - 1):
        prev, nxt = wins[i], wins[i + 1]
        white_to_move = (i % 2 == 0) == white_starts
        if white_to_move:
            acc = move_accuracy(prev, nxt)
            per["white"].append((acc, weights[i] if i < len(weights) else weights[-1]))
        else:
            acc = move_accuracy(100 - prev, 100 - nxt)
            per["black"].append((acc, weights[i] if i < len(weights) else weights[-1]))

    out: Dict[str, Optional[float]] = {}
    for color, items in per.items():
        if not items:
            out[color] = None
            continue
        weighted = sum(a * w for a, w in items) / sum(w for _, w in items)
        harmonic = len(items) / sum(1 / max(1.0, a) for a, _ in items)
        out[color] = round((weighted + harmonic) / 2, 1)
    return out
