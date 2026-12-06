"""Sacrifice journal / brilliant archive tests on a throwaway database."""
import json
import tempfile
import unittest
from pathlib import Path

import chess

from hub import db, engine, journal, review
from hub.review import Line, PositionEval

# 1.e4 e5 2.f4 (King's Gambit, a pawn) exf4 3.Bc4 Nc6 4.Bxf7+ (a bishop for a pawn) Kxf7
SANS = ["e4", "e5", "f4", "exf4", "Bc4", "Nc6", "Bxf7+", "Kxf7"]
GAME_ID = "lichess:test1"


def _review_for(sans):
    """Build a review where every played move is the engine's top move at +0.30."""
    board = chess.Board()
    moves, boards = [], [board.copy()]
    for s in sans:
        mv = board.parse_san(s)
        moves.append(mv)
        board.push(mv)
        boards.append(board.copy())
    evals = [PositionEval(lines=[Line(move=mv, cp=30, mate=None, pv=[mv])]) for mv in moves]
    evals.append(PositionEval(lines=[Line(move=next(iter(board.legal_moves)), cp=-30, mate=None, pv=[])]))
    return engine.build_review(moves, boards, evals)


class JournalTest(unittest.TestCase):
    def setUp(self):
        # No opening book: with the TSVs downloaded, 2.f4 would be graded Book and left out.
        self._book = engine._book
        engine._book = set()
        self.tmp = tempfile.TemporaryDirectory()
        db.DB_PATH = Path(self.tmp.name) / "t.db"
        db._local.conn = None
        db.conn().execute(
            """INSERT INTO games (id, site, pgn, white, black, result, user_color, end_time, opening)
               VALUES (?, 'lichess', ?, 'me', 'them', '1-0', 'white', 1000, 'King''s Gambit')""",
            (GAME_ID, "1. " + " ".join(SANS)),
        )
        db.save_analysis(GAME_ID, _review_for(SANS))

    def tearDown(self):
        engine._book = self._book
        db.conn().close()
        db._local.conn = None
        self.tmp.cleanup()

    def test_own_brilliant_and_gambit_are_listed(self):
        res = journal.entries()
        got = {(e["san"], e["kind"]) for e in res["entries"]}
        self.assertEqual(got, {("f4", "sacrifice"), ("Bxf7+", "brilliant")})
        self.assertEqual(res["counts"]["brilliant"], 1)
        self.assertEqual(res["counts"]["sacrifice"], 1)
        bxf7 = next(e for e in res["entries"] if e["san"] == "Bxf7+")
        self.assertEqual((bxf7["ply"], bxf7["move_number"], bxf7["sacrifice"]), (7, 4, 2))
        self.assertEqual(bxf7["game"]["opening"], "King's Gambit")

    def test_filters(self):
        self.assertEqual([e["san"] for e in journal.entries("brilliant")["entries"]], ["Bxf7+"])
        self.assertEqual([e["san"] for e in journal.entries("sacrifice")["entries"]], ["f4"])
        self.assertEqual(journal.entries("starred")["entries"], [])
        with self.assertRaises(ValueError):
            journal.entries("nope")

    def test_note_and_star_survive_partial_updates(self):
        journal.save_note(GAME_ID, 7, note="Opened the king for the attack")
        journal.save_note(GAME_ID, 7, starred=True)          # keeps the note
        e = next(e for e in journal.entries()["entries"] if e["ply"] == 7)
        self.assertEqual((e["note"], e["starred"]), ("Opened the king for the attack", True))
        self.assertEqual(journal.entries("starred")["counts"]["noted"], 1)

    def test_starred_ordinary_move_is_kept_until_cleared(self):
        journal.save_note(GAME_ID, 1, starred=True)          # 1.e4, not a sacrifice
        e = next(e for e in journal.entries()["entries"] if e["ply"] == 1)
        self.assertEqual(e["kind"], "saved")
        journal.save_note(GAME_ID, 1, starred=False)
        self.assertNotIn(1, [e["ply"] for e in journal.entries()["entries"]])

    def test_bad_move_raises(self):
        with self.assertRaises(KeyError):
            journal.save_note(GAME_ID, 99, note="x")
        with self.assertRaises(KeyError):
            journal.save_note("lichess:missing", 1, note="x")

    def test_old_review_is_regraded(self):
        data = db.get_analysis(GAME_ID)
        data["version"] = review.REVIEW_VERSION - 1
        for m in data["moves"]:
            m.pop("sacrifice")
        db.save_analysis(GAME_ID, data)
        self.assertEqual(len(journal.entries()["entries"]), 2)
        self.assertEqual(db.get_analysis(GAME_ID)["version"], review.REVIEW_VERSION)

    def test_note_survives_regrade(self):
        journal.save_note(GAME_ID, 3, note="Gambit for the f-file")
        data = db.get_analysis(GAME_ID)
        data["version"] = review.REVIEW_VERSION - 1
        db.save_analysis(GAME_ID, data)
        e = next(e for e in journal.entries()["entries"] if e["ply"] == 3)
        self.assertEqual(e["note"], "Gambit for the f-file")


class RegradeJobTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        db.DB_PATH = Path(self.tmp.name) / "t.db"
        db._local.conn = None
        db.conn().execute(
            "INSERT INTO games (id, site, pgn, user_color) VALUES (?, 'lichess', ?, 'white')",
            (GAME_ID, "1. " + " ".join(SANS)),
        )
        data = _review_for(SANS)
        data["version"] = review.REVIEW_VERSION - 1
        db.save_analysis(GAME_ID, data)

    def tearDown(self):
        db.conn().close()
        db._local.conn = None
        self.tmp.cleanup()

    def test_regrade_job_updates_stale_reviews(self):
        from hub import jobs
        self.assertEqual(db.stale_analysis_ids(review.REVIEW_VERSION), [GAME_ID])
        job_id = db.create_job("regrade")
        jobs._run_regrade(job_id)
        self.assertEqual(db.stale_analysis_ids(review.REVIEW_VERSION), [])
        self.assertEqual(db.get_analysis(GAME_ID)["version"], review.REVIEW_VERSION)
        job = next(j for j in db.recent_jobs() if j["id"] == job_id)
        self.assertEqual((job["status"], job["message"]), ("done", "1 reviews re-graded"))


class KindTest(unittest.TestCase):
    def m(self, **kw):
        base = {"class": "best", "sacrifice": 0, "san": "Nf3", "ep_played": 0.5}
        base.update(kw)
        return base

    def test_hung_piece_is_not_a_sacrifice(self):
        self.assertIsNone(journal.kind_of(self.m(**{"class": "blunder"}, sacrifice=3, san="Ng5", ep_played=0.2)))

    def test_unsound_forcing_sacrifice_is_kept(self):
        self.assertEqual(journal.kind_of(self.m(**{"class": "mistake"}, sacrifice=2, san="Nxf7", ep_played=0.25)),
                         "sacrifice")

    def test_unsound_pawn_gambit_is_left_out(self):
        self.assertIsNone(journal.kind_of(self.m(**{"class": "mistake"}, sacrifice=1, san="f4")))

    def test_book_gambit_is_left_out(self):
        self.assertIsNone(journal.kind_of(self.m(**{"class": "book"}, sacrifice=1, san="f4")))


if __name__ == "__main__":
    unittest.main()
