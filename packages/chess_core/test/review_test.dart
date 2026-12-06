// Port of hub/tests/test_review.py (review math part). Same positions, same expectations.
import 'package:chess_core/chess_core.dart';
import 'package:dartchess/dartchess.dart';
import 'package:test/test.dart';

Position fen(String f) => Chess.fromSetup(Setup.parseFen(f));

NormalMove uci(String u) => NormalMove.fromUci(u);

NormalMove san(Position p, String s) => standardMove(p, p.parseSan(s)! as NormalMove);

Position push(Position p, List<String> sans) {
  for (final s in sans) {
    p = p.playUnchecked(p.parseSan(s)!);
  }
  return p;
}

/// Lines given as (uci, cp, pv).
PositionEval pe(List<(String, int, List<String>)> lines) => PositionEval(lines: [
      for (final (u, cp, pv) in lines) EngineLine(move: uci(u), cp: cp, pv: [for (final x in pv) uci(x)]),
    ]);

/// Lines given as (uci, cp, mate, pv).
PositionEval matePe(List<(String, int, int?, List<String>)> lines) => PositionEval(lines: [
      for (final (u, cp, m, pv) in lines) EngineLine(move: uci(u), cp: cp, mate: m, pv: [for (final x in pv) uci(x)]),
    ]);

String cls(Position b, NormalMove mv, PositionEval before, PositionEval after, {bool book = false}) =>
    classifyMove(b, mv, before, after, null, null, book).cls;

final sq = Square.parse;

void main() {
  group('win chance', () {
    test('even is fifty', () => expect(winPct(0), closeTo(50.0, 1e-9)));
    test('symmetric and clamped', () {
      expect(winPct(300) + winPct(-300), closeTo(100.0, 1e-9));
      expect(winPct(5000), winPct(1000));
    });
    test('bands', () {
      expect(band(0.0), 'best');
      expect(band(0.015), 'excellent');
      expect(band(0.04), 'good');
      expect(band(0.08), 'inaccuracy');
      expect(band(0.15), 'mistake');
      expect(band(0.35), 'blunder');
    });
  });

  group('accuracy', () {
    test('no drop is 100', () => expect(moveAccuracy(60, 70), 100.0));
    test('drop lowers', () {
      final a = moveAccuracy(60, 50);
      expect(a > 55 && a < 70, isTrue, reason: '$a');
    });
    test('game accuracy perfect', () {
      final acc = gameAccuracy(List.filled(40, 15));
      expect(acc.white, greaterThan(99));
      expect(acc.black, greaterThan(99));
    });
    test('blunderer scores lower', () {
      final acc = gameAccuracy([20, 20, -400, ...List.filled(20, -400)]);
      expect(acc.white!, lessThan(acc.black!));
    });
  });

  group('classify', () {
    test('blunder hangs queen', () {
      final b = fen('4k3/8/8/3p4/8/8/8/3QK3 w - - 0 1');
      final c = classifyMove(b, uci('d1c4'), pe([('d1d5', 900, ['d1d5']), ('d1a4', 880, ['d1a4'])]),
          pe([('d5c4', 100, ['d5c4', 'e1d2'])]), null, null, false);
      expect(c.cls, 'blunder');
      expect(c.loss, greaterThan(0.2));
    });
    test('book and forced', () {
      expect(cls(Chess.initial, uci('e2e4'), pe([('e2e4', 30, [])]), pe([('e7e5', -30, [])]), book: true), 'book');
      final forced = fen('k7/8/1Q6/8/8/8/8/7K b - - 0 1');
      final legal = legalMoveList(forced);
      if (legal.length == 1) {
        expect(cls(forced, legal.first, pe([(legal.first.uci, -900, [])]), pe([('h1g1', 900, [])])), 'forced');
      }
    });
    test('top move is best, not great, when alternatives are equal', () {
      expect(cls(Chess.initial, uci('e2e4'), pe([('e2e4', 30, []), ('d2d4', 28, [])]), pe([('c7c5', -30, [])])),
          'best');
    });
    test('only move is great', () {
      expect(cls(Chess.initial, uci('e2e4'), pe([('e2e4', 100, []), ('d2d4', -150, [])]), pe([('c7c5', -100, [])])),
          'great');
    });
    test('no great when everything wins', () {
      expect(cls(Chess.initial, uci('e2e4'), pe([('e2e4', 1000, []), ('d2d4', 600, [])]), pe([('c7c5', -1000, [])])),
          'best');
    });
  });

  group('sacrifice', () {
    test('see simple', () {
      expect(see(fen('4k3/8/8/3p4/8/8/8/3RK3 w - - 0 1'), sq('d5')!), 1);
      expect(see(fen('4k3/8/4p3/3p4/8/8/8/3RK3 w - - 0 1'), sq('d5')!), 0);
    });
    test('recapture is not a sacrifice', () {
      expect(sacrificeSize(fen('3r2k1/8/8/8/3q4/8/8/3QK3 w - - 0 1'), uci('d1d4')), 0);
    });
    test('knight left en prise is a sacrifice', () {
      expect(sacrificeSize(fen('4k3/8/7p/8/8/5N2/8/4K3 w - - 0 1'), uci('f3g5')), 3);
    });
    test('protected piece is not a sacrifice', () {
      expect(sacrificeSize(fen('4k3/8/5n2/8/4P3/2N5/8/4K3 w - - 0 1'), uci('c3d5')), 0);
    });
    test('see respects pins', () {
      expect(see(fen('3k4/8/3p4/4N3/8/8/8/K2R4 b - - 0 1'), sq('e5')!), 0);
    });
    test('king cannot take a defended piece', () {
      expect(see(fen('8/8/4k3/4N3/3P4/8/8/K7 b - - 0 1'), sq('e5')!), 0);
    });
    test('see x-ray', () {
      expect(see(fen('3r2k1/8/8/3p4/8/8/3R4/3RK3 w - - 0 1'), sq('d5')!), 1);
    });
    test('pinned attacker is not a sacrifice', () {
      final b = fen('3k4/8/3p4/8/8/5N2/8/K2R4 w - - 0 1');
      expect(sacrificeSize(b, san(b, 'Ne5')), 0);
    });
    test('already lost piece is not a sacrifice', () {
      final b = fen('4k3/8/8/4p3/2p5/3N4/8/4K3 w - - 0 1');
      expect(sacrificeSize(b, san(b, 'Nf4')), 0);
    });
    test('desperado is not a sacrifice', () {
      final b = fen('4k3/8/5p2/4p3/2p5/3N4/8/4K3 w - - 0 1');
      expect(sacrificeSize(b, san(b, 'Nxe5')), 0);
    });
    test('pawn gambit counts only with pawns', () {
      final b = push(Chess.initial, ['e4', 'e5']);
      final f4 = san(b, 'f4');
      expect(sacrificeSize(b, f4), 0);
      expect(sacrificeSize(b, f4, includePawns: true), 1);
    });
  });

  group('grading', () {
    test("King's Gambit is good, not a mistake", () {
      final b = push(Chess.initial, ['e4', 'e5']);
      final before = pe([('g1f3', 40, []), ('b1c3', 30, []), ('f2f4', -60, [])]);
      expect(cls(b, san(b, 'f4'), before, pe([('e5f4', 60, [])])), 'good');
    });
    test('early blunder is not excused as a gambit', () {
      final b = fen('4k3/8/7p/8/8/5N2/8/4K3 w - - 0 6');
      final before = pe([('e1e2', 30, []), ('f3g5', -250, [])]);
      final after = pe([('h6g5', 250, ['h6g5', 'e1e2'])]);
      expect(cls(b, san(b, 'Ng5'), before, after), 'blunder');
    });
    test('non-MultiPV move with zero loss is excellent', () {
      expect(cls(Chess.initial, uci('a2a3'), pe([('e2e4', 30, []), ('d2d4', 28, [])]), pe([('e7e5', -35, [])])),
          'excellent');
    });
    test('equal MultiPV score is best', () {
      expect(cls(Chess.initial, uci('d2d4'), pe([('e2e4', 30, []), ('d2d4', 30, [])]), pe([('d7d5', -30, [])])),
          'best');
    });
    test('missed mate in one is a miss', () {
      final b = fen('6k1/5ppp/8/8/8/8/7r/R5K1 w - - 0 1');
      final before = matePe([('a1a8', 1000, 1, ['a1a8']), ('a1a2', 900, null, [])]);
      expect(cls(b, san(b, 'Ra2'), before, matePe([('h2a2', -900, null, [])])), 'miss');
    });
    test('slower mate is not a miss', () {
      final b = fen('6k1/5ppp/8/8/8/8/7r/R5K1 w - - 0 1');
      final before = matePe([('a1a8', 1000, 1, ['a1a8']), ('a1a2', 1000, 4, [])]);
      expect(cls(b, san(b, 'Ra2'), before, matePe([('h2a2', -1000, -4, [])])), isNot('miss'));
    });
  });

  group('moves', () {
    test('castling spellings compare equal and play the same', () {
      final b = fen('r3k2r/8/8/8/8/8/8/R3K2R w KQkq - 0 1');
      expect(sameMove(b, uci('e1g1'), uci('e1h1')), isTrue);
      expect(playMove(b, uci('e1g1')).fen, playMove(b, uci('e1h1')).fen);
      expect(sanOf(b, uci('e1c1')), 'O-O-O');
      expect(isCapture(b, uci('e1h1')), isFalse);
      expect(standardMove(b, b.parseSan('O-O')! as NormalMove).uci, 'e1g1');
    });
    test('promotions count four times', () {
      expect(legalMoveCount(fen('7k/P7/8/8/8/8/8/K7 w - - 0 1')), 4 + 3);
    });
  });

  group('build review', () {
    test('grades a short game and round-trips raw evals', () {
      final game = parseGame('1. e4 e5 2. Nf3 Nc6 3. Bc4 Bc5 4. O-O *');
      expect(game.moves.last.uci, 'e1g1');
      final evals = [
        for (var i = 0; i < game.positions.length; i++)
          PositionEval(lines: [
            if (i < game.moves.length) EngineLine(move: game.moves[i], cp: 30, pv: [game.moves[i]])
            else EngineLine(move: uci('d7d6'), cp: -30),
          ]),
      ];
      final data = buildReview(game, evals);
      final moves = (data['moves'] as List).cast<Map<String, dynamic>>();
      expect(moves.length, 7);
      expect(moves.map((m) => m['class']).toSet(), {'best'});
      expect(moves.last['san'], 'O-O');
      expect(data['version'], reviewVersion);
      final again = reclassify('1. e4 e5 2. Nf3 Nc6 3. Bc4 Bc5 4. O-O *', {'raw': data['raw'], 'engine': 'SF'});
      expect(again['moves'], data['moves']);
      expect(again['engine'], 'SF');
    });

    test('book set marks opening moves', () {
      final game = parseGame('1. e4 e5 *');
      final evals = [
        for (var i = 0; i < 3; i++) PositionEval(lines: [EngineLine(move: uci(i == 0 ? 'e2e4' : 'g1f3'), cp: 30)]),
      ];
      final book = bookPositionsFromTsv(['eco\tname\tpgn\nC20\tKing\'s Pawn Game\t1. e4 e5\n']);
      final moves = (buildReview(game, evals, book: book)['moves'] as List).cast<Map<String, dynamic>>();
      expect(moves.map((m) => m['class']), ['book', 'book']);
    });
  });
}
