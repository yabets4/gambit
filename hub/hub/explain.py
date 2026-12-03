"""Explain a reviewed move. Stockfish decides; the LLM only puts the engine facts into words.

Pipeline: facts in plain English (code) -> template text (code) -> LLM coach wording -> validator.
The validator drops any sentence that names a move not present in the facts.
"""
from __future__ import annotations

import math
import re
from typing import Any, Dict, List, Optional, Set

import chess
import requests

from . import review
from .config import load_settings

SAN_RE = re.compile(r"\b(O-O-O|O-O|[KQRBN][a-h]?[1-8]?x?[a-h][1-8]|[a-h]x[a-h][1-8](?:=[QRBN])?|[a-h][1-8]=[QRBN])[+#]?")

CLASS_WORDS = {
    "brilliant": "a brilliant move (a sound sacrifice)",
    "great": "a great move (the only good move, or punishing a mistake)",
    "best": "the engine's best move", "excellent": "an excellent move", "good": "a good move",
    "book": "a known opening move", "forced": "the only legal move",
    "inaccuracy": "an inaccuracy", "mistake": "a mistake", "miss": "a missed chance",
    "blunder": "a blunder",
}
PIECE = {chess.PAWN: "pawn", chess.KNIGHT: "knight", chess.BISHOP: "bishop",
         chess.ROOK: "rook", chess.QUEEN: "queen", chess.KING: "king"}
VALUE = review.PIECE_VALUE


def _pawns(ep: float) -> str:
    """Expected points as a rough pawn advantage for wording."""
    if ep >= 0.999:
        return "winning"
    if ep <= 0.001:
        return "losing"
    cp = -math.log((1 / ep) - 1) / review.LICHESS_K      # inverse of ep = 1/(1+exp(-k*cp))
    return f"{cp / 100:+.1f}"


# ---------------- turning engine output into plain facts ----------------

_owner_ctx: Dict[str, Optional[str]] = {"user": None}


def owner(color: chess.Color) -> str:
    """'your' / 'their' when we know which side the user played, else 'White's' / 'Black's'."""
    user = _owner_ctx["user"]
    if user is None:
        return "White's" if color == chess.WHITE else "Black's"
    return "your" if (color == chess.WHITE) == (user == "white") else "their"


def describe_move(board: chess.Board, move: chess.Move) -> str:
    """'Nxe5' -> 'your knight takes their pawn on e5'."""
    mover = board.turn
    if board.is_castling(move):
        return f"{owner(mover)} king castles " + ("kingside" if chess.square_file(move.to_square) == 6 else "queenside")
    piece = board.piece_at(move.from_square)
    name = f"{owner(mover)} {PIECE[piece.piece_type] if piece else 'piece'}"
    to = chess.square_name(move.to_square)
    if board.is_en_passant(move):
        text = f"{owner(mover)} pawn takes en passant on {to}"
    elif board.is_capture(move):
        victim = board.piece_at(move.to_square)
        text = f"{name} takes {owner(not mover)} {PIECE[victim.piece_type]} on {to}"
    else:
        text = f"{name} from {chess.square_name(move.from_square)} to {to}"
    if move.promotion:
        text += f", promoting to a {PIECE[move.promotion]}"
    after = board.copy(stack=False)
    after.push(move)
    if after.is_checkmate():
        text += ", checkmate"
    elif after.is_check():
        text += ", with check"
    return text


def targets_of(board: chess.Board, square: chess.Square) -> List[str]:
    """Enemy pieces the piece on `square` attacks that are worth taking (king, higher value, or loose)."""
    piece = board.piece_at(square)
    if piece is None:
        return []
    out = []
    for t in board.attacks(square):
        victim = board.piece_at(t)
        if victim is None or victim.color == piece.color:
            continue
        loose = not board.attackers(victim.color, t)
        if victim.piece_type == chess.KING or VALUE[victim.piece_type] > VALUE[piece.piece_type] or loose:
            out.append(f"{owner(victim.color)} {PIECE[victim.piece_type]} on {chess.square_name(t)}")
    return out


def material_words(points: int) -> str:
    return {1: "a pawn", 2: "two pawns (or the exchange)", 3: "a minor piece", 5: "a rook",
            9: "the queen"}.get(points, f"about {points} points of material")


def phase(board: chess.Board) -> str:
    major_minor = sum(len(board.pieces(p, c)) for p in (chess.KNIGHT, chess.BISHOP, chess.ROOK, chess.QUEEN)
                      for c in (chess.WHITE, chess.BLACK))
    if board.fullmove_number <= 10:
        return "opening"
    return "endgame" if major_minor <= 6 else "middlegame"


def fact_packet(move: Dict[str, Any], user_color: Optional[str] = None) -> Dict[str, Any]:
    _owner_ctx["user"] = user_color
    board = chess.Board(move["fen_before"])
    mover = board.turn
    mover_name = "White" if mover == chess.WHITE else "Black"
    is_user = user_color == mover_name.lower()
    # Subject words for the side that moved, always from the user's point of view.
    if user_color:
        who, subj, subj_poss = (("You", "you", "your") if is_user
                                else ("Your opponent", "your opponent", "your opponent's"))
    else:
        who, subj, subj_poss = mover_name, mover_name, f"{mover_name}'s"
    played = chess.Move.from_uci(move["uci"])
    after = board.copy(stack=False)
    after.push(played)
    cls = move["class"]
    facts: List[str] = []

    facts.append(f"Game phase: {phase(board)}, move {board.fullmove_number}."
                 + (f" You play {user_color.capitalize()}." if user_color else ""))
    if user_color and not is_user:
        facts.append("This move was made by your opponent, not by you.")
    facts.append(f"{who} played {move['san']}: {describe_move(board, played)}.")
    facts.append(f"Stockfish rates it as {CLASS_WORDS.get(cls, cls)}.")
    wb, wa = round(move["ep_best"] * 100), round(move["ep_played"] * 100)
    if cls in ("inaccuracy", "mistake", "miss", "blunder"):
        facts.append(f"{subj_poss.capitalize()} winning chances dropped from {wb}% to {wa}%.")
    else:
        facts.append(f"{subj_poss.capitalize()} winning chances after the move: {wa}%.")

    # What the move itself does.
    hits = targets_of(after, played.to_square)
    if hits and not after.is_checkmate():
        facts.append(f"The moved piece now attacks: {', '.join(hits)}.")
    if board.is_castling(played):
        facts.append("Castling tucks the king away and connects the rooks.")
    elif board.fullmove_number <= 12 and board.piece_at(played.from_square) and \
            board.piece_at(played.from_square).piece_type in (chess.KNIGHT, chess.BISHOP) and \
            chess.square_rank(played.from_square) in (0, 7):
        facts.append("It develops a minor piece off the back rank.")
    sac = review.sacrifice_size(board, played)
    if sac >= 2:
        facts.append(f"It offers {material_words(sac)} as a sacrifice.")
    hanging = [f"{owner(mover)} {PIECE[after.piece_at(s).piece_type]} on {chess.square_name(s)}"
               for s in review.hanging_pieces(after, mover)]
    if hanging and cls not in ("brilliant",):
        facts.append(f"After the move these pieces can be won: {', '.join(hanging)}.")

    # The opponent's best answer (the punishment, or the expected reply).
    reply_san = move.get("reply_pv_san", [])
    reply_line = _line_moves(after, reply_san)
    if reply_line:
        first = reply_line[0]
        desc = describe_move(after, first)
        after2 = after.copy(stack=False)
        after2.push(first)
        punish = cls in ("inaccuracy", "mistake", "miss", "blunder")
        if user_color and not is_user:
            label = "Your best answer (to punish it)" if punish else "Your best answer"
        else:
            label = "The opponent's punishing reply" if punish else "The opponent's best reply"
        recapture = board.is_capture(played) and first.to_square == played.to_square and after.is_capture(first)
        # They take, and the next move in the line takes back on the same square: an exchange.
        exchange = (after.is_capture(first) and len(reply_line) > 1 and reply_line[1].to_square == first.to_square
                    and after2.is_capture(reply_line[1]))
        note = " (a recapture, so material is traded)" if recapture else \
            " (then it is taken back on the same square: an exchange, not a free capture)" if exchange else ""
        facts.append(f"{label} is {reply_san[0]}: {desc}{note}.")
        reply_hits = targets_of(after2, first.to_square)
        if len(reply_hits) >= 2:
            facts.append(f"That reply is a double attack (fork) on: {', '.join(reply_hits)}.")
        elif reply_hits:
            facts.append(f"That reply attacks: {', '.join(reply_hits)}.")
        start, end, mated = review.balance_along(after, reply_line, mover)
        lost = review.material_balance(board, mover) - end
        if mated:
            facts.append(f"The engine line ends in checkmate against {subj}.")
        elif lost >= 1 and cls in ("inaccuracy", "mistake", "miss", "blunder"):
            facts.append(f"Following the engine line, {subj} {'lose' if subj == 'you' else 'loses'} "
                         f"{material_words(lost)}.")
        facts.append("Engine continuation: " + " ".join(reply_san[:6]) + ".")

    # The better alternative.
    best_san = move.get("best_san")
    if best_san and best_san != move["san"] and cls not in ("book", "forced"):
        best_line = _line_moves(board, move.get("best_pv_san", []))
        if best_line:
            facts.append(f"Stockfish's best move was {best_san}: {describe_move(board, best_line[0])}.")
            b2 = board.copy(stack=False)
            b2.push(best_line[0])
            best_hits = targets_of(b2, best_line[0].to_square)
            if best_hits:
                facts.append(f"{best_san} would attack: {', '.join(best_hits)}.")
            s2, e2, m2 = review.balance_along(board, best_line, mover)
            gain = e2 - review.material_balance(board, mover)
            if m2:
                facts.append(f"The best line leads to checkmate for {subj}.")
            elif gain >= 1:
                facts.append(f"The best line wins {material_words(gain)} for {subj}.")
            facts.append("Best line: " + " ".join(move.get("best_pv_san", [])[:6]) + ".")

    return {
        "facts": facts,
        "is_user": is_user,
        "move": move["san"], "class": cls,
        "engine_best": best_san,
        "engine_line": move.get("best_pv_san", [])[:6],
        "opponent_best_reply_line": reply_san[:6],
    }


def _line_moves(board: chess.Board, sans: List[str]) -> List[chess.Move]:
    b = board.copy(stack=False)
    out = []
    for s in sans:
        try:
            mv = b.parse_san(s)
        except ValueError:
            break
        out.append(mv)
        b.push(mv)
    return out


def allowed_moves(packet: Dict[str, Any]) -> Set[str]:
    allowed = {packet["move"]}
    if packet.get("engine_best"):
        allowed.add(packet["engine_best"])
    allowed.update(packet.get("engine_line", []))
    allowed.update(packet.get("opponent_best_reply_line", []))
    return {m.rstrip("+#") for m in allowed}


def template_text(p: Dict[str, Any]) -> str:
    """Code-only explanation: always correct, used as fallback and shown under the coach text."""
    keep = [f for f in p["facts"] if not f.startswith(("Game phase", "Engine continuation", "Best line"))]
    return " ".join(keep)


SQUARE_RE = re.compile(r"\b[a-h][1-8]\b")
NUMBER_RE = re.compile(r"\b\d+(?:\.\d+)?%?")
# Tactical / verdict words: a sentence may use one only if the facts support it.
CLAIMS = {
    r"\bfork": ("fork", "double attack"),
    r"double attack": ("fork", "double attack"),
    r"\bpin(s|ned|ning)?\b": ("pin",),
    r"\bskewer": ("skewer",),
    r"\b(check)?mate\b|\bcheckmat": ("checkmate",),
    r"\bsacrific": ("sacrifice",),
    r"\btrap": ("trap",),
    r"\bdiscovered": ("discovered",),
    r"\bdraw": ("draw",),
    r"\bbrilliant": ("brilliant",),
    r"\bblunder": ("blunder",),
    r"\bmistake": ("mistake",),
    r"\binaccura": ("inaccuracy",),
    r"\bhang(s|ing)?\b|\bloose\b|\bundefended": ("can be won", "hanging"),
    r"\bwins? (a|the) (queen|rook)": ("the queen", "a rook"),
    r"\b(gain|win|won|lose|lost|losing|gaining|winning) (a|the|an) (piece|knight|bishop|minor)": ("a minor piece",),
    r"\b(gain|win|won|lose|lost|losing|gaining|winning) (a|the) pawn": ("a pawn", "two pawns"),
}


WRONG_OWNER_RE = re.compile(r"\byou (played|made|chose|went for|blundered)\b|\byour (move|mistake|blunder)\b")


def validate(text: str, allowed: Set[str], facts_text: str = "", opponent_move: bool = False) -> str:
    """Keep only sentences whose moves, squares, numbers and tactical claims all appear in the facts.

    Without `facts_text` only move names are checked.
    """
    facts_l = facts_text.lower()
    fact_squares = set(SQUARE_RE.findall(facts_text))
    fact_numbers = set(NUMBER_RE.findall(facts_text))
    sentences = re.split(r"(?<=[.!?])\s+", text.strip())
    kept = []
    for s in sentences:
        mentioned = {m.group(1).rstrip("+#") for m in SAN_RE.finditer(s)}
        if not mentioned <= allowed:
            continue
        if facts_text:
            squares = set(SQUARE_RE.findall(s)) - {m[-2:] for m in mentioned}
            if not squares <= fact_squares:
                continue
            if not set(NUMBER_RE.findall(s)) <= fact_numbers:
                continue
            low = s.lower()
            if opponent_move and WRONG_OWNER_RE.search(low):
                continue
            if any(re.search(pat, low) and not any(w in facts_l for w in need) for pat, need in CLAIMS.items()):
                continue
        kept.append(s)
    return " ".join(kept).strip()


SYSTEM_PROMPT = """You are Coach, a warm and sharp chess coach for an ambitious, attacking club player.
You get FACTS computed by the Stockfish engine about one move. Turn them into a short spoken-style explanation.

Write 3 to 5 sentences of natural prose (no lists, no headings, no quotes):
1. Say plainly what the move did and how good it was.
2. Give the concrete reason from the facts: the fork, the loose piece, the material lost, the mate, the attack.
3. Say what the better idea was and why it works, if the facts give one.
4. End with one short, memorable takeaway the player can use in future games.

Rules: talk to the player as "you" when the facts say "You"; use ONLY the facts; never invent moves, pieces,
squares, threats or evaluations; write moves exactly as they appear in the facts (like Nf3 or Qxd4).
Be lively and encouraging, never robotic. For good moves, celebrate briefly and explain the idea."""


def llm_text(packet: Dict[str, Any]) -> Optional[str]:
    s = load_settings()
    facts = "\n".join(f"- {f}" for f in packet["facts"])
    options: Dict[str, Any] = {"temperature": 0.4, "top_p": 0.9, "num_ctx": 2048, "num_predict": 220}
    if int(s.get("ollama_gpu_layers", -1)) >= 0:
        options["num_gpu"] = int(s["ollama_gpu_layers"])
    try:
        r = requests.post(
            s["ollama_url"].rstrip("/") + "/api/chat",
            json={
                "model": s["ollama_model"], "stream": False, "keep_alive": "15m",
                "options": options,
                "messages": [
                    {"role": "system", "content": SYSTEM_PROMPT},
                    {"role": "user", "content": "FACTS:\n" + facts},
                ],
            },
            timeout=180,
        )
        r.raise_for_status()
        return r.json()["message"]["content"]
    except Exception:
        return None


def explain(move: Dict[str, Any], use_llm: bool = True, user_color: Optional[str] = None) -> Dict[str, Any]:
    packet = fact_packet(move, user_color)
    allowed = allowed_moves(packet)
    template = template_text(packet)
    coach: Optional[str] = None
    dropped = False
    if use_llm:
        raw = llm_text(packet)
        if raw:
            coach = validate(raw, allowed, " ".join(packet["facts"]),
                             opponent_move=bool(user_color) and not packet["is_user"])
            dropped = coach != raw.strip()
            if len(coach) < 20:
                coach = None
    return {"facts": packet["facts"], "template": template, "coach": coach, "validator_dropped": dropped}


def ollama_status() -> Dict[str, Any]:
    s = load_settings()
    try:
        r = requests.get(s["ollama_url"].rstrip("/") + "/api/tags", timeout=3)
        models: List[str] = [m["name"] for m in r.json().get("models", [])]
        return {"running": True, "model": s["ollama_model"], "model_installed": s["ollama_model"] in models,
                "models": models}
    except Exception:
        return {"running": False, "model": s["ollama_model"], "model_installed": False, "models": []}
