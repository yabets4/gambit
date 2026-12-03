/// Opening trainer data sent by the hub.
library;

int _i(Object? v) => (v as num?)?.toInt() ?? 0;
double? _d(Object? v) => (v as num?)?.toDouble();

class RepertoireSummary {
  RepertoireSummary({
    required this.id,
    required this.name,
    required this.color,
    required this.description,
    required this.builtin,
    required this.enabled,
    required this.lines,
    required this.learnedLines,
    required this.matureLines,
    required this.moves,
    required this.cards,
    required this.due,
    required this.chapters,
  });

  factory RepertoireSummary.fromJson(Map<String, dynamic> j) => RepertoireSummary(
        id: _i(j['id']),
        name: j['name'] as String? ?? '',
        color: j['color'] as String? ?? 'white',
        description: j['description'] as String? ?? '',
        builtin: j['builtin'] == true,
        enabled: j['enabled'] != false,
        lines: _i(j['lines']),
        learnedLines: _i(j['learned_lines']),
        matureLines: _i(j['mature_lines']),
        moves: _i(j['moves']),
        cards: _i(j['cards']),
        due: _i(j['due']),
        chapters: _i(j['chapters']),
      );

  final int id;
  final String name, color, description;
  final bool builtin, enabled;
  final int lines, learnedLines, matureLines, moves, cards, due, chapters;

  bool get white => color == 'white';
  double get learnedFraction => lines == 0 ? 0 : learnedLines / lines;
  double get matureFraction => lines == 0 ? 0 : matureLines / lines;
}

class TrainingStats {
  TrainingStats({
    required this.streak,
    required this.reviewedToday,
    required this.retention30d,
    required this.reviews30d,
    required this.forecast,
    required this.heatmap,
  });

  factory TrainingStats.fromJson(Map<String, dynamic> j) => TrainingStats(
        streak: _i(j['streak']),
        reviewedToday: _i(j['reviewed_today']),
        retention30d: _d(j['retention_30d']),
        reviews30d: _i(j['reviews_30d']),
        forecast: [for (final f in (j['forecast'] as List? ?? const [])) _i(f)],
        heatmap: [
          for (final h in (j['heatmap'] as List? ?? const []))
            (day: (h as Map<String, dynamic>)['day'] as String, count: _i(h['count'])),
        ],
      );

  final int streak, reviewedToday, reviews30d;
  final double? retention30d;
  final List<int> forecast;
  final List<({String day, int count})> heatmap;
}

class OpeningsOverview {
  OpeningsOverview({required this.repertoires, required this.due, required this.newLines, required this.training});

  factory OpeningsOverview.fromJson(Map<String, dynamic> j) => OpeningsOverview(
        repertoires: [
          for (final r in (j['repertoires'] as List? ?? const [])) RepertoireSummary.fromJson(r as Map<String, dynamic>),
        ],
        due: _i(j['due']),
        newLines: _i(j['new_lines']),
        training: TrainingStats.fromJson((j['training'] as Map<String, dynamic>?) ?? const {}),
      );

  final List<RepertoireSummary> repertoires;
  final int due, newLines;
  final TrainingStats training;
}

class RepLine {
  RepLine({
    required this.leafId,
    required this.name,
    required this.moves,
    required this.length,
    required this.learned,
    required this.due,
    required this.mature,
  });

  factory RepLine.fromJson(Map<String, dynamic> j) => RepLine(
        leafId: _i(j['leaf_id']),
        name: j['name'] as String? ?? '',
        moves: j['moves'] as String? ?? '',
        length: _i(j['length']),
        learned: j['learned'] == true,
        due: _i(j['due']),
        mature: j['mature'] == true,
      );

  final int leafId, length, due;
  final String name, moves;
  final bool learned, mature;
}

class RepChapter {
  RepChapter({required this.id, required this.title, required this.intro, required this.lines});

  factory RepChapter.fromJson(Map<String, dynamic> j) => RepChapter(
        id: _i(j['id']),
        title: j['title'] as String? ?? '',
        intro: j['intro'] as String?,
        lines: [for (final l in (j['lines'] as List? ?? const [])) RepLine.fromJson(l as Map<String, dynamic>)],
      );

  final int id;
  final String title;
  final String? intro;
  final List<RepLine> lines;

  int get learned => lines.where((l) => l.learned).length;
}

class RepCard {
  RepCard({
    required this.due,
    required this.stability,
    required this.state,
    required this.reps,
    required this.lapses,
    this.difficulty = 0,
    this.lastReview,
  });

  factory RepCard.fromJson(Map<String, dynamic> j) => RepCard(
        due: DateTime.fromMillisecondsSinceEpoch(_i(j['due']) * 1000),
        stability: _d(j['stability']) ?? 0,
        state: _i(j['state']),
        reps: _i(j['reps']),
        lapses: _i(j['lapses']),
        difficulty: _d(j['difficulty']) ?? 0,
        lastReview: (j['last_review'] as num?)?.toInt(),
      );

  final DateTime due;
  final double stability, difficulty;
  final int state, reps, lapses;

  /// Unix seconds of the last answer, null for hubs that predate offline sync.
  final int? lastReview;
}

class RepNode {
  RepNode({
    required this.id,
    required this.parent,
    required this.ply,
    required this.san,
    required this.uci,
    required this.comment,
    required this.title,
    required this.user,
    required this.source,
    required this.card,
  });

  factory RepNode.fromJson(Map<String, dynamic> j) => RepNode(
        id: _i(j['id']),
        parent: _i(j['parent']),
        ply: _i(j['ply']),
        san: j['san'] as String,
        uci: j['uci'] as String,
        comment: j['comment'] as String?,
        title: j['title'] as String?,
        user: j['user'] == true,
        source: j['source'] as String? ?? 'user',
        card: j['card'] == null ? null : RepCard.fromJson(j['card'] as Map<String, dynamic>),
      );

  final int id, parent, ply;
  final String san, uci, source;
  final String? comment, title;
  final bool user;
  final RepCard? card;

  /// "5." for White moves, "5..." for Black moves.
  String get number => ply.isOdd ? '${(ply + 1) ~/ 2}.' : '${ply ~/ 2}...';
}

class RepertoireDetail {
  RepertoireDetail({required this.repertoire, required this.chapters, required this.nodes});

  factory RepertoireDetail.fromJson(Map<String, dynamic> j) => RepertoireDetail(
        repertoire: RepertoireSummary.fromJson(j['repertoire'] as Map<String, dynamic>),
        chapters: [for (final c in (j['chapters'] as List? ?? const [])) RepChapter.fromJson(c as Map<String, dynamic>)],
        nodes: [for (final n in (j['nodes'] as List? ?? const [])) RepNode.fromJson(n as Map<String, dynamic>)],
      );

  final RepertoireSummary repertoire;
  final List<RepChapter> chapters;
  final List<RepNode> nodes;

  Map<int, List<RepNode>> get children {
    final m = <int, List<RepNode>>{};
    for (final n in nodes) {
      (m[n.parent] ??= []).add(n);
    }
    return m;
  }
}

class TrainMove {
  TrainMove({
    required this.nodeId,
    required this.ply,
    required this.san,
    required this.uci,
    required this.comment,
    required this.title,
    required this.user,
    required this.known,
    required this.due,
  });

  factory TrainMove.fromJson(Map<String, dynamic> j) => TrainMove(
        nodeId: _i(j['node_id']),
        ply: _i(j['ply']),
        san: j['san'] as String,
        uci: j['uci'] as String,
        comment: j['comment'] as String?,
        title: j['title'] as String?,
        user: j['user'] == true,
        known: j['known'] == true,
        due: j['due'] == true,
      );

  final int nodeId, ply;
  final String san, uci;
  final String? comment, title;
  final bool user, known, due;

  String get number => ply.isOdd ? '${(ply + 1) ~/ 2}.' : '${ply ~/ 2}...';
}

class TrainItem {
  TrainItem({
    required this.mode,
    required this.repId,
    required this.repName,
    required this.color,
    required this.chapter,
    required this.chapterIntro,
    required this.leafId,
    required this.name,
    required this.moves,
  });

  factory TrainItem.fromJson(Map<String, dynamic> j) => TrainItem(
        mode: j['mode'] as String? ?? 'review',
        repId: _i(j['rep_id']),
        repName: j['rep_name'] as String? ?? '',
        color: j['color'] as String? ?? 'white',
        chapter: j['chapter'] as String? ?? '',
        chapterIntro: j['chapter_intro'] as String?,
        leafId: _i(j['leaf_id']),
        name: j['name'] as String? ?? '',
        moves: [for (final m in (j['moves'] as List? ?? const [])) TrainMove.fromJson(m as Map<String, dynamic>)],
      );

  final String mode, repName, color, chapter, name;
  final String? chapterIntro;
  final int repId, leafId;
  final List<TrainMove> moves;

  bool get learning => mode == 'learn';
  bool get white => color == 'white';
}

class CoverageItem {
  CoverageItem({
    required this.moves,
    required this.sans,
    required this.played,
    required this.expected,
    required this.count,
    required this.score,
    required this.games,
  });

  factory CoverageItem.fromJson(Map<String, dynamic> j) => CoverageItem(
        moves: j['moves'] as String? ?? '',
        sans: List<String>.from(j['sans'] as List? ?? const []),
        played: j['played'] as String? ?? '',
        expected: List<String>.from(j['expected'] as List? ?? const []),
        count: _i(j['count']),
        score: _i(j['score']),
        games: List<String>.from(j['games'] as List? ?? const []),
      );

  final String moves, played;
  final List<String> sans, expected, games;
  final int count, score;

  /// The move number prefix for [played], e.g. "4." or "4...".
  String get playedNumber => sans.length.isEven ? '${sans.length ~/ 2 + 1}.' : '${sans.length ~/ 2 + 1}...';
}

class Coverage {
  Coverage({
    required this.games,
    required this.inBook,
    required this.avgDepth,
    required this.followedToEnd,
    required this.scoreInBook,
    required this.scoreAfterDeviation,
    required this.deviations,
    required this.gaps,
  });

  factory Coverage.fromJson(Map<String, dynamic> j) => Coverage(
        games: _i(j['games']),
        inBook: _i(j['in_book']),
        avgDepth: _d(j['avg_depth']) ?? 0,
        followedToEnd: _i(j['followed_to_end']),
        scoreInBook: (j['score_in_book'] as num?)?.toInt(),
        scoreAfterDeviation: (j['score_after_deviation'] as num?)?.toInt(),
        deviations: [for (final d in (j['deviations'] as List? ?? const [])) CoverageItem.fromJson(d as Map<String, dynamic>)],
        gaps: [for (final d in (j['gaps'] as List? ?? const [])) CoverageItem.fromJson(d as Map<String, dynamic>)],
      );

  final int games, inBook, followedToEnd;
  final double avgDepth;
  final int? scoreInBook, scoreAfterDeviation;
  final List<CoverageItem> deviations, gaps;
}

/// One candidate move in the opening explorer.
class ExplorerMove {
  ExplorerMove({required this.san, required this.uci, required this.white, required this.draws, required this.black, this.rating});

  factory ExplorerMove.fromJson(Map<String, dynamic> j) => ExplorerMove(
        san: j['san'] as String,
        uci: j['uci'] as String? ?? '',
        white: _i(j['white']),
        draws: _i(j['draws']),
        black: _i(j['black']),
        rating: (j['rating'] as num?)?.toInt(),
      );

  final String san, uci;
  final int white, draws, black;
  final int? rating;
  int get games => white + draws + black;
}

/// What strong players played in a position (Lichess masters or Lichess online games).
class ExplorerResult {
  ExplorerResult({required this.source, required this.white, required this.draws, required this.black, required this.opening, required this.moves});

  factory ExplorerResult.fromJson(Map<String, dynamic> j) => ExplorerResult(
        source: j['source'] as String? ?? 'masters',
        white: _i(j['white']),
        draws: _i(j['draws']),
        black: _i(j['black']),
        opening: j['opening'] as String?,
        moves: [for (final m in (j['moves'] as List? ?? const [])) ExplorerMove.fromJson(m as Map<String, dynamic>)],
      );

  final String source;
  final int white, draws, black;
  final String? opening;
  final List<ExplorerMove> moves;
  int get games => white + draws + black;
}
