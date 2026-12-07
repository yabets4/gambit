// The AI coach: explains moves, builds opening courses, fills repertoire gaps, writes insights
// and runs the Gambit chat. Ported from hub/hub/agent_coach.py and hub/hub/gambit.py.
//
// It thinks with whatever the user picked in Settings:
//   openai / anthropic / gemini   an API key (kept by the app, never in the database), with the
//                                 Stockfish and data tools as real function calls
//   agy / opencode                a coding agent on this PC, over ACP, in a sandbox whose only
//                                 commands are the same tools (desktop only)
//   none                          no AI: reviews, puzzles and drills still work
//
// Every chess claim is double-checked: course PGN must parse and every one of the user's moves
// must hold up against Stockfish; explanations go through the fact validator; boards and game
// links in chat replies are checked before they are saved.
import 'dart:async';
import 'dart:convert';
import 'dart:io' as io;
import 'dart:math' as math;

import 'package:dartchess/dartchess.dart';
import 'package:http/http.dart' as http;

import '../engine/engine_service.dart';
import '../jobs.dart';
import '../openings_service.dart';
import '../server/api.dart' show CoachBackend;
import '../server/api_error.dart';
import '../store.dart';
import 'acp.dart';
import 'explain.dart' show factPacket;
import 'llm.dart';
import 'tools.dart';

const checkCp = 90; // a repertoire move may lose at most this much vs Stockfish's best
const gambitCp = 130; // ...or this much when the move gives up material (a real gambit)
const fixRounds = 2;

const pgnRules = '''PGN format rules (strict):
- One PGN game per line. Header: [Event "<chapter title>"]. Chapters group related lines; reuse the same title.
- Before the first move of each chapter's first game, one comment {...} with the chapter's plan in 1-2 sentences.
- Mark each line's name at the move where it branches: {[[Name of line]] short idea}.
- Short comments {...} on key moves: the idea in plain words. No evaluations like "+0.3" in comments.
- Standard algebraic notation, full move numbers, result "*". No variations in parentheses: write each line as its own game.
- Put the finished PGN in one ```pgn fenced block at the very end of your answer.''';

const _toolRules = '''Rules:
- Never trust your own chess calculation. Check every concrete claim (a tactic, a threat, "this wins
  material", "this is better") with the Stockfish tools before you write it.
- Evaluations from the tools are from White's side in pawns.''';

const _gambitPersona = '''You are Gambit, the personal chess coach inside the user's training app. The user is an
aggressive club player who loves gambits and attacking chess. You talk with them in a chat.

- Look things up instead of guessing: their games, ratings and stats are one tool call away.
- Use an ACTION tool (sync, review, course) only when the user asks for it (or clearly agrees), and say you started it.

How to answer:
- Talk like a sharp, friendly coach: short paragraphs, "you", concrete, no filler. Markdown is fine
  (bold, bullet lists). No headings unless the answer is long.
- To show a position, put it on its own line as  [board: <fen> | <uci arrows>]  e.g.
  [board: rnbqkbnr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNBQKBNR w KQkq - 0 2 | g1f3]
  Arrows are optional (best move first). Use boards whenever a position matters.
- To point at one of their games, put  [game: <id>]  on its own line; the app shows a card that opens it.''';

/// Text the coach produced, and which coach produced it.
typedef CoachReply = ({String text, String backend});

class GambitCoach implements CoachBackend {
  GambitCoach(this.db,
      {required this.engine, required this.jobs, required this.tools, this.apiKey, this.workDir, this.port = 8765, http.Client? client})
      : _client = client ?? http.Client() {
    tools.startCourse = (topic, color) => buildCourse(topic, color, null);
    db.run("UPDATE gambit_messages SET status = 'error', text = CASE WHEN text = '' THEN "
        "'Gambit restarted before I finished. Ask me again.' ELSE text END WHERE status = 'thinking'");
  }

  final GambitDb db;
  final EngineService engine;
  final JobQueue jobs;
  final CoachTools tools;

  /// The API key for a provider (`openai`, `anthropic`, `gemini`), from the app's key store.
  final String? Function(String provider)? apiKey;

  /// Where the coding agents' sandboxes live. Null on a phone: no coding agents there.
  final io.Directory? workDir;
  final int port;
  final http.Client _client;

  /// The secret the sandbox tool scripts send with each call (see `/api/tools/run`).
  @override
  final String toolToken = List.generate(24, (_) => math.Random.secure().nextInt(16).toRadixString(16)).join();

  Future<void> _agentTail = Future.value();

  Map<String, Object?> get _s => db.settings();
  String get backend => '${_s['coach_backend'] ?? 'none'}';

  bool _providerReady(String id) {
    final key = apiKey?.call(id) ?? '';
    if (key.isNotEmpty) return true;
    // a local OpenAI-compatible server (Ollama, LM Studio) needs no key
    return id == 'openai' && '${_s['coach_base_url'] ?? ''}'.trim().isNotEmpty;
  }

  bool _agentInstalled(String id) => workDir != null && which(id) != null;

  /// Whether the selected coach can answer right now.
  bool get ready => coachProviders.containsKey(backend)
      ? _providerReady(backend)
      : acpBackends.contains(backend) && _agentInstalled(backend);

  String get _model {
    final m = '${_s['coach_model'] ?? ''}'.trim();
    if (backend == 'opencode') return '${_s['opencode_model'] ?? ''}'.trim().isEmpty ? defaultOpencodeModel : '${_s['opencode_model']}';
    return m.isNotEmpty ? m : (coachProviders[backend]?.model ?? '');
  }

  // ---------------- status ----------------

  @override
  Map<String, dynamic> status() => {
        'selected': backend,
        'ready': ready,
        'agents_here': workDir != null,
        'opencode': {'installed': _agentInstalled('opencode'), 'model': '${_s['opencode_model'] ?? ''}'.isEmpty ? defaultOpencodeModel : _s['opencode_model']},
        'agy': {'installed': _agentInstalled('agy')},
        'providers': {
          for (final e in coachProviders.entries)
            e.key: {'label': e.value.label, 'configured': _providerReady(e.key), 'default_model': e.value.model},
        },
      };

  @override
  Map<String, dynamic> llmStatus() => {'running': ready, 'model': _model, 'model_installed': ready, 'models': const []};

  // ---------------- one question to the coach ----------------

  LlmProvider _provider() {
    final key = apiKey?.call(backend) ?? '';
    if (!_providerReady(backend)) throw AgentError('add your ${coachProviders[backend]!.label} key in Settings');
    return LlmProvider.create(backend,
        apiKey: key, model: '${_s['coach_model'] ?? ''}', baseUrl: backend == 'openai' ? '${_s['coach_base_url'] ?? ''}' : '', client: _client)!;
  }

  io.Directory _sandbox(String name, {bool data = true, String extra = ''}) {
    final d = io.Directory('${workDir!.path}${io.Platform.pathSeparator}$name');
    writeSandbox(d, port: port, token: toolToken, data: data, extra: extra, opencodeModel: '${_s['opencode_model'] ?? ''}');
    return d;
  }

  /// Ask the selected coach. With an API provider the tools are function calls; with a coding
  /// agent they are the sandbox commands. Throws [AgentError] or [LlmError] when it cannot answer.
  Future<CoachReply> ask(String prompt,
      {String system = '', bool data = false, bool actions = false, bool web = false, Duration timeout = const Duration(minutes: 4),
      void Function(String tool, String label, String command, bool allowed)? onStep, void Function(String text)? onText, String sandbox = 'agent_work'}) async {
    final b = backend;
    if (coachProviders.containsKey(b)) {
      final text = await runToolLoop(_provider(),
              system: '$system\n\n$_toolRules'.trim(),
              prompt: prompt,
              tools: coachToolSpecs(data: data, actions: actions),
              run: tools.run,
              onStep: (st) {
                final sf = const {'eval', 'lines', 'play', 'check', 'legal', 'explorer'}.contains(st.name);
                onStep?.call('${sf ? 'sf' : 'gb'}.${st.name}', toolStepWords[st.name] ?? 'Used ${st.name}',
                    '${st.name} ${st.args.isEmpty ? '' : jsonEncode(st.args)}'.trim(), true);
              },
              onText: onText,
              rounds: web ? 30 : 14,
              maxTokens: web ? 8000 : 2500)
          .timeout(timeout, onTimeout: () => throw AgentError('the coach timed out'));
      return (text: text, backend: b);
    }
    if (acpBackends.contains(b)) {
      if (workDir == null) throw AgentError('the coding agents run only on your PC: pair this phone with it');
      final dir = _sandbox(web ? 'agent_research' : sandbox, data: data, extra: system.isEmpty ? '' : '$system\n');
      final text = await runAcp(b, prompt, work: dir, timeout: timeout, web: web, onText: onText, onStep: (st) {
        final m = RegExp(r'^\s*(?:\.[\\/])?(sf|gb)(?:\.cmd)?\s+(\w+)').firstMatch(st.command);
        onStep?.call(m == null ? 'other' : '${m[1]}.${m[2]}',
            m == null ? 'Tried a command Gambit does not allow' : (toolStepWords[m[2]] ?? 'Ran ${m[2]}'), st.command, st.allowed);
      });
      return (text: text, backend: b);
    }
    throw AgentError('no AI coach is set up: choose one in Settings');
  }

  String _playerLevel() {
    final r = db.one("SELECT AVG(CASE user_color WHEN 'white' THEN white_elo ELSE black_elo END) AS elo FROM "
        '(SELECT * FROM games WHERE user_color IS NOT NULL ORDER BY end_time DESC LIMIT 100)');
    final elo = r?['elo'] as num?;
    return elo != null ? 'about ${elo.toInt()} rated' : 'club level';
  }

  // ---------------- 1. explain a reviewed move ----------------

  @override
  Future<({String text, String backend})?> explain(String gameId, int ply, Map<String, dynamic> move,
      {String? userColor, bool refresh = false}) async {
    if (backend == 'none') return null;
    final key = 'explain:$gameId:$ply';
    if (!refresh) {
      final hit = db.cacheGet(key);
      if (hit != null) return (text: hit['text'] as String, backend: hit['backend'] as String);
    }
    final packet = factPacket(move, userColor: userColor);
    final facts = (packet['facts'] as List).map((f) => '- $f').join('\n');
    final who = packet['is_user'] == true ? 'the user' : "the user's opponent";
    final prompt = '''You are coaching an aggressive club player (${_playerLevel()}) who plays ${userColor ?? 'both sides'}.
Explain one move from their game review. The move was played by $who.

Position before the move (FEN): ${move['fen_before']}
Move played: ${move['san']}  (Stockfish class: ${move['class']})
Stockfish's best move: ${move['best_san'] ?? move['san']}
Facts already computed by Stockfish:
$facts

Use the Stockfish tools to check the position yourself (try `check` on the played move and `play` to test
the ideas you want to mention). Then write the explanation:
- 3 to 5 sentences, speaking to the player as "you", from their side of the board.
- What the move does, what it misses or allows (the concrete reason, verified), and the better idea.
- Finish with one short takeaway they can reuse in other games.
- Mention only moves and tactics you verified with the tools. Plain text, no headings, no evals in numbers.''';
    try {
      final res = await ask(prompt);
      db.cachePut(key, {'text': res.text.trim(), 'backend': res.backend});
      return (text: res.text.trim(), backend: res.backend);
    } on AgentError catch (e) {
      throw ApiError(502, e.message);
    } on LlmError catch (e) {
      throw ApiError(502, e.message);
    }
  }

  // ---------------- background jobs (one at a time, apart from the engine queue) ----------------

  int _enqueue(String kind, String? ref, Future<void> Function(int id, void Function(String, [double?]) say) body) {
    final id = db.createJob(kind, ref);
    _agentTail = _agentTail.then((_) async {
      db.updateJob(id, status: 'running', message: 'the coach is thinking');
      try {
        await body(id, (m, [p]) => db.updateJob(id, message: m, progress: p));
      } catch (e) {
        final msg = '$e';
        db.updateJob(id, status: 'error', message: msg.length > 500 ? msg.substring(0, 500) : msg);
      }
    });
    return id;
  }

  /// Completes when the coach's queued jobs are done (tests).
  Future<void> idle() => _agentTail;

  static String? extract(String text, String lang) {
    final blocks = RegExp('```$lang\\s*\\n(.*?)```', dotAll: true, caseSensitive: false).allMatches(text).toList();
    if (blocks.isNotEmpty) return blocks.last[1]!.trim();
    if (lang == 'pgn' && text.contains('[Event')) return text.substring(text.indexOf('[Event')).trim();
    if (lang == 'json') return RegExp(r'\{.*\}', dotAll: true).firstMatch(text)?[0];
    return null;
  }

  // ---------------- Stockfish double-check of course lines ----------------

  Future<int> Function(Position) _checker() {
    final cache = <String, int>{};
    return (pos) async {
      final key = pos.fen.split(' ').take(4).join(' ');
      final hit = cache[key];
      if (hit != null) return hit;
      final ev = await engine.evaluate(pos, nodes: 250000, multipv: 1);
      return cache[key] = pos.turn == Side.white ? ev.bestCp : -ev.bestCp;
    };
  }

  static int _material(Position pos, Side side) {
    const vals = {Role.pawn: 1, Role.knight: 3, Role.bishop: 3, Role.rook: 5, Role.queen: 9};
    return vals.entries.fold(0, (a, e) => a + e.value * pos.board.piecesOf(side, e.key).size);
  }

  static String _num(int i) => i.isEven ? '${i ~/ 2 + 1}.' : '${i ~/ 2 + 1}...';

  /// (good games as PGN text, problems in plain words).
  static Future<(List<String>, List<String>)> checkPgn(String pgn, String color, Future<int> Function(Position) cpWhite,
      {List<String>? mustStart}) async {
    final good = <String>[], problems = <String>[];
    final seen = <String, String>{};
    final sign = color == 'white' ? 1 : -1;
    final user = color == 'white' ? Side.white : Side.black;
    final games = PgnGame.parseMultiGamePgn(pgn, initHeaders: () => {});
    var n = 0;
    for (final game in games) {
      final sans = [for (final node in game.moves.mainline()) node.san];
      if (sans.isEmpty && game.headers.isEmpty) continue;
      n++;
      final title = game.headers['Event'] ?? '?';
      if (sans.length < 4) {
        problems.add('Game $n ($title): too short');
        continue;
      }
      Position pos;
      try {
        pos = PgnGame.startingPosition(game.headers);
      } catch (e) {
        problems.add('Game $n ($title): bad starting position');
        continue;
      }
      final played = <String>[];
      String? bad;
      for (final san in sans) {
        final mv = pos.parseSan(san);
        if (mv == null) {
          bad = 'illegal or unreadable move: $san after ${numberedMoves(played).isEmpty ? 'the start' : numberedMoves(played)}';
          break;
        }
        final std = pos.makeSan(mv).$2;
        if (mustStart != null && played.length < mustStart.length && std != mustStart[played.length]) {
          bad = 'must start with ${mustStart.join(' ')}';
          break;
        }
        if (pos.turn == user) {
          final key = pos.fen.split(' ').take(4).join(' ');
          if (seen.containsKey(key) && seen[key] != std) {
            bad = 'two different moves for you in the same position (${seen[key]} and $std after ${numberedMoves(played)})';
            break;
          }
          seen[key] = std;
          final before = await cpWhite(pos);
          final mat = _material(pos, user);
          final next = pos.play(mv);
          final after = await cpWhite(next);
          final drop = (before - after) * sign;
          final limit = _material(next, user) < mat || next.isCheck ? gambitCp : checkCp;
          if (drop > limit) {
            String f(int cp) => '${cp * sign >= 0 ? '+' : ''}${(cp * sign / 100).toStringAsFixed(1)}';
            bad = '${_num(played.length)}$std after ${numberedMoves(played).isEmpty ? 'the start' : numberedMoves(played)} loses '
                '${(drop / 100).toStringAsFixed(1)} pawns versus Stockfish\'s best (eval ${f(before)} -> ${f(after)} for you)';
            break;
          }
          pos = next;
        } else {
          pos = pos.play(mv);
        }
        played.add(std);
      }
      if (bad != null) {
        problems.add('Game $n ($title): $bad');
      } else {
        good.add(game.makePgn());
      }
    }
    if (n == 0) problems.add('no PGN games found');
    return (good, problems);
  }

  // ---------------- 2. build a course from "what I want to learn" ----------------

  @override
  int buildCourse(String topic, String color, String? name) => _enqueue('course', null, (id, say) async {
        say('researching the opening', 0.05);
        final prompt = '''Build an opening course I can memorise with spaced repetition.

What I want to learn: $topic
I play: $color. My level: ${_playerLevel()}. I like aggressive, attacking chess and gambits.

How to work (you have about 20 minutes and roughly 40 tool calls in total, so be efficient):
1. Research the opening: its main ideas, typical plans, traps and main lines${backend == 'agy' || backend == 'opencode' ? ' (2-4 web searches)' : ''}.
2. Use the `explorer` tool at the key branching points to see which replies the opponent chooses most often.
   Do not call it on every move.
3. Spot-check my non-obvious moves with `check` or `lines`. Gambit re-checks EVERY move with Stockfish
   afterwards and sends back any line that loses more than about 0.9 pawns (1.3 for a deliberate gambit
   sacrifice), so do not verify book moves one by one.
4. Choose ONE move for me in each position (a repertoire), and cover the opponent's main replies
   (about 5%+ of games) for the first 8 moves.
5. Stop researching in time and write the PGN. An answer with fewer lines beats no answer.

Size: 8 to 16 lines in 2 to 5 chapters, each line 12 to 24 plies (half-moves), from move 1.
Include the 1-2 most common traps (for me or against me) as their own short lines.

$pgnRules''';
        var res = await ask(prompt, web: true, timeout: const Duration(minutes: 25));
        var pgn = extract(res.text, 'pgn');
        if (pgn == null) throw StateError('the coach did not return a PGN');
        final cp = _checker();
        var good = <String>[], problems = <String>[];
        for (var round = 0; round <= fixRounds; round++) {
          say('checking every move with Stockfish (round ${round + 1})', 0.5 + 0.15 * round);
          (good, problems) = await checkPgn(pgn!, color, cp);
          if (problems.isEmpty || round == fixRounds) break;
          say('asking the coach to fix ${problems.length} problem(s)', 0.55 + 0.15 * round);
          final fix = '''You built this opening course PGN (I play $color, topic: $topic). Stockfish rejected some lines:

${problems.take(25).map((p) => '- $p').join('\n')}

Fix each problem: replace the bad move with a sound one (check it with `check` or `lines`), and
adjust the rest of that line so it stays legal and sensible. Keep every good line unchanged.
Return the complete corrected course.

$pgnRules

Current PGN:
```pgn
$pgn
```''';
          try {
            res = await ask(fix, timeout: const Duration(minutes: 10));
          } catch (e) {
            if (good.isEmpty) rethrow; // keep the lines that already passed instead of losing the whole course
            say('fix step failed ($e); keeping ${good.length} checked line(s)', 0.9);
            break;
          }
          pgn = extract(res.text, 'pgn') ?? pgn;
        }
        if (good.isEmpty) throw StateError('no line passed the Stockfish check: ${problems.take(3).join('; ')}');
        final t = (name ?? topic.trim());
        final title = t.length > 60 ? t.substring(0, 60) : t;
        final o = OpeningsService(db);
        final repId = o.createRepertoire(title.length > 3 ? title : '${color[0].toUpperCase()}${color.substring(1)}: $topic', color,
            description: 'Built by the coach (${res.backend}) from: $topic');
        o.importPgn(repId, good.join('\n\n'), defaultChapter: title);
        db.updateJob(id,
            status: 'done',
            progress: 1,
            message: 'rep:$repId — ${good.length} lines${problems.isNotEmpty ? ', ${problems.length} dropped after Stockfish check' : ''}');
      });

  // ---------------- 3. fill a gap found in your games ----------------

  @override
  int fillGap(int repId, List<String> sans) {
    final o = OpeningsService(db);
    final rep = o.getRepertoire(repId);
    if (rep == null) throw ApiError(404, 'repertoire not found');
    Position pos = Chess.initial;
    for (final s in sans) {
      final m = pos.parseSan(s);
      if (m == null) throw ApiError(400, 'illegal move $s');
      pos = pos.play(m);
    }
    final color = rep['color'] as String;
    return _enqueue('fill_gap', null, (id, say) async {
      say('looking for the best answer', 0.1);
      final prompt = '''My opening repertoire (${rep['name']}, I play $color) has no answer here.
Moves so far: ${numberedMoves(sans)}
Position (FEN): ${pos.fen}

Find my best practical reply for an aggressive club player (${_playerLevel()}): check `lines`
and `explorer`, then build 1 to 3 short lines (6 to 12 more plies each) covering the
opponent's most common answers. Every one of my moves must be verified with the tools.
Each line must start from move 1 with exactly these moves: ${numberedMoves(sans)}

$pgnRules''';
      final res = await ask(prompt, timeout: const Duration(minutes: 8));
      final pgn = extract(res.text, 'pgn');
      if (pgn == null) throw StateError('the coach did not return a PGN');
      final (good, problems) = await checkPgn(pgn, color, _checker(), mustStart: sans);
      if (good.isEmpty) throw StateError('no line passed the Stockfish check: ${problems.take(3).join('; ')}');
      o.importPgn(repId, good.join('\n\n'), defaultChapter: 'Coach additions');
      db.updateJob(id,
          status: 'done',
          progress: 1,
          message: 'rep:$repId — added ${good.length} line(s)${problems.isNotEmpty ? ', ${problems.length} rejected' : ''}');
    });
  }

  // ---------------- 4. insights across your reviewed games ----------------

  Map<String, dynamic> _parseJson(String text) {
    try {
      final j = jsonDecode(extract(text, 'json') ?? '');
      if (j is Map<String, dynamic>) return j;
    } catch (_) {}
    throw StateError('the coach did not return valid JSON');
  }

  @override
  int refreshInsights() {
    final stats = coachStats(db);
    if ((stats['reviewed_games'] as int) < 3) throw ApiError(400, 'review at least 3 games first');
    return _enqueue('insights', null, (id, say) async {
      say('studying ${stats['reviewed_games']} reviewed games', 0.1);
      final prompt = '''You are the personal coach of an aggressive club player (${_playerLevel()}).
Here are statistics from their ${stats['reviewed_games']} most recent Stockfish-reviewed games (JSON):

${const JsonEncoder.withIndent(' ').convert(stats)}

Look at the worst moves with `check` / `play` to understand what went wrong (pattern, not
just this game). Then answer with ONLY a JSON object in a ```json fenced block:
{
  "summary": "2-3 sentences: the big picture",
  "strengths": ["...", "..."],
  "weaknesses": ["... (with the evidence from the numbers)", "..."],
  "plan": [{"title": "short", "detail": "what to train this week and how"}],
  "positions": [{"fen": "<one of the worst_moves FENs>", "lesson": "what to learn from it, verified"}]
}
3-4 strengths/weaknesses, 3-5 plan items, 2-4 positions. Speak to the player as "you".''';
      final res = await ask(prompt, timeout: const Duration(minutes: 10));
      final data = _parseJson(res.text)
        ..['stats'] = stats
        ..['backend'] = res.backend
        ..['created_at'] = nowSeconds();
      db.cachePut('insights', data);
      db.updateJob(id, status: 'done', progress: 1, message: 'insights ready');
    });
  }

  // ---------------- 5. AI insight on one game (Stockfish review first) ----------------

  static final _sanRe = RegExp(r'(?<![\w-])(?:O-O(?:-O)?|[KQRBN][a-h]?[1-8]?x?[a-h][1-8]|[a-h]x[a-h][1-8]|[a-h][1-8](?:=[QRBN])?)(?![\w-])');

  /// Drop sentences that name a move or square: the player cannot see those on a board.
  static String stripMoves(String text) =>
      text.trim().split(RegExp(r'(?<=[.!?])\s+')).where((p) => !_sanRe.hasMatch(p)).join(' ').trim();

  /// Attach the real position to each turning point and keep move names out of the other text.
  static void groundInsight(Map<String, dynamic> data, List<Map<String, dynamic>> moves) {
    final byPly = {for (final m in moves) m['ply']: m};
    data['turning_points'] = [
      for (final t in (data['turning_points'] as List? ?? const []).whereType<Map>())
        if (byPly[t['ply'] is num ? (t['ply'] as num).toInt() : int.tryParse('${t['ply']}')] case final m?)
          {
            'ply': m['ply'], 'color': m['color'], 'san': m['san'], 'uci': m['uci'], 'class': m['class'],
            'best_san': m['best_san'], 'best_uci': m['best_uci'], 'fen': m['fen_before'], 'lesson': '${t['lesson'] ?? ''}',
          },
    ];
    for (final k in ['summary', 'takeaway']) {
      if (data[k] != null && '${data[k]}'.isNotEmpty) data[k] = stripMoves('${data[k]}');
    }
    for (final k in ['strengths', 'improve']) {
      data[k] = [for (final x in (data[k] as List? ?? const [])) if (stripMoves('$x') case final s when s.isNotEmpty) s];
    }
  }

  Future<Map<String, dynamic>> _waitForReview(String gameId, void Function(String, [double?]) say) async {
    final a = db.getAnalysis(gameId);
    if (a != null) return a;
    say('Stockfish is reviewing the game first', 0.05);
    final reviewId = jobs.enqueue('analyze', gameId);
    while (true) {
      await Future<void>.delayed(const Duration(seconds: 1));
      final row = db.getJob(reviewId);
      if (row == null || row['status'] == 'error') throw StateError('Stockfish review failed: ${row?['message'] ?? 'job lost'}');
      if (row['status'] == 'done') {
        return db.getAnalysis(gameId) ?? (throw StateError('Stockfish review finished but saved nothing'));
      }
    }
  }

  @override
  int gameInsight(String gameId) {
    final game = db.getGame(gameId);
    if (game == null) throw ApiError(404, 'game not found');
    return _enqueue('game_insight', gameId, (id, say) async {
      final analysis = await _waitForReview(gameId, say);
      say('the coach is studying the review', 0.4);
      final user = game['user_color'] as String?;
      final moves = (analysis['moves'] as List).cast<Map<String, dynamic>>();
      final parts = <String>[];
      for (final m in moves) {
        final ep = m['ep_played'] as num?;
        final whiteEp = ep == null ? null : (m['color'] == 'white' ? ep : 1 - ep);
        var note = '${m['class'] ?? '?'}';
        if (whiteEp != null) note += ', White ${(whiteEp * 100).round()}%';
        if (const ['inaccuracy', 'mistake', 'blunder', 'miss'].contains('${m['class']}'.toLowerCase()) && m['best_san'] != null) {
          note += ', best was ${m['best_san']}';
        }
        final ply = m['ply'] as int;
        parts.add('${(ply + 1) ~/ 2}${m['color'] == 'white' ? '.' : '...'} ${m['san']} {$note}');
      }
      final keyMoves = [
        for (final m in moves)
          if (const ['brilliant', 'great', 'miss', 'inaccuracy', 'mistake', 'blunder'].contains('${m['class']}'.toLowerCase()))
            {for (final k in ['ply', 'color', 'san', 'class', 'best_san', 'fen_before', 'ep_loss']) k: m[k]},
      ].take(30).toList();
      final head = {
        for (final k in ['white', 'black', 'white_elo', 'black_elo', 'result', 'user_color', 'opening', 'time_class']) k: game[k],
        'accuracy': analysis['accuracy'],
      };
      const enc = JsonEncoder.withIndent(' ');
      final prompt = '''You are the personal coach of an aggressive club player (${_playerLevel()}) who played ${user ?? 'one side'}.
Here is one of their games with a full Stockfish review.

Game info (JSON):
${enc.convert(head)}

Every move, with its Stockfish class and White's winning chance right after it
(a big swing in that % is a turning point):
${parts.join(' ')}

Key moments with the position before the move (JSON; ep_loss = expected points lost, 0..1):
${enc.convert(keyMoves)}

Check the 2-4 most important moments with `check` / `play` before you write.

How to write (strict):
- Talk about the GAME, not move lists: the plans, the pawn structure, king safety, who had the
  initiative, when and why the game turned, and the habits it shows.
- Do NOT name moves or squares in "summary", "strengths", "improve" or "takeaway". Describe ideas in
  words ("you castled long into a pawn storm", "you traded your good bishop").
- Moves appear ONLY in "turning_points", and only moves from the list above. Each turning point is
  shown to the player on a board with your move and the best move drawn as arrows, so the lesson
  can refer to them.

Answer with ONLY a JSON object in a ```json fenced block:
{
  "summary": "2-3 sentences: the story of the game and why it was won or lost",
  "turning_points": [{"ply": <int from the list>, "lesson": "what went wrong at this moment and the better idea, verified"}],
  "strengths": ["..."],
  "improve": ["..."],
  "takeaway": "one sentence to remember next game"
}
2-4 turning points, 1-3 strengths, 1-3 things to improve. Speak to the player as "you".''';
      final res = await ask(prompt, timeout: const Duration(minutes: 10));
      final data = _parseJson(res.text);
      groundInsight(data, moves);
      data['backend'] = res.backend;
      data['created_at'] = nowSeconds();
      db.cachePut('game_insight:$gameId', data);
      db.updateJob(id, status: 'done', progress: 1, message: 'game insight ready');
    });
  }

  // ---------------- Gambit chat ----------------

  static final _board = RegExp(r'\[board:\s*([^\]|]+?)\s*(?:\|\s*([^\]]*))?\]');
  static final _game = RegExp(r'\[game:\s*([^\]]+?)\s*\]');

  /// Keep only boards with a legal FEN (and well-formed arrows) and links to games that exist.
  String ground(String text) {
    var out = text.replaceAllMapped(_board, (m) {
      final Position pos;
      try {
        pos = Chess.fromSetup(Setup.parseFen(m[1]!.trim()));
      } catch (_) {
        return '';
      }
      final arrows = [for (final a in (m[2] ?? '').split(RegExp(r'\s+'))) if (RegExp(r'^[a-h][1-8][a-h][1-8][qrbn]?$').hasMatch(a.trim())) a.trim()];
      return '[board: ${pos.fen}${arrows.isEmpty ? '' : ' | ${arrows.take(4).join(' ')}'}]';
    });
    out = out.replaceAllMapped(_game, (m) => db.getGame(m[1]!.trim()) != null ? '[game: ${m[1]!.trim()}]' : '');
    return out.trim();
  }

  Map<String, dynamic> _msg(DbRow r) => {
        ...r,
        'steps': jsonDecode(r['steps'] as String? ?? '[]'),
        'context': r['context'] == null ? null : jsonDecode(r['context'] as String),
      };

  int _add(String conv, String role, String text, {String status = 'done', Map<String, dynamic>? context}) {
    db.run('INSERT INTO gambit_messages (conv, role, text, status, context, created_at, updated_at) VALUES (?,?,?,?,?,?,?)',
        [conv, role, text, status, context == null ? null : jsonEncode(context), nowSeconds(), nowSeconds()]);
    return db.db.lastInsertRowId;
  }

  void _update(int id, {String? text, String? status, String? backend, List<Map<String, dynamic>>? steps}) {
    final sets = <String>['updated_at = ?'];
    final args = <Object?>[nowSeconds()];
    void put(String k, Object? v) {
      sets.add('$k = ?');
      args.add(v);
    }

    if (text != null) put('text', text);
    if (status != null) put('status', status);
    if (backend != null) put('backend', backend);
    if (steps != null) put('steps', jsonEncode(steps));
    db.run('UPDATE gambit_messages SET ${sets.join(', ')} WHERE id = ?', [...args, id]);
  }

  @override
  List<Map<String, dynamic>> messages(String conv) =>
      [for (final r in db.select('SELECT * FROM gambit_messages WHERE conv = ? ORDER BY id', [conv])) _msg(r)];

  @override
  List<Map<String, dynamic>> conversations([int limit = 30]) => [
        for (final r in db.select(
            'SELECT conv, MIN(id) AS first_id, MAX(updated_at) AS updated_at, COUNT(*) AS n, '
            "(SELECT text FROM gambit_messages m2 WHERE m2.conv = m.conv AND role = 'user' ORDER BY id LIMIT 1) AS title "
            'FROM gambit_messages m GROUP BY conv ORDER BY updated_at DESC LIMIT ?',
            [limit]))
          {
            'conv': r['conv'],
            'title': (() {
              final t = (r['title'] as String?) ?? 'New chat';
              return t.length > 80 ? t.substring(0, 80) : t;
            })(),
            'updated_at': r['updated_at'],
            'messages': r['n'],
          },
      ];

  @override
  void deleteConversation(String conv) => db.run('DELETE FROM gambit_messages WHERE conv = ?', [conv]);

  String _chatPrompt(String conv, int replyId) {
    final all = messages(conv).where((m) => (m['id'] as int) < replyId && m['status'] != 'error').toList();
    final history = all.length > 12 ? all.sublist(all.length - 12) : all;
    final parts = [
      for (final m in history.take(math.max(0, history.length - 1)))
        '${m['role'] == 'user' ? 'User' : 'Gambit'}: ${(m['text'] as String).length > 1500 ? (m['text'] as String).substring(0, 1500) : m['text']}',
    ];
    final last = history.isEmpty ? <String, dynamic>{'text': '', 'context': null} : history.last;
    final ctx = (last['context'] as Map?) ?? const {};
    final ctxLines = [
      if (ctx['page'] != null) "The user is on the app's ${ctx['page']} page.",
      if (ctx['fen'] != null) 'Position on their screen (FEN): ${ctx['fen']}',
      if (ctx['game_id'] != null) 'Game open on their screen: ${ctx['game_id']}',
    ];
    final now = DateTime.now();
    final today = '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
    final acp = acpBackends.contains(backend);
    return '${acp ? 'Follow AGENTS.md (you are Gambit). ' : ''}Today is $today.\n\n'
        '${parts.isEmpty ? '' : 'Conversation so far:\n${parts.join('\n\n')}\n\n'}'
        '${ctxLines.isEmpty ? '' : '${ctxLines.join('\n')}\n\n'}'
        'User: ${last['text']}\n\nReply as Gambit.';
  }

  @override
  Map<String, dynamic> send(String text, String? conv, Map<String, dynamic>? context) {
    final c = conv ?? List.generate(12, (_) => math.Random().nextInt(16).toRadixString(16)).join();
    final userId = _add(c, 'user', text.trim(), context: context);
    final replyId = _add(c, 'gambit', '', status: 'thinking');
    _agentTail = _agentTail.then((_) => _reply(c, replyId));
    return {'conv': c, 'user_id': userId, 'reply_id': replyId};
  }

  Future<void> _reply(String conv, int replyId) async {
    final steps = <Map<String, dynamic>>[];
    var lastText = DateTime.fromMillisecondsSinceEpoch(0);
    try {
      final res = await ask(_chatPrompt(conv, replyId),
          system: _gambitPersona,
          data: true,
          actions: true,
          sandbox: 'gambit_work',
          timeout: const Duration(minutes: 7),
          onStep: (tool, label, command, allowed) {
            steps.add({'tool': tool, 'label': label, 'command': command.length > 200 ? command.substring(0, 200) : command, 'allowed': allowed, 'at': nowSeconds()});
            _update(replyId, steps: steps);
          },
          onText: (t) {
            if (DateTime.now().difference(lastText).inMilliseconds > 600) {
              lastText = DateTime.now(); // stream partial text without hammering the database
              _update(replyId, text: t);
            }
          });
      _update(replyId, text: ground(res.text), status: 'done', backend: res.backend, steps: steps);
    } catch (e) {
      _update(replyId,
          status: 'error',
          steps: steps,
          text: backend == 'none' ? 'No AI coach is set up yet. Choose one in Settings: an API key, or a coding agent on your PC.' : "I couldn't think this one through: $e");
    }
  }

  @override
  Future<Map<String, dynamic>> test() async {
    try {
      final res = await ask('Reply with one short friendly sentence that says you are ready to coach chess.',
          timeout: const Duration(seconds: 90));
      return {'ok': true, 'backend': res.backend, 'text': res.text.trim()};
    } catch (e) {
      return {'ok': false, 'backend': backend, 'error': '$e'};
    }
  }

  /// `/api/tools/run`: a sandbox script asks for a tool (only from this PC, with [toolToken]).
  @override
  Future<String> runTool(String tool, List<String> args) => tools.runCommand(tool, args);
}
