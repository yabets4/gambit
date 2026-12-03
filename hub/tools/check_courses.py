"""Vet the built-in courses with Stockfish.

For every line: SAN must be legal, the user's moves must not throw away more than THRESH
centipawns versus Stockfish's best, and the final position is reported.
Usage: .venv\\Scripts\\python tools\\check_courses.py [file.pgn ...] [--nodes N]
"""
import io
import json
import sys
from pathlib import Path

import chess
import chess.engine
import chess.pgn

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
from hub import config  # noqa: E402

COURSES = Path(__file__).resolve().parent.parent / "hub" / "courses"
THRESH = 90


def main() -> None:
    args = sys.argv[1:]
    nodes = 400_000
    if "--nodes" in args:
        i = args.index("--nodes")
        nodes = int(args[i + 1])
        del args[i:i + 2]
    manifest = json.loads((COURSES / "courses.json").read_text(encoding="utf-8"))
    colors = {c["file"]: c["color"] for c in manifest}
    files = args or [c["file"] for c in manifest]
    eng = chess.engine.SimpleEngine.popen_uci(config.find_stockfish(config.load_settings()))
    eng.configure({"Threads": 3, "Hash": 256})
    cache = {}

    def score(board: chess.Board) -> int:
        """Eval in centipawns from White's side."""
        key = board.epd()
        if key not in cache:
            info = eng.analyse(board, chess.engine.Limit(nodes=nodes))
            cache[key] = info["score"].white().score(mate_score=10000)
        return cache[key]

    problems = 0
    for f in files:
        color = colors.get(Path(f).name, "white")
        sign = 1 if color == "white" else -1
        text = (COURSES / Path(f).name).read_text(encoding="utf-8")
        stream = io.StringIO(text)
        n = 0
        seen_user = {}
        while True:
            g = chess.pgn.read_game(stream)
            if g is None:
                break
            n += 1
            title = g.headers.get("Event")
            if g.errors:
                print(f"[{f} #{n} {title}] PGN ERROR: {g.errors}")
                problems += 1
                continue
            board = g.board()
            moves = list(g.mainline_moves())
            for mv in moves:
                user = (board.turn == chess.WHITE) == (color == "white")
                if user:
                    key = board.epd()
                    if key in seen_user and seen_user[key] != mv.uci():
                        print(f"[{f} #{n} {title}] CONFLICT at {board.fen()}: {seen_user[key]} vs {mv.uci()}")
                        problems += 1
                    seen_user[key] = mv.uci()
                    before = score(board)
                    san = board.san(mv)
                    board.push(mv)
                    after = score(board)
                    drop = (before - after) * sign
                    if drop > THRESH:
                        print(f"[{f} #{n} {title}] ply {board.ply()} {san}: drops {drop} cp "
                              f"(best {before * sign:+}, after {after * sign:+})")
                        problems += 1
                else:
                    board.push(mv)
            end = score(board) * sign
            flag = "  <-- worse for you" if end < -80 else ""
            print(f"  {f} #{n:02d} {title[:24]:24} end {end:+5} cp  ({len(moves)} plies){flag}")
    eng.quit()
    print(f"\n{problems} problem(s)")


if __name__ == "__main__":
    main()
