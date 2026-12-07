// Ports of hub/tests/test_openings.py, test_journal.py and test_metrics.py, plus store, puzzle,
// importer and explorer checks, all on in-memory databases.
import 'dart:convert';
import 'dart:io';

import 'package:chess_core/chess_core.dart';
import 'package:dartchess/dartchess.dart' show Chess;
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

const _pgn = '''[Event "Chapter A"]
{ intro text }
1. e4 { centre } e5 2. Nf3 Nc6 3. Bc4 { [[Italian]] aim at f7 } *

[Event "Chapter A"]
1. e4 e5 2. Nf3 d6 { [[Philidor]] } 3. d4 *

[Event "Chapter B"]
1. e4 c5 2. d4 cxd4 3. c3 *
''';

Map<String, Object?> _game(String id, String pgn, {String result = '1-0', String color = 'white', int end = 1, String tc = '300'}) => {
      'id': id, 'site': 'x', 'url': null, 'white': 'me', 'black': 'op', 'white_elo': 1500, 'black_elo': 1500,
      'result': result, 'user_color': color, 'time_class': 'blitz', 'time_control': tc, 'end_time': end,
      'eco': null, 'opening': null, 'site_acc_white': null, 'site_acc_black': null, 'pgn': pgn,
    };

// 1.e4 e5 2.f4 (King's Gambit, a pawn) exf4 3.Bc4 Nc6 4.Bxf7+ (a bishop for a pawn) Kxf7
const _sans = ['e4', 'e5', 'f4', 'exf4', 'Bc4', 'Nc6', 'Bxf7+', 'Kxf7'];
const _gameId = 'lichess:test1';

/// A review where every played move is the engine's top move at +0.30.
Map<String, dynamic> _reviewFor(List<String> sans) {
  final g = parseGame('1. ${sans.join(' ')}');
  final evals = [
    for (final mv in g.moves) PositionEval(lines: [EngineLine(move: mv, cp: 30, pv: [mv])]),
    PositionEval(lines: [EngineLine(move: legalMoveList(g.positions.last).first, cp: -30)]),
  ];
  return buildReview(g, evals);
}

void main() {
  group('openings', () {
    late GambitDb db;
    late OpeningsService o;
    late int rep;
    setUp(() {
      db = GambitDb.memory();
      o = OpeningsService(db);
      rep = o.createRepertoire('Test', 'white');
      o.importPgn(rep, _pgn, source: 'course');
    });
    tearDown(() => db.close());

    test('lines and chapters', () {
      final d = o.detail(rep);
      final chapters = (d['chapters'] as List).cast<Map<String, dynamic>>();
      expect([for (final c in chapters) c['title']], ['Chapter A', 'Chapter B']);
      final names = [for (final c in chapters) for (final ln in c['lines'] as List) ln['name']];
      expect(names.take(2), ['Italian', 'Philidor']);
      expect(d['repertoire']['lines'], 3);
      final italian = (d['nodes'] as List).firstWhere((n) => n['san'] == 'Bc4');
      expect(italian['comment'], 'aim at f7'); // title marker stripped
      expect(chapters.first['intro'], 'intro text');
    });

    test('learn then review', () {
      final item = o.nextItem(repId: rep, mode: 'learn')!;
      expect(item['mode'], 'learn');
      expect(item['name'], 'Italian');
      final users = (item['moves'] as List).where((m) => m['user'] == true).toList();
      expect([for (final m in users) m['san']], ['e4', 'Nf3', 'Bc4']);
      o.record(rep, 'learn', [for (final m in users) {'node_id': m['node_id'], 'rating': 3}]);
      expect(o.nextItem(repId: rep, mode: 'review'), isNull); // nothing due yet
      final nxt = o.nextItem(repId: rep, mode: 'learn')!;
      expect(nxt['name'], 'Philidor');
      expect((nxt['moves'] as List).first['known'], isTrue); // shared 1.e4 already learned
      db.run('UPDATE rep_cards SET due = 0');
      final rev = o.nextItem(repId: rep, mode: 'review')!;
      expect(rev['leaf_id'], item['leaf_id']);
      expect((rev['moves'] as List).where((m) => m['user'] == true).every((m) => m['due'] == true), isTrue);
    });

    test('wrong answer comes back soon', () {
      final e4 = (o.nextItem(repId: rep, mode: 'learn')!['moves'] as List).first;
      o.record(rep, 'learn', [{'node_id': e4['node_id'], 'rating': 1}]);
      final due = db.one('SELECT due FROM rep_cards WHERE node_id = ?', [e4['node_id']])!['due'] as int;
      expect(due - nowSeconds(), lessThanOrEqualTo(Fsrs.relearnSeconds + 2));
    });

    test('record with the same event id counts once', () {
      final e4 = (o.nextItem(repId: rep, mode: 'learn')!['moves'] as List).first;
      o.record(rep, 'learn', [{'node_id': e4['node_id'], 'rating': 3}], eventId: 'ev1');
      expect(o.record(rep, 'learn', [{'node_id': e4['node_id'], 'rating': 3}], eventId: 'ev1')['duplicate'], isTrue);
      expect(db.one('SELECT COUNT(*) AS n FROM rep_reviews')!['n'], 1);
    });

    test('add and delete line', () {
      final res = o.addLine(rep, ['e4', 'e5', 'Nf3', 'Nc6', 'Bb5']);
      expect(res['added'], 1);
      expect(o.detail(rep)['repertoire']['lines'], 4);
      o.deleteNode(rep, res['node_id'] as int);
      expect(o.detail(rep)['repertoire']['lines'], 3);
      expect(() => o.addLine(rep, ['e4', 'e4']), throwsFormatException);
    });

    test('castling is stored as e1g1', () {
      final res = o.addLine(rep, ['e4', 'e5', 'Nf3', 'Nc6', 'Bc4', 'Bc5', 'O-O']);
      final n = db.one('SELECT uci, san FROM rep_nodes WHERE id = ?', [res['node_id']])!;
      expect(n, {'uci': 'e1g1', 'san': 'O-O'});
    });

    test('coverage', () {
      db.upsertGames([
        _game('x:1', '[Event "x"]\n\n1. e4 {[%clk 0:05:00]} e6 2. d4 d5 1-0'),
        _game('x:2', '[Event "x"]\n\n1. e4 e5 2. Bc4 Nf6 0-1', result: '0-1', end: 2),
      ]);
      final cov = o.coverage(rep);
      expect(cov['in_book'], 2);
      expect((cov['gaps'] as List).first['played'], 'e6');
      expect((cov['deviations'] as List).first['played'], 'Bc4');
      expect((cov['deviations'] as List).first['expected'], ['Nf3']);
    });
  });

  group('built-in courses', () {
    late GambitDb db;
    late OpeningsService o;
    final dir = Directory('assets/courses');
    final manifest = File('${dir.path}/courses.json').readAsStringSync();
    setUp(() {
      db = GambitDb.memory();
      o = OpeningsService(db)..seedCourses(coursesFromManifest(manifest, (f) => File('${dir.path}/$f').readAsStringSync()));
    });
    tearDown(() => db.close());

    test('every manifest course loads', () {
      final rows = {for (final r in db.select('SELECT id, slug FROM repertoires WHERE builtin = 1')) r['slug']: r['id'] as int};
      expect(rows.keys.toSet(), {for (final c in jsonDecode(manifest) as List) c['slug']});
      for (final e in rows.entries) {
        expect(o.detail(e.value)['repertoire']['lines'], greaterThan(0), reason: '${e.key}');
      }
    });

    test('italian course drills', () {
      final repId = db.one("SELECT id FROM repertoires WHERE slug = 'white-italian'")!['id'] as int;
      final d = o.detail(repId);
      expect(d['repertoire']['lines'], 21);
      expect([for (final c in d['chapters'] as List) c['title']], ['Pianissimo', 'Two Knights move order', 'Punish the offbeat']);
      final item = o.nextItem(repId: repId, mode: 'learn')!;
      expect(item['name'], 'Pianissimo main line');
      final users = (item['moves'] as List).where((m) => m['user'] == true).toList();
      expect([for (final m in users.take(3)) m['san']], ['e4', 'Nf3', 'Bc4']);
      o.record(repId, 'learn', [for (final m in users) {'node_id': m['node_id'], 'rating': 3}]);
      expect(o.nextItem(repId: repId, mode: 'learn')!['leaf_id'], isNot(item['leaf_id']));
    });

    test('reseeding an unchanged course does nothing', () {
      final before = db.one('SELECT COUNT(*) AS n FROM rep_nodes')!['n'];
      o.seedCourses(coursesFromManifest(manifest, (f) => File('${dir.path}/$f').readAsStringSync()));
      expect(db.one('SELECT COUNT(*) AS n FROM rep_nodes')!['n'], before);
    });
  });

  group('journal', () {
    late GambitDb db;
    late JournalService j;
    setUp(() {
      db = GambitDb.memory();
      j = JournalService(db);
      db.run(
          "INSERT INTO games (id, site, pgn, white, black, result, user_color, end_time, opening) "
          "VALUES (?, 'lichess', ?, 'me', 'them', '1-0', 'white', 1000, 'King''s Gambit')",
          [_gameId, '1. ${_sans.join(' ')}']);
      db.saveAnalysis(_gameId, _reviewFor(_sans));
    });
    tearDown(() => db.close());

    List<Map<String, dynamic>> entries([String f = 'all']) => (j.entries(f)['entries'] as List).cast<Map<String, dynamic>>();

    test('own brilliant and gambit are listed', () {
      final res = j.entries();
      expect({for (final e in res['entries'] as List) (e['san'], e['kind'])}, {('f4', 'sacrifice'), ('Bxf7+', 'brilliant')});
      expect(res['counts']['brilliant'], 1);
      expect(res['counts']['sacrifice'], 1);
      final bxf7 = entries().firstWhere((e) => e['san'] == 'Bxf7+');
      expect((bxf7['ply'], bxf7['move_number'], bxf7['sacrifice']), (7, 4, 2));
      expect(bxf7['game']['opening'], "King's Gambit");
    });

    test('filters', () {
      expect([for (final e in entries('brilliant')) e['san']], ['Bxf7+']);
      expect([for (final e in entries('sacrifice')) e['san']], ['f4']);
      expect(entries('starred'), isEmpty);
      expect(() => j.entries('nope'), throwsArgumentError);
    });

    test('note and star survive partial updates', () {
      j.saveNote(_gameId, 7, note: 'Opened the king for the attack');
      j.saveNote(_gameId, 7, starred: true); // keeps the note
      final e = entries().firstWhere((e) => e['ply'] == 7);
      expect((e['note'], e['starred']), ('Opened the king for the attack', true));
      expect(j.entries('starred')['counts']['noted'], 1);
    });

    test('starred ordinary move is kept until cleared', () {
      j.saveNote(_gameId, 1, starred: true); // 1.e4, not a sacrifice
      expect(entries().firstWhere((e) => e['ply'] == 1)['kind'], 'saved');
      j.saveNote(_gameId, 1, starred: false);
      expect([for (final e in entries()) e['ply']], isNot(contains(1)));
    });

    test('bad move throws', () {
      expect(() => j.saveNote(_gameId, 99, note: 'x'), throwsStateError);
      expect(() => j.saveNote('lichess:missing', 1, note: 'x'), throwsStateError);
    });

    test('old review is regraded', () {
      final data = db.getAnalysis(_gameId)!;
      data['version'] = reviewVersion - 1;
      for (final m in data['moves'] as List) {
        (m as Map).remove('sacrifice');
      }
      db.saveAnalysis(_gameId, data);
      expect(entries().length, 2);
      expect(db.getAnalysis(_gameId)!['version'], reviewVersion);
      expect(db.staleAnalysisIds(reviewVersion), isEmpty);
    });

    test('note survives regrade', () {
      j.saveNote(_gameId, 3, note: 'Gambit for the f-file');
      final data = db.getAnalysis(_gameId)!..['version'] = reviewVersion - 1;
      db.saveAnalysis(_gameId, data);
      expect(entries().firstWhere((e) => e['ply'] == 3)['note'], 'Gambit for the f-file');
    });

    test('kind rules', () {
      Map<String, dynamic> m(Map<String, dynamic> kw) => {'class': 'best', 'sacrifice': 0, 'san': 'Nf3', 'ep_played': 0.5, ...kw};
      expect(journalKindOf(m({'class': 'blunder', 'sacrifice': 3, 'san': 'Ng5', 'ep_played': 0.2})), isNull);
      expect(journalKindOf(m({'class': 'mistake', 'sacrifice': 2, 'san': 'Nxf7', 'ep_played': 0.25})), 'sacrifice');
      expect(journalKindOf(m({'class': 'mistake', 'sacrifice': 1, 'san': 'f4'})), isNull);
      expect(journalKindOf(m({'class': 'book', 'sacrifice': 1, 'san': 'f4'})), isNull);
    });
  });

  group('puzzles', () {
    late GambitDb db;
    late PuzzleService p;
    setUp(() {
      db = GambitDb.memory();
      db.run(
          "INSERT INTO games (id, site, pgn, white, black, result, user_color, end_time) "
          "VALUES ('g1', 'lichess', '1. e4 e5', 'me', 'op', '0-1', 'white', 5)");
      db.saveAnalysis('g1', {
        'version': reviewVersion,
        'accuracy': {'white': 50.0, 'black': 90.0},
        'moves': [
          {'ply': 1, 'color': 'white', 'class': 'blunder', 'san': 'f3', 'uci': 'f2f3', 'fen_before': Chess.initial.fen,
            'best_uci': 'e2e4', 'best_san': 'e4', 'best_pv_san': ['e4', 'e5'], 'ep_loss': 0.3},
          {'ply': 2, 'color': 'black', 'class': 'blunder', 'san': 'g5', 'uci': 'g7g5', 'fen_before': 'x',
            'best_uci': 'e7e5', 'best_san': 'e5', 'ep_loss': 0.3},
          {'ply': 3, 'color': 'white', 'class': 'good', 'san': 'Nc3', 'uci': 'b1c3', 'fen_before': 'y',
            'best_uci': 'g2g4', 'best_san': 'g4', 'ep_loss': 0.0},
        ],
      });
      p = PuzzleService(db, liveAnalyse: (fen, n) async => {
            'lines': [
              {'uci': 'e2e4', 'san': 'e4', 'white_cp': 40},
              {'uci': 'd2d4', 'san': 'd4', 'white_cp': 20},
              {'uci': 'g2g4', 'san': 'g4', 'white_cp': -90},
            ],
          });
    });
    tearDown(() => db.close());

    test('only the user\'s bad moves become puzzles, once', () {
      expect(p.build(), 1);
      expect(p.build(), 0);
      final next = p.nextPuzzle();
      expect(next['puzzle']['id'], 'g1#1');
      expect(next['puzzle']['line_san'], ['e4', 'e5']);
      expect(next['puzzle']['opponent'], 'op');
      expect(next['stats']['new'], 1);
    });

    test('submit schedules and dedupes by event id', () {
      p.build();
      final r = p.submit('g1#1', 3, eventId: 'e1', checkpoint: {'found': 2, 'total': 3, 'skipped': false});
      expect(r['due'] as int, greaterThan(nowSeconds()));
      expect(p.submit('g1#1', 3, eventId: 'e1')['duplicate'], isTrue);
      expect(db.one('SELECT COUNT(*) AS n FROM puzzle_reviews')!['n'], 1);
      expect(p.checkpointStats()['partial'], {'answers': 1, 'first_try': 100.0});
      expect((p.allPuzzles()['puzzles'] as List).single['last_rating'], 3);
    });

    test('alternative move within 40 cp is accepted', () async {
      p.build();
      expect((await p.checkMove('g1#1', 'e2e4'))['best'], isTrue);
      expect((await p.checkMove('g1#1', 'd2d4'))['ok'], isTrue);
      expect((await p.checkMove('g1#1', 'g2g4'))['ok'], isFalse);
    });
  });

  group('metrics', () {
    test('family collapses variations and moves', () {
      const cases = {
        'Sicilian Defense: Najdorf Variation': 'Sicilian Defense',
        'Italian Game 4.O O Nf6 5.Nc3 d6': 'Italian Game',
        'Kings Pawn Opening Kings Knight Variation': 'Kings Pawn Game',
        'Giuoco Piano Game Four Knights Game': 'Italian Game',
        'Scotch Game...4.Nxd4 Nxd4 5.Qxd4 d6': 'Scotch Game',
        'Scotch Game 3...exd4 4.Nxd4': 'Scotch Game',
        'Van t Kruijs Opening 1...e5': 'Van t Kruijs Opening',
        'Englund Gambit Declined': 'Englund Gambit',
        'Zukertort Opening: Tennison Gambit': 'Zukertort Opening',
        "King's Gambit Accepted": 'Kings Gambit',
      };
      cases.forEach((raw, want) => expect(openingFamily(raw), want, reason: raw));
      expect(openingFamily(null), 'Unknown');
    });

    const clockPgn = '[Termination "bob won on time"]\n\n1. e4 {[%clk 0:03:00]} 1... e5 { [%clk 0:02:58] } '
        '2. Nf3 {[%clk 0:02:59.5]} 2... Nc6 {[%clk 0:00:10]} 0-1';

    test('time control and clocks', () {
      expect(parseTimeControl('600'), (600.0, 0.0));
      expect(parseTimeControl('180+2'), (180.0, 2.0));
      expect(parseTimeControl('1/86400'), isNull);
      expect(parseTimeControl(null), isNull);
      expect(parseClocks(clockPgn), [180.0, 178.0, 179.5, 10.0]);
      expect(lostOnTime(clockPgn), isTrue);
      expect(lostOnTime('[Termination "Time forfeit"]'), isTrue);
      expect(lostOnTime('[Termination "Normal"]'), isFalse);
    });

    test('spent time includes the increment', () {
      final c = userClock({'time_control': '180+2', 'pgn': clockPgn, 'user_color': 'black'})!;
      expect(c.left, [178.0, 10.0]);
      expect(c.spent, [4.0, 170.0]);
    });

    test('time summary', () {
      final db = GambitDb.memory();
      db.upsertGames([_game('g', clockPgn, result: '1-0', color: 'black', tc: '180+0')]);
      db.saveAnalysis('g', {
        'version': reviewVersion,
        'accuracy': {'white': null, 'black': 50.0},
        'moves': [
          {'ply': 2, 'color': 'black', 'class': 'good', 'accuracy': 90.0, 'ep_played': 0.5},
          {'ply': 4, 'color': 'black', 'class': 'blunder', 'accuracy': 10.0, 'ep_played': 0.2},
        ],
      });
      final m = MetricsService(db).compute(minGames: 1);
      final t = m['time'] as Map<String, dynamic>;
      expect(t['flag_losses'], 1);
      expect(t['trouble']['games'], 1);
      expect(t['errors']['low'], {'moves': 0, 'per_100': null}); // clock was fine before move 2
      expect(t['errors']['normal']['per_100'], 50.0);
      expect(m['total']['losses'], 1);
      expect(m['total']['ep10'], 20.0);
      expect((m['phases'] as List).first['big_errors_per_100'], 50.0);
      db.close();
    });
  });

  group('store', () {
    test('settings merge over defaults', () {
      final db = GambitDb.memory();
      expect(db.settings()['coach_backend'], 'none');
      db.saveSettings({'coach_backend': 'anthropic', 'review_nodes': 1000});
      expect(db.settings()['coach_backend'], 'anthropic');
      expect(db.settings()['review_nodes'], 1000);
      db.close();
    });

    test('upsert keeps site accuracy and counts games', () {
      final db = GambitDb.memory();
      db.upsertGames([_game('a', '1. e4')..['site_acc_white'] = 80.0]);
      db.upsertGames([_game('a', '1. e4')]);
      expect(db.countGames(), 1);
      expect(db.getGame('a')!['site_acc_white'], 80.0);
      expect(db.latestEndTime('x'), 1);
      db.close();
    });

    test('cache expiry', () {
      final db = GambitDb.memory();
      db.cachePut('k', {'v': 1});
      expect(db.cacheGet('k', maxAgeSeconds: 60), {'v': 1});
      db.run("UPDATE agent_cache SET created_at = 0 WHERE key = 'k'");
      expect(db.cacheGet('k', maxAgeSeconds: 60), isNull);
      db.close();
    });
  });

  group('importers', () {
    test('chess.com row', () {
      final row = chesscomRow({
        'rules': 'chess',
        'url': 'https://www.chess.com/game/live/123/',
        'pgn': '[ECO "C50"]\n[ECOUrl "https://www.chess.com/openings/Italian-Game"]\n\n1. e4',
        'white': {'username': 'Me', 'rating': 1500, 'result': 'win'},
        'black': {'username': 'op', 'rating': 1400, 'result': 'resigned'},
        'accuracies': {'white': 81.5},
        'time_class': 'blitz',
        'time_control': '300',
        'end_time': 99,
      }, 'me')!;
      expect(row['id'], 'chesscom:123');
      expect(row['result'], '1-0');
      expect(row['user_color'], 'white');
      expect(row['opening'], 'Italian Game');
      expect(row['eco'], 'C50');
      expect(row['site_acc_white'], 81.5);
      expect(chesscomRow({'rules': 'chess960', 'pgn': 'x'}, 'me'), isNull);
    });

    test('lichess row', () {
      final row = lichessRow({
        'id': 'abc',
        'variant': 'standard',
        'pgn': '1. e4',
        'players': {
          'white': {'user': {'name': 'op'}, 'rating': 1500},
          'black': {'user': {'name': 'Me'}, 'rating': 1600, 'analysis': {'accuracy': 77}},
        },
        'winner': 'black',
        'speed': 'rapid',
        'clock': {'initial': 600, 'increment': 5},
        'lastMoveAt': 5000,
        'opening': {'eco': 'B01', 'name': 'Scandinavian Defense'},
      }, 'me')!;
      expect(row['id'], 'lichess:abc');
      expect(row['result'], '0-1');
      expect(row['user_color'], 'black');
      expect(row['time_control'], '600+5');
      expect(row['end_time'], 5);
      expect(row['site_acc_black'], 77.0);
    });

    test('chess.com archives skip old months and retry after 429', () async {
      var calls = 0, slept = 0;
      final client = MockClient((req) async {
        calls++;
        if (req.url.path.endsWith('/archives')) {
          return http.Response(jsonEncode({'archives': ['https://api.chess.com/pub/player/me/games/2020/01', 'https://api.chess.com/pub/player/me/games/2026/11']}), 200);
        }
        if (calls == 2) return http.Response('slow down', 429);
        return http.Response(jsonEncode({'games': [{
          'rules': 'chess', 'url': 'https://www.chess.com/game/live/7', 'pgn': '1. e4',
          'white': {'username': 'me', 'result': 'win'}, 'black': {'username': 'op', 'result': 'checkmated'},
          'end_time': 1800000000,
        }]}), 200);
      });
      final imp = GameImporter(client: client, sleep: (_) async => slept++);
      final since = DateTime.utc(2025).millisecondsSinceEpoch ~/ 1000;
      final rows = await imp.chesscomGames('Me', since, (_) {}).toList();
      expect(rows.single['id'], 'chesscom:7');
      expect(slept, 1);
      expect(calls, 3); // archives, 429, retry; 2020 month never fetched
    });
  });

  group('explorer', () {
    test('caches answers for a week and needs a token for lichess', () async {
      var calls = 0;
      final client = MockClient((req) async {
        calls++;
        return http.Response(jsonEncode({
          'white': 10, 'draws': 5, 'black': 3, 'opening': {'name': 'Start'},
          'moves': [
            {'san': 'e4', 'uci': 'e2e4', 'white': 6, 'draws': 2, 'black': 1, 'averageRating': 2400},
            {'san': 'a3', 'uci': 'a2a3', 'white': 0, 'draws': 0, 'black': 0},
          ],
        }), 200);
      });
      final db = GambitDb.memory();
      final ex = ExplorerService(db, client: client);
      final r = await ex.lookup(Chess.initial.fen);
      expect((r['moves'] as List).single['san'], 'e4');
      await ex.lookup(Chess.initial.fen.replaceFirst(' 0 1', ' 3 9')); // same position, other counters
      expect(calls, 1);
      expect(() => ex.lookup(Chess.initial.fen, source: 'lichess'), throwsA(isA<ExplorerException>()));
      db.close();
    });
  });
}
