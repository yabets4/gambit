import 'package:chess_core/chess_core.dart';
import 'package:test/test.dart';

void main() {
  test('positions in words', () {
    expect(
        describePosition('rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1'),
        'Black to move. White: king e1, queen d1, rooks a1 and h1, bishops c1 and f1, knights b1 and g1, '
        'pawns a2, b2, c2, d2, e4, f2, g2 and h2. '
        'Black: king e8, queen d8, rooks a8 and h8, bishops c8 and f8, knights b8 and g8, '
        'pawns a7, b7, c7, d7, e7, f7, g7 and h7.');
    expect(describePosition('7k/6Q1/6K1/8/8/8/8/8 b - - 0 1'), startsWith('Black is checkmated. White: king g6, queen g7.'));
    expect(describePosition('nonsense'), 'Chess board');
  });

  test('moves in words', () {
    expect(describeSan('Nxf7+'), 'knight takes f7, check');
    expect(describeSan('e4'), 'pawn to e4');
    expect(describeSan('exd5'), 'pawn from e takes d5');
    expect(describeSan('O-O-O'), 'castles long');
    expect(describeSan('e8=Q#'), 'pawn to e8, promotes to queen, checkmate');
    expect(describeSan('Rad1?!'), 'rook from a to d1');
  });
}
