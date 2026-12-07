/// Puzzles built from the user's own mistakes in reviewed games, scheduled with FSRS.
/// Port of `hub/hub/puzzles.py`.
///
/// A puzzle is the position before one of the user's blunders, mistakes or misses. The answer is
/// Stockfish's best move from the review; another move also counts when live analysis says it is
/// nearly as good (see [PuzzleService.checkMove]).
library;

import 'dart:convert';

import 'offline.dart' show Fsrs, FsrsCard;
import 'store.dart';

const puzzleClasses = {'blunder', 'mistake', 'miss'};

/// Another move is accepted when it loses at most this much against the best line.
const altCp = 40;

/// Live analysis of a position, in the shape of the hub's `/api/eval` answer:
/// `{white_cp, white_mate, lines: [{uci, san, white_cp, white_mate, pv_san}], ...}`.
typedef LiveAnalyse = Future<Map<String, dynamic>> Function(String fen, int multipv);

class PuzzleService {
  PuzzleService(this.db, {this.liveAnalyse});

  final GambitDb db;
  final LiveAnalyse? liveAnalyse;

  /// Turn reviews not seen yet into puzzles. Cheap when nothing is new. Returns puzzles added.
  int build() {
    final rows = db.select(
        'SELECT a.game_id, a.data, a.created_at, g.user_color FROM analyses a JOIN games g ON g.id = a.game_id '
        'LEFT JOIN puzzle_sources s ON s.game_id = a.game_id AND s.created_at = a.created_at WHERE s.game_id IS NULL');
    var added = 0;
    db.transaction(() {
      for (final r in rows) {
        final user = r['user_color'] as String?;
        final data = jsonDecode(r['data'] as String) as Map<String, dynamic>;
        for (final m in (data['moves'] as List? ?? const []).cast<Map<String, dynamic>>()) {
          if (user == null || m['color'] != user) continue;
          final cls = '${m['class'] ?? ''}'.toLowerCase();
          if (!puzzleClasses.contains(cls)) continue;
          final bestUci = m['best_uci'] as String?, bestSan = m['best_san'] as String?;
          if (bestUci == null || bestUci.isEmpty || bestSan == null || bestSan.isEmpty || bestUci == m['uci']) continue;
          final line = ((m['best_pv_san'] as List?)?.cast<String>() ?? const <String>[]);
          final sol = line.isEmpty ? [bestSan] : line;
          added += db.run(
            'INSERT OR IGNORE INTO puzzles (id, game_id, ply, fen, color, played_san, cls, ep_loss, solution_uci, '
            'solution_san, line_json, created_at) VALUES (?,?,?,?,?,?,?,?,?,?,?,?)',
            ['${r['game_id']}#${m['ply']}', r['game_id'], m['ply'], m['fen_before'], user, m['san'], cls, m['ep_loss'],
              bestUci, bestSan, jsonEncode(sol.take(10).toList()), nowSeconds()],
          );
        }
        db.run('INSERT OR REPLACE INTO puzzle_sources (game_id, created_at) VALUES (?, ?)', [r['game_id'], r['created_at']]);
      }
    });
    return added;
  }

  Map<String, dynamic> stats() {
    final now = nowSeconds();
    final row = db.one(
        'SELECT COUNT(*) AS total, SUM(state = 0) AS fresh, SUM(state != 0 AND due <= ?) AS due, '
        'SUM(state = 2) AS learned FROM puzzles',
        [now])!;
    final solvedToday = db.one('SELECT COUNT(*) AS n FROM puzzle_reviews WHERE ts >= ? AND rating >= 3',
        [now - now % 86400])!['n'];
    return {
      'total': row['total'] ?? 0,
      'new': row['fresh'] ?? 0,
      'due': row['due'] ?? 0,
      'learned': row['learned'] ?? 0,
      'solved_today': solvedToday,
    };
  }

  Map<String, dynamic> _item(DbRow row, DbRow? g) => {
        'id': row['id'],
        'game_id': row['game_id'],
        'ply': row['ply'],
        'fen': row['fen'],
        'color': row['color'],
        'played_san': row['played_san'],
        'class': row['cls'],
        'ep_loss': row['ep_loss'],
        'solution_uci': row['solution_uci'],
        'solution_san': row['solution_san'],
        'line_san': jsonDecode((row['line_json'] as String?) ?? '[]'),
        'is_new': row['state'] == 0,
        'opponent': g == null ? null : (row['color'] == 'white' ? g['black'] : g['white']),
        'end_time': g?['end_time'],
        'opening': g?['opening'],
      };

  /// Due reviews first (oldest due first), then new puzzles (worst mistakes, newest games first).
  Map<String, dynamic> nextPuzzle({String? exclude}) {
    build();
    final now = nowSeconds();
    final ex = exclude ?? '';
    var row = db.one('SELECT * FROM puzzles WHERE state != 0 AND due <= ? AND id != ? ORDER BY due LIMIT 1', [now, ex]);
    row ??= db.one(
        "SELECT p.* FROM puzzles p JOIN games g ON g.id = p.game_id WHERE p.state = 0 AND p.id != ? "
        "ORDER BY CASE p.cls WHEN 'blunder' THEN 0 WHEN 'miss' THEN 1 ELSE 2 END, g.end_time DESC LIMIT 1",
        [ex]);
    return {'puzzle': row == null ? null : _item(row, db.getGame(row['game_id'] as String)), 'stats': stats()};
  }

  /// Record one answer. Offline answers arrive later with their own time and an event id; a
  /// resend with the same id changes nothing.
  Map<String, dynamic> submit(String puzzleId, int rating, {int? ts, String? eventId, Map<String, dynamic>? checkpoint}) {
    final row = db.one('SELECT * FROM puzzles WHERE id = ?', [puzzleId]);
    if (row == null) throw StateError('no puzzle $puzzleId');
    if (!db.markEvent(eventId)) return {'due': row['due'], 'stats': stats(), 'duplicate': true};
    final realNow = nowSeconds();
    final last = row['last_review'] as int? ?? 0;
    final now = ts == null ? realNow : (ts < realNow ? ts : realNow).clamp(last, realNow);
    final card = FsrsCard(
      due: row['due'] as int? ?? 0,
      stability: (row['stability'] as num?)?.toDouble() ?? 0,
      difficulty: (row['difficulty'] as num?)?.toDouble() ?? 0,
      reps: row['reps'] as int? ?? 0,
      lapses: row['lapses'] as int? ?? 0,
      state: row['state'] as int? ?? 0,
      lastReview: row['last_review'] as int?,
    );
    final n = Fsrs.review(card, rating, now);
    db.run('UPDATE puzzles SET due=?, stability=?, difficulty=?, reps=?, lapses=?, state=?, last_review=? WHERE id = ?',
        [n.due, n.stability, n.difficulty, n.reps, n.lapses, n.state, n.lastReview, puzzleId]);
    final cp = checkpoint;
    db.run('INSERT INTO puzzle_reviews (puzzle_id, ts, rating, cp_found, cp_total, cp_skipped) VALUES (?, ?, ?, ?, ?, ?)', [
      puzzleId, now, rating,
      cp?['found'], cp?['total'], cp == null ? null : (cp['skipped'] == true ? 1 : 0),
    ]);
    return {'due': n.due, 'stats': stats()};
  }

  /// Every puzzle with its schedule and last answer.
  Map<String, dynamic> allPuzzles() {
    build();
    final last = {
      for (final r in db.select('SELECT puzzle_id, rating, ts FROM puzzle_reviews '
          'WHERE id IN (SELECT MAX(id) FROM puzzle_reviews GROUP BY puzzle_id)'))
        r['puzzle_id']: r,
    };
    final games = {
      for (final r in db.select('SELECT id, white, black, end_time, opening FROM games '
          'WHERE id IN (SELECT DISTINCT game_id FROM puzzles)'))
        r['id']: r,
    };
    final out = <Map<String, dynamic>>[];
    for (final row in db.select('SELECT * FROM puzzles')) {
      final item = _item(row, games[row['game_id']])
        ..['card'] = {
          for (final k in const ['due', 'stability', 'difficulty', 'reps', 'lapses', 'state', 'last_review']) k: row[k],
        };
      final l = last[row['id']];
      if (l != null) {
        item['last_rating'] = l['rating'];
        item['last_ts'] = l['ts'];
      }
      out.add(item);
    }
    return {'puzzles': out, 'stats': stats()};
  }

  /// Is a move other than the stored answer still good enough? Asks live analysis.
  Future<Map<String, dynamic>> checkMove(String puzzleId, String uci) async {
    final row = db.one('SELECT fen, color, solution_uci FROM puzzles WHERE id = ?', [puzzleId]);
    if (row == null) throw StateError('no puzzle $puzzleId');
    if (uci == row['solution_uci']) return {'ok': true, 'best': true};
    final live = liveAnalyse;
    if (live == null) return {'ok': false, 'best': false};
    final res = await live(row['fen'] as String, 5);
    final lines = (res['lines'] as List? ?? const []).cast<Map<String, dynamic>>();
    final sign = row['color'] == 'white' ? 1 : -1;
    int score(Map<String, dynamic> l) {
      final mate = (l['white_mate'] as num?)?.toInt();
      if (mate != null) return sign * (100000 - mate.abs()) * (mate > 0 ? 1 : -1);
      return sign * ((l['white_cp'] as num?)?.toInt() ?? 0);
    }

    if (lines.isEmpty) return {'ok': false, 'best': false};
    final best = lines.map(score).reduce((a, b) => a > b ? a : b);
    final mine = lines.where((l) => l['uci'] == uci).firstOrNull;
    return {'ok': mine != null && best - score(mine) <= altCp, 'best': false, 'san': mine?['san']};
  }

  /// Does scanning the opponent's checks and captures first help? First-try rate per group.
  Map<String, dynamic> checkpointStats() {
    Map<String, dynamic> group(String where) {
      final r = db.one('SELECT COUNT(*) AS n, SUM(rating >= 3) AS ok FROM puzzle_reviews WHERE $where')!;
      final n = r['n'] as int? ?? 0;
      return {'answers': n, 'first_try': n > 0 ? _round1(100 * ((r['ok'] as int?) ?? 0) / n) : null};
    }

    final scan = db.one('SELECT SUM(cp_found) AS f, SUM(cp_total) AS t FROM puzzle_reviews '
        'WHERE cp_total IS NOT NULL AND cp_skipped = 0')!;
    final t = scan['t'] as int?;
    return {
      'off': group('cp_total IS NULL'),
      'skipped': group('cp_total IS NOT NULL AND cp_skipped = 1'),
      'full': group('cp_total IS NOT NULL AND cp_skipped = 0 AND cp_found >= cp_total'),
      'partial': group('cp_total IS NOT NULL AND cp_skipped = 0 AND cp_found < cp_total'),
      'found_pct': t != null && t > 0 ? _round1(100 * (scan['f'] as int) / t) : null,
    };
  }
}

double _round1(double x) => (x * 10).round() / 10;
