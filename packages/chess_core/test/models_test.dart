import 'package:chess_core/chess_core.dart';
import 'package:test/test.dart';

void main() {
  test('replay builds one position per move plus start', () {
    final pos = replayPositions(
      'rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1',
      ['e2e4', 'e7e5', 'g1f3'],
    );
    expect(pos.length, 4);
    expect(pos.last.fen, startsWith('rnbqkbnr/pppp1ppp/8/4p3/4P3/5N2/PPPP1PPP/RNBQKB1R b'));
  });

  test('replay stops at an illegal move', () {
    final pos = replayPositions('rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1', ['e2e5']);
    expect(pos.length, 1);
  });

  test('win chance matches hub curve', () {
    expect(whiteWinChance(0), closeTo(0.5, 1e-9));
    expect(whiteWinChance(5000), whiteWinChance(1000));
  });

  test('game summary outcome from user side', () {
    final g = GameSummary.fromJson({
      'id': 'lichess:x', 'site': 'lichess', 'white': 'a', 'black': 'me', 'result': '0-1',
      'user_color': 'black', 'end_time': 0, 'analyzed': 0,
    });
    expect(g.outcome, 'win');
    expect(g.opponent, 'a');
    expect(g.siteLabel, 'Lichess');
  });

  test('unknown class falls back safely', () {
    expect(MoveClass.parse('nonsense'), MoveClass.good);
    expect(MoveClass.parse('blunder').isError, isTrue);
  });
}
