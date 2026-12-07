/// Move a standalone phone's data into the PC when they pair.
///
/// The phone exports a bundle; the PC imports it. Rules:
/// - games: added when the PC does not have them (same id on both, e.g. `lichess:abc`);
/// - reviews: the one with the newer grading rules wins, then the newer one;
/// - journal notes: the newer edit wins;
/// - puzzles and opening cards: the schedule with the later review wins. Opening lines are matched
///   by repertoire (built-in slug, or name and colour) and by their moves from the start, because
///   node ids differ between devices. Lines the PC lacks are added.
library;

import 'dart:convert';

import '../store.dart';

const mergeBundleVersion = 1;

Map<String, dynamic> exportBundle(GambitDb db) {
  final reps = <Map<String, dynamic>>[];
  for (final rep in db.select('SELECT * FROM repertoires')) {
    final nodes = db.select(
        'SELECT n.id, n.parent_id, n.san, n.uci, n.epd, n.comment, n.source, c.due, c.stability, c.difficulty, c.reps, '
        'c.lapses, c.state, c.last_review FROM rep_nodes n LEFT JOIN rep_cards c ON c.node_id = n.id '
        'WHERE n.rep_id = ? ORDER BY n.id',
        [rep['id']]);
    final path = <int, List<String>>{0: []};
    final sans = <int, List<String>>{0: []};
    final out = <Map<String, dynamic>>[];
    for (final n in nodes) {
      final id = n['id'] as int, parent = n['parent_id'] as int;
      final p = path[id] = [...?path[parent], n['uci'] as String];
      sans[id] = [...?sans[parent], n['san'] as String];
      out.add({
        'path': p,
        'sans': sans[id],
        'epd': n['epd'],
        'comment': n['comment'],
        'source': n['source'],
        'card': n['due'] == null
            ? null
            : {for (final k in const ['due', 'stability', 'difficulty', 'reps', 'lapses', 'state', 'last_review']) k: n[k]},
      });
    }
    reps.add({
      for (final k in const ['slug', 'name', 'color', 'description', 'builtin', 'enabled']) k: rep[k],
      'nodes': out,
    });
  }
  return {
    'version': mergeBundleVersion,
    'settings': {
      for (final e in db.settings().entries)
        if (const {'chesscom_username', 'lichess_username'}.contains(e.key)) e.key: e.value,
    },
    'games': db.select('SELECT * FROM games'),
    'analyses': [
      for (final r in db.select('SELECT game_id, version, data, created_at FROM analyses'))
        {'game_id': r['game_id'], 'version': r['version'], 'created_at': r['created_at'], 'data': jsonDecode(r['data'] as String)},
    ],
    'journal_notes': db.select('SELECT * FROM journal_notes'),
    'puzzles': db.select('SELECT * FROM puzzles'),
    'puzzle_reviews': db.select('SELECT puzzle_id, ts, rating, cp_found, cp_total, cp_skipped FROM puzzle_reviews'),
    'rep_reviews': [
      for (final r in db.select(
          'SELECT v.ts, v.rating, v.mode, v.node_id, p.slug, p.name, p.color FROM rep_reviews v JOIN repertoires p ON p.id = v.rep_id'))
        r,
    ],
    'repertoires': reps,
  };
}

/// Import a phone's bundle. Returns counts of what changed.
Map<String, int> importBundle(GambitDb db, Map<String, dynamic> bundle) {
  if (bundle['version'] != mergeBundleVersion) throw FormatException('unknown bundle version ${bundle['version']}');
  final counts = <String, int>{'games': 0, 'analyses': 0, 'notes': 0, 'puzzles': 0, 'lines': 0, 'cards': 0};
  List<Map<String, dynamic>> list(String k) => (bundle[k] as List? ?? const []).cast<Map<String, dynamic>>();

  db.transaction(() {
    // Usernames only fill empty ones: the PC's choice wins.
    final s = db.settings();
    final names = (bundle['settings'] as Map?)?.cast<String, Object?>() ?? const {};
    final fill = {
      for (final e in names.entries)
        if ((s[e.key] as String? ?? '').isEmpty && (e.value as String? ?? '').isNotEmpty) e.key: e.value,
    };
    if (fill.isNotEmpty) db.saveSettings(fill);

    final before = db.countGames();
    final games = list('games');
    for (final g in games) {
      if (db.getGame(g['id'] as String) == null) db.upsertGames([g.cast<String, Object?>()]);
    }
    counts['games'] = db.countGames() - before;

    for (final a in list('analyses')) {
      final id = a['game_id'] as String;
      if (db.getGame(id) == null) continue;
      final mine = db.one('SELECT version, created_at FROM analyses WHERE game_id = ?', [id]);
      final v = (a['version'] as num?)?.toInt() ?? 0, t = (a['created_at'] as num?)?.toInt() ?? 0;
      final newer = mine == null ||
          v > (mine['version'] as int? ?? 0) ||
          (v == (mine['version'] as int? ?? 0) && t > (mine['created_at'] as int? ?? 0));
      if (!newer) continue;
      final data = (a['data'] as Map).cast<String, dynamic>();
      final acc = data['accuracy'] as Map? ?? const {};
      db.run('INSERT OR REPLACE INTO analyses (game_id, version, acc_white, acc_black, data, created_at) VALUES (?, ?, ?, ?, ?, ?)',
          [id, v, acc['white'], acc['black'], jsonEncode(data), t]);
      counts['analyses'] = counts['analyses']! + 1;
    }

    for (final n in list('journal_notes')) {
      final mine = db.one('SELECT updated_at FROM journal_notes WHERE game_id = ? AND ply = ?', [n['game_id'], n['ply']]);
      if (mine != null && (mine['updated_at'] as int? ?? 0) >= ((n['updated_at'] as num?)?.toInt() ?? 0)) continue;
      if (db.getGame(n['game_id'] as String) == null) continue;
      db.run('INSERT OR REPLACE INTO journal_notes (game_id, ply, note, starred, created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?)',
          [n['game_id'], n['ply'], n['note'], n['starred'], n['created_at'], n['updated_at']]);
      counts['notes'] = counts['notes']! + 1;
    }

    final puzzleCols = db.select('PRAGMA table_info(puzzles)').map((r) => r['name'] as String).toList();
    for (final p in list('puzzles')) {
      if (db.getGame(p['game_id'] as String) == null) continue;
      final mine = db.one('SELECT last_review FROM puzzles WHERE id = ?', [p['id']]);
      if (mine != null && (mine['last_review'] as int? ?? 0) >= ((p['last_review'] as num?)?.toInt() ?? 0)) continue;
      final cols = puzzleCols.where(p.containsKey).toList();
      db.run('INSERT OR REPLACE INTO puzzles (${cols.join(', ')}) VALUES (${List.filled(cols.length, '?').join(', ')})',
          [for (final c in cols) p[c]]);
      counts['puzzles'] = counts['puzzles']! + 1;
    }
    final known = {
      for (final r in db.select('SELECT puzzle_id, ts FROM puzzle_reviews')) '${r['puzzle_id']}@${r['ts']}',
    };
    for (final r in list('puzzle_reviews')) {
      if (known.contains('${r['puzzle_id']}@${r['ts']}')) continue;
      if (db.one('SELECT 1 AS x FROM puzzles WHERE id = ?', [r['puzzle_id']]) == null) continue;
      db.run('INSERT INTO puzzle_reviews (puzzle_id, ts, rating, cp_found, cp_total, cp_skipped) VALUES (?, ?, ?, ?, ?, ?)',
          [r['puzzle_id'], r['ts'], r['rating'], r['cp_found'], r['cp_total'], r['cp_skipped']]);
    }

    for (final rep in list('repertoires')) {
      final repId = _matchRepertoire(db, rep);
      // Existing nodes by their moves from the start (ids grow with depth, parents come first).
      final ids = <String, int>{'': 0};
      final keyOf = <int, String>{0: ''};
      for (final n in db.select('SELECT id, parent_id, uci FROM rep_nodes WHERE rep_id = ? ORDER BY id', [repId])) {
        final parentKey = keyOf[n['parent_id'] as int];
        if (parentKey == null) continue;
        final key = parentKey.isEmpty ? n['uci'] as String : '$parentKey ${n['uci']}';
        ids[key] = n['id'] as int;
        keyOf[n['id'] as int] = key;
      }
      for (final n in (rep['nodes'] as List? ?? const []).cast<Map<String, dynamic>>()) {
        final path = (n['path'] as List).cast<String>();
        final sans = (n['sans'] as List).cast<String>();
        final key = path.join(' ');
        var id = ids[key];
        if (id == null) {
          final parent = ids[path.take(path.length - 1).join(' ')];
          if (parent == null) continue;
          db.run(
              'INSERT INTO rep_nodes (rep_id, parent_id, chapter_id, ply, san, uci, epd, comment, source) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)',
              [repId, parent, _chapter(db, repId), path.length, sans.last, path.last, n['epd'], n['comment'], n['source'] ?? 'user']);
          id = ids[key] = db.db.lastInsertRowId;
          counts['lines'] = counts['lines']! + 1;
        }
        final card = (n['card'] as Map?)?.cast<String, dynamic>();
        if (card == null) continue;
        final mine = db.one('SELECT last_review FROM rep_cards WHERE node_id = ?', [id]);
        if (mine != null && (mine['last_review'] as int? ?? 0) >= ((card['last_review'] as num?)?.toInt() ?? 0)) continue;
        db.run(
            'INSERT OR REPLACE INTO rep_cards (node_id, rep_id, due, stability, difficulty, reps, lapses, state, last_review) '
            'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)',
            [id, repId, card['due'], card['stability'], card['difficulty'], card['reps'], card['lapses'], card['state'], card['last_review']]);
        counts['cards'] = counts['cards']! + 1;
      }
    }
  });
  return counts;
}

int _matchRepertoire(GambitDb db, Map<String, dynamic> rep) {
  final slug = rep['slug'] as String?;
  final hit = slug != null
      ? db.one('SELECT id FROM repertoires WHERE slug = ?', [slug])
      : db.one('SELECT id FROM repertoires WHERE slug IS NULL AND name = ? AND color = ?', [rep['name'], rep['color']]);
  if (hit != null) return hit['id'] as int;
  db.run('INSERT INTO repertoires (slug, name, color, description, builtin, enabled, created_at) VALUES (?, ?, ?, ?, ?, ?, ?)',
      [slug, rep['name'], rep['color'], rep['description'] ?? '', rep['builtin'] ?? 0, rep['enabled'] ?? 1, nowSeconds()]);
  return db.db.lastInsertRowId;
}

int _chapter(GambitDb db, int repId) {
  final r = db.one("SELECT id FROM rep_chapters WHERE rep_id = ? AND title = 'From your phone'", [repId]);
  if (r != null) return r['id'] as int;
  final ord = db.one('SELECT COALESCE(MAX(ord), -1) + 1 AS o FROM rep_chapters WHERE rep_id = ?', [repId])!['o'];
  db.run("INSERT INTO rep_chapters (rep_id, ord, title) VALUES (?, ?, 'From your phone')", [repId, ord]);
  return db.db.lastInsertRowId;
}
