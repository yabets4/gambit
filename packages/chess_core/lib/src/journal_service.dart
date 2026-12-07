/// Sacrifice journal and brilliant-move archive. Port of `hub/hub/journal.py`.
///
/// Entries are derived from stored reviews. A move is in the journal when it is one of the
/// user's own moves and either graded Brilliant, a sound or forcing piece sacrifice, or a pawn
/// sacrifice graded Good or better. Book and forced moves are left out. A starred or noted move
/// stays even if a re-grade no longer qualifies it.
library;

import 'dart:convert';

import 'package:dartchess/dartchess.dart';

import 'analysis.dart';
import 'review.dart';
import 'store.dart';

const _sound = {'brilliant', 'great', 'best', 'excellent', 'good'};
const journalFilters = ['all', 'brilliant', 'sacrifice', 'starred'];

int _sacrifice(Map<String, dynamic> m) {
  if (m.containsKey('sacrifice')) return (m['sacrifice'] as num?)?.toInt() ?? 0;
  try {
    final pos = Chess.fromSetup(Setup.parseFen(m['fen_before'] as String));
    return sacrificeSize(pos, parseUci(m['uci'] as String), includePawns: true);
  } catch (_) {
    return 0;
  }
}

bool _forcing(Map<String, dynamic> m) {
  final san = m['san'] as String? ?? '';
  return san.contains('x') || san.contains('+') || san.contains('#');
}

/// 'brilliant', 'sacrifice' or null for one reviewed move (any colour).
String? journalKindOf(Map<String, dynamic> m) {
  final cls = m['class'];
  if (cls == 'book' || cls == 'forced') return null;
  if (cls == 'brilliant') return 'brilliant';
  final size = _sacrifice(m);
  if (size >= 2 && (_sound.contains(cls) || _forcing(m) || ((m['ep_played'] as num?) ?? 0) >= 0.30)) {
    return 'sacrifice';
  }
  if (size == 1 && _sound.contains(cls)) return 'sacrifice';
  return null;
}

/// A stored review graded under the current rules (re-graded and saved if it was older).
Map<String, dynamic> currentAnalysis(GambitDb db, DbRow game, Map<String, dynamic> data, {Set<String> book = const {}}) {
  if (data['version'] != reviewVersion && data['raw'] != null) {
    data = reclassify(game['pgn'] as String, data, book: book);
    db.saveAnalysis(game['id'] as String, data);
  }
  return data;
}

class JournalService {
  JournalService(this.db, {this.book = const {}});

  final GambitDb db;

  /// Book positions used when an old review must be re-graded.
  final Set<String> book;

  Map<String, dynamic> entries([String filter = 'all']) {
    if (!journalFilters.contains(filter)) {
      throw ArgumentError('filter must be one of ${journalFilters.join(', ')}');
    }
    final notes = {
      for (final r in db.select('SELECT game_id, ply, note, starred, updated_at FROM journal_notes'))
        '${r['game_id']}#${r['ply']}': r,
    };
    final out = <Map<String, dynamic>>[];
    final rows = db.select(
        'SELECT g.*, a.data FROM games g JOIN analyses a ON a.game_id = g.id '
        'WHERE g.user_color IS NOT NULL ORDER BY g.end_time DESC');
    for (final r in rows) {
      final game = Map<String, Object?>.from(r)..remove('data');
      final data = currentAnalysis(db, game, jsonDecode(r['data'] as String) as Map<String, dynamic>, book: book);
      for (final m in (data['moves'] as List? ?? const []).cast<Map<String, dynamic>>()) {
        if (m['color'] != game['user_color']) continue;
        final note = notes['${game['id']}#${m['ply']}'];
        final kind = journalKindOf(m);
        final kept = note != null && ((note['starred'] as int? ?? 0) != 0 || (note['note'] as String).trim().isNotEmpty);
        if (kind == null && !kept) continue;
        out.add(_entry(game, m, kind, note));
      }
    }
    final counts = {
      'all': out.length,
      'brilliant': out.where((e) => e['kind'] == 'brilliant').length,
      'sacrifice': out.where((e) => e['kind'] == 'sacrifice').length,
      'starred': out.where((e) => e['starred'] == true).length,
      'noted': out.where((e) => (e['note'] as String).trim().isNotEmpty).length,
    };
    final filtered = filter == 'all'
        ? out
        : out.where((e) => filter == 'starred' ? e['starred'] == true : e['kind'] == filter).toList();
    return {'entries': filtered, 'counts': counts};
  }

  Map<String, dynamic> _entry(DbRow game, Map<String, dynamic> m, String? kind, DbRow? note) {
    final ply = (m['ply'] as num).toInt();
    return {
      'game_id': game['id'],
      'ply': ply,
      'move_number': (ply + 1) ~/ 2,
      'color': m['color'],
      'kind': kind ?? 'saved',
      'san': m['san'],
      'uci': m['uci'],
      'fen_before': m['fen_before'],
      'class': m['class'],
      'sacrifice': _sacrifice(m),
      'sound': _sound.contains(m['class']),
      'ep_before': m['ep_best'],
      'ep_played': m['ep_played'],
      'ep_loss': m['ep_loss'],
      'best_san': m['best_san'],
      'best_pv_san': m['best_pv_san'] ?? const [],
      'reply_pv_san': m['reply_pv_san'] ?? const [],
      'note': note?['note'] ?? '',
      'starred': (note?['starred'] as int? ?? 0) != 0,
      'game': {
        for (final k in const ['white', 'black', 'white_elo', 'black_elo', 'result', 'user_color', 'end_time',
          'opening', 'eco', 'url', 'site', 'time_class'])
          k: game[k],
      },
    };
  }

  /// Set the note and/or star on one move. Throws [StateError] if the game or move is unknown.
  Map<String, dynamic> saveNote(String gameId, int ply, {String? note, bool? starred}) {
    final game = db.getGame(gameId);
    final data = db.getAnalysis(gameId);
    if (game == null || data == null || ply < 1 || ply > (data['moves'] as List? ?? const []).length) {
      throw StateError('no move $ply in game $gameId');
    }
    final now = nowSeconds();
    db.run(
      'INSERT INTO journal_notes (game_id, ply, note, starred, created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?) '
      'ON CONFLICT (game_id, ply) DO UPDATE SET note = COALESCE(?, note), starred = COALESCE(?, starred), updated_at = ?',
      [gameId, ply, note ?? '', (starred ?? false) ? 1 : 0, now, now, note, starred == null ? null : (starred ? 1 : 0), now],
    );
    final row = db.one('SELECT note, starred FROM journal_notes WHERE game_id = ? AND ply = ?', [gameId, ply])!;
    return {'game_id': gameId, 'ply': ply, 'note': row['note'], 'starred': (row['starred'] as int) != 0};
  }
}
