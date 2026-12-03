"""Unit tests for review math. Run: .venv\\Scripts\\python -m unittest discover tests"""
import unittest

import chess

from hub import review
from hub.explain import allowed_moves, validate
from hub.review import Line, PositionEval


def pe(*lines):
    return PositionEval(lines=[Line(move=chess.Move.from_uci(u), cp=cp, mate=None,
                                    pv=[chess.Move.from_uci(x) for x in pv])
                               for u, cp, pv in lines])


class WinChance(unittest.TestCase):
    def test_even_is_fifty(self):
        self.assertAlmostEqual(review.win_pct(0), 50.0)

    def test_symmetric_and_clamped(self):
        self.assertAlmostEqual(review.win_pct(300) + review.win_pct(-300), 100.0)
        self.assertEqual(review.win_pct(5000), review.win_pct(1000))

    def test_bands(self):
        self.assertEqual(review.band(0.0), "best")
        self.assertEqual(review.band(0.015), "excellent")
        self.assertEqual(review.band(0.04), "good")
        self.assertEqual(review.band(0.08), "inaccuracy")
        self.assertEqual(review.band(0.15), "mistake")
        self.assertEqual(review.band(0.35), "blunder")


class Accuracy(unittest.TestCase):
    def test_no_drop_is_100(self):
        self.assertEqual(review.move_accuracy(60, 70), 100.0)

    def test_drop_lowers(self):
        a = review.move_accuracy(60, 50)
        self.assertTrue(55 < a < 70, a)

    def test_game_accuracy_perfect(self):
        acc = review.game_accuracy([15] * 40)
        self.assertGreater(acc["white"], 99)
        self.assertGreater(acc["black"], 99)

    def test_game_accuracy_blunderer_lower(self):
        # Index 2 is White's 2nd move: eval falls from +0.2 to -4.0 and stays there.
        cps = [20, 20, -400] + [-400] * 20
        acc = review.game_accuracy(cps)
        self.assertLess(acc["white"], acc["black"])


class Classify(unittest.TestCase):
    def test_blunder_hangs_queen(self):
        # Qc4?? lets the d5 pawn take the queen; Qxd5 was winning.
        b = chess.Board("4k3/8/8/3p4/8/8/8/3QK3 w - - 0 1")
        move = chess.Move.from_uci("d1c4")
        before = pe(("d1d5", 900, ["d1d5"]), ("d1a4", 880, ["d1a4"]))
        after = pe(("d5c4", 100, ["d5c4", "e1d2"]))  # from Black's side: +1 after winning queen
        cls, loss, *_ = review.classify_move(b, move, before, after, None, None, False)
        self.assertEqual(cls, "blunder")
        self.assertGreater(loss, 0.2)

    def test_book_and_forced(self):
        b = chess.Board()
        mv = chess.Move.from_uci("e2e4")
        self.assertEqual(review.classify_move(b, mv, pe(("e2e4", 30, [])), pe(("e7e5", -30, [])),
                                              None, None, True)[0], "book")
        forced = chess.Board("k7/8/1Q6/8/8/8/8/7K b - - 0 1")   # only Ka7? Kb8? check count
        legal = list(forced.legal_moves)
        if len(legal) == 1:
            self.assertEqual(review.classify_move(forced, legal[0], pe((legal[0].uci(), -900, [])),
                                                  pe(("h1g1", 900, [])), None, None, False)[0], "forced")

    def test_top_move_is_best_not_great_when_alternatives_equal(self):
        b = chess.Board()
        mv = chess.Move.from_uci("e2e4")
        cls = review.classify_move(b, mv, pe(("e2e4", 30, []), ("d2d4", 28, [])),
                                   pe(("c7c5", -30, [])), None, None, False)[0]
        self.assertEqual(cls, "best")

    def test_only_move_is_great(self):
        b = chess.Board()
        mv = chess.Move.from_uci("e2e4")
        cls = review.classify_move(b, mv, pe(("e2e4", 100, []), ("d2d4", -150, [])),
                                   pe(("c7c5", -100, [])), None, None, False)[0]
        self.assertEqual(cls, "great")

    def test_no_great_when_everything_wins(self):
        b = chess.Board()
        mv = chess.Move.from_uci("e2e4")
        cls = review.classify_move(b, mv, pe(("e2e4", 1000, []), ("d2d4", 600, [])),
                                   pe(("c7c5", -1000, [])), None, None, False)[0]
        self.assertEqual(cls, "best")


class Sacrifice(unittest.TestCase):
    def test_see_simple(self):
        # White to move: Rxd5 wins a pawn defended by nothing.
        b = chess.Board("4k3/8/8/3p4/8/8/8/3RK3 w - - 0 1")
        self.assertEqual(review.see(b, chess.D5), 1)
        # Pawn defended by a pawn: rook takes, pawn recaptures, net -4 so do not capture.
        b = chess.Board("4k3/8/4p3/3p4/8/8/8/3RK3 w - - 0 1")
        self.assertEqual(review.see(b, chess.D5), 0)

    def test_recapture_is_not_sacrifice(self):
        # Queen trade: Qxd4 Rxd4 is even material.
        b = chess.Board("3r2k1/8/8/8/3q4/8/8/3QK3 w - - 0 1")
        self.assertEqual(review.sacrifice_size(b, chess.Move.from_uci("d1d4")), 0)

    def test_knight_left_en_prise_is_sacrifice(self):
        # Nf3-g5 puts the knight where the h6 pawn takes it: 3 points offered.
        b = chess.Board("4k3/8/7p/8/8/5N2/8/4K3 w - - 0 1")
        self.assertEqual(review.sacrifice_size(b, chess.Move.from_uci("f3g5")), 3)

    def test_protected_piece_is_not_sacrifice(self):
        # Knight to d5 attacked by a knight but defended by a pawn: even trade at worst.
        b = chess.Board("4k3/8/5n2/8/4P3/2N5/8/4K3 w - - 0 1")
        self.assertEqual(review.sacrifice_size(b, chess.Move.from_uci("c3d5")), 0)


    def test_see_respects_pins(self):
        # The d6 pawn is pinned to the king by the rook on d1, so it cannot take on e5.
        b = chess.Board("3k4/8/3p4/4N3/8/8/8/K2R4 b - - 0 1")
        self.assertEqual(review.see(b, chess.E5), 0)

    def test_see_king_cannot_take_defended_piece(self):
        # Black king could take the knight on e5, but the d4 pawn defends it.
        b = chess.Board("8/8/4k3/4N3/3P4/8/8/K7 b - - 0 1")
        self.assertEqual(review.see(b, chess.E5), 0)

    def test_see_xray(self):
        # Two white rooks stacked on the d-file against a rook-defended pawn: Rxd5 Rxd5 Rxd5 nets +1.
        b = chess.Board("3r2k1/8/8/3p4/8/8/3R4/3RK3 w - - 0 1")
        self.assertEqual(review.see(b, chess.D5), 1)

    def test_pinned_attacker_is_not_sacrifice(self):
        # Ne5 looks attacked by d6, but that pawn is pinned to its king: no sacrifice.
        b = chess.Board("3k4/8/3p4/8/8/5N2/8/K2R4 w - - 0 1")
        self.assertEqual(review.sacrifice_size(b, b.parse_san("Ne5")), 0)

    def test_already_lost_piece_is_not_sacrifice(self):
        # Knight on d3 is attacked by the c4 pawn; Nf4 steps onto a square the e5 pawn covers.
        b = chess.Board("4k3/8/8/4p3/2p5/3N4/8/4K3 w - - 0 1")
        self.assertEqual(review.sacrifice_size(b, b.parse_san("Nf4")), 0)

    def test_desperado_is_not_sacrifice(self):
        # Hanging knight takes a defended pawn before dying: it gives nothing up.
        b = chess.Board("4k3/8/5p2/4p3/2p5/3N4/8/4K3 w - - 0 1")
        self.assertEqual(review.sacrifice_size(b, b.parse_san("Nxe5")), 0)

    def test_pawn_gambit_counts_only_with_pawns(self):
        b = chess.Board()
        for m in ("e4", "e5"):
            b.push_san(m)
        f4 = b.parse_san("f4")
        self.assertEqual(review.sacrifice_size(b, f4), 0)
        self.assertEqual(review.sacrifice_size(b, f4, include_pawns=True), 1)


def mate_pe(*lines):
    """Like pe(), but each line is (uci, cp, mate, pv)."""
    return PositionEval(lines=[Line(move=chess.Move.from_uci(u), cp=cp, mate=m,
                                    pv=[chess.Move.from_uci(x) for x in pv])
                               for u, cp, m, pv in lines])


class Grading(unittest.TestCase):
    def test_kings_gambit_is_good_not_mistake(self):
        b = chess.Board()
        for m in ("e4", "e5"):
            b.push_san(m)
        f4 = b.parse_san("f4")
        # Engine: Nf3 +0.40, f4 -0.60 (an 0.09-0.10 EP drop: inaccuracy/mistake band).
        before = pe(("g1f3", 40, []), ("b1c3", 30, []), ("f2f4", -60, []))
        cls = review.classify_move(b, f4, before, pe(("e5f4", 60, [])), None, None, False)[0]
        self.assertEqual(cls, "good")

    def test_early_blunder_is_not_excused_as_gambit(self):
        # Dropping a knight early for nothing: -2.5 after the move. Still a blunder.
        b = chess.Board("4k3/8/7p/8/8/5N2/8/4K3 w - - 0 1")
        b.fullmove_number = 6
        mv = b.parse_san("Ng5")
        before = pe(("e1e2", 30, []), ("f3g5", -250, []))
        after = pe(("h6g5", 250, ["h6g5", "e1e2"]))
        self.assertEqual(review.classify_move(b, mv, before, after, None, None, False)[0], "blunder")

    def test_non_multipv_move_with_zero_loss_is_excellent(self):
        # a3 is not in the MultiPV; its next-position eval matches the best by search noise.
        b = chess.Board()
        mv = chess.Move.from_uci("a2a3")
        before = pe(("e2e4", 30, []), ("d2d4", 28, []))
        cls = review.classify_move(b, mv, before, pe(("e7e5", -35, [])), None, None, False)[0]
        self.assertEqual(cls, "excellent")

    def test_equal_multipv_score_is_best(self):
        b = chess.Board()
        mv = chess.Move.from_uci("d2d4")
        before = pe(("e2e4", 30, []), ("d2d4", 30, []))
        cls = review.classify_move(b, mv, before, pe(("d7d5", -30, [])), None, None, False)[0]
        self.assertEqual(cls, "best")

    def test_missed_mate_in_one_is_miss(self):
        # Back-rank mate Ra8# available; Rxh7 keeps a huge advantage but misses it.
        b = chess.Board("6k1/5ppp/8/8/8/8/7r/R5K1 w - - 0 1")
        before = mate_pe(("a1a8", 1000, 1, ["a1a8"]), ("a1a2", 900, None, []))
        mv = b.parse_san("Ra2")
        cls = review.classify_move(b, mv, before, mate_pe(("h2a2", -900, None, [])), None, None, False)[0]
        self.assertEqual(cls, "miss")

    def test_slower_mate_is_not_miss(self):
        b = chess.Board("6k1/5ppp/8/8/8/8/7r/R5K1 w - - 0 1")
        before = mate_pe(("a1a8", 1000, 1, ["a1a8"]), ("a1a2", 1000, 4, []))
        mv = b.parse_san("Ra2")
        cls = review.classify_move(b, mv, before, mate_pe(("h2a2", -1000, -4, [])), None, None, False)[0]
        self.assertNotEqual(cls, "miss")


class Validator(unittest.TestCase):
    def test_drops_invented_moves(self):
        packet = {"move": "Nf3", "engine_best": "d4", "engine_line": ["d4", "d5"],
                  "opponent_best_reply_line": ["Bg4"]}
        text = "Nf3 develops a piece. Better was Qh5 attacking f7. After Bg4 the pin hurts."
        out = validate(text, allowed_moves(packet))
        self.assertIn("Nf3 develops", out)
        self.assertNotIn("Qh5", out)
        self.assertIn("Bg4", out)

    def test_drops_unsupported_claims(self):
        packet = {"move": "Bb3", "engine_best": None, "engine_line": [], "opponent_best_reply_line": ["e6"]}
        facts = "You played Bb3: bishop from c4 to b3. The opponent's best reply is e6: pawn from e7 to e6."
        text = ("Bb3 keeps the bishop safe. It forks the knight and sets up checkmate. "
                "Your bishop on f6 is strong. After e6 the game is balanced.")
        out = validate(text, allowed_moves(packet), facts)
        self.assertIn("keeps the bishop safe", out)
        self.assertNotIn("fork", out)
        self.assertNotIn("f6", out)
        self.assertIn("After e6", out)

    def test_drops_wrong_owner(self):
        packet = {"move": "Bd6", "engine_best": "a6", "engine_line": ["a6"], "opponent_best_reply_line": []}
        facts = "This move was made by your opponent, not by you. Your opponent (Black) played Bd6. blunder"
        out = validate("You made a big blunder with Bd6. Your opponent's Bd6 was a blunder.",
                       allowed_moves(packet), facts, opponent_move=True)
        self.assertEqual(out, "Your opponent's Bd6 was a blunder.")


if __name__ == "__main__":
    unittest.main()
