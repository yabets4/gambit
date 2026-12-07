"""Opening trainer tests on a throwaway database."""
import json
import tempfile
import unittest
from pathlib import Path

from hub import db, fsrs, openings

PGN = """[Event "Chapter A"]
{ intro text }
1. e4 { centre } e5 2. Nf3 Nc6 3. Bc4 { [[Italian]] aim at f7 } *

[Event "Chapter A"]
1. e4 e5 2. Nf3 d6 { [[Philidor]] } 3. d4 *

[Event "Chapter B"]
1. e4 c5 2. d4 cxd4 3. c3 *
"""


class OpeningsTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        db.DB_PATH = Path(self.tmp.name) / "t.db"
        db._local.conn = None
        self.rep = openings.create_repertoire("Test", "white")
        openings.import_pgn(self.rep, PGN, source="course")

    def tearDown(self):
        db.conn().close()
        db._local.conn = None
        self.tmp.cleanup()

    def test_lines_and_chapters(self):
        d = openings.detail(self.rep)
        self.assertEqual([c["title"] for c in d["chapters"]], ["Chapter A", "Chapter B"])
        names = [ln["name"] for c in d["chapters"] for ln in c["lines"]]
        self.assertEqual(names[:2], ["Italian", "Philidor"])
        self.assertEqual(d["repertoire"]["lines"], 3)
        italian = next(n for n in d["nodes"] if n["san"] == "Bc4")
        self.assertEqual(italian["comment"], "aim at f7")   # title marker stripped

    def test_learn_then_review(self):
        item = openings.next_item(self.rep, "learn")
        self.assertEqual(item["mode"], "learn")
        self.assertEqual(item["name"], "Italian")
        users = [m for m in item["moves"] if m["user"]]
        self.assertEqual([m["san"] for m in users], ["e4", "Nf3", "Bc4"])
        openings.record(self.rep, "learn", [{"node_id": m["node_id"], "rating": 3} for m in users])
        self.assertIsNone(openings.next_item(self.rep, "review"))   # nothing due yet
        nxt = openings.next_item(self.rep, "learn")
        self.assertEqual(nxt["name"], "Philidor")
        self.assertTrue(nxt["moves"][0]["known"])                   # shared 1.e4 already learned
        # Make the cards due and ask for a review.
        db.conn().execute("UPDATE rep_cards SET due = 0")
        db.conn().commit()
        rev = openings.next_item(self.rep, "review")
        self.assertEqual(rev["leaf_id"], item["leaf_id"])
        self.assertTrue(all(m["due"] for m in rev["moves"] if m["user"]))

    def test_wrong_answer_comes_back_soon(self):
        item = openings.next_item(self.rep, "learn")
        e4 = item["moves"][0]
        openings.record(self.rep, "learn", [{"node_id": e4["node_id"], "rating": 1}])
        due = db.conn().execute("SELECT due FROM rep_cards WHERE node_id = ?", (e4["node_id"],)).fetchone()[0]
        self.assertLessEqual(due - db.now(), fsrs.RELEARN_SECONDS + 2)

    def test_add_and_delete_line(self):
        res = openings.add_line(self.rep, ["e4", "e5", "Nf3", "Nc6", "Bb5"])
        self.assertEqual(res["added"], 1)
        self.assertEqual(openings.detail(self.rep)["repertoire"]["lines"], 4)
        openings.delete_node(self.rep, res["node_id"])
        self.assertEqual(openings.detail(self.rep)["repertoire"]["lines"], 3)
        with self.assertRaises(ValueError):
            openings.add_line(self.rep, ["e4", "e4"])

    def test_coverage(self):
        db.upsert_games([
            {"id": "x:1", "site": "x", "url": None, "white": "me", "black": "op", "white_elo": 1500,
             "black_elo": 1500, "result": "1-0", "user_color": "white", "time_class": "blitz",
             "time_control": "300", "end_time": 1, "eco": None, "opening": None,
             "site_acc_white": None, "site_acc_black": None,
             "pgn": '[Event "x"]\n\n1. e4 {[%clk 0:05:00]} e6 2. d4 d5 1-0'},
            {"id": "x:2", "site": "x", "url": None, "white": "me", "black": "op", "white_elo": 1500,
             "black_elo": 1500, "result": "0-1", "user_color": "white", "time_class": "blitz",
             "time_control": "300", "end_time": 2, "eco": None, "opening": None,
             "site_acc_white": None, "site_acc_black": None,
             "pgn": '[Event "x"]\n\n1. e4 e5 2. Bc4 Nf6 0-1'},
        ])
        cov = openings.coverage(self.rep)
        self.assertEqual(cov["in_book"], 2)
        self.assertEqual(cov["gaps"][0]["played"], "e6")
        self.assertEqual(cov["deviations"][0]["played"], "Bc4")
        self.assertEqual(cov["deviations"][0]["expected"], ["Nf3"])


class BuiltinCoursesTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        db.DB_PATH = Path(self.tmp.name) / "courses.db"
        db._local.conn = None
        openings.seed_courses()

    def tearDown(self):
        db.conn().close()
        db._local.conn = None
        self.tmp.cleanup()

    def test_every_manifest_course_loads(self):
        manifest = json.loads((openings.COURSES_DIR / "courses.json").read_text(encoding="utf-8"))
        rows = {r["slug"]: r["id"] for r in db.conn().execute(
            "SELECT id, slug FROM repertoires WHERE builtin = 1")}
        self.assertEqual(set(rows), {c["slug"] for c in manifest})
        for slug, rep_id in rows.items():
            self.assertGreater(openings.detail(rep_id)["repertoire"]["lines"], 0, slug)

    def test_italian_course_drills(self):
        rep_id = db.conn().execute(
            "SELECT id FROM repertoires WHERE slug = 'white-italian'").fetchone()["id"]
        d = openings.detail(rep_id)
        self.assertEqual(d["repertoire"]["lines"], 21)
        self.assertEqual([c["title"] for c in d["chapters"]],
                         ["Pianissimo", "Two Knights move order", "Punish the offbeat"])
        item = openings.next_item(rep_id, "learn")
        self.assertEqual(item["name"], "Pianissimo main line")
        users = [m for m in item["moves"] if m["user"]]
        self.assertEqual([m["san"] for m in users[:3]], ["e4", "Nf3", "Bc4"])
        openings.record(rep_id, "learn", [{"node_id": m["node_id"], "rating": 3} for m in users])
        self.assertNotEqual(openings.next_item(rep_id, "learn")["leaf_id"], item["leaf_id"])


class FsrsTest(unittest.TestCase):
    def test_intervals_grow(self):
        c = fsrs.Card()
        t = 0
        gaps = []
        for _ in range(4):
            c = fsrs.review(c, 3, t)
            gaps.append(c.due - t)
            t = c.due
        self.assertTrue(all(b > a for a, b in zip(gaps, gaps[1:])), gaps)

    def test_lapse(self):
        c = fsrs.review(fsrs.Card(), 3, 0)
        c = fsrs.review(c, 1, c.due)
        self.assertEqual(c.lapses, 1)
        self.assertEqual(c.state, fsrs.RELEARNING)


if __name__ == "__main__":
    unittest.main()
