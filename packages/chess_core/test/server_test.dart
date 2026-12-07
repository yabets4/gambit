// The Dart API: HubClient over the in-process client, the PC server's security rules (ported
// from hub/tests/test_security.py), and merging a phone's data into the PC.
import 'dart:convert';
import 'dart:io';

import 'package:chess_core/chess_core.dart';
import 'package:dartchess/dartchess.dart' show Chess, Setup;
import 'package:http/http.dart' as http;
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';

class FakeEngine implements UciEngine {
  @override
  String get name => 'Fake';
  @override
  Future<List<PvLine>> analyse(String fen, {required int nodes, int multiPv = 3}) async {
    final pos = Chess.fromSetup(Setup.parseFen(fen));
    final moves = legalMoveList(pos).take(multiPv).toList();
    return [
      for (var i = 0; i < moves.length; i++) PvLine(multiPv: i + 1, depth: 12, cp: 30 - 10 * i, moves: [standardMove(pos, moves[i]).uci]),
    ];
  }

  @override
  Future<void> dispose() async {}
}

({GambitDb db, GambitApi api, PairingService pairing}) _setup() {
  final db = GambitDb.memory();
  final engine = EngineService(db, local: FakeEngine(), useCloud: false);
  final pairing = PairingService(db);
  final api = GambitApi(db, engine: engine, jobs: JobQueue(db, engine: engine), pairing: pairing);
  db.run("INSERT INTO games (id, site, pgn, white, black, result, user_color, end_time, opening) "
      "VALUES ('lichess:g1', 'lichess', '1. e4 e5 2. Nf3 Nc6 3. Bb5 a6', 'me', 'op', '1-0', 'white', 5, 'Ruy Lopez')");
  return (db: db, api: api, pairing: pairing);
}

class _Conn implements HttpConnectionInfo {
  _Conn(String ip) : remoteAddress = InternetAddress(ip);
  @override
  final InternetAddress remoteAddress;
  @override
  int get localPort => 8765;
  @override
  int get remotePort => 50000;
}

Request _req(String method, String path,
        {String ip = '127.0.0.1', String host = '127.0.0.1:8765', Map<String, String> headers = const {}, Object? body}) =>
    Request(method, Uri.parse('http://$host$path'),
        headers: {'host': host, ...headers},
        body: body == null ? null : jsonEncode(body),
        context: {'shelf.io.connection_info': _Conn(ip)});

Future<(int, dynamic)> _call(HubServer s, Request r) async {
  final res = await s.handle(r);
  return (res.statusCode, jsonDecode(await res.readAsString()));
}

void main() {
  group('HubClient on the in-process API', () {
    test('review a game, then read it back the way the pages do', () async {
      final t = _setup();
      final hub = HubClient(baseUrl: 'http://local', client: InProcessClient(t.api));
      expect(await hub.ping(), isTrue);
      final status = await hub.status();
      expect((status.engineAvailable, status.games), (true, 1));
      final jobId = await hub.analyze('lichess:g1');
      final job = await hub.waitJob(jobId, every: const Duration(milliseconds: 10));
      expect(job.status, 'done');
      final detail = await hub.game('lichess:g1');
      expect(detail.analysis, isNotNull);
      final ex = await hub.explain('lichess:g1', 1, useLlm: false);
      expect(ex.template, isNotEmpty);
      expect((await hub.games()).total, 1);
      expect((await hub.openings()).repertoires, isEmpty);
      expect((await hub.journal()).entries, isA<List>());
      expect(() => hub.game('nope'), throwsA(isA<HubException>().having((e) => e.statusCode, 'status', 404)));
      final settings = await hub.saveSettings({'chesscom_username': 'me'});
      expect(settings['chesscom_username'], 'me');
      expect((await hub.liveEval(Chess.initial.fen)).lines, isNotEmpty);
      t.db.close();
    });

    test('coach routes say no coach is set up', () async {
      final t = _setup();
      final hub = HubClient(baseUrl: 'http://local', client: InProcessClient(t.api));
      expect(() => hub.gambitSend('hi'), throwsA(isA<HubException>().having((e) => e.statusCode, 'status', 503)));
      expect(await hub.gambitConversations(), isEmpty);
      t.db.close();
    });
  });

  group('PC server security', () {
    late ({GambitDb db, GambitApi api, PairingService pairing}) t;
    late HubServer server;
    setUp(() {
      t = _setup();
      server = HubServer(t.api, t.pairing);
    });
    tearDown(() => t.db.close());

    test('host names', () {
      expect(hostName('127.0.0.1:8765'), '127.0.0.1');
      expect(hostName('[::1]:8765'), '::1');
      expect(hostName('Example.com'), 'example.com');
    });

    test('same-PC reads work; writes need the client header', () async {
      expect((await _call(server, _req('GET', '/api/status'))).$1, 200);
      expect((await _call(server, _req('POST', '/api/sync'))).$1, 403);
      expect((await _call(server, _req('POST', '/api/sync', headers: {'x-gambit-client': 'gambit-app'}))).$1, 200);
    });

    test('DNS rebinding: loopback IP with a foreign Host is remote', () async {
      final r = await _call(server, _req('GET', '/api/status', host: 'evil.example:8765'));
      expect(r.$1, 401);
    });

    test('a proxy header makes a loopback call remote', () async {
      final r = await _call(server, _req('GET', '/api/status', headers: {'x-forwarded-for': '1.2.3.4'}));
      expect(r.$1, 401);
    });

    test('remote calls need a token; ping and claim are public', () async {
      const ip = '192.168.1.20', host = '192.168.1.5:8765';
      expect((await _call(server, _req('GET', '/api/status', ip: ip, host: host))).$1, 401);
      expect((await _call(server, _req('GET', '/api/ping', ip: ip, host: host))).$1, 200);
      expect((await _call(server, _req('POST', '/api/pair/claim', ip: ip, host: host, body: {'code': '1'}))).$1, 410);
    });

    test('pairing issues a token; it can be revoked', () async {
      const ip = '192.168.1.20', host = '192.168.1.5:8765';
      final start = await _call(server, _req('POST', '/api/pair/start', headers: {'x-gambit-client': 'gambit-app'}));
      expect(start.$1, 200);
      final code = start.$2['code'] as String;
      expect((await _call(server, _req('POST', '/api/pair/start', ip: ip, host: host))).$1, 401);
      final claim = await _call(server, _req('POST', '/api/pair/claim', ip: ip, host: host, body: {'code': code, 'name': 'Pixel'}));
      expect(claim.$1, 200);
      final token = claim.$2['token'] as String;
      final auth = {'x-hub-token': token};
      expect((await _call(server, _req('GET', '/api/status', ip: ip, host: host, headers: auth))).$1, 200);
      // the code is single-use
      expect((await _call(server, _req('POST', '/api/pair/claim', ip: ip, host: host, body: {'code': code}))).$1, 410);
      // only the PC lists and removes devices
      expect((await _call(server, _req('GET', '/api/devices', ip: ip, host: host, headers: auth))).$1, 403);
      final devices = (await _call(server, _req('GET', '/api/devices'))).$2 as List;
      expect(devices.single['name'], 'Pixel');
      await _call(server, _req('DELETE', '/api/devices/${devices.single['id']}', headers: {'x-gambit-client': 'gambit-app'}));
      expect((await _call(server, _req('GET', '/api/status', ip: ip, host: host, headers: auth))).$1, 401);
    });

    test('wrong codes from one device do not lock out another', () async {
      final code = t.pairing.start();
      for (var i = 0; i < PairLimiter.perClient; i++) {
        expect(() => t.pairing.claim('000000x', client: 'A'), throwsA(isA<ApiError>()));
      }
      expect(() => t.pairing.claim(code, client: 'A'), throwsA(isA<ApiError>().having((e) => e.status, 'status', 429)));
      expect(t.pairing.claim(code, client: 'B'), isNotEmpty);
    });

    test('a phone cannot set the engine path or coach URL', () async {
      final token = t.pairing.issueToken('Phone');
      const ip = '192.168.1.20', host = '192.168.1.5:8765';
      for (final key in ['stockfish_path', 'coach_base_url', 'ollama_url']) {
        final r = await _call(server, _req('PUT', '/api/settings', ip: ip, host: host, headers: {'x-hub-token': token}, body: {key: 'x'}));
        expect(r.$1, 403, reason: key);
      }
      final ok = await _call(server, _req('PUT', '/api/settings', ip: ip, host: host, headers: {'x-hub-token': token}, body: {'lichess_username': 'me'}));
      expect(ok.$1, 200);
      final bad = await _call(server,
          _req('PUT', '/api/settings', headers: {'x-gambit-client': 'gambit-app'}, body: {'stockfish_path': 'C:/Windows/notepad.exe'}));
      expect(bad.$1, 400);
    });

    test('the agent tool endpoint needs this PC and the sandbox secret', () async {
      final engine = EngineService(t.db, local: FakeEngine(), useCloud: false);
      final jobs = JobQueue(t.db, engine: engine);
      final coach = GambitCoach(t.db, engine: engine, jobs: jobs, tools: CoachTools(t.db, engine: engine, jobs: jobs));
      t.api.coach = coach;
      final body = {'tool': 'gb', 'args': ['me']};
      const h = {'x-gambit-client': 'gambit-tools'};
      expect((await _call(server, _req('POST', '/api/tools/run', headers: h, body: body))).$1, 403);
      expect((await _call(server, _req('POST', '/api/tools/run', headers: {...h, 'x-tool-token': 'guess'}, body: body))).$1, 403);
      final token = t.pairing.issueToken('Phone');
      final remote = await _call(server, _req('POST', '/api/tools/run',
          ip: '192.168.1.20', host: '192.168.1.5:8765', headers: {...h, 'x-hub-token': token, 'x-tool-token': coach.toolToken}, body: body));
      expect(remote.$1, 403);
      final ok = await _call(server, _req('POST', '/api/tools/run', headers: {...h, 'x-tool-token': coach.toolToken}, body: body));
      expect(ok.$1, 200);
      expect(ok.$2['text'], contains('games stored: 1'));
    });

    test('serves real HTTP on loopback', () async {
      final s = HubServer(t.api, t.pairing, port: 0 + 18765);
      await s.start();
      try {
        final hub = HubClient(baseUrl: 'http://127.0.0.1:18765');
        expect(await hub.ping(), isTrue);
        expect((await hub.status()).games, 1);
      } finally {
        await s.stop();
      }
    });
  });

  test('the sample games load with their reviews and puzzles', () async {
    final db = GambitDb.memory();
    final counts = importBundle(db, jsonDecode(File('assets/demo/demo.json').readAsStringSync()) as Map<String, dynamic>);
    expect(counts['games'], 3);
    expect(counts['analyses'], 3);
    final engine = EngineService(db, useCloud: false);
    final hub = HubClient(baseUrl: 'http://demo', client: InProcessClient(GambitApi(db, engine: engine, jobs: JobQueue(db, engine: engine))));
    final games = await hub.games();
    expect(games.games.map((g) => g.id).toList(), ['demo:opera', 'demo:evergreen', 'demo:immortal']);
    expect((await hub.game('demo:opera')).analysis, isNotNull);
    expect((await hub.explain('demo:opera', 33, useLlm: false)).template, contains('Rd8'));
    db.close();
  });

  group('merge on pairing', () {
    test('phone data moves into the PC once', () async {
      final phone = _setup(), pc = _setup();
      final phoneHub = HubClient(baseUrl: 'http://local', client: InProcessClient(phone.api));
      // the phone reviewed its game, wrote a note, added a line and trained it
      await phoneHub.waitJob(await phoneHub.analyze('lichess:g1'), every: const Duration(milliseconds: 10));
      await phoneHub.saveJournal('lichess:g1', 3, note: 'from the bus');
      final o = OpeningsService(phone.db);
      final rep = o.createRepertoire('Phone rep', 'white');
      o.addLine(rep, ['e4', 'e5', 'Nf3']);
      final item = o.nextItem(repId: rep, mode: 'learn')!;
      o.record(rep, 'learn', [for (final m in item['moves'] as List) if (m['user'] == true) {'node_id': m['node_id'], 'rating': 3}]);
      phone.db.run("INSERT INTO games (id, site, pgn, user_color, end_time) VALUES ('chesscom:7', 'chesscom', '1. d4', 'white', 9)");

      final bundle = await phoneHub.exportBundle();
      final pcHub = HubClient(baseUrl: 'http://local', client: InProcessClient(pc.api));
      final counts = await pcHub.mergeBundle(jsonDecode(jsonEncode(bundle)) as Map<String, dynamic>);
      expect(counts['games'], 1);
      expect(counts['analyses'], 1);
      expect(counts['notes'], 1);
      expect(counts['lines'], 3);
      expect(counts['cards'], 2);
      final pcRep = pc.db.one("SELECT id FROM repertoires WHERE name = 'Phone rep'")!['id'] as int;
      expect(OpeningsService(pc.db).detail(pcRep)['repertoire']['cards'], 2);
      expect(pc.db.getAnalysis('lichess:g1'), isNotNull);

      final again = await pcHub.mergeBundle(jsonDecode(jsonEncode(bundle)) as Map<String, dynamic>);
      expect(again.values.every((v) => v == 0), isTrue, reason: '$again');
      phone.db.close();
      pc.db.close();
    });

    test('a paired phone syncs: offline answers reach the PC, unpairing brings the PC data back', () async {
      final pc = _setup(), phone = _setup();
      pc.db.run("INSERT INTO puzzles (id, game_id, ply, fen, color, played_san, cls, solution_uci, solution_san, line_json, created_at) "
          "VALUES ('lichess:g1#7', 'lichess:g1', 7, '8/8/8/8/8/8/8/K6k w - - 0 1', 'white', 'Ka2', 'blunder', 'a1b1', 'Kb1', '[\"Kb1\"]', 1)");
      final link = _Switch(InProcessClient(pc.api));
      final paired = HubClient(baseUrl: 'http://pc', client: link, offline: OfflineStore(MemoryStore()));
      expect((await paired.allPuzzles()).single.id, 'lichess:g1#7'); // online: the phone keeps a copy

      link.up = false; // the phone leaves the house
      await paired.submitPuzzle('lichess:g1#7', 3);
      expect(paired.pendingChanges, 1);

      link.up = true;
      await paired.syncNow(force: true);
      expect(paired.pendingChanges, 0);
      expect(pc.db.one("SELECT reps FROM puzzles WHERE id = 'lichess:g1#7'")!['reps'], 1);

      // unpair: the PC's data lands in the phone's own database
      importBundle(phone.db, await paired.exportBundle());
      expect(phone.db.one("SELECT reps FROM puzzles WHERE id = 'lichess:g1#7'")?['reps'], 1);
      pc.db.close();
      phone.db.close();
    });
  });
}

/// A link to the PC that can be cut.
class _Switch extends http.BaseClient {
  _Switch(this.inner);
  final http.Client inner;
  bool up = true;
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    if (!up) throw const SocketException('PC unreachable');
    return inner.send(request);
  }
}
