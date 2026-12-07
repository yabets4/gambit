"""Stockfish tool for the coding-agent coach. The agent may run only this script.

  python sf.py eval  "<fen>"                 evaluation + best line
  python sf.py lines "<fen>" [n]             top n candidate moves with lines (default 3)
  python sf.py play  "<fen>" <san> [san...]  play moves (SAN), show the resulting FEN and eval
  python sf.py check "<fen>" <san>           how much a move loses versus the best move
  python sf.py legal "<fen>"                 list legal moves
  python sf.py explorer "<fen>"              what masters played here (Lichess masters database)

Evaluations are from White's side in pawns (+1.00 = White a pawn up). M3 = mate in 3.
"""
import sys
from pathlib import Path

HUB = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(HUB))

import chess  # noqa: E402
import chess.engine  # noqa: E402

from hub import config  # noqa: E402

NODES = 600_000


def fmt(score: chess.engine.PovScore) -> str:
    w = score.white()
    if w.is_mate():
        m = w.mate()
        return f"M{m}" if m > 0 else f"-M{-m}"
    return f"{w.score() / 100:+.2f}"


def board_of(fen: str) -> chess.Board:
    try:
        return chess.Board(fen)
    except ValueError as e:
        sys.exit(f"bad FEN: {e}")


def analyse(eng, board, n):
    infos = eng.analyse(board, chess.engine.Limit(nodes=NODES), multipv=n)
    return infos if isinstance(infos, list) else [infos]


def explorer(board: chess.Board) -> None:
    import requests
    s = config.load_settings()
    headers = {"User-Agent": config.USER_AGENT}
    out = []
    try:
        r = requests.get("https://explorer.lichess.ovh/masters", params={"fen": board.fen(), "moves": 8},
                         headers=headers, timeout=20)
        r.raise_for_status()
        out.append(("masters", r.json()))
    except Exception as e:
        print(f"masters database unavailable: {e}")
    token = s.get("lichess_token")
    if token:
        try:
            r = requests.get("https://explorer.lichess.ovh/lichess",
                             params={"fen": board.fen(), "moves": 8, "speeds": "blitz,rapid,classical",
                                     "ratings": "1600,1800,2000,2200"},
                             headers={**headers, "Authorization": f"Bearer {token}"}, timeout=20)
            r.raise_for_status()
            out.append(("lichess 1600-2200", r.json()))
        except Exception as e:
            print(f"lichess database unavailable: {e}")
    for name, d in out:
        total = d.get("white", 0) + d.get("draws", 0) + d.get("black", 0)
        op = (d.get("opening") or {}).get("name")
        print(f"[{name}] {total} games" + (f", opening: {op}" if op else ""))
        for m in d.get("moves", []):
            n = m["white"] + m["draws"] + m["black"]
            if not n:
                continue
            print(f"  {m['san']:7} {n:7} games  {100 * n / max(1, total):4.0f}%  "
                  f"W {100 * m['white'] / n:3.0f}% D {100 * m['draws'] / n:3.0f}% B {100 * m['black'] / n:3.0f}%")


def main() -> None:
    if len(sys.argv) < 3:
        print(__doc__)
        return
    cmd, fen, rest = sys.argv[1], sys.argv[2], sys.argv[3:]
    board = board_of(fen)
    if cmd == "legal":
        print(" ".join(sorted(board.san(m) for m in board.legal_moves)))
        return
    if cmd == "explorer":
        explorer(board)
        return
    eng = chess.engine.SimpleEngine.popen_uci(config.find_stockfish(config.load_settings()))
    eng.configure({"Threads": 2, "Hash": 128})
    try:
        if cmd in ("eval", "lines"):
            n = 1 if cmd == "eval" else max(1, min(5, int(rest[0]) if rest else 3))
            for i, info in enumerate(analyse(eng, board, n), 1):
                pv = info.get("pv", [])[:10]
                print(f"{i}. {board.san(pv[0]) if pv else '-'}  eval {fmt(info['score'])}  line: {board.variation_san(pv)}")
        elif cmd == "play":
            for san in rest:
                try:
                    board.push_san(san)
                except ValueError:
                    sys.exit(f"illegal move {san} in {board.fen()}")
            print(f"fen: {board.fen()}")
            if board.is_game_over():
                print(f"game over: {board.result()}")
                return
            info = analyse(eng, board, 1)[0]
            pv = info.get("pv", [])[:10]
            print(f"eval {fmt(info['score'])}  best: {board.variation_san(pv)}")
        elif cmd == "check":
            if not rest:
                sys.exit("give a move")
            best = analyse(eng, board, 1)[0]
            try:
                mv = board.parse_san(rest[0])
            except ValueError:
                sys.exit(f"illegal move {rest[0]}")
            after = board.copy()
            after.push(mv)
            info = analyse(eng, after, 1)[0]
            print(f"best {board.san(best['pv'][0])} eval {fmt(best['score'])}; "
                  f"{rest[0]} eval {fmt(info['score'])}; reply line: {after.variation_san(info.get('pv', [])[:8])}")
        else:
            print(__doc__)
    finally:
        eng.quit()


if __name__ == "__main__":
    main()
