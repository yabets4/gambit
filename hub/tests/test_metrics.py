import unittest

from hub import metrics


class FamilyTest(unittest.TestCase):
    def test_collapses_variations_and_moves(self):
        cases = {
            "Sicilian Defense: Najdorf Variation": "Sicilian Defense",
            "Italian Game 4.O O Nf6 5.Nc3 d6": "Italian Game",
            "Kings Pawn Opening Kings Knight Variation": "Kings Pawn Game",
            "Giuoco Piano Game Four Knights Game": "Italian Game",
            "Scotch Game...4.Nxd4 Nxd4 5.Qxd4 d6": "Scotch Game",
            "Scotch Game 3...exd4 4.Nxd4": "Scotch Game",
            "Van t Kruijs Opening 1...e5": "Van t Kruijs Opening",
            "Englund Gambit Declined": "Englund Gambit",
            "Zukertort Opening: Tennison Gambit": "Zukertort Opening",
            None: "Unknown",
        }
        for raw, want in cases.items():
            self.assertEqual(metrics.family(raw), want, raw)


class ScoreTest(unittest.TestCase):
    def test_score_from_user_side(self):
        self.assertEqual(metrics._score({"result": "1-0", "user_color": "white"}), 1.0)
        self.assertEqual(metrics._score({"result": "1-0", "user_color": "black"}), 0.0)
        self.assertEqual(metrics._score({"result": "1/2-1/2", "user_color": "black"}), 0.5)
        self.assertIsNone(metrics._score({"result": "1-0", "user_color": None}))


class ClockTest(unittest.TestCase):
    PGN = ('[Termination "bob won on time"]\n\n1. e4 {[%clk 0:03:00]} 1... e5 { [%clk 0:02:58] } '
           '2. Nf3 {[%clk 0:02:59.5]} 2... Nc6 {[%clk 0:00:10]} 0-1')

    def test_time_control(self):
        self.assertEqual(metrics.parse_time_control("600"), (600.0, 0.0))
        self.assertEqual(metrics.parse_time_control("180+2"), (180.0, 2.0))
        self.assertIsNone(metrics.parse_time_control("1/86400"))
        self.assertIsNone(metrics.parse_time_control(None))

    def test_clocks_and_flag(self):
        self.assertEqual(metrics.parse_clocks(self.PGN), [180.0, 178.0, 179.5, 10.0])
        self.assertTrue(metrics.lost_on_time(self.PGN))
        self.assertTrue(metrics.lost_on_time('[Termination "Time forfeit"]'))
        self.assertFalse(metrics.lost_on_time('[Termination "Normal"]'))

    def test_attach_spent_with_increment(self):
        g = {"time_control": "180+2", "pgn": self.PGN, "user_color": "black"}
        metrics._attach_clocks(g)
        self.assertEqual(g["clock"]["left"], [178.0, 10.0])
        self.assertEqual(g["clock"]["spent"], [4.0, 170.0])

    def test_time_summary(self):
        g = {"time_control": "180+0", "pgn": self.PGN, "user_color": "black", "score": 0.0,
             "time_class": "blitz", "result": "1-0", "acc": None, "ep10": None, "site_acc": None,
             "moves": [{"ply": 2, "class": "good"}, {"ply": 4, "class": "blunder"}]}
        metrics._attach_clocks(g)
        t = metrics._time([g])
        self.assertEqual(t["flag_losses"], 1)
        self.assertEqual(t["trouble"]["games"], 1)
        self.assertEqual(t["errors"]["low"], {"moves": 0, "per_100": None})   # clock was fine before move 2
        self.assertEqual(t["errors"]["normal"]["per_100"], 50.0)


if __name__ == "__main__":
    unittest.main()
