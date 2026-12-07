// Engine layer: UCI parsing, cloud eval, the cache-cloud-local order, live eval, the job queue.
// The real-Stockfish test runs only when GAMBIT_STOCKFISH points at an engine binary.
import 'dart:convert';
import 'dart:io';

import 'package:chess_core/chess_core.dart';
import 'package:dartchess/dartchess.dart' show Chess, Position, Setup;
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

/// Answers every position with its first legal moves, +30 for the side to move.
class FakeEngine implements UciEngine {
  int calls = 0;
  @override
  String get name => 'Fake';
  @override
  Future<List<PvLine>> analyse(String fen, {required int nodes, int multiPv = 3}) async {
    calls++;
    final pos = Chess.fromSetup(Setup.parseFen(fen));
    final moves = legalMoveList(pos).take(multiPv).toList();
    return [
      for (var i = 0; i < moves.length; i++)
        PvLine(multiPv: i + 1, depth: 12, cp: 30 - 10 * i, moves: [standardMove(pos, moves[i]).uci]),
    ];
  }

  @override
  Future<void> dispose() async {}
}

void main() {
  test('the full phone net needs consent and must match its fingerprint', () async {
    final dir = Directory.systemTemp.createTempSync('gambit_net');
    try {
      expect(() => downloadFullNet(dir, consented: false), throwsA(isA<ConsentRequired>()));
      final fake = MockClient.streaming((req, _) async => http.StreamedResponse(Stream.value(utf8.encode('not a net')), 200));
      await expectLater(downloadFullNet(dir, consented: true, client: fake), throwsA(isA<HashMismatch>()));
      expect(File(fullNetPathIn(dir)).existsSync(), isFalse, reason: 'a bad download is not kept');
    } finally {
      dir.deleteSync(recursive: true);
    }
  });

  test('info line parser', () {
    final l = parseInfoLine('info depth 20 seldepth 28 multipv 2 score cp -31 nodes 1200 nps 9 pv e7e5 g1f3')!;
    expect((l.depth, l.multiPv, l.cp, l.mate), (20, 2, -31, null));
    expect(l.moves, ['e7e5', 'g1f3']);
    expect(parseInfoLine('info depth 9 score mate -3 pv e1g1')!.mate, -3);
    expect(parseInfoLine('info depth 20 score cp 31 lowerbound pv e2e4'), isNull);
    expect(parseInfoLine('info string NNUE enabled'), isNull);
    final col = EvalCollector()
      ..feed('info depth 5 multipv 1 score cp 10 pv e2e4')
      ..feed('info depth 6 multipv 1 score cp 20 pv d2d4')
      ..feed('info depth 6 multipv 2 score cp 5 pv e2e4');
    expect(col.feed('bestmove d2d4'), isTrue);
    expect([for (final p in col.result()) p.moves.first], ['d2d4', 'e2e4']);
  });

  test('mate scores map like the hub', () {
    expect(scoreCp(null, 3), cpClamp);
    expect(scoreCp(null, -2), -cpClamp);
    expect(scoreCp(2500, null), cpClamp);
    expect(scoreCp(-40, null), -40);
  });

  group('engine service', () {
    late GambitDb db;
    late FakeEngine fake;
    var cloudCalls = 0;
    var cloudDepth = 40;
    setUp(() {
      db = GambitDb.memory();
      fake = FakeEngine();
      cloudCalls = 0;
      cloudDepth = 40;
    });
    tearDown(() => db.close());

    EngineService service({bool cloudHit = true}) => EngineService(db,
        local: fake,
        cloud: CloudEvalClient(
            client: MockClient((req) async {
              cloudCalls++;
              if (!cloudHit) return http.Response('{}', 404);
              return http.Response(
                  jsonEncode({
                    'depth': cloudDepth,
                    'knodes': 9000,
                    'pvs': [
                      {'moves': 'e2e4 e7e5', 'cp': 25},
                      {'moves': 'd2d4 d7d5', 'cp': 20},
                      {'moves': 'g1f3', 'mate': 9},
                    ],
                  }),
                  200);
            }),
            sleep: (_) async {}));

    test('cloud first, then the cache', () async {
      final s = service();
      final a = await s.evaluate(Chess.initial, nodes: 1000);
      expect([for (final l in a.lines) l.move.uci], ['e2e4', 'd2d4', 'g1f3']);
      expect(a.lines.last.cp, cpClamp);
      final b = await s.evaluate(Chess.initial, nodes: 1000, multipv: 2);
      expect(b.lines.length, 2);
      expect((cloudCalls, fake.calls), (1, 0));
      expect(s.stats, {'cache': 1, 'cloud': 1, 'local': 0});
    });

    test('cloud miss or shallow answer falls back to the local engine', () async {
      final s = service(cloudHit: false);
      await s.evaluate(Chess.initial, nodes: 1000);
      expect(fake.calls, 1);
      cloudDepth = 10;
      final pos = Chess.initial.play(parseUci('e2e4'));
      await service().evaluate(pos, nodes: 1000);
      expect(fake.calls, 2);
    });

    test('cloud off uses only the engine; no engine throws', () async {
      final s = service()..useCloud = false;
      await s.evaluate(Chess.initial, nodes: 1000);
      expect((cloudCalls, fake.calls), (0, 1));
      final none = EngineService(db);
      expect(() => none.evaluate(Chess.initial.play(parseUci('d2d4')), nodes: 1), throwsA(isA<EngineUnavailable>()));
    });

    test('terminal positions need no engine', () async {
      final mate = Chess.fromSetup(Setup.parseFen('rnb1kbnr/pppp1ppp/8/4p3/6Pq/5P2/PPPPP2P/RNBQKBNR w KQkq - 1 3'));
      final e = await EngineService(db).evaluate(mate, nodes: 1);
      expect(e.terminalCp, -cpClamp * 10);
      final live = await EngineService(db).liveEval(mate.fen, nodes: 1);
      expect((live['white_cp'], live['white_mate'], live['game_over']), (-cpClamp, 0, '0-1'));
    });

    test('live eval is from White\'s side with SAN', () async {
      final s = service(cloudHit: false);
      final fen = Chess.initial.play(parseUci('e2e4')).fen; // black to move
      final live = await s.liveEval(fen, nodes: 1000);
      final first = (live['lines'] as List).first as Map;
      expect(live['white_cp'], -30);
      expect(first['san'], isNotEmpty);
      expect(first['pv_san'], [first['san']]);
    });

    test('castling arrives and leaves as e1g1', () async {
      final pos = Chess.fromSetup(Setup.parseFen('r3k2r/8/8/8/8/8/8/R3K2R w KQkq - 0 1'));
      db.run('INSERT INTO eval_cache (fen, multipv, data, source, depth, created_at) VALUES (?, 1, ?, ?, 30, 0)',
          [epdOf(pos), jsonEncode([[50, null, ['e1g1', 'e8c8']]]), 'cloud']);
      final live = await EngineService(db).liveEval(pos.fen, multipv: 1, nodes: 1);
      final line = (live['lines'] as List).single as Map;
      expect((line['uci'], line['san']), ('e1g1', 'O-O'));
      expect(line['pv_san'], ['O-O', 'O-O-O']);
    });
  });

  group('job queue', () {
    late GambitDb db;
    late JobQueue jobs;
    setUp(() {
      db = GambitDb.memory();
      jobs = JobQueue(db, engine: EngineService(db, local: FakeEngine()));
      db.run("INSERT INTO games (id, site, pgn, white, black, result, user_color, end_time) "
          "VALUES ('g1', 'lichess', '1. e4 e5 2. Nf3 Nc6 3. Bb5 a6', 'me', 'op', '1-0', 'white', 5)");
    });
    tearDown(() => db.close());

    test('analyze reviews the game and reports progress', () async {
      final seen = <String>[];
      jobs.changes.listen((r) => seen.add('${r['status']}'));
      final id = jobs.analyzeRecent().single;
      await jobs.idle();
      final job = db.getJob(id)!;
      expect(job['status'], 'done', reason: '${job['message']}');
      expect(job['message'], startsWith('accuracy W'));
      final data = db.getAnalysis('g1')!;
      expect((data['moves'] as List).length, 6);
      expect((data['engine'], data['nodes'], data['version']), ('Fake', 300000, reviewVersion));
      await Future<void>.delayed(Duration.zero); // broadcast events arrive asynchronously
      expect(seen.first, 'queued');
      expect(seen.last, 'done');
      expect(jobs.analyzeRecent(), isEmpty); // nothing left to review
    });

    test('a failing job is reported and the queue goes on', () async {
      final bad = jobs.enqueue('analyze', 'missing');
      final ok = jobs.enqueue('regrade');
      await jobs.idle();
      expect(db.getJob(bad)!['status'], 'error');
      expect(db.getJob(ok)!['status'], 'done');
    });

    test('regrade updates stale reviews', () async {
      jobs.enqueue('analyze', 'g1');
      await jobs.idle();
      final data = db.getAnalysis('g1')!..['version'] = reviewVersion - 1;
      db.saveAnalysis('g1', data);
      expect(db.staleAnalysisIds(reviewVersion), ['g1']);
      final id = jobs.enqueue('regrade');
      await jobs.idle();
      expect(db.staleAnalysisIds(reviewVersion), isEmpty);
      expect(db.getJob(id)!['message'], '1 reviews re-graded');
    });

    test('sync imports from both sites', () async {
      db.saveSettings({'chesscom_username': 'me', 'lichess_username': 'me'});
      final client = MockClient((req) async {
        if (req.url.host == 'api.chess.com') {
          if (req.url.path.endsWith('archives')) return http.Response(jsonEncode({'archives': <String>[]}), 200);
        }
        return http.Response('', 404);
      });
      final q = JobQueue(db,
          engine: EngineService(db),
          importer: GameImporter(client: _Streaming(client, (req) {
            final line = jsonEncode({
              'id': 'L1', 'variant': 'standard', 'pgn': '1. d4', 'speed': 'blitz', 'lastMoveAt': 9000,
              'players': {'white': {'user': {'name': 'me'}}, 'black': {'user': {'name': 'op'}}},
            });
            return http.StreamedResponse(Stream.value(utf8.encode('$line\n')), 200);
          })));
      final id = q.enqueue('sync');
      await q.idle();
      expect(db.getJob(id)!['message'], '1 new games', reason: '${db.getJob(id)}');
      expect(db.getGame('lichess:L1')!['user_color'], 'white');
    });
  });

  test('bundled opening book', () {
    final files = [for (final f in Directory('assets/openings').listSync()) if (f.path.endsWith('.tsv')) (f as File).readAsStringSync()];
    final book = bookPositionsFromTsv(files);
    expect(book.length, greaterThan(3000));
    Position pos = Chess.initial;
    for (final u in ['e2e4', 'e7e5', 'f2f4']) {
      pos = playMove(pos, parseUci(u));
    }
    expect(book, contains(epdOf(pos)));
  });

  final sf = Platform.environment['GAMBIT_STOCKFISH'];
  test('real Stockfish over UCI', () async {
    final engine = UciProcess(sf!);
    try {
      final lines = await engine.analyse(Chess.initial.fen, nodes: 20000, multiPv: 3);
      expect(lines.length, 3);
      expect(lines.first.moves.first.length, greaterThanOrEqualTo(4));
      final db = GambitDb.memory();
      final data = await analyseGame(EngineService(db, local: engine), '1. e4 e5 2. Nf3 Nc6 3. Bc4 Bc5 4. O-O', nodes: 5000);
      expect(data['moves'], isNotEmpty);
      db.close();
      expect(() => engine.analyse('not a fen', nodes: 1), throwsFormatException);
    } finally {
      await engine.dispose();
    }
  }, skip: sf == null ? 'set GAMBIT_STOCKFISH to run' : false);
}

/// A client that serves streamed requests with [onSend] and plain GETs with [inner].
class _Streaming extends http.BaseClient {
  _Streaming(this.inner, this.onSend);
  final http.Client inner;
  final http.StreamedResponse Function(http.BaseRequest) onSend;
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async =>
      request.url.host == 'lichess.org' ? onSend(request) : inner.send(request);
}
