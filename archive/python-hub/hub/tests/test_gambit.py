import unittest

from hub import agent, gambit, gambit_tools

START_E4 = "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1"


class CommandTest(unittest.TestCase):
    def test_only_tool_scripts_are_allowed(self):
        self.assertTrue(agent.sf_command_ok('python gb.py games 5 "blitz"'))
        self.assertTrue(agent.sf_command_ok(f'python sf.py eval "{START_E4}"'))
        self.assertFalse(agent.sf_command_ok("python gb.py games | del x"))
        self.assertFalse(agent.sf_command_ok("python other.py"))
        self.assertFalse(agent.sf_command_ok("python ..\\gb.py me"))

    def test_steps_read_as_plain_words(self):
        self.assertEqual(gambit.describe("python gb.py games 5")[0], "gb.games")
        self.assertEqual(gambit.describe(f'python sf.py check "{START_E4}" e5')[1], "Checked a move with Stockfish")
        self.assertEqual(gambit.describe("dir")[0], "other")


class GroundTest(unittest.TestCase):
    def test_bad_boards_and_unknown_games_are_dropped(self):
        out = gambit.ground(f"a\n[board: {START_E4} | e7e5 zz]\n[board: not a fen]\n[game: no-such-game]")
        self.assertIn(f"[board: {START_E4} | e7e5]", out)
        self.assertNotIn("not a fen", out)
        self.assertNotIn("no-such-game", out)


class ToolsTest(unittest.TestCase):
    def test_unknown_tool_lists_the_tools(self):
        self.assertIn("gb.py games", gambit_tools.run("nope", []))

    def test_bad_arguments_do_not_raise(self):
        self.assertIn("wrong arguments", gambit_tools.run("game", []))


if __name__ == "__main__":
    unittest.main()
