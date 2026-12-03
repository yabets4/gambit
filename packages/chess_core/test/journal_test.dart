import 'package:chess_core/chess_core.dart';
import 'package:test/test.dart';

void main() {
  final json = {
    'entries': [
      {
        'game_id': 'lichess:abc',
        'ply': 8,
        'move_number': 4,
        'color': 'black',
        'kind': 'brilliant',
        'san': 'Nxf2',
        'uci': 'g4f2',
        'fen_before': 'r1bqk2r/pppp1ppp/2n5/2b1p3/2B1P1n1/5N2/PPPP1PPP/RNBQ1RK1 b kq - 5 4',
        'class': 'brilliant',
        'sacrifice': 2,
        'sound': true,
        'ep_before': 0.55,
        'ep_played': 0.55,
        'ep_loss': 0.0,
        'best_san': 'Nxf2',
        'best_pv_san': ['Nxf2', 'Rxf2'],
        'reply_pv_san': ['Rxf2', 'Bxf2+'],
        'note': 'Traxler idea',
        'starred': true,
        'game': {'white': 'them', 'black': 'me', 'white_elo': 1500, 'black_elo': 1480, 'result': '0-1',
                 'end_time': 1700000000, 'opening': 'Two Knights', 'url': 'https://lichess.org/abc'},
      },
      {
        'game_id': 'lichess:def', 'ply': 1, 'color': 'white', 'kind': 'weird', 'san': 'e4', 'uci': 'e2e4',
        'fen_before': 'rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1', 'class': 'best', 'game': {},
      },
    ],
    'counts': {'all': 2, 'brilliant': 1, 'sacrifice': 0, 'starred': 1, 'noted': 1},
  };

  test('parses entries from your side of the board', () {
    final j = Journal.fromJson(json);
    final e = j.entries.first;
    expect(e.kind, JournalKind.brilliant);
    expect(e.cls, MoveClass.brilliant);
    expect(e.moveLabel, '4... Nxf2');
    expect(e.opponent, 'them');
    expect(e.opponentElo, 1500);
    expect(e.outcome, 'win');
    expect(e.sacrificeLabel, '2 points');
    expect(e.replyPvSan, ['Rxf2', 'Bxf2+']);
    expect(e.starred, isTrue);
    expect(e.note, 'Traxler idea');
    expect(e.endTime, DateTime.fromMillisecondsSinceEpoch(1700000000 * 1000));
  });

  test('tolerates missing fields and unknown kinds', () {
    final e = Journal.fromJson(json).entries.last;
    expect(e.kind, JournalKind.saved);
    expect(e.sacrifice, 0);
    expect(e.note, '');
    expect(e.outcome, isNull);
  });

  test('counts per filter', () {
    final c = Journal.fromJson(json).counts;
    expect(c.of(JournalFilter.all), 2);
    expect(c.of(JournalFilter.brilliant), 1);
    expect(c.of(JournalFilter.starred), 1);
  });
}
