// The coach's tools: Stockfish (eval, lines, play, check, legal, explorer) and the user's own
// data (games, reviews, stats, openings, puzzles, journal), plus three actions it may start
// (sync games, review a game, build a course). Ported from hub/agent_tools/sf.py and
// hub/hub/gambit_tools.py; every tool returns plain text written for a language model.
//
// API providers call them as functions ([specs], [run]); the coding agents run them as shell
// commands (`sf eval "<fen>"`, `gb games 5`), which come back here through [runCommand].
import 'dart:convert';

import 'package:dartchess/dartchess.dart';

import '../engine/engine_service.dart';
import '../explorer_service.dart';
import '../jobs.dart';
import '../journal_service.dart';
import '../metrics_service.dart';
import '../openings_service.dart';
import '../puzzle_service.dart';
import '../review.dart';
import '../store.dart';
import 'explain.dart' show gamePhase;
import 'llm.dart';

const _bad = ['inaccuracy', 'mistake', 'blunder', 'miss'];
const _good = ['brilliant', 'great'];

const sfHelp = '''sf eval  "<fen>"                 evaluation + best line
sf lines "<fen>" [n]             top n moves with lines
sf play  "<fen>" <san> [san...]  play moves, see the new FEN and eval
sf check "<fen>" <san>           how much a move loses vs the best
sf legal "<fen>"                 legal moves
sf explorer "<fen>"              what masters played here''';

const gbHelp = '''gb me                         who you are coaching: accounts, record, ratings
gb games [n] ["query"]        recent games with ids (query: opponent, opening, win/loss, blitz...)
gb game <id>                  one game: accuracy and key moments with FENs
gb stats                      patterns across reviewed games (errors by phase, worst moves)
gb openings                   repertoires and score by opening
gb puzzles                    puzzle training status
gb journal [n]                recent sacrifices and brilliant moves
gb jobs                       what Gambit is doing
gb sync                       ACTION: download new games
gb review <id>                ACTION: start a Stockfish review of a game
gb course "<topic>" white|black   ACTION: build an opening course (~20 min)''';

/// Short labels for the steps the app shows while the coach works.
const toolStepWords = {
  'eval': 'Asked Stockfish for the evaluation', 'lines': 'Compared the top moves with Stockfish',
  'play': 'Played the line out with Stockfish', 'check': 'Checked a move with Stockfish',
  'legal': 'Listed the legal moves', 'explorer': 'Looked up master games',
  'me': 'Looked at your profile', 'games': 'Looked through your games', 'game': 'Opened a game review',
  'stats': 'Studied your reviewed games', 'openings': 'Checked your repertoires', 'puzzles': 'Checked your puzzles',
  'journal': 'Opened your sacrifice journal', 'jobs': 'Checked what Gambit is doing',
  'sync': 'Started a game sync', 'review': 'Started a Stockfish review', 'course': 'Started building a course',
};

const _fen = {'type': 'string', 'description': 'position in FEN'};

/// The tools as functions, for API providers. [actions] adds sync/review/course.
List<ToolSpec> coachToolSpecs({bool data = true, bool actions = true}) => [
      const ToolSpec('eval', 'Stockfish evaluation and best line of a position (White\'s view, pawns).', {'fen': _fen}, ['fen']),
      const ToolSpec('lines', 'Stockfish\'s top n candidate moves with their lines.', {
        'fen': _fen,
        'n': {'type': 'integer', 'description': '1 to 5, default 3'},
      }, ['fen']),
      const ToolSpec('play', 'Play moves (SAN) from a position; returns the new FEN and Stockfish\'s eval.', {
        'fen': _fen,
        'moves': {'type': 'array', 'items': {'type': 'string'}, 'description': 'moves in SAN, in order'},
      }, ['fen', 'moves']),
      const ToolSpec('check', 'How much one move (SAN) loses versus Stockfish\'s best.', {
        'fen': _fen,
        'move': {'type': 'string', 'description': 'the move in SAN'},
      }, ['fen', 'move']),
      const ToolSpec('legal', 'The legal moves in a position.', {'fen': _fen}, ['fen']),
      const ToolSpec('explorer', 'What masters (and Lichess players, with a token) played in a position.', {'fen': _fen}, ['fen']),
      if (data) ...[
        const ToolSpec('me', 'Who you are coaching: accounts, record, accuracy, ratings.'),
        const ToolSpec('games', 'Their recent games with ids, newest first.', {
          'n': {'type': 'integer', 'description': 'how many, up to 40 (default 10)'},
          'query': {'type': 'string', 'description': 'filter: opponent, opening, win/loss/draw, blitz...'},
        }),
        const ToolSpec('game', 'One game: players, result, accuracy and its key moments with FENs.', {
          'id': {'type': 'string', 'description': 'game id from `games`'},
        }, ['id']),
        const ToolSpec('stats', 'Patterns across their last 200 reviewed games: accuracy, errors by phase, openings, worst moves.'),
        const ToolSpec('openings', 'Their repertoires and how they score in each opening they play.'),
        const ToolSpec('puzzles', 'Puzzle training made from their own mistakes.'),
        const ToolSpec('journal', 'The sacrifice journal: recent sacrifices and brilliant moves.', {
          'n': {'type': 'integer', 'description': 'how many (default 8)'},
        }),
        const ToolSpec('jobs', 'What Gambit is doing or did recently (syncs, reviews, courses).'),
      ],
      if (data && actions) ...[
        const ToolSpec('sync', 'ACTION: download new games from chess.com and Lichess. Only when the user asks.'),
        const ToolSpec('review', 'ACTION: start a Stockfish review of one game. Only when the user asks.', {
          'id': {'type': 'string', 'description': 'game id'},
        }, ['id']),
        const ToolSpec('course', 'ACTION: build an opening course (~20 min). Only when the user asks.', {
          'topic': {'type': 'string'},
          'color': {'type': 'string', 'enum': ['white', 'black']},
        }, ['topic', 'color']),
      ],
    ];

class CoachTools {
  CoachTools(this.db, {required this.engine, required this.jobs, ExplorerService? explorer, this.startCourse})
      : explorer = explorer ?? ExplorerService(db);

  final GambitDb db;
  final EngineService engine;
  final JobQueue jobs;
  final ExplorerService explorer;

  /// Starts a course build; returns the job id. Null where no coach can build one.
  int Function(String topic, String color)? startCourse;

  int get _nodes => ((db.settings()['live_nodes'] as num?)?.toInt() ?? 1000000).clamp(50000, 600000);

  /// Run one tool by name. Never throws: a failure is reported as text for the model.
  Future<String> run(String name, Map<String, dynamic> a) async {
    try {
      String s(String k) => (a[k] ?? '').toString();
      int? n(String k) => a[k] is num ? (a[k] as num).toInt() : int.tryParse('${a[k] ?? ''}');
      return switch (name) {
        'eval' => await sfLines(s('fen'), 1),
        'lines' => await sfLines(s('fen'), (n('n') ?? 3).clamp(1, 5)),
        'play' => await sfPlay(s('fen'), [for (final m in (a['moves'] is List ? a['moves'] as List : s('moves').split(' '))) '$m']),
        'check' => await sfCheck(s('fen'), s('move')),
        'legal' => sfLegal(s('fen')),
        'explorer' => await sfExplorer(s('fen')),
        'me' => me(),
        'games' => games(n('n') ?? 10, s('query')),
        'game' => game(s('id')),
        'stats' => const JsonEncoder.withIndent(' ').convert(coachStats(db)),
        'openings' => openings(),
        'puzzles' => puzzles(),
        'journal' => journal(n('n') ?? 8),
        'jobs' => recentJobs(),
        'sync' => sync(),
        'review' => review(s('id')),
        'course' => course(s('topic'), s('color')),
        _ => 'unknown tool $name',
      };
    } on FormatException catch (e) {
      return e.message;
    } catch (e) {
      return '$name failed: $e';
    }
  }

  /// A shell command from a coding agent: `sf eval "<fen>"`, `gb games 5 "sicilian"`.
  Future<String> runCommand(String tool, List<String> args) async {
    if (tool == 'sf') {
      if (args.length < 2) return sfHelp;
      final [cmd, fen, ...rest] = args;
      return switch (cmd) {
        'eval' => run('eval', {'fen': fen}),
        'lines' => run('lines', {'fen': fen, 'n': rest.firstOrNull}),
        'play' => run('play', {'fen': fen, 'moves': rest}),
        'check' => rest.isEmpty ? 'give a move' : run('check', {'fen': fen, 'move': rest.first}),
        'legal' => run('legal', {'fen': fen}),
        'explorer' => run('explorer', {'fen': fen}),
        _ => sfHelp,
      };
    }
    if (tool != 'gb' || args.isEmpty) return '$sfHelp\n$gbHelp';
    final [cmd, ...rest] = args;
    switch (cmd) {
      case 'games':
        final num = rest.isNotEmpty ? int.tryParse(rest.first) : null;
        return run('games', {'n': num ?? 10, 'query': (num == null ? rest : rest.skip(1)).join(' ')});
      case 'journal' || 'jobs':
        return run(cmd, {'n': rest.firstOrNull});
      case 'game' || 'review':
        return rest.isEmpty ? 'give a game id' : run(cmd, {'id': rest.first});
      case 'course':
        return rest.length < 2 ? 'usage: gb course "<topic>" white|black' : run('course', {'topic': rest[0], 'color': rest[1]});
      case 'me' || 'stats' || 'openings' || 'puzzles' || 'sync':
        return run(cmd, const {});
    }
    return 'unknown tool. Tools:\n$gbHelp';
  }

  // ---------------- Stockfish ----------------

  static Position _pos(String fen) {
    try {
      return Chess.fromSetup(Setup.parseFen(fen.trim()));
    } catch (e) {
      throw FormatException('bad FEN: $e');
    }
  }

  static String _fmt(Position pos, EngineLine l) {
    final white = pos.turn == Side.white ? 1 : -1;
    if (l.mate != null) {
      final m = l.mate! * white;
      return m > 0 ? 'M$m' : '-M${-m}';
    }
    final cp = l.cp * white / 100;
    return '${cp >= 0 ? '+' : ''}${cp.toStringAsFixed(2)}';
  }

  static String _variation(Position pos, List<NormalMove> pv, [int max = 10]) {
    final out = <String>[];
    var p = pos;
    for (final m in pv.take(max)) {
      if (!isLegalMove(p, m)) break;
      final (next, san) = p.makeSan(p.normalizeMove(m));
      out.add(p.turn == Side.white ? '${p.fullmoves}. $san' : (out.isEmpty ? '${p.fullmoves}... $san' : san));
      p = next;
    }
    return out.join(' ');
  }

  static String _san(Position pos, NormalMove m) => pos.makeSan(pos.normalizeMove(m)).$2;

  Future<String> sfLines(String fen, int n) async {
    final pos = _pos(fen);
    if (pos.isGameOver) return 'game over: ${pos.isCheckmate ? 'checkmate' : 'draw'}';
    final ev = await engine.evaluate(pos, nodes: _nodes, multipv: n);
    return [
      for (var i = 0; i < ev.lines.length; i++)
        '${i + 1}. ${_san(pos, ev.lines[i].move)}  eval ${_fmt(pos, ev.lines[i])}  line: ${_variation(pos, ev.lines[i].pv)}',
    ].join('\n');
  }

  static Position _playSans(Position pos, List<String> sans) {
    var p = pos;
    for (final san in sans.where((s) => s.trim().isNotEmpty)) {
      final m = p.parseSan(san.trim());
      if (m == null) throw FormatException('illegal move $san in ${p.fen}');
      p = p.play(m);
    }
    return p;
  }

  Future<String> sfPlay(String fen, List<String> sans) async {
    final pos = _playSans(_pos(fen), sans);
    final head = 'fen: ${pos.fen}';
    if (pos.isGameOver) return '$head\ngame over: ${pos.isCheckmate ? (pos.turn == Side.white ? '0-1' : '1-0') : '1/2-1/2'}';
    final l = (await engine.evaluate(pos, nodes: _nodes, multipv: 1)).lines.first;
    return '$head\neval ${_fmt(pos, l)}  best: ${_variation(pos, l.pv)}';
  }

  Future<String> sfCheck(String fen, String san) async {
    final pos = _pos(fen);
    if (pos.isGameOver) return 'game over';
    final best = (await engine.evaluate(pos, nodes: _nodes, multipv: 1)).lines.first;
    final after = _playSans(pos, [san]);
    if (after.isGameOver) {
      return 'best ${_san(pos, best.move)} eval ${_fmt(pos, best)}; $san ends the game (${after.isCheckmate ? 'checkmate' : 'draw'})';
    }
    final l = (await engine.evaluate(after, nodes: _nodes, multipv: 1)).lines.first;
    return 'best ${_san(pos, best.move)} eval ${_fmt(pos, best)}; $san eval ${_fmt(after, l)}; reply line: ${_variation(after, l.pv, 8)}';
  }

  static String sfLegal(String fen) {
    final pos = _pos(fen);
    return ([for (final m in legalMoveList(pos)) _san(pos, m)]..sort()).join(' ');
  }

  Future<String> sfExplorer(String fen) async {
    final out = <String>[];
    final token = (db.settings()['lichess_token'] as String? ?? '').trim();
    for (final (source, label) in [('masters', 'masters'), if (token.isNotEmpty) ('lichess', 'lichess 1600-2200')]) {
      try {
        final d = await explorer.lookup(_pos(fen).fen, source: source, token: token);
        final total = [for (final k in ['white', 'draws', 'black']) (d[k] as num?) ?? 0].fold<num>(0, (a, b) => a + b);
        final op = (d['opening'] as Map?)?['name'];
        out.add('[$label] $total games${op != null ? ', opening: $op' : ''}');
        for (final m in (d['moves'] as List? ?? const []).cast<Map>()) {
          final w = (m['white'] as num?) ?? 0, dr = (m['draws'] as num?) ?? 0, b = (m['black'] as num?) ?? 0;
          final n = w + dr + b;
          if (n == 0) continue;
          String pc(num x) => (100 * x / n).round().toString().padLeft(3);
          out.add('  ${'${m['san']}'.padRight(7)} ${'$n'.padLeft(7)} games  ${(100 * n / (total == 0 ? 1 : total)).round().toString().padLeft(4)}%  '
              'W ${pc(w)}% D ${pc(dr)}% B ${pc(b)}%');
        }
      } catch (e) {
        out.add('$label database unavailable: $e');
      }
    }
    return out.join('\n');
  }

  // ---------------- the user's data ----------------

  static String _date(Object? ts) {
    if (ts is! int || ts == 0) return '?';
    final d = DateTime.fromMillisecondsSinceEpoch(ts * 1000);
    return '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
  }

  static String _userResult(DbRow g) {
    final r = g['result'] as String?, c = g['user_color'] as String?;
    if (c == null || r == null) return r ?? '?';
    if (r == '1/2-1/2') return 'draw';
    return (r == '1-0') == (c == 'white') ? 'win' : 'loss';
  }

  static num? _userAcc(DbRow g) {
    final c = g['user_color'];
    if (c != 'white' && c != 'black') return null;
    return (g['acc_$c'] ?? g['site_acc_$c']) as num?;
  }

  static String _r1(num? x) => x == null ? '-' : ((x * 10).round() / 10).toString();

  String me() {
    final names = db.usernames();
    final st = db.gameStats();
    final rows = db.select(
        "SELECT time_class, COUNT(*) AS n, AVG(CASE user_color WHEN 'white' THEN white_elo ELSE black_elo END) AS elo "
        'FROM (SELECT * FROM games WHERE user_color IS NOT NULL ORDER BY end_time DESC LIMIT 200) '
        'GROUP BY time_class ORDER BY n DESC');
    return [
      'accounts: chess.com=${names.chesscom.isEmpty ? '-' : names.chesscom} lichess=${names.lichess.isEmpty ? '-' : names.lichess}',
      'games stored: ${db.countGames()}  (wins ${st['wins'] ?? 0}, losses ${st['losses'] ?? 0}, draws ${st['draws'] ?? 0})',
      'reviewed by Stockfish: ${st['reviewed'] ?? 0}, average accuracy ${st['avg_acc'] == null ? '-' : _r1(st['avg_acc'] as num)}',
      for (final r in rows) 'recent ${r['time_class']}: ${r['n']} games, rating about ${((r['elo'] as num?) ?? 0).toInt()}',
    ].join('\n');
  }

  String games(int n, String query) {
    n = n.clamp(1, 40);
    final q = query.toLowerCase().trim();
    final out = <String>[];
    for (final g in db.listGames(limit: q.isEmpty ? n : 400)) {
      final opp = g['user_color'] == 'white' ? g['black'] : g['white'];
      final res = _userResult(g);
      final hay = [opp, g['opening'], res, g['time_class'], g['site']].join(' ').toLowerCase();
      if (q.isNotEmpty && !hay.contains(q)) continue;
      final acc = _userAcc(g);
      out.add('${g['id']} | ${_date(g['end_time'])} | ${g['time_class']} | you ${g['user_color']} vs $opp | $res | '
          '${g['opening'] ?? '?'} | acc ${acc == null || acc == 0 ? '-' : _r1(acc)}${g['analyzed'] == 1 ? '' : ' | not reviewed'}');
      if (out.length >= n) break;
    }
    if (out.isEmpty) return q.isNotEmpty ? 'no games match' : 'no games stored yet: run `sync` first';
    return 'id | date | speed | colour vs opponent | result | opening | accuracy\n${out.join('\n')}';
  }

  String game(String id) {
    final g = db.getGame(id);
    if (g == null) return 'no game with id $id: use `games` to find ids';
    final head = '${g['white']} (${g['white_elo']}) vs ${g['black']} (${g['black_elo']}), ${g['result']}, '
        '${g['time_class']}, ${_date(g['end_time'])}, opening: ${g['opening'] ?? '?'}, user played ${g['user_color']}';
    final a = db.getAnalysis(id);
    if (a == null) return '$head\nnot reviewed by Stockfish yet: run `review $id` to start it';
    final acc = (a['accuracy'] as Map?) ?? const {};
    final lines = [head, 'accuracy: white ${acc['white']}, black ${acc['black']}', 'key moments:'];
    for (final m in (a['moves'] as List? ?? const []).cast<Map>()) {
      final cls = '${m['class'] ?? ''}'.toLowerCase();
      if (!_bad.contains(cls) && !_good.contains(cls)) continue;
      final who = m['color'] == g['user_color'] ? 'you' : 'opponent';
      final ply = m['ply'] as int;
      final num = '${(ply + 1) ~/ 2}${m['color'] == 'white' ? '.' : '...'}';
      final best = m['best_san'] != null && _bad.contains(cls) ? ', best ${m['best_san']}' : '';
      lines.add('- ply $ply $num${m['san']} ($who, $cls$best) fen before: ${m['fen_before']}');
    }
    return lines.take(60).join('\n');
  }

  String openings() {
    final ov = OpeningsService(db).overview();
    return [
      'cards due today: ${ov['due']}, new lines waiting: ${ov['new_lines']}',
      'repertoires:',
      for (final r in (ov['repertoires'] as List).cast<Map>())
        '- [${r['id']}] ${r['name']} (${r['color']}): ${r['lines']} lines, ${r['learned_lines']} learned, '
            '${r['due']} due${r['enabled'] == true || r['enabled'] == 1 ? '' : ', paused'}',
      'how you score by opening (all games):',
      for (final o in MetricsService(db).openingTable())
        '- ${o['opening']}: ${o['games']} games, score ${o['score']}%, accuracy ${o['accuracy'] ?? '-'}',
    ].join('\n');
  }

  String puzzles() {
    final s = PuzzleService(db).stats();
    return 'puzzles from your games: ${s['total']} total, ${s['new']} new, ${s['due']} due now, '
        '${s['learned']} learned, ${s['solved_today']} solved today';
  }

  String journal(int n) {
    final data = JournalService(db, book: jobs.book()).entries('all');
    return [
      'counts: ${jsonEncode(data['counts'])}',
      for (final e in (data['entries'] as List).cast<Map>().take(n.clamp(1, 20)))
        '- ${e['game_id']} ply ${e['ply']}: ${e['move_number']}${e['color'] == 'white' ? '.' : '...'}${e['san']} '
            '(${e['kind']}, ${e['class']}) vs ${(e['game'] as Map)['user_color'] == 'white' ? (e['game'] as Map)['black'] : (e['game'] as Map)['white']}'
            '${(e['note'] as String? ?? '').isNotEmpty ? '  note: ${e['note']}' : ''}',
    ].join('\n');
  }

  String recentJobs([int n = 8]) {
    final rows = db.recentJobs(n.clamp(1, 20));
    return rows.isEmpty ? 'no jobs' : rows.map((j) => '#${j['id']} ${j['kind']} ${j['status']} ${j['message'] ?? ''}').join('\n');
  }

  // ---------------- actions ----------------

  String sync() => 'sync started (job #${jobs.enqueue('sync')}); new games appear in a minute';

  String review(String id) {
    if (db.getGame(id) == null) return 'no game with id $id';
    return 'review started (job #${jobs.enqueue('analyze', id)}); it takes a few minutes';
  }

  String course(String topic, String color) {
    if (color != 'white' && color != 'black') return 'color must be white or black';
    final start = startCourse;
    if (start == null) return 'building courses needs an AI coach';
    return 'course build started (job #${start(topic, color)}); it shows up under Openings when done';
  }
}

/// Patterns across the last 200 reviewed games (agent_coach._stats in the Python hub).
Map<String, dynamic> coachStats(GambitDb db) {
  final rows = db.select('SELECT g.id, g.user_color, g.result, g.time_class, g.opening, a.data '
      'FROM games g JOIN analyses a ON a.game_id = g.id WHERE g.user_color IS NOT NULL ORDER BY g.end_time DESC LIMIT 200');
  final byOpen = <String, ({int games, double points, List<num> acc})>{};
  final phaseErrors = <String, int>{}, classes = <String, int>{};
  final worst = <(num, int, Map<String, dynamic>)>[];
  final accs = <num>[];
  for (final r in rows) {
    final d = jsonDecode(r['data'] as String) as Map<String, dynamic>;
    final color = r['user_color'] as String;
    final acc = ((d['accuracy'] as Map)[color] as num?) ?? 0;
    accs.add(acc);
    final fam = openingFamily(r['opening'] as String?);
    final res = r['result'] as String?;
    final sc = res == '1/2-1/2' ? 0.5 : ((res == '1-0') == (color == 'white') && (res == '1-0' || res == '0-1') ? 1.0 : 0.0);
    final o = byOpen[fam] ?? (games: 0, points: 0.0, acc: <num>[]);
    byOpen[fam] = (games: o.games + 1, points: o.points + sc, acc: [...o.acc, acc]);
    for (final m in (d['moves'] as List).cast<Map>()) {
      if (m['color'] != color) continue;
      final cls = m['class'] as String;
      classes[cls] = (classes[cls] ?? 0) + 1;
      if (cls == 'mistake' || cls == 'blunder' || cls == 'miss') {
        final ply = m['ply'] as int;
        final ph = ply <= 20 ? 'opening' : gamePhase(Chess.fromSetup(Setup.parseFen(m['fen_before'] as String)));
        phaseErrors[ph] = (phaseErrors[ph] ?? 0) + 1;
        worst.add(((m['ep_loss'] as num?) ?? 0, worst.length, {
          'game': r['id'], 'fen': m['fen_before'], 'played': m['san'], 'best': m['best_san'], 'class': cls, 'ply': ply,
        }));
      }
    }
  }
  worst.sort((a, b) => b.$1.compareTo(a.$1) != 0 ? b.$1.compareTo(a.$1) : a.$2.compareTo(b.$2));
  double r1(num x) => (x * 10).round() / 10;
  final table = [
    for (final e in byOpen.entries)
      if (e.value.games >= 3)
        {
          'opening': e.key,
          'games': e.value.games,
          'score': (100 * e.value.points / e.value.games).round(),
          'accuracy': r1(e.value.acc.fold<num>(0, (a, b) => a + b) / e.value.acc.length),
        },
  ];
  final order = [for (var i = 0; i < table.length; i++) i]
    ..sort((a, b) => (table[b]['games'] as int).compareTo(table[a]['games'] as int) != 0
        ? (table[b]['games'] as int).compareTo(table[a]['games'] as int)
        : a.compareTo(b));
  return {
    'reviewed_games': rows.length,
    'avg_accuracy': accs.isEmpty ? null : r1(accs.fold<num>(0, (a, b) => a + b) / accs.length),
    'move_classes': classes,
    'errors_by_phase': phaseErrors,
    'openings': [for (final i in order.take(12)) table[i]],
    'worst_moves': [for (final w in worst.take(6)) w.$3],
  };
}

/// SAN moves as numbered text: `1.e4 e5 2.Nf3`.
String numberedMoves(List<String> sans) =>
    [for (var i = 0; i < sans.length; i++) i.isEven ? '${i ~/ 2 + 1}.${sans[i]}' : sans[i]].join(' ');
