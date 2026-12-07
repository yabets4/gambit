/// Single background worker: imports and reviews run one at a time (one engine).
/// Port of `hub/hub/jobs.py`.
library;

import 'dart:async';

import 'analysis.dart';
import 'engine/engine_service.dart';
import 'importers.dart';
import 'puzzle_service.dart';
import 'review.dart';
import 'store.dart';

/// Called once before a review starts; return false to postpone it (phone: not charging).
typedef ReviewGate = Future<bool> Function();

class JobQueue {
  JobQueue(this.db, {required this.engine, GameImporter? importer, Set<String> Function()? book})
      : importer = importer ?? GameImporter(),
        _book = book ?? (() => const <String>{}) {
    db.failStaleJobs();
  }

  final GambitDb db;
  final EngineService engine;
  final GameImporter importer;
  final Set<String> Function() _book;

  final _changes = StreamController<DbRow>.broadcast();
  Future<void> _tail = Future.value();
  int _pending = 0;

  /// Every job row after each change (status, progress, message).
  Stream<DbRow> get changes => _changes.stream;

  int get pending => _pending;

  /// Opening book plus the user's own repertoire moves, so studied gambits count as Book.
  Set<String> book() => {
        ..._book(),
        for (final r in db.select('SELECT DISTINCT epd FROM rep_nodes WHERE epd IS NOT NULL')) r['epd'] as String,
      };

  int enqueue(String kind, [String? gameId]) {
    final id = db.createJob(kind, gameId);
    _pending++;
    _emit(id);
    _tail = _tail.then((_) => _run(id, kind, gameId)).whenComplete(() => _pending--);
    return id;
  }

  /// Queue reviews for the newest games that have none. Returns the job ids.
  List<int> analyzeRecent([int limit = 10]) => [for (final id in db.unanalyzedGameIds(limit)) enqueue('analyze', id)];

  /// Completes when every queued job has finished.
  Future<void> idle() => _tail;

  void _update(int id, {String? status, double? progress, String? message}) {
    db.updateJob(id, status: status, progress: progress, message: message);
    _emit(id);
  }

  void _emit(int id) {
    final row = db.getJob(id);
    if (row != null && !_changes.isClosed) _changes.add(row);
  }

  Future<void> _run(int id, String kind, String? gameId) async {
    _update(id, status: 'running');
    try {
      switch (kind) {
        case 'sync':
          await _sync(id);
        case 'analyze' when gameId != null:
          await _analyze(id, gameId);
        case 'regrade':
          _regrade(id);
        default:
          throw StateError('unknown job $kind');
      }
    } catch (e) {
      // keep the worker alive, report the error on the job
      _update(id, status: 'error', message: '$e');
    }
  }

  Future<void> _sync(int id) async {
    final names = db.usernames();
    final token = db.settings()['lichess_token'] as String?;
    var total = 0;
    void msg(String m) => _update(id, message: m);
    if (names.chesscom.isNotEmpty) {
      total += db.upsertGames(await importer.chesscomGames(names.chesscom, db.latestEndTime('chesscom'), msg).toList());
    }
    if (names.lichess.isNotEmpty) {
      total += db.upsertGames(
          await importer.lichessGames(names.lichess, db.latestEndTime('lichess'), msg, token: token).toList());
    }
    _update(id, status: 'done', progress: 1, message: '$total new games');
  }

  Future<void> _analyze(int id, String gameId) async {
    final game = db.getGame(gameId);
    if (game == null) throw StateError('unknown game $gameId');
    final s = db.settings();
    final nodes = (s['review_nodes'] as num?)?.toInt() ?? 300000;
    final multipv = (s['review_multipv'] as num?)?.toInt() ?? 3;
    final data = await analyseGame(engine, game['pgn'] as String, nodes: nodes, multipv: multipv, book: book(),
        progress: (p) => _update(id, progress: roundTo(p, 3)));
    db.saveAnalysis(gameId, data);
    PuzzleService(db).build(); // turn this game's mistakes into puzzles right away
    final acc = data['accuracy'] as Map;
    _update(id, status: 'done', progress: 1, message: 'accuracy W ${acc['white']} / B ${acc['black']}');
  }

  /// Re-grade every review stored under older rules from its saved evals (no engine).
  void _regrade(int id) {
    final ids = db.staleAnalysisIds(reviewVersion);
    final b = book();
    var done = 0;
    for (var i = 0; i < ids.length; i++) {
      final game = db.getGame(ids[i]), data = db.getAnalysis(ids[i]);
      if (game != null && data != null && data['version'] != reviewVersion) {
        try {
          db.saveAnalysis(ids[i], reclassify(game['pgn'] as String, data, book: b));
          done++;
        } catch (_) {
          // one bad game must not stop the rest
        }
      }
      if (i % 10 == 0) _update(id, progress: roundTo((i + 1) / ids.length, 3));
    }
    _update(id, status: 'done', progress: 1, message: '$done reviews re-graded');
  }

  Future<void> dispose() async {
    await _changes.close();
    importer.close();
  }
}

/// Review one game: evaluate every position once (position i = before move i; last = final
/// position), then grade.
Future<Map<String, dynamic>> analyseGame(EngineService engine, String pgn,
    {required int nodes, int multipv = 3, Set<String> book = const {}, void Function(double)? progress}) async {
  final game = parseGame(pgn);
  final evals = <PositionEval>[];
  final n = game.positions.length;
  for (var i = 0; i < n; i++) {
    evals.add(await engine.evaluate(game.positions[i], nodes: nodes, multipv: i < game.moves.length ? multipv : 1));
    progress?.call((i + 1) / n);
  }
  return buildReview(game, evals, book: book)
    ..addAll({'engine': engine.engineName, 'nodes': nodes, 'multipv': multipv});
}
