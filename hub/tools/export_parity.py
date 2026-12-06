"""Export stored reviews for the Dart parity check (packages/chess_core/tool/parity_review.dart).

For each reviewed game: the PGN, the stored engine evaluations (`raw`) and what the Python rules
make of them today (`expected`, from engine.reclassify). The Book set is exported once, so both
sides grade with the same opening positions. No engine runs.

Usage: .venv\\Scripts\\python tools\\export_parity.py OUT.json [--limit N]
The file holds your games: keep it out of the repo.
"""
import argparse
import json
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
from hub import db, engine  # noqa: E402


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("out")
    ap.add_argument("--limit", type=int, default=0, help="at most N games (0 = all)")
    args = ap.parse_args()

    book = sorted(engine.book_positions() | engine.repertoire_positions())
    rows = db.conn().execute(
        "SELECT g.id, g.pgn, a.data FROM analyses a JOIN games g ON g.id = a.game_id "
        "WHERE json_extract(a.data, '$.raw') IS NOT NULL ORDER BY g.end_time DESC"
        + (f" LIMIT {int(args.limit)}" if args.limit else "")
    ).fetchall()
    games, skipped = [], 0
    for r in rows:
        old = json.loads(r["data"])
        try:
            expected = engine.reclassify(r["pgn"], old)
        except Exception as e:  # unreadable PGN etc.: Dart must refuse it too, but skip here
            skipped += 1
            print(f"skip {r['id']}: {e}", file=sys.stderr)
            continue
        games.append({"id": r["id"], "pgn": r["pgn"], "raw": old["raw"], "expected": expected})
    Path(args.out).write_text(json.dumps({"book": book, "games": games}), encoding="utf-8")
    print(f"exported {len(games)} games ({skipped} skipped), book {len(book)} positions -> {args.out}")


if __name__ == "__main__":
    main()
