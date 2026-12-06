import 'move_class.dart';

double? _d(Object? v) => v == null ? null : (v as num).toDouble();

class GameSummary {
  GameSummary({
    required this.id,
    required this.site,
    required this.url,
    required this.white,
    required this.black,
    required this.whiteElo,
    required this.blackElo,
    required this.result,
    required this.userColor,
    required this.timeClass,
    required this.endTime,
    required this.opening,
    required this.siteAccWhite,
    required this.siteAccBlack,
    required this.accWhite,
    required this.accBlack,
    required this.analyzed,
  });

  factory GameSummary.fromJson(Map<String, dynamic> j) => GameSummary(
        id: j['id'] as String,
        site: j['site'] as String,
        url: j['url'] as String?,
        white: j['white'] as String? ?? '?',
        black: j['black'] as String? ?? '?',
        whiteElo: j['white_elo'] as int?,
        blackElo: j['black_elo'] as int?,
        result: j['result'] as String? ?? '*',
        userColor: j['user_color'] as String?,
        timeClass: j['time_class'] as String?,
        endTime: DateTime.fromMillisecondsSinceEpoch(((j['end_time'] as int?) ?? 0) * 1000),
        opening: j['opening'] as String?,
        siteAccWhite: _d(j['site_acc_white']),
        siteAccBlack: _d(j['site_acc_black']),
        accWhite: _d(j['acc_white']),
        accBlack: _d(j['acc_black']),
        analyzed: (j['analyzed'] ?? 0) == 1 || j['analyzed'] == true,
      );

  final String id, site, white, black, result;
  final String? url, userColor, timeClass, opening;
  final int? whiteElo, blackElo;
  final DateTime endTime;
  final double? siteAccWhite, siteAccBlack, accWhite, accBlack;
  final bool analyzed;

  String get siteLabel => site == 'chesscom' ? 'chess.com' : 'Lichess';

  /// 'win' | 'loss' | 'draw' from the user's point of view (null if user not in game).
  String? get outcome {
    if (userColor == null) return null;
    if (result == '1/2-1/2') return 'draw';
    final whiteWon = result == '1-0';
    return (whiteWon == (userColor == 'white')) ? 'win' : 'loss';
  }

  String get opponent => userColor == 'white' ? black : white;
  int? get opponentElo => userColor == 'white' ? blackElo : whiteElo;
  int? get userElo => userColor == 'white' ? whiteElo : blackElo;
  double? get userAccuracy => userColor == 'black' ? accBlack : accWhite;
  double? get userSiteAccuracy => userColor == 'black' ? siteAccBlack : siteAccWhite;
}

/// Record and accuracy over the filtered games, from the user's side.
class GameStats {
  GameStats({required this.wins, required this.losses, required this.draws, required this.reviewed, this.avgAccuracy, this.avgSiteAccuracy});

  factory GameStats.fromJson(Map<String, dynamic> j) => GameStats(
        wins: (j['wins'] as num?)?.toInt() ?? 0,
        losses: (j['losses'] as num?)?.toInt() ?? 0,
        draws: (j['draws'] as num?)?.toInt() ?? 0,
        reviewed: (j['reviewed'] as num?)?.toInt() ?? 0,
        avgAccuracy: _d(j['avg_acc']),
        avgSiteAccuracy: _d(j['avg_site_acc']),
      );

  final int wins, losses, draws, reviewed;
  final double? avgAccuracy, avgSiteAccuracy;

  int get played => wins + losses + draws;
  double get winRate => played == 0 ? 0 : wins / played;
}

class GameList {
  GameList({required this.total, required this.games, required this.stats});
  final int total;
  final List<GameSummary> games;
  final GameStats stats;
}

class ReviewedMove {
  ReviewedMove({
    required this.ply,
    required this.color,
    required this.san,
    required this.uci,
    required this.fenBefore,
    required this.cls,
    required this.epLoss,
    required this.epBest,
    required this.epPlayed,
    required this.bestUci,
    required this.bestSan,
    required this.bestPv,
    required this.replyPv,
    required this.accuracy,
  });

  factory ReviewedMove.fromJson(Map<String, dynamic> j) => ReviewedMove(
        ply: j['ply'] as int,
        color: j['color'] as String,
        san: j['san'] as String,
        uci: j['uci'] as String,
        fenBefore: j['fen_before'] as String,
        cls: MoveClass.parse(j['class'] as String?),
        epLoss: _d(j['ep_loss']) ?? 0,
        epBest: _d(j['ep_best']) ?? 0.5,
        epPlayed: _d(j['ep_played']) ?? 0.5,
        bestUci: j['best_uci'] as String?,
        bestSan: j['best_san'] as String?,
        bestPv: List<String>.from(j['best_pv_san'] as List? ?? const []),
        replyPv: List<String>.from(j['reply_pv_san'] as List? ?? const []),
        accuracy: _d(j['accuracy']) ?? 100,
      );

  final int ply;
  final String color, san, uci, fenBefore;
  final MoveClass cls;
  final double epLoss, epBest, epPlayed, accuracy;
  final String? bestUci, bestSan;
  final List<String> bestPv, replyPv;

  bool get isWhite => color == 'white';
  int get moveNumber => (ply + 1) ~/ 2;
}

class GameAnalysis {
  GameAnalysis({
    required this.engine,
    required this.startFen,
    required this.moves,
    required this.whiteCps,
    this.whiteMates = const [],
    required this.accWhite,
    required this.accBlack,
    required this.counts,
    required this.bookLoaded,
  });

  factory GameAnalysis.fromJson(Map<String, dynamic> j) {
    final acc = j['accuracy'] as Map<String, dynamic>;
    final counts = <String, Map<MoveClass, int>>{};
    (j['counts'] as Map<String, dynamic>).forEach((color, m) {
      counts[color] = {
        for (final e in (m as Map<String, dynamic>).entries) MoveClass.parse(e.key): e.value as int,
      };
    });
    return GameAnalysis(
      engine: j['engine'] as String? ?? 'Stockfish',
      startFen: j['start_fen'] as String,
      moves: [for (final m in j['moves'] as List) ReviewedMove.fromJson(m as Map<String, dynamic>)],
      whiteCps: [for (final c in j['white_cps'] as List) (c as num).toInt()],
      whiteMates: [for (final m in (j['white_mates'] as List? ?? const [])) (m as num?)?.toInt()],
      accWhite: _d(acc['white']),
      accBlack: _d(acc['black']),
      counts: counts,
      bookLoaded: j['book_loaded'] as bool? ?? false,
    );
  }

  final String engine, startFen;
  final List<ReviewedMove> moves;

  /// Eval after each move, centipawns from White's side, clamped to +-1000.
  final List<int> whiteCps;

  /// Mate distance after each move from White's side (+3 = White mates in 3, 0 = checkmate on
  /// the board); null = no forced mate. Empty for reviews made before the hub stored it.
  final List<int?> whiteMates;

  int? mateAfter(int ply) => ply >= 1 && ply <= whiteMates.length ? whiteMates[ply - 1] : null;
  final double? accWhite, accBlack;
  final Map<String, Map<MoveClass, int>> counts;
  final bool bookLoaded;
}

class GameDetail {
  GameDetail({required this.summary, required this.pgn, this.analysis});

  factory GameDetail.fromJson(Map<String, dynamic> j) {
    final g = j['game'] as Map<String, dynamic>;
    return GameDetail(
      summary: GameSummary.fromJson({...g, 'analyzed': j['analysis'] != null}),
      pgn: g['pgn'] as String,
      analysis: j['analysis'] == null ? null : GameAnalysis.fromJson(j['analysis'] as Map<String, dynamic>),
    );
  }

  final GameSummary summary;
  final String pgn;
  final GameAnalysis? analysis;
}

class HubJob {
  HubJob({required this.id, required this.kind, required this.gameId, required this.status, required this.progress, required this.message});

  factory HubJob.fromJson(Map<String, dynamic> j) => HubJob(
        id: j['id'] as int,
        kind: j['kind'] as String,
        gameId: j['game_id'] as String?,
        status: j['status'] as String,
        progress: _d(j['progress']) ?? 0,
        message: j['message'] as String?,
      );

  final int id;
  final String kind, status;
  final String? gameId, message;
  final double progress;

  bool get active => status == 'queued' || status == 'running';
}

/// A phone or laptop paired with the PC. Each has its own token, which the PC can revoke.
class PairedDevice {
  PairedDevice({required this.id, required this.name, required this.created, this.lastSeen});

  factory PairedDevice.fromJson(Map<String, dynamic> j) => PairedDevice(
        id: j['id'] as String,
        name: j['name'] as String? ?? 'Device',
        created: (j['created'] as num?)?.toInt() ?? 0,
        lastSeen: (j['last_seen'] as num?)?.toInt(),
      );

  final String id, name;
  final int created;      // unix seconds
  final int? lastSeen;    // unix seconds; null = never used since pairing
}

class Explanation {
  Explanation({required this.template, required this.coach, required this.validatorDropped, this.backend, this.agentError});

  factory Explanation.fromJson(Map<String, dynamic> j) => Explanation(
        template: j['template'] as String,
        coach: j['coach'] as String?,
        validatorDropped: j['validator_dropped'] as bool? ?? false,
        backend: j['coach_backend'] as String?,
        agentError: j['agent_error'] as String?,
      );

  /// Who wrote [coach]: 'opencode', 'agy' (agents that checked with Stockfish) or 'local'.
  final String? backend;
  final String? agentError;

  /// Always-correct text built by code from engine facts.
  final String template;

  /// LLM wording of the same facts, after the validator. Null if no LLM.
  final String? coach;
  final bool validatorDropped;
}

class HubStatus {
  HubStatus({required this.engineAvailable, required this.llmRunning, required this.llmModelInstalled, required this.llmModel, required this.games, required this.bookPositions});

  factory HubStatus.fromJson(Map<String, dynamic> j) {
    final llm = j['llm'] as Map<String, dynamic>;
    return HubStatus(
      engineAvailable: (j['engine'] as Map<String, dynamic>)['available'] as bool,
      llmRunning: llm['running'] as bool,
      llmModelInstalled: llm['model_installed'] as bool,
      llmModel: llm['model'] as String,
      games: j['games'] as int,
      bookPositions: j['book_positions'] as int,
    );
  }

  final bool engineAvailable, llmRunning, llmModelInstalled;
  final String llmModel;
  final int games, bookPositions;
}

class InsightPlan {
  InsightPlan(this.title, this.detail);
  final String title, detail;
}

class InsightPosition {
  InsightPosition(this.fen, this.lesson);
  final String fen, lesson;
}

/// Coach's read of your reviewed games (written by the agent, checked with Stockfish).
class Insights {
  Insights({
    required this.summary,
    required this.strengths,
    required this.weaknesses,
    required this.plan,
    required this.positions,
    required this.reviewedGames,
    required this.avgAccuracy,
    required this.errorsByPhase,
    required this.openings,
    required this.backend,
    required this.createdAt,
  });

  factory Insights.fromJson(Map<String, dynamic> j) {
    final st = (j['stats'] as Map<String, dynamic>?) ?? const {};
    List<String> strs(Object? v) => [for (final x in (v as List? ?? const [])) '$x'];
    return Insights(
      summary: j['summary'] as String? ?? '',
      strengths: strs(j['strengths']),
      weaknesses: strs(j['weaknesses']),
      plan: [
        for (final p in (j['plan'] as List? ?? const []))
          InsightPlan('${(p as Map)['title'] ?? ''}', '${p['detail'] ?? ''}'),
      ],
      positions: [
        for (final p in (j['positions'] as List? ?? const []))
          InsightPosition('${(p as Map)['fen'] ?? ''}', '${p['lesson'] ?? ''}'),
      ],
      reviewedGames: (st['reviewed_games'] as num?)?.toInt() ?? 0,
      avgAccuracy: (st['avg_accuracy'] as num?)?.toDouble(),
      errorsByPhase: {
        for (final e in ((st['errors_by_phase'] as Map?) ?? const {}).entries) '${e.key}': (e.value as num).toInt(),
      },
      openings: [
        for (final o in (st['openings'] as List? ?? const []))
          (
            name: '${(o as Map)['opening']}',
            games: (o['games'] as num).toInt(),
            score: (o['score'] as num).toInt(),
            accuracy: (o['accuracy'] as num?)?.toDouble(),
          ),
      ],
      backend: j['backend'] as String? ?? '',
      createdAt: DateTime.fromMillisecondsSinceEpoch(((j['created_at'] as num?) ?? 0).toInt() * 1000),
    );
  }

  final String summary, backend;
  final List<String> strengths, weaknesses;
  final List<InsightPlan> plan;
  final List<InsightPosition> positions;
  final int reviewedGames;
  final double? avgAccuracy;
  final Map<String, int> errorsByPhase;
  /// Every game played, by opening family. Accuracy is from reviewed games only, null when none.
  final List<({String name, int games, int score, double? accuracy})> openings;
  final DateTime createdAt;
}

/// One engine line from the hub's live analysis.
class LiveLine {
  LiveLine({required this.uci, required this.san, required this.whiteCp, required this.whiteMate, required this.pvSan});

  factory LiveLine.fromJson(Map<String, dynamic> j) => LiveLine(
        uci: j['uci'] as String,
        san: j['san'] as String,
        whiteCp: (j['white_cp'] as num).toInt(),
        whiteMate: (j['white_mate'] as num?)?.toInt(),
        pvSan: List<String>.from(j['pv_san'] as List? ?? const []),
      );

  final String uci, san;
  final int whiteCp;
  final int? whiteMate;
  final List<String> pvSan;
}

/// Live Stockfish evaluation of a position (for trying your own lines in Game Review).
class LiveEval {
  LiveEval({required this.whiteCp, required this.whiteMate, required this.lines, this.depth, this.gameOver});

  factory LiveEval.fromJson(Map<String, dynamic> j) => LiveEval(
        whiteCp: (j['white_cp'] as num).toInt(),
        whiteMate: (j['white_mate'] as num?)?.toInt(),
        lines: [for (final l in (j['lines'] as List? ?? const [])) LiveLine.fromJson(l as Map<String, dynamic>)],
        depth: (j['depth'] as num?)?.toInt(),
        gameOver: j['game_over'] as String?,
      );

  final int whiteCp;
  final int? whiteMate;
  final List<LiveLine> lines;
  final int? depth;
  final String? gameOver;
}

/// One puzzle from the user's own mistake: the position before it and Stockfish's answer.
class Puzzle {
  Puzzle({
    required this.id,
    required this.gameId,
    required this.ply,
    required this.fen,
    required this.color,
    required this.playedSan,
    required this.cls,
    required this.solutionUci,
    required this.solutionSan,
    required this.lineSan,
    required this.isNew,
    required this.opponent,
    required this.endTime,
    required this.opening,
    this.lastRating,
    this.lastTs,
    this.reps = 0,
    this.due,
  });

  factory Puzzle.fromJson(Map<String, dynamic> j) => Puzzle(
        id: j['id'] as String,
        gameId: j['game_id'] as String,
        ply: (j['ply'] as num).toInt(),
        fen: j['fen'] as String,
        color: j['color'] as String,
        playedSan: j['played_san'] as String?,
        cls: j['class'] as String?,
        solutionUci: j['solution_uci'] as String,
        solutionSan: j['solution_san'] as String,
        lineSan: List<String>.from(j['line_san'] as List? ?? const []),
        isNew: j['is_new'] == true,
        opponent: j['opponent'] as String?,
        endTime: j['end_time'] == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch((j['end_time'] as num).toInt() * 1000),
        opening: j['opening'] as String?,
        lastRating: (j['last_rating'] as num?)?.toInt(),
        lastTs: j['last_ts'] == null ? null : DateTime.fromMillisecondsSinceEpoch((j['last_ts'] as num).toInt() * 1000),
        reps: ((j['card'] as Map?)?['reps'] as num?)?.toInt() ?? 0,
        due: (j['card'] as Map?)?['due'] == null || (j['card'] as Map)['state'] == 0
            ? null
            : DateTime.fromMillisecondsSinceEpoch(((j['card'] as Map)['due'] as num).toInt() * 1000),
      );

  /// Last answer: 1 failed, 2 solved with help, 3 solved first try (null = never tried).
  final int? lastRating;
  final DateTime? lastTs, due;
  final int reps;

  final String id, gameId, fen, color, solutionUci, solutionSan;
  final int ply;
  final String? playedSan, cls, opponent, opening;
  final List<String> lineSan;
  final bool isNew;
  final DateTime? endTime;
}

class PuzzleStats {
  PuzzleStats({required this.total, required this.fresh, required this.due, required this.learned, required this.solvedToday});

  factory PuzzleStats.fromJson(Map<String, dynamic> j) => PuzzleStats(
        total: (j['total'] as num? ?? 0).toInt(),
        fresh: (j['new'] as num? ?? 0).toInt(),
        due: (j['due'] as num? ?? 0).toInt(),
        learned: (j['learned'] as num? ?? 0).toInt(),
        solvedToday: (j['solved_today'] as num? ?? 0).toInt(),
      );

  final int total, fresh, due, learned, solvedToday;
}

/// Real Chess checkpoint for one puzzle: how many of the opponent's checks and captures the user
/// listed before solving.
class CheckpointResult {
  CheckpointResult({required this.found, required this.total, this.skipped = false});
  final int found, total;
  final bool skipped;
  Map<String, dynamic> toJson() => {'found': found, 'total': total, 'skipped': skipped};
}

class CheckpointGroup {
  CheckpointGroup(this.answers, this.firstTry);
  factory CheckpointGroup.fromJson(Object? v) {
    final j = (v as Map?) ?? const {};
    return CheckpointGroup((j['answers'] as num? ?? 0).toInt(), (j['first_try'] as num?)?.toDouble());
  }
  final int answers;

  /// Percent solved first try, null with no answers.
  final double? firstTry;
}

/// Solve rates by checkpoint use: off, skipped, full scan, partial scan.
class CheckpointStats {
  CheckpointStats({required this.off, required this.skipped, required this.full, required this.partial, this.foundPct});
  factory CheckpointStats.fromJson(Map<String, dynamic> j) => CheckpointStats(
        off: CheckpointGroup.fromJson(j['off']),
        skipped: CheckpointGroup.fromJson(j['skipped']),
        full: CheckpointGroup.fromJson(j['full']),
        partial: CheckpointGroup.fromJson(j['partial']),
        foundPct: (j['found_pct'] as num?)?.toDouble(),
      );
  final CheckpointGroup off, skipped, full, partial;

  /// Share of the opponent's checks and captures found across all scans.
  final double? foundPct;
}
