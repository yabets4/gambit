/// The Gambit REST API in Dart: the same routes and JSON as `hub/hub/server.py`.
///
/// It runs in-process on every device (the app talks to it through [InProcessClient]) and, on a
/// PC that allows phones, behind [HubServer] with the hub's security rules. Old phone builds keep
/// working against a new PC because nothing about the wire format changed.
library;

import 'dart:io' as io;

import 'package:dartchess/dartchess.dart';

import '../coach/explain.dart';
import '../engine/engine_service.dart';
import '../explorer_service.dart';
import '../jobs.dart';
import '../journal_service.dart';
import '../metrics_service.dart';
import '../openings_service.dart';
import '../puzzle_service.dart';
import '../review.dart';
import '../store.dart';
import 'api_error.dart';
import 'merge.dart';
import 'pairing.dart';

/// Settings a remote device may not change: this device runs `stockfish_path` and calls the
/// coach URL.
const localOnlySettings = {'stockfish_path', 'ollama_url', 'coach_base_url'};

/// The AI side of the API (step "coach"). Without one, explanations are rule-based only.
abstract class CoachBackend {
  /// `/api/agent`: which coaches exist here and which one is selected.
  Map<String, dynamic> status();

  /// The `llm` part of `/api/status` ({running, model, model_installed, models}).
  Map<String, dynamic> llmStatus();

  /// Coach wording for one reviewed move, or null. Throws [ApiError] to report a coach failure.
  Future<({String text, String backend})?> explain(String gameId, int ply, Map<String, dynamic> move,
      {String? userColor, bool refresh = false});

  int buildCourse(String topic, String color, String? name);
  int fillGap(int repId, List<String> sans);
  int refreshInsights();
  int gameInsight(String gameId);

  Map<String, dynamic> send(String text, String? conv, Map<String, dynamic>? context);
  List<Map<String, dynamic>> conversations();
  List<Map<String, dynamic>> messages(String conv);
  void deleteConversation(String conv);

  /// The secret the coding agents' tool scripts send (null where there are none).
  String? get toolToken;

  /// Ask the selected coach a tiny question: {ok, backend, text} or {ok: false, error}.
  Future<Map<String, dynamic>> test();

  /// Run a sandbox tool command (`sf eval <fen>`, `gb games 5`) for a coding agent.
  Future<String> runTool(String tool, List<String> args);
}

class GambitApi {
  GambitApi(
    this.db, {
    required this.engine,
    required this.jobs,
    ExplorerService? explorer,
    this.coach,
    this.pairing,
    this.bookSize = 0,
    this.lanAddresses,
    this.port = 8765,
    this.onShutdown,
  })  : explorer = explorer ?? ExplorerService(db),
        openings = OpeningsService(db),
        metrics = MetricsService(db);

  final GambitDb db;
  final EngineService engine;
  final JobQueue jobs;
  final ExplorerService explorer;
  final OpeningsService openings;
  final MetricsService metrics;
  CoachBackend? coach;

  /// Present on a PC that can pair phones.
  final PairingService? pairing;
  /// Opening-book positions loaded (shown in `/api/status`).
  int bookSize;
  final Future<List<String>> Function()? lanAddresses;
  final int port;
  final void Function()? onShutdown;

  JournalService get _journal => JournalService(db, book: jobs.book());
  PuzzleService get _puzzles => PuzzleService(db, liveAnalyse: (fen, n) => engine.liveEval(fen, multipv: n, nodes: _liveNodes));
  int get _liveNodes => (db.settings()['live_nodes'] as num?)?.toInt() ?? 1000000;

  /// Handle one call. [local] is true for the app on this device; remote callers are already
  /// authenticated by [HubServer]. Returns the JSON body; throws [ApiError].
  Future<Object?> handle(String method, String path, {Map<String, String> query = const {}, Object? body, bool local = true, String client = ''}) async {
    final seg = Uri.parse(path).pathSegments.where((s) => s.isNotEmpty).map(Uri.decodeComponent).toList();
    if (seg.length < 2 || seg[0] != 'api') throw ApiError(404, 'Not Found');
    final b = body is Map ? body.cast<String, dynamic>() : const <String, dynamic>{};
    final r = seg.sublist(1);
    final m = method.toUpperCase();
    String q(String k) => query[k] ?? '';
    int? qi(String k) => query[k] == null || query[k]!.isEmpty ? null : int.tryParse(query[k]!);
    void requireLocal(String what) {
      if (!local) throw ApiError(403, '$what only from the app on this PC');
    }

    switch ((m, r)) {
      // ---------------- pairing ----------------
      case ('GET', ['ping']):
        return {'app': 'gambit-hub'};
      case ('POST', ['pair', 'start']):
        requireLocal('pairing can be started');
        final p = _pairingOrThrow();
        return {
          'code': p.start(),
          'expires_in': pairCodeSeconds,
          'addresses': await (lanAddresses?.call() ?? Future.value(const <String>[])),
          'port': port,
        };
      case ('POST', ['pair', 'claim']):
        return {'token': _pairingOrThrow().claim('${b['code'] ?? ''}', name: b['name'] as String?, client: client)};
      case ('GET', ['devices']):
        requireLocal('paired devices are listed');
        return pairing?.devices() ?? const [];
      case ('DELETE', ['devices', final id]):
        requireLocal('devices can be removed');
        if (!(_pairingOrThrow().revoke(id))) throw ApiError(404, 'no such device');
        return {'ok': true};

      case ('POST', ['merge']):
        // A phone that was used on its own hands over its data when it pairs.
        try {
          return importBundle(db, b);
        } on FormatException catch (e) {
          throw ApiError(400, e.message);
        }
      case ('GET', ['export']):
        return exportBundle(db);

      // ---------------- status, settings, jobs ----------------
      case ('GET', ['status']):
        return {
          'engine': {'available': engine.hasLocal, 'name': engine.local?.name},
          'llm': coach?.llmStatus() ?? {'running': false, 'model': '', 'model_installed': false, 'models': const []},
          'book_positions': bookSize,
          'games': db.countGames(),
          'queued_jobs': jobs.pending,
          'usernames': {'chesscom': db.usernames().chesscom, 'lichess': db.usernames().lichess},
        };
      case ('GET', ['settings']):
        return db.settings();
      case ('PUT', ['settings']):
        final blocked = localOnlySettings.intersection(b.keys.toSet()).toList()..sort();
        if (blocked.isNotEmpty && !local) throw ApiError(403, '${blocked.join(', ')} can only be changed on the PC');
        final sf = b['stockfish_path'];
        if (sf is String && sf.isNotEmpty) {
          final f = io.File(sf);
          if (!f.existsSync() || !f.uri.pathSegments.last.toLowerCase().contains('stockfish')) {
            throw ApiError(400, 'stockfish_path must be an existing Stockfish executable');
          }
        }
        return db.saveSettings(b.cast<String, Object?>());
      case ('POST', ['sync']):
        return {'job_id': jobs.enqueue('sync')};
      case ('GET', ['jobs']):
        return db.recentJobs(qi('limit') ?? 30);
      case ('POST', ['shutdown']):
        requireLocal('the hub can be stopped');
        onShutdown?.call();
        return {'ok': true};

      // ---------------- games and reviews ----------------
      case ('GET', ['games']):
        final site = query['site'], tc = query['time_class'], op = query['opening'];
        return {
          'total': db.countGames(site: site, timeClass: tc, opening: op),
          'games': db.listGames(limit: qi('limit') ?? 50, offset: qi('offset') ?? 0, site: site, timeClass: tc, opening: op),
          'stats': db.gameStats(site: site, timeClass: tc, opening: op),
        };
      case ('GET', ['games', 'openings']):
        return {'openings': db.openingFamilies()};
      case ('GET', ['games', final id]):
        final game = db.getGame(id);
        if (game == null) throw ApiError(404, 'game not found');
        final a = _currentAnalysis(game);
        return {'game': game, 'analysis': a == null ? null : (Map.of(a)..remove('raw'))};
      case ('POST', ['games', final id, 'analyze']):
        if (db.getGame(id) == null) throw ApiError(404, 'game not found');
        _requireEngine();
        return {'job_id': jobs.enqueue('analyze', id)};
      case ('POST', ['analyze_recent']):
        _requireEngine();
        return {'job_ids': jobs.analyzeRecent(qi('limit') ?? 10)};
      case ('POST', ['eval']):
        final fen = '${b['fen'] ?? ''}';
        try {
          Chess.fromSetup(Setup.parseFen(fen));
        } catch (e) {
          throw ApiError(400, 'bad FEN: $e');
        }
        try {
          return await engine.liveEval(fen, multipv: ((b['multipv'] as num?)?.toInt() ?? 3).clamp(1, 5), nodes: _liveNodes);
        } on EngineUnavailable catch (e) {
          throw ApiError(503, e.message);
        }
      case ('POST', ['games', final id, 'explain']):
        return _explain(id, (b['ply'] as num?)?.toInt() ?? 0, useLlm: b['use_llm'] != false, refresh: b['refresh'] == true);

      // ---------------- journal ----------------
      case ('GET', ['journal']):
        try {
          return _journal.entries(query['filter'] ?? 'all');
        } on ArgumentError catch (e) {
          throw ApiError(400, '${e.message}');
        }
      case ('PUT', ['journal', final gameId, final ply]):
        try {
          return _journal.saveNote(gameId, int.parse(ply), note: b['note'] as String?, starred: b['starred'] as bool?);
        } on StateError {
          throw ApiError(404, 'game, review or move not found');
        } on FormatException {
          throw ApiError(422, 'ply must be a number');
        }

      // ---------------- openings ----------------
      case ('GET', ['openings']):
        return openings.overview();
      case ('POST', ['openings', 'repertoires']):
        return _bad(() {
          final id = openings.createRepertoire('${b['name'] ?? ''}', '${b['color'] ?? ''}', description: '${b['description'] ?? ''}');
          final pgn = b['pgn'] as String?;
          if (pgn != null && pgn.trim().isNotEmpty) openings.importPgn(id, pgn);
          return {'id': id};
        });
      case ('GET', ['openings', 'next']):
        final mode = query['mode'] ?? 'auto';
        if (!const {'auto', 'review', 'learn'}.contains(mode)) throw ApiError(400, 'mode must be auto, review or learn');
        return {'item': openings.nextItem(repId: qi('rep_id'), mode: mode, leafId: qi('leaf_id'))};
      case ('POST', ['openings', 'result']):
        final repId = (b['rep_id'] as num?)?.toInt() ?? 0;
        _rep(repId);
        return openings.record(repId, '${b['mode']}', (b['results'] as List? ?? const []).cast<Map<String, dynamic>>(),
            ts: (b['ts'] as num?)?.toInt(), eventId: b['event_id'] as String?);
      case ('POST', ['openings', 'build']):
        final topic = '${b['topic'] ?? ''}', color = '${b['color'] ?? ''}';
        if ((color != 'white' && color != 'black') || topic.trim().length < 3) throw ApiError(400, 'give a topic and a color');
        return {'job_id': _coach().buildCourse(topic, color, b['name'] as String?)};
      case (_, ['openings', 'repertoires', final ids, ...final rest]):
        return _repertoire(m, int.tryParse(ids) ?? -1, rest, b);
      case ('POST', ['agent', 'test']):
        return await _coach().test();
      case ('GET', ['agent']):
        return coach?.status() ?? {'selected': db.settings()['coach_backend'], 'opencode': {'installed': false}, 'agy': {'installed': false}};
      case ('GET', ['explorer']):
        try {
          return await explorer.lookup(q('fen'), source: query['source'] ?? 'masters', token: db.settings()['lichess_token'] as String?);
        } on ExplorerException catch (e) {
          throw ApiError(400, e.message);
        }

      // ---------------- metrics and insights ----------------
      case ('GET', ['metrics']):
        return metrics.compute(
            site: query['site'], timeClass: query['time_class'], color: query['color'], sinceDays: qi('since_days'),
            minGames: (qi('min_games') ?? 5).clamp(1, 1 << 30));
      case ('GET', ['insights']):
        final data = db.cacheGet('insights');
        if (data != null) {
          // the coach's text is cached, but the openings table is always live and counts every game
          ((data['stats'] ??= <String, dynamic>{}) as Map)['openings'] = metrics.openingTable();
        }
        return {'insights': data};
      case ('POST', ['insights', 'refresh']):
        return {'job_id': _coach().refreshInsights()};
      case ('GET', ['games', final id, 'insight']):
        return {'insight': db.cacheGet('game_insight:$id')};
      case ('POST', ['games', final id, 'insight']):
        if (db.getGame(id) == null) throw ApiError(404, 'game not found');
        if (query['refresh'] != 'true') {
          final hit = db.cacheGet('game_insight:$id');
          if (hit != null) return {'job_id': null, 'insight': hit};
        }
        if (db.getAnalysis(id) == null) _requireEngine();
        return {'job_id': _coach().gameInsight(id), 'insight': null};

      case ('POST', ['tools', 'run']):
        if (!local) throw ApiError(403, 'not allowed');
        final args = b['args'];
        return {
          'text': await _coach().runTool('${b['tool'] ?? ''}', [
            if (args is List) for (final a in args) '$a' else if (args is String) args,
          ]),
        };

      // ---------------- Gambit chat ----------------
      case ('POST', ['gambit', 'send']):
        final text = '${b['text'] ?? ''}';
        if (text.trim().isEmpty) throw ApiError(400, 'say something');
        return _coach().send(text.length > 4000 ? text.substring(0, 4000) : text, b['conv'] as String?,
            (b['context'] as Map?)?.cast<String, dynamic>());
      case ('GET', ['gambit', 'conversations']):
        return {'conversations': coach?.conversations() ?? const []};
      case ('GET', ['gambit', 'conversations', final conv]):
        return {'conv': conv, 'messages': coach?.messages(conv) ?? const []};
      case ('DELETE', ['gambit', 'conversations', final conv]):
        coach?.deleteConversation(conv);
        return {'ok': true};

      // ---------------- puzzles ----------------
      case ('GET', ['puzzles', 'next']):
        return _puzzles.nextPuzzle(exclude: query['exclude']);
      case ('GET', ['puzzles', 'all']):
        return _puzzles.allPuzzles();
      case ('GET', ['puzzles', 'stats']):
        final p = _puzzles..build();
        return p.stats();
      case ('GET', ['puzzles', 'checkpoint']):
        return _puzzles.checkpointStats();
      case ('POST', ['puzzles', final id, 'result']):
        try {
          return _puzzles.submit(id, (b['rating'] as num).toInt(),
              ts: (b['ts'] as num?)?.toInt(), eventId: b['event_id'] as String?, checkpoint: (b['checkpoint'] as Map?)?.cast<String, dynamic>());
        } on StateError {
          throw ApiError(404, 'puzzle not found');
        }
      case ('POST', ['puzzles', final id, 'check']):
        try {
          return await _puzzles.checkMove(id, '${b['uci'] ?? ''}');
        } on StateError {
          throw ApiError(404, 'puzzle not found');
        } on EngineUnavailable catch (e) {
          throw ApiError(503, e.message);
        }
    }
    throw ApiError(m == 'GET' || m == 'POST' || m == 'PUT' || m == 'DELETE' ? 404 : 405, 'Not Found');
  }

  Future<Object?> _repertoire(String m, int id, List<String> rest, Map<String, dynamic> b) async {
    final rep = _rep(id);
    switch ((m, rest)) {
      case ('GET', []):
        return openings.detail(id);
      case ('PUT', []):
        openings.updateRepertoire(id, name: b['name'] as String?, description: b['description'] as String?, enabled: b['enabled'] as bool?);
        return {'ok': true};
      case ('DELETE', []):
        if ((rep['builtin'] as int? ?? 0) != 0) throw ApiError(400, 'built-in courses can be switched off but not deleted');
        openings.deleteRepertoire(id);
        return {'ok': true};
      case ('POST', ['reset']):
        openings.resetProgress(id);
        return {'ok': true};
      case ('POST', ['import']):
        return _bad(() {
          final res = openings.importPgn(id, '${b['pgn'] ?? ''}');
          return {'games': res['games'], 'nodes': res['nodes']};
        });
      case ('POST', ['lines']):
        return _bad(() => openings.addLine(id, (b['sans'] as List? ?? const []).cast<String>(), comment: b['comment'] as String?));
      case ('DELETE', ['nodes', final node]):
        return {'deleted': openings.deleteNode(id, int.parse(node))};
      case ('PUT', ['nodes', final node]):
        openings.setComment(id, int.parse(node), '${b['comment'] ?? ''}');
        return {'ok': true};
      case ('GET', ['coverage']):
        return openings.coverage(id);
      case ('POST', ['agent_fill']):
        return {'job_id': _coach().fillGap(id, (b['sans'] as List? ?? const []).cast<String>())};
    }
    throw ApiError(404, 'Not Found');
  }

  DbRow _rep(int id) {
    final rep = openings.getRepertoire(id);
    if (rep == null) throw ApiError(404, 'repertoire not found');
    return rep;
  }

  T _bad<T>(T Function() f) {
    try {
      return f();
    } on FormatException catch (e) {
      throw ApiError(400, e.message);
    } on ArgumentError catch (e) {
      throw ApiError(400, '${e.message}');
    }
  }

  PairingService _pairingOrThrow() => pairing ?? (throw ApiError(404, 'pairing is only available in the PC app'));

  CoachBackend _coach() => coach ?? (throw ApiError(503, 'no AI coach is set up; choose one in Settings'));

  void _requireEngine() {
    if (!engine.hasLocal) throw ApiError(503, 'no chess engine is installed yet; set one up in Settings');
  }

  Map<String, dynamic>? _currentAnalysis(DbRow game) {
    var a = db.getAnalysis(game['id'] as String);
    // rules changed: re-grade with the current rules (no engine) and save
    if (a != null && a['version'] != reviewVersion && a['raw'] != null) a = currentAnalysis(db, game, a, book: jobs.book());
    return a;
  }

  Future<Map<String, dynamic>> _explain(String gameId, int ply, {required bool useLlm, required bool refresh}) async {
    final game = db.getGame(gameId);
    if (game == null || db.getAnalysis(gameId) == null) throw ApiError(409, 'game not analyzed yet');
    final analysis = _currentAnalysis(game)!;
    final moves = (analysis['moves'] as List).cast<Map<String, dynamic>>();
    if (ply < 1 || ply > moves.length) throw ApiError(400, 'ply out of range');
    final userColor = game['user_color'] as String?;
    final move = moves[ply - 1];
    final out = explainMove(move, userColor: userColor);
    if (useLlm && coach != null) {
      try {
        final res = await coach!.explain(gameId, ply, move, userColor: userColor, refresh: refresh);
        if (res != null) {
          final checked = explainMove(move, userColor: userColor, coachText: res.text);
          out.addAll({'coach': checked['coach'], 'validator_dropped': checked['validator_dropped'], 'coach_backend': res.backend});
        }
      } on ApiError catch (e) {
        out['agent_error'] = e.detail;
      }
    }
    return out;
  }
}
