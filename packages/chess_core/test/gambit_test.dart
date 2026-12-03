import 'package:chess_core/chess_core.dart';
import 'package:test/test.dart';

void main() {
  test('reply splits into text, boards and game links', () {
    final parts = parseGambitReply('''Look here:
[board: rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1 | e7e5 nonsense]
Then open it:
[game: lichess:abc]
Done.''');
    expect(parts.length, 5);
    expect((parts[0] as GambitText).text, 'Look here:');
    final b = parts[1] as GambitBoard;
    expect(b.fen, startsWith('rnbqkbnr/pppppppp/8/8/4P3'));
    expect(b.arrows, ['e7e5']);
    expect((parts[3] as GambitGame).gameId, 'lichess:abc');
    expect((parts[4] as GambitText).text, 'Done.');
  });

  test('plain text stays one part', () {
    final parts = parseGambitReply('Just words.');
    expect(parts.single, isA<GambitText>());
  });

  test('message parses steps', () {
    final m = GambitMessage.fromJson({
      'id': 3, 'role': 'gambit', 'text': '', 'status': 'thinking', 'created_at': 1700000000,
      'steps': [{'tool': 'sf.check', 'label': 'Checked a move with Stockfish', 'command': 'python sf.py check', 'allowed': true}],
    });
    expect(m.thinking, isTrue);
    expect(m.steps.single.family, 'sf');
  });
}
