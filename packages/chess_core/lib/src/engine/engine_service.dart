/// Where position evaluations come from, cheapest first:
///   1. the `eval_cache` table (every answer is kept),
///   2. Lichess cloud eval (deep, free, mostly opening positions),
///   3. the local engine (Stockfish subprocess on desktop, the plugin on a phone).
library;

import 'dart:convert';

import 'package:dartchess/dartchess.dart';

import '../analysis.dart' show standardMove;
import '../review.dart';
import '../store.dart';
import 'cloud_eval.dart';
import 'uci.dart';

/// Cloud answers shallower than this are ignored (the local engine does better).
const minCloudDepth = 20;

class EngineUnavailable implements Exception {
  EngineUnavailable([this.message = 'no chess engine is installed yet']);
  final String message;
  @override
  String toString() => message;
}

/// UCI score (side to move) as review centipawns: mate maps to +-cpClamp*10, then clamped.
int scoreCp(int? cp, int? mate) {
  if (mate != null) return clampCp(mate > 0 ? cpClamp * 10 - mate : -cpClamp * 10 - mate);
  return clampCp(cp ?? 0);
}

class EngineService {
  EngineService(this.db, {this.local, this.cloud, this.useCloud = true});

  final GambitDb db;
  UciEngine? local;
  CloudEvalClient? cloud;
  bool useCloud;

  /// Counters for the settings screen: where answers came from this session.
  final stats = <String, int>{'cache': 0, 'cloud': 0, 'local': 0};

  String get engineName => local?.name ?? 'Lichess cloud';

  bool get hasLocal => local != null;

  /// Evaluate [pos] with [multipv] lines. [nodes] is the local engine budget.
  /// Throws [EngineUnavailable] when nothing can answer.
  Future<PositionEval> evaluate(Position pos, {required int nodes, int multipv = 3}) async {
    if (pos.isGameOver) {
      return PositionEval(lines: const [], terminalCp: pos.isCheckmate ? -cpClamp * 10 : 0);
    }
    final want = multipv.clamp(1, legalMoveCount(pos));
    final key = epdOf(pos);

    final hit = db.one(
        'SELECT data, multipv FROM eval_cache WHERE fen = ? AND multipv >= ? ORDER BY depth DESC LIMIT 1', [key, want]);
    if (hit != null) {
      stats['cache'] = stats['cache']! + 1;
      return _fromLines(pos, _decode(hit['data'] as String), want);
    }

    if (useCloud && cloud != null) {
      final c = await cloud!.fetch(pos.fen, multiPv: want);
      if (c != null && c.depth >= minCloudDepth && c.lines.length >= want) {
        _store(key, want, c.lines, 'cloud', c.depth);
        stats['cloud'] = stats['cloud']! + 1;
        return _fromLines(pos, c.lines, want);
      }
    }

    final engine = local;
    if (engine == null) throw EngineUnavailable();
    final lines = await engine.analyse(pos.fen, nodes: nodes, multiPv: want);
    if (lines.isEmpty) throw EngineUnavailable('the engine returned no analysis');
    _store(key, want, lines, 'local', lines.first.depth);
    stats['local'] = stats['local']! + 1;
    return _fromLines(pos, lines, want);
  }

  void _store(String key, int multipv, List<PvLine> lines, String source, int depth) => db.run(
        'INSERT OR REPLACE INTO eval_cache (fen, multipv, data, source, depth, created_at) VALUES (?, ?, ?, ?, ?, ?)',
        [
          key,
          multipv,
          jsonEncode([
            for (final l in lines) [l.cp, l.mate, l.moves.take(12).toList()],
          ]),
          source,
          depth,
          nowSeconds(),
        ],
      );

  static List<PvLine> _decode(String data) {
    var i = 1;
    return [
      for (final l in (jsonDecode(data) as List).cast<List<dynamic>>())
        PvLine(
          multiPv: i++,
          depth: 0,
          cp: (l[0] as num?)?.toInt(),
          mate: (l[1] as num?)?.toInt(),
          moves: (l[2] as List).cast<String>(),
        ),
    ];
  }

  /// Engine lines as review data. Lines with an illegal first move (a stale or corrupt answer)
  /// are dropped; the rest of a PV is cut at its first illegal move.
  static PositionEval _fromLines(Position pos, List<PvLine> lines, int want) {
    final out = <EngineLine>[];
    for (final l in lines) {
      if (out.length >= want) break;
      final pv = <NormalMove>[];
      var p = pos;
      for (final u in l.moves) {
        final NormalMove m;
        try {
          m = parseUci(u);
        } catch (_) {
          break;
        }
        if (!p.isLegal(p.normalizeMove(m))) break;
        pv.add(m);
        p = playMove(p, m);
      }
      if (pv.isEmpty) continue;
      out.add(EngineLine(move: pv.first, cp: scoreCp(l.cp, l.mate), mate: l.mate, pv: pv));
    }
    if (out.isEmpty) throw EngineUnavailable('the engine returned no legal move');
    return PositionEval(lines: out);
  }

  /// Interactive analysis in the hub's `/api/eval` shape (scores from White's side).
  Future<Map<String, dynamic>> liveEval(String fen, {int multipv = 3, required int nodes}) async {
    final pos = Chess.fromSetup(Setup.parseFen(fen));
    if (pos.isGameOver) {
      final mated = pos.isCheckmate;
      final cp = mated ? (pos.turn == Side.white ? -cpClamp : cpClamp) : 0;
      return {
        'white_cp': cp,
        'white_mate': mated ? 0 : null,
        'lines': const [],
        'game_over': mated ? (pos.turn == Side.white ? '0-1' : '1-0') : '1/2-1/2',
      };
    }
    final ev = await evaluate(pos, nodes: nodes, multipv: multipv);
    final sign = pos.turn == Side.white ? 1 : -1;
    final lines = [
      for (final l in ev.lines)
        {
          'uci': standardMove(pos, pos.normalizeMove(l.move) as NormalMove).uci,
          'san': sanOf(pos, l.move),
          'white_cp': sign * l.cp,
          'white_mate': l.mate == null ? null : sign * l.mate!,
          'pv_san': pvToSan(pos, l.pv, limit: 10),
        },
    ];
    return {
      'white_cp': lines.first['white_cp'],
      'white_mate': lines.first['white_mate'],
      'lines': lines,
      'depth': null,
      'game_over': null,
    };
  }

  Future<void> dispose() async {
    await local?.dispose();
    cloud?.close();
  }
}
