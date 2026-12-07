/// Opening trainer: repertoire trees, lessons, spaced-repetition drills, coverage vs own games.
/// Port of `hub/hub/openings.py`.
///
/// Model (chessreps style):
///  * A repertoire is a move tree for one side. Every root-to-leaf path is a *line*.
///  * Lines are grouped into chapters (one per PGN game) that form the lesson path.
///  * Each of the user's moves is a *card* scheduled with FSRS once its line is learned.
///  * A drill replays a whole line from move 1; opponent moves are played automatically and
///    the user must find each of their moves. Due cards decide which line comes next.
library;

import 'dart:convert';

import 'package:crypto/crypto.dart' show sha1;
import 'package:dartchess/dartchess.dart';

import 'offline.dart' show Fsrs, FsrsCard;
import 'review.dart' show epdOf;
import 'store.dart';

final _titleRe = RegExp(r'^\s*\[\[(.+?)\]\]\s*');
const myLines = 'My lines';

/// True if the move at this ply (1 = White's first) is played by [color].
bool userMovesOn(int ply, String color) => (ply % 2 == 1) == (color == 'white');

/// One built-in course: an entry of `courses.json` plus the text of its PGN file.
class CourseFile {
  const CourseFile({required this.slug, required this.name, required this.color, required this.description, required this.pgn});
  final String slug, name, color, description, pgn;
}

/// The courses listed in a `courses.json` manifest; [read] returns the text of one PGN file.
List<CourseFile> coursesFromManifest(String manifestJson, String Function(String file) read) => [
      for (final c in (jsonDecode(manifestJson) as List).cast<Map<String, dynamic>>())
        CourseFile(
          slug: c['slug'] as String,
          name: c['name'] as String,
          color: c['color'] as String,
          description: c['description'] as String? ?? '',
          pgn: read(c['file'] as String),
        ),
    ];

double _round(double x, int digits) {
  final f = digits == 2 ? 100 : 10000;
  return (x * f).round() / f;
}

(String?, String?) _splitTitle(String? comment) {
  if (comment == null || comment.isEmpty) return (null, null);
  final m = _titleRe.firstMatch(comment);
  if (m == null) return (null, comment);
  final rest = comment.substring(m.end).trim();
  return (m[1]!.trim(), rest.isEmpty ? null : rest);
}

String _moveText(List<Row> path, [int start = 0]) {
  final parts = <String>[];
  for (var i = start; i < path.length; i++) {
    final n = path[i];
    final ply = n['ply'] as int;
    if (ply % 2 == 1) {
      parts.add('${(ply + 1) ~/ 2}.${n['san']}');
    } else if (i == start) {
      parts.add('${ply ~/ 2}...${n['san']}');
    } else {
      parts.add(n['san'] as String);
    }
  }
  return parts.join(' ');
}

String _moveTextSans(List<String> sans) =>
    [for (var i = 0; i < sans.length; i++) i.isEven ? '${i ~/ 2 + 1}.${sans[i]}' : sans[i]].join(' ');

/// Local calendar day number, for streaks.
int _day(int ts) {
  final d = DateTime.fromMillisecondsSinceEpoch(ts * 1000);
  return DateTime(d.year, d.month, d.day).millisecondsSinceEpoch ~/ 1000 ~/ 86400;
}

String _ymd(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

List<String> _chapterTitles(String pgn) {
  final out = <String>[];
  for (final m in RegExp(r'^\[(?:Chapter|Event) "([^"]*)"\]', multiLine: true).allMatches(pgn)) {
    if (!out.contains(m[1]) && m[1] != '?') out.add(m[1]!);
  }
  return out;
}

final _tokenStrip = RegExp(r'\{[^}]*\}|\([^()]*\)|\$\d+|\d+\.(\.\.)?|1-0|0-1|1/2-1/2|\*');

List<String> _firstSans(String pgn, [int limit = 40]) {
  final i = pgn.indexOf('\n\n');
  var body = i >= 0 ? pgn.substring(i + 2) : pgn;
  String? prev;
  while (prev != body) {
    // nested variations
    prev = body;
    body = body.replaceAll(RegExp(r'\([^()]*\)'), ' ');
  }
  return body.replaceAll(_tokenStrip, ' ').split(RegExp(r'\s+')).where((t) => t.isNotEmpty).take(limit).toList();
}

double? _score(String? result, String color) {
  if (result == '1/2-1/2') return 0.5;
  if (result == '1-0' || result == '0-1') return (result == '1-0') == (color == 'white') ? 1.0 : 0.0;
  return null;
}

class OpeningsService {
  OpeningsService(this.db);

  final GambitDb db;

  // ---------------- repertoires ----------------

  int createRepertoire(String name, String color, {String description = '', String? slug, bool builtin = false}) {
    if (color != 'white' && color != 'black') throw ArgumentError('color must be white or black');
    db.run('INSERT INTO repertoires (slug, name, color, description, builtin, created_at) VALUES (?,?,?,?,?,?)',
        [slug, name.trim().isEmpty ? 'Repertoire' : name.trim(), color, description, builtin ? 1 : 0, nowSeconds()]);
    return db.db.lastInsertRowId;
  }

  Row? getRepertoire(int repId) => db.one('SELECT * FROM repertoires WHERE id = ?', [repId]);

  void updateRepertoire(int repId, {String? name, String? description, bool? enabled}) {
    if (name != null) {
      db.run('UPDATE repertoires SET name = ? WHERE id = ?', [name.trim().isEmpty ? 'Repertoire' : name.trim(), repId]);
    }
    if (description != null) db.run('UPDATE repertoires SET description = ? WHERE id = ?', [description, repId]);
    if (enabled != null) db.run('UPDATE repertoires SET enabled = ? WHERE id = ?', [enabled ? 1 : 0, repId]);
  }

  void deleteRepertoire(int repId) => db.transaction(() {
        db.run('DELETE FROM rep_reviews WHERE rep_id = ?', [repId]);
        db.run('DELETE FROM repertoires WHERE id = ?', [repId]);
      });

  int _chapter(int repId, String title, [String? intro]) {
    final row = db.one('SELECT id, intro FROM rep_chapters WHERE rep_id = ? AND title = ?', [repId, title]);
    if (row != null) {
      if (intro != null && intro.isNotEmpty && intro != row['intro']) {
        db.run('UPDATE rep_chapters SET intro = ? WHERE id = ?', [intro, row['id']]);
      }
      return row['id'] as int;
    }
    final ord = db.one('SELECT COALESCE(MAX(ord), -1) + 1 AS o FROM rep_chapters WHERE rep_id = ?', [repId])!['o'];
    db.run('INSERT INTO rep_chapters (rep_id, ord, title, intro) VALUES (?,?,?,?)', [repId, ord, title, intro]);
    return db.db.lastInsertRowId;
  }

  /// Insert (or find) the node for [move] played in [pos].
  int _addNode(int repId, int parentId, Position pos, NormalMove move, int chapterId, String? comment, String source, int ply) {
    final uci = move.uci;
    final row = db.one('SELECT id, comment FROM rep_nodes WHERE rep_id = ? AND parent_id = ? AND uci = ?', [repId, parentId, uci]);
    final c = (comment ?? '').trim();
    final text = c.isEmpty ? null : c;
    if (row != null) {
      if (text != null && (source == 'course' || row['comment'] == null || row['comment'] == '') && text != row['comment']) {
        db.run('UPDATE rep_nodes SET comment = ? WHERE id = ?', [text, row['id']]);
      }
      return row['id'] as int;
    }
    final (after, san) = pos.makeSan(move);
    db.run(
      'INSERT INTO rep_nodes (rep_id, parent_id, chapter_id, ply, san, uci, epd, comment, source) VALUES (?,?,?,?,?,?,?,?,?)',
      [repId, parentId, chapterId, ply, san, uci, epdOf(after), text, source],
    );
    return db.db.lastInsertRowId;
  }

  /// Merge every game (with all variations) of a PGN into the repertoire tree.
  /// Returns `{games, nodes, touched}`; throws [FormatException] on a bad PGN.
  Map<String, dynamic> importPgn(int repId, String pgnText, {String source = 'user', String defaultChapter = 'Imported'}) {
    final touched = <int>{};
    var games = 0;
    db.transaction(() {
      for (final game in PgnGame.parseMultiGamePgn(pgnText, initHeaders: () => {})) {
        if (game.moves.children.isEmpty && game.headers.isEmpty) continue;
        final fen = game.headers['FEN'];
        if (fen != null && fen.split(' ').take(4).join(' ') != Chess.initial.fen.split(' ').take(4).join(' ')) {
          throw const FormatException('only lines from the normal starting position are supported');
        }
        games++;
        String? title;
        for (final h in const ['Chapter', 'Event']) {
          final v = game.headers[h];
          if (v != null && v.isNotEmpty && v != '?') {
            title = v;
            break;
          }
        }
        final intro = game.comments.join(' ').trim();
        final chapterId = _chapter(repId, title ?? defaultChapter, intro.isEmpty ? null : intro);

        void walk(PgnNode<PgnNodeData> node, Position pos, int parentId, int ply) {
          for (final child in node.children) {
            final move = pos.parseSan(child.data.san);
            if (move == null) throw FormatException('PGN error in game $games: illegal move ${child.data.san}');
            final norm = move as NormalMove;
            final std = _standard(pos, norm);
            final nid = _addNode(repId, parentId, pos, std, chapterId, child.data.comments?.join(' '), source, ply + 1);
            touched.add(nid);
            walk(child, pos.play(move), nid, ply + 1);
          }
        }

        walk(game.moves, Chess.initial, 0, 0);
      }
      if (games == 0) throw const FormatException('no games found in the PGN');
    });
    return {'games': games, 'nodes': touched.length, 'touched': touched};
  }

  /// dartchess writes castling as king-takes-rook; the tree stores e1g1 like python-chess.
  static NormalMove _standard(Position pos, NormalMove m) {
    final piece = pos.board.pieceAt(m.from);
    if (piece?.role == Role.king && pos.board.pieceAt(m.to)?.color == piece?.color && m.from.file != m.to.file) {
      final to = Square.fromCoords(m.to.file > m.from.file ? File.g : File.c, m.from.rank);
      return NormalMove(from: m.from, to: to);
    }
    return m;
  }

  /// Add a line given as SAN moves from the start (used by the board editor).
  Map<String, dynamic> addLine(int repId, List<String> sans, {String? comment}) {
    Position pos = Chess.initial;
    var parent = 0;
    int? chapterId;
    var added = 0;
    db.transaction(() {
      for (var i = 0; i < sans.length; i++) {
        final move = pos.parseSan(sans[i]);
        if (move == null) throw FormatException('illegal move ${sans[i]} at ply ${i + 1}');
        final std = _standard(pos, move as NormalMove);
        final row = db.one('SELECT id, chapter_id FROM rep_nodes WHERE rep_id = ? AND parent_id = ? AND uci = ?',
            [repId, parent, std.uci]);
        if (row != null) {
          parent = row['id'] as int;
          chapterId = row['chapter_id'] as int?;
        } else {
          chapterId ??= _chapter(repId, myLines);
          parent = _addNode(repId, parent, pos, std, chapterId!, i == sans.length - 1 ? comment : null, 'user', i + 1);
          added++;
        }
        pos = pos.play(move);
      }
    });
    return {'node_id': parent, 'added': added};
  }

  /// Delete a node and everything below it. Returns the number of nodes removed.
  int deleteNode(int repId, int nodeId) {
    final kids = _children(_nodes(repId));
    final doomed = <int>[];
    final stack = [nodeId];
    while (stack.isNotEmpty) {
      final n = stack.removeLast();
      doomed.add(n);
      stack.addAll([for (final x in kids[n] ?? const <Row>[]) x['id'] as int]);
    }
    db.transaction(() {
      for (final n in doomed) {
        db.run('DELETE FROM rep_nodes WHERE id = ? AND rep_id = ?', [n, repId]);
      }
      db.run(
          'DELETE FROM rep_chapters WHERE rep_id = ? AND id NOT IN '
          '(SELECT DISTINCT chapter_id FROM rep_nodes WHERE rep_id = ? AND chapter_id IS NOT NULL)',
          [repId, repId]);
    });
    return doomed.length;
  }

  void setComment(int repId, int nodeId, String comment) => db.run(
      'UPDATE rep_nodes SET comment = ? WHERE id = ? AND rep_id = ?', [comment.trim().isEmpty ? null : comment.trim(), nodeId, repId]);

  // ---------------- built-in courses ----------------

  /// Create or refresh the built-in gambit courses.
  void seedCourses(Iterable<CourseFile> courses) {
    for (final course in courses) {
      final h = sha1.convert(utf8.encode(course.pgn)).toString();
      final row = db.one('SELECT id, content_hash FROM repertoires WHERE slug = ?', [course.slug]);
      if (row != null && row['content_hash'] == h) continue;
      final int repId;
      if (row != null) {
        repId = row['id'] as int;
        db.run('UPDATE repertoires SET name = ?, color = ?, description = ? WHERE id = ?',
            [course.name, course.color, course.description, repId]);
      } else {
        repId = createRepertoire(course.name, course.color, description: course.description, slug: course.slug, builtin: true);
      }
      final touched = importPgn(repId, course.pgn, source: 'course')['touched'] as Set<int>;
      // Lines removed from the course file disappear (user-added lines stay).
      final stale = [
        for (final r in db.select("SELECT id FROM rep_nodes WHERE rep_id = ? AND source = 'course'", [repId]))
          if (!touched.contains(r['id'])) r['id'] as int,
      ];
      for (final nid in stale) {
        if (db.one('SELECT 1 AS x FROM rep_nodes WHERE id = ?', [nid]) != null) deleteNode(repId, nid);
      }
      // Chapter order follows the file.
      final titles = _chapterTitles(course.pgn);
      for (var i = 0; i < titles.length; i++) {
        db.run('UPDATE rep_chapters SET ord = ? WHERE rep_id = ? AND title = ?', [i, repId, titles[i]]);
      }
      db.run('UPDATE repertoires SET content_hash = ? WHERE id = ?', [h, repId]);
    }
  }

  // ---------------- tree helpers ----------------

  List<Row> _nodes(int repId) => db.select(
      'SELECT n.id, n.parent_id, n.chapter_id, n.ply, n.san, n.uci, n.epd, n.comment, n.source, '
      'c.due, c.stability, c.difficulty, c.last_review, c.state, c.reps, c.lapses '
      'FROM rep_nodes n LEFT JOIN rep_cards c ON c.node_id = n.id WHERE n.rep_id = ? ORDER BY n.id',
      [repId]);

  static Map<int, List<Row>> _children(List<Row> nodes) {
    final kids = <int, List<Row>>{};
    for (final n in nodes) {
      kids.putIfAbsent(n['parent_id'] as int, () => []).add(n);
    }
    return kids;
  }

  /// Every root-to-leaf path in lesson order (chapter order, then tree order).
  List<Map<String, dynamic>> _lines(Row rep, List<Row> nodes, int now) {
    final kids = _children(nodes);
    final chapters = {
      for (final r in db.select('SELECT id, ord, title FROM rep_chapters WHERE rep_id = ?', [rep['id']])) r['id']: r,
    };
    final color = rep['color'] as String;
    final out = <Map<String, dynamic>>[];

    void walk(int parentId, List<Row> path) {
      final children = kids[parentId] ?? const <Row>[];
      if (children.isEmpty && path.isNotEmpty) {
        final leaf = path.last;
        final users = path.where((n) => userMovesOn(n['ply'] as int, color)).toList();
        String? title;
        for (final n in path) {
          title = _splitTitle(n['comment'] as String?).$1 ?? title;
        }
        final ch = chapters[leaf['chapter_id']] ?? {'id': null, 'ord': 999, 'title': myLines};
        out.add({
          'leaf_id': leaf['id'],
          'chapter_id': ch['id'],
          'chapter_ord': ch['ord'],
          'path': [for (final n in path) n['id'] as int],
          'name': title ?? '…${_moveText(path, path.length - 6 > 0 ? path.length - 6 : 0)}',
          'moves': _moveText(path),
          'length': path.length,
          'user_moves': users.length,
          'learned': users.isNotEmpty && users.every((n) => n['due'] != null),
          'due': users.where((n) => n['due'] != null && (n['due'] as int) <= now).length,
          'mature': users.isNotEmpty && users.every((n) => ((n['stability'] as num?) ?? 0) >= 21),
        });
        return;
      }
      for (final c in children) {
        walk(c['id'] as int, [...path, c]);
      }
    }

    walk(0, []);
    for (var i = 0; i < out.length; i++) {
      out[i]['order'] = i;
    }
    out.sort((a, b) {
      final c = (a['chapter_ord'] as int).compareTo(b['chapter_ord'] as int);
      return c != 0 ? c : (a['order'] as int).compareTo(b['order'] as int);
    });
    return out;
  }

  // ---------------- overview / detail ----------------

  Map<String, dynamic> _repStats(Row rep, int now) {
    final nodes = _nodes(rep['id'] as int);
    final lines = _lines(rep, nodes, now);
    final userNodes = nodes.where((n) => userMovesOn(n['ply'] as int, rep['color'] as String)).toList();
    final cards = userNodes.where((n) => n['due'] != null).toList();
    return {
      'id': rep['id'],
      'name': rep['name'],
      'color': rep['color'],
      'description': rep['description'] ?? '',
      'builtin': (rep['builtin'] as int? ?? 0) != 0,
      'enabled': (rep['enabled'] as int? ?? 1) != 0,
      'lines': lines.length,
      'learned_lines': lines.where((l) => l['learned'] == true).length,
      'mature_lines': lines.where((l) => l['mature'] == true).length,
      'moves': userNodes.length,
      'cards': cards.length,
      'due': cards.where((n) => (n['due'] as int) <= now).length,
      'chapters': db.one('SELECT COUNT(*) AS n FROM rep_chapters WHERE rep_id = ?', [rep['id']])!['n'],
    };
  }

  Map<String, dynamic> trainingStats([int? now]) {
    now ??= nowSeconds();
    final rows = db.select('SELECT ts, rating, mode FROM rep_reviews WHERE ts >= ?', [now - 400 * 86400]);
    final days = <int, int>{};
    for (final r in rows) {
      final d = _day(r['ts'] as int);
      days[d] = (days[d] ?? 0) + 1;
    }
    final today = _day(now);
    var streak = 0;
    var d = (days[today] ?? 0) > 0 ? today : today - 1;
    while ((days[d] ?? 0) > 0) {
      streak++;
      d--;
    }
    final recent = rows.where((r) => (r['ts'] as int) >= now! - 30 * 86400 && r['mode'] == 'review').toList();
    final retention = recent.isEmpty ? null : recent.where((r) => (r['rating'] as int) >= 3).length / recent.length * 100;
    final forecast = [
      for (var i = 0; i < 7; i++)
        db.one(
            'SELECT COUNT(*) AS n FROM rep_cards k JOIN repertoires r ON r.id = k.rep_id '
            'WHERE r.enabled = 1 AND k.due > ? AND k.due <= ?',
            [i > 0 ? now + i * 86400 : 0, now + (i + 1) * 86400])!['n'],
    ];
    final heat = [
      for (var i = 83; i >= 0; i--)
        {
          'day': _ymd(DateTime.fromMillisecondsSinceEpoch(((today - i) * 86400 + 43200) * 1000)),
          'count': days[today - i] ?? 0,
        },
    ];
    return {
      'streak': streak,
      'reviewed_today': days[today] ?? 0,
      'retention_30d': retention,
      'reviews_30d': recent.length,
      'forecast': forecast,
      'heatmap': heat,
    };
  }

  Map<String, dynamic> overview() {
    final now = nowSeconds();
    final stats = [for (final r in db.select('SELECT * FROM repertoires ORDER BY builtin DESC, id')) _repStats(r, now)];
    final enabled = stats.where((s) => s['enabled'] == true);
    return {
      'repertoires': stats,
      'due': enabled.fold<int>(0, (s, r) => s + (r['due'] as int)),
      'new_lines': enabled.fold<int>(0, (s, r) => s + (r['lines'] as int) - (r['learned_lines'] as int)),
      'training': trainingStats(now),
    };
  }

  /// Throws [StateError] if the repertoire does not exist.
  Map<String, dynamic> detail(int repId) {
    final rep = getRepertoire(repId);
    if (rep == null) throw StateError('no repertoire $repId');
    final now = nowSeconds();
    final nodes = _nodes(repId);
    final lines = _lines(rep, nodes, now);
    final chapters = db.select('SELECT id, ord, title, intro FROM rep_chapters WHERE rep_id = ? ORDER BY ord', [repId]);
    final byCh = <Object?, List<Map<String, dynamic>>>{};
    for (final ln in lines) {
      byCh.putIfAbsent(ln['chapter_id'], () => []).add({
        for (final k in const ['leaf_id', 'name', 'moves', 'length', 'learned', 'due', 'mature']) k: ln[k],
      });
    }
    final outNodes = [
      for (final n in nodes)
        () {
          final (title, text) = _splitTitle(n['comment'] as String?);
          return {
            'id': n['id'],
            'parent': n['parent_id'],
            'ply': n['ply'],
            'san': n['san'],
            'uci': n['uci'],
            'comment': text,
            'title': title,
            'user': userMovesOn(n['ply'] as int, rep['color'] as String),
            'source': n['source'],
            'card': n['due'] == null
                ? null
                : {
                    'due': n['due'],
                    'stability': _round(((n['stability'] as num?) ?? 0).toDouble(), 2),
                    'state': n['state'],
                    'reps': n['reps'],
                    'lapses': n['lapses'],
                    // the phone schedules cards itself while offline and needs the full FSRS state
                    'difficulty': _round(((n['difficulty'] as num?) ?? 0).toDouble(), 4),
                    'last_review': n['last_review'],
                  },
          };
        }(),
    ];
    return {
      'repertoire': _repStats(rep, now),
      'chapters': [
        for (final ch in chapters)
          if (byCh[ch['id']] != null) {...ch, 'lines': byCh[ch['id']]},
      ],
      'nodes': outNodes,
    };
  }

  // ---------------- training sessions ----------------

  Map<String, dynamic> _payload(Row rep, Map<int, Row> byId, Map<String, dynamic> line, String mode, int now) {
    final path = [for (final i in line['path'] as List<int>) byId[i]!];
    final chapter = line['chapter_id'] == null
        ? null
        : db.one('SELECT title, intro FROM rep_chapters WHERE id = ?', [line['chapter_id']]);
    return {
      'mode': mode,
      'rep_id': rep['id'],
      'rep_name': rep['name'],
      'color': rep['color'],
      'chapter': chapter?['title'] ?? myLines,
      'chapter_intro': chapter?['intro'],
      'leaf_id': line['leaf_id'],
      'name': line['name'],
      'moves': [
        for (final n in path)
          () {
            final (title, text) = _splitTitle(n['comment'] as String?);
            final user = userMovesOn(n['ply'] as int, rep['color'] as String);
            return {
              'node_id': n['id'],
              'ply': n['ply'],
              'san': n['san'],
              'uci': n['uci'],
              'comment': text,
              'title': title,
              'user': user,
              'known': user && n['due'] != null,
              'due': user && n['due'] != null && (n['due'] as int) <= now,
            };
          }(),
      ],
    };
  }

  /// Next line to train.
  ///
  /// mode 'review': the line that clears the most overdue cards.
  /// mode 'learn':  the first line not learned yet, in lesson order (or [leafId]).
  /// mode 'auto':   review if anything is due, else learn.
  Map<String, dynamic>? nextItem({int? repId, String mode = 'review', int? leafId}) {
    if (mode == 'auto') return nextItem(repId: repId, mode: 'review') ?? nextItem(repId: repId, mode: 'learn');
    final now = nowSeconds();
    final reps = repId != null
        ? [?getRepertoire(repId)]
        : db.select('SELECT * FROM repertoires WHERE enabled = 1 ORDER BY id');
    (List<int>, Map<String, dynamic>, Row, Map<int, Row>)? best;
    for (final rep in reps) {
      final nodes = _nodes(rep['id'] as int);
      final byId = {for (final n in nodes) n['id'] as int: n};
      final lines = _lines(rep, nodes, now);
      if (leafId != null) {
        for (final ln in lines) {
          if (ln['leaf_id'] == leafId) {
            return _payload(rep, byId, ln, ln['learned'] == true && mode != 'learn' ? 'review' : 'learn', now);
          }
        }
        continue;
      }
      if (mode == 'learn') {
        for (final ln in lines) {
          if (ln['learned'] != true && (ln['user_moves'] as int) > 0) return _payload(rep, byId, ln, 'learn', now);
        }
        continue;
      }
      for (final ln in lines) {
        if (ln['learned'] != true || ln['due'] == 0) continue;
        final dues = [
          for (final i in ln['path'] as List<int>)
            if (userMovesOn(byId[i]!['ply'] as int, rep['color'] as String) && byId[i]!['due'] != null)
              byId[i]!['due'] as int,
        ];
        final oldest = dues.reduce((a, b) => a < b ? a : b);
        // most overdue hour first, then most due cards
        final key = [oldest ~/ 3600, -(ln['due'] as int), ln['order'] as int];
        if (best == null || _lessThan(key, best.$1)) best = (key, ln, rep, byId);
      }
    }
    if (best == null) return null;
    return _payload(best.$3, best.$4, best.$2, 'review', now);
  }

  static bool _lessThan(List<int> a, List<int> b) {
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return a[i] < b[i];
    }
    return false;
  }

  /// Store answers: [{node_id, rating 1-4}]. Learning a line creates its cards.
  ///
  /// [ts] is when the answers were given (a phone may send them hours later); [eventId] makes a
  /// resend harmless. Throws [StateError] if the repertoire does not exist.
  Map<String, dynamic> record(int repId, String mode, List<Map<String, dynamic>> results, {int? ts, String? eventId}) {
    final realNow = nowSeconds();
    final now = ts != null && ts > 0 ? (ts < realNow ? ts : realNow) : realNow;
    final rep = getRepertoire(repId);
    if (rep == null) throw StateError('no repertoire $repId');
    return db.transaction(() {
      if (!db.markEvent(eventId)) return {'updated': <Object>[], 'duplicate': true};
      final updated = <Map<String, dynamic>>[];
      for (final r in results) {
        final node = db.one('SELECT id, ply FROM rep_nodes WHERE id = ? AND rep_id = ?', [(r['node_id'] as num).toInt(), repId]);
        if (node == null || !userMovesOn(node['ply'] as int, rep['color'] as String)) continue;
        final row = db.one('SELECT * FROM rep_cards WHERE node_id = ?', [node['id']]);
        final card = row == null
            ? FsrsCard()
            : FsrsCard(
                due: row['due'] as int,
                stability: ((row['stability'] as num?) ?? 0).toDouble(),
                difficulty: ((row['difficulty'] as num?) ?? 0).toDouble(),
                reps: row['reps'] as int? ?? 0,
                lapses: row['lapses'] as int? ?? 0,
                state: row['state'] as int? ?? 0,
                lastReview: row['last_review'] as int?,
              );
        final rating = (r['rating'] as num).toInt();
        // already-known move replayed while learning a sibling line
        if (row != null && mode == 'learn' && (row['due'] as int) > now && rating >= 3) continue;
        final n = Fsrs.review(card, rating, now);
        db.run(
          'INSERT OR REPLACE INTO rep_cards (node_id, rep_id, due, stability, difficulty, reps, lapses, state, last_review) '
          'VALUES (?,?,?,?,?,?,?,?,?)',
          [node['id'], repId, n.due, n.stability, n.difficulty, n.reps, n.lapses, n.state, n.lastReview],
        );
        db.run('INSERT INTO rep_reviews (node_id, rep_id, ts, rating, mode) VALUES (?,?,?,?,?)', [node['id'], repId, now, rating, mode]);
        updated.add({'node_id': node['id'], 'due': n.due, 'stability': _round(n.stability, 2)});
      }
      return {'updated': updated};
    });
  }

  void resetProgress(int repId) => db.run('DELETE FROM rep_cards WHERE rep_id = ?', [repId]);

  // ---------------- coverage vs the user's own games ----------------

  /// Where your real games left this repertoire, by you (forgot) or by the opponent (gap).
  Map<String, dynamic> coverage(int repId, {int limitGames = 2000}) {
    final rep = getRepertoire(repId);
    if (rep == null) throw StateError('no repertoire $repId');
    final color = rep['color'] as String;
    final nodes = _nodes(repId);
    // Position -> moves the repertoire has there (transpositions share a position).
    final parentEpd = <int, String>{0: epdOf(Chess.initial)};
    for (final n in nodes) {
      parentEpd[n['id'] as int] = n['epd'] as String; // ids grow with depth, parents come first
    }
    final byPos = <String, Map<String, String>>{};
    for (final n in nodes) {
      final pe = parentEpd[n['parent_id'] as int];
      if (pe != null) byPos.putIfAbsent(pe, () => {})[n['uci'] as String] = n['san'] as String;
    }

    final games = db.select(
        'SELECT id, pgn, result, end_time, white, black FROM games WHERE user_color = ? ORDER BY end_time DESC LIMIT ?',
        [color, limitGames]);
    final gaps = <String, Map<String, dynamic>>{}, devs = <String, Map<String, dynamic>>{};
    var inBook = 0, followedToEnd = 0, depthSum = 0;
    final scoresIn = <double>[], scoresDev = <double>[];
    for (final g in games) {
      Position pos = Chess.initial;
      final sans = <String>[];
      var depth = 0;
      String? event;
      for (var san in _firstSans(g['pgn'] as String)) {
        san = san.replaceAll(RegExp(r'[!?]+$'), '');
        final here = epdOf(pos);
        final options = byPos[here];
        if (options == null || options.isEmpty) {
          if (depth > 0) event = 'end';
          break;
        }
        final move = pos.parseSan(san);
        if (move == null) break;
        final uci = _standard(pos, move as NormalMove).uci;
        if (options.containsKey(uci)) {
          pos = pos.play(move);
          sans.add(san);
          depth++;
          continue;
        }
        final mine = (pos.turn == Side.white) == (color == 'white');
        final bucket = mine ? devs : gaps;
        final item = bucket.putIfAbsent(
            '$here|$uci',
            () => {
                  'moves': _moveTextSans(sans),
                  'sans': List.of(sans),
                  'played': san,
                  'expected': options.values.toList()..sort(),
                  'count': 0,
                  'points': 0.0,
                  'games': <Object?>[],
                });
        item['count'] = (item['count'] as int) + 1;
        item['points'] = (item['points'] as double) + (_score(g['result'] as String?, color) ?? 0);
        if ((item['games'] as List).length < 5) (item['games'] as List).add(g['id']);
        event = mine ? 'dev' : 'gap';
        break;
      }
      if (depth == 0 && event == null) continue;
      inBook++;
      depthSum += depth;
      final sc = _score(g['result'] as String?, color);
      if (event == 'end') followedToEnd++;
      if (sc != null) (event == 'dev' ? scoresDev : scoresIn).add(sc);
    }

    List<Map<String, dynamic>> fin(Map<String, Map<String, dynamic>> items) {
      final indexed = items.values.toList().asMap().entries.toList()
        ..sort((a, b) {
          final c = (b.value['count'] as int).compareTo(a.value['count'] as int);
          return c != 0 ? c : a.key.compareTo(b.key);
        });
      return [
        for (final e in indexed.take(40))
          e.value..['score'] = ((e.value.remove('points') as double) / (e.value['count'] as int) * 100).round(),
      ];
    }

    double avg(List<double> xs) => xs.fold<double>(0, (s, x) => s + x) / xs.length;
    return {
      'games': games.length,
      'in_book': inBook,
      'avg_depth': inBook > 0 ? (depthSum / inBook * 10).round() / 10 : 0,
      'followed_to_end': followedToEnd,
      'score_in_book': scoresIn.isEmpty ? null : (avg(scoresIn) * 100).round(),
      'score_after_deviation': scoresDev.isEmpty ? null : (avg(scoresDev) * 100).round(),
      'deviations': fin(devs),
      'gaps': fin(gaps),
    };
  }
}
