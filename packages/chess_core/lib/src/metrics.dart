// Account metrics from the hub (`/api/metrics`): record, openings, phases, contexts, trends.

double? _d(Object? v) => (v as num?)?.toDouble();
int _i(Object? v) => (v as num?)?.toInt() ?? 0;

/// Record plus averages for any group of games, seen from the user's side.
class MetricRow {
  MetricRow({
    required this.name,
    required this.games,
    required this.wins,
    required this.draws,
    required this.losses,
    required this.score,
    required this.reviewed,
    this.color,
    this.accuracy,
    this.siteAccuracy,
    this.ep10,
    this.trend,
    this.lastPlayed,
    this.month,
    this.elo,
  });

  factory MetricRow.fromJson(Map<String, dynamic> j) => MetricRow(
        name: j['name'] as String? ?? j['month'] as String? ?? '',
        color: j['color'] as String?,
        games: _i(j['games']),
        wins: _i(j['wins']),
        draws: _i(j['draws']),
        losses: _i(j['losses']),
        score: _d(j['score']) ?? 0,
        reviewed: _i(j['reviewed']),
        accuracy: _d(j['accuracy']),
        siteAccuracy: _d(j['site_accuracy']),
        ep10: _d(j['ep10']),
        trend: _d(j['trend']),
        lastPlayed: j['last_played'] == null ? null : DateTime.fromMillisecondsSinceEpoch(_i(j['last_played']) * 1000),
        month: j['month'] as String?,
        elo: (j['elo'] as num?)?.toInt(),
      );

  final String name;
  final String? color;
  final int games, wins, draws, losses, reviewed;

  /// Percent of points won (win = 1, draw = 0.5).
  final double score;

  /// Our review accuracy; only for reviewed games.
  final double? accuracy;

  /// Accuracy the site reported, available for more games.
  final double? siteAccuracy;

  /// Average expected points (percent) after the opening, around move 10. 50 = equal.
  final double? ep10;

  /// Score change, recent half minus earlier half of the games. Null when too few games.
  final double? trend;
  final DateTime? lastPlayed;
  final String? month;
  final int? elo;
}

class PhaseMetric {
  PhaseMetric(this.phase, this.moves, this.accuracy, this.bigErrorsPer100);
  final String phase;
  final int moves;
  final double? accuracy, bigErrorsPer100;
}

class MistakeProfile {
  MistakeProfile(this.reviewed, this.perGame);
  final int reviewed;

  /// Average count per reviewed game: brilliant, great, inaccuracy, mistake, miss, blunder.
  final Map<String, double> perGame;
}

/// One error rate: moves in the bucket and mistakes + blunders + misses per 100 of them.
class ErrorRate {
  ErrorRate(this.moves, this.per100);
  factory ErrorRate.fromJson(Object? v) {
    final j = (v as Map?) ?? const {};
    return ErrorRate(_i(j['moves']), _d(j['per_100']));
  }
  final int moves;
  final double? per100;
}

class TimeClassClock {
  TimeClassClock(this.name, this.games, this.flagLosses, this.troublePct, this.left30);
  final String name;
  final int games, flagLosses;

  /// Percent of games where the user's clock fell under 10% of the start.
  final double troublePct;

  /// Average clock left at move 30, percent of the start.
  final double? left30;
}

/// How the clock shapes results: time left, flag losses, time trouble, snap-move errors.
class TimeMetrics {
  TimeMetrics({
    required this.games,
    required this.leftAt,
    required this.flagLosses,
    required this.flagWins,
    required this.losses,
    required this.troubleGames,
    required this.troubleScore,
    required this.calmGames,
    required this.calmScore,
    required this.reviewed,
    required this.errors,
    required this.byTimeClass,
  });

  factory TimeMetrics.fromJson(Map<String, dynamic> j) {
    final t = (j['trouble'] as Map?) ?? const {}, c = (j['calm'] as Map?) ?? const {};
    final e = (j['errors'] as Map?) ?? const {};
    return TimeMetrics(
      games: _i(j['games']),
      leftAt: {
        for (final x in (j['left'] as List? ?? const []))
          if ((x as Map)['pct'] != null) _i(x['move']): _d(x['pct'])!,
      },
      flagLosses: _i(j['flag_losses']),
      flagWins: _i(j['flag_wins']),
      losses: _i(j['losses']),
      troubleGames: _i(t['games']),
      troubleScore: _d(t['score']),
      calmGames: _i(c['games']),
      calmScore: _d(c['score']),
      reviewed: _i(j['reviewed']),
      errors: {for (final k in const ['low', 'normal', 'fast', 'slow']) k: ErrorRate.fromJson(e[k])},
      byTimeClass: [
        for (final x in (j['by_time_class'] as List? ?? const []))
          TimeClassClock((x as Map)['name'] as String, _i(x['games']), _i(x['flag_losses']),
              _d(x['trouble_pct']) ?? 0, _d(x['left30'])),
      ],
    );
  }

  /// Games with a clock (daily games have none).
  final int games;

  /// Move number (20, 30, 40) -> average clock left, percent of the start.
  final Map<int, double> leftAt;
  final int flagLosses, flagWins, losses, troubleGames, calmGames, reviewed;
  final double? troubleScore, calmScore;

  /// 'low' (under 10% of the clock) vs 'normal', and 'fast' (under 2 s) vs 'slow'. Reviewed games only.
  final Map<String, ErrorRate> errors;
  final List<TimeClassClock> byTimeClass;
}

class Metrics {
  Metrics({
    required this.total,
    required this.minGames,
    required this.openings,
    required this.phases,
    required this.mistakes,
    required this.byTimeClass,
    required this.bySite,
    required this.byColor,
    required this.monthly,
    required this.gambit,
    required this.nonGambit,
    required this.gambitOpenings,
    this.time,
  });

  factory Metrics.fromJson(Map<String, dynamic> j) {
    List<MetricRow> rows(Object? v) =>
        [for (final x in (v as List? ?? const [])) MetricRow.fromJson(x as Map<String, dynamic>)];
    MetricRow? row(Object? v) => v == null ? null : MetricRow.fromJson({'name': '', ...(v as Map<String, dynamic>)});
    final g = (j['gambits'] as Map<String, dynamic>?) ?? const {};
    final m = (j['mistakes'] as Map<String, dynamic>?) ?? const {};
    return Metrics(
      total: row(j['total']),
      minGames: _i(j['min_games']),
      openings: rows(j['openings']),
      phases: [
        for (final p in (j['phases'] as List? ?? const []))
          PhaseMetric((p as Map)['phase'] as String, _i(p['moves']), _d(p['accuracy']), _d(p['big_errors_per_100'])),
      ],
      mistakes: MistakeProfile(_i(m['reviewed']), {
        for (final e in ((m['per_game'] as Map<String, dynamic>?) ?? const {}).entries) e.key: _d(e.value) ?? 0,
      }),
      byTimeClass: rows(j['by_time_class']),
      bySite: rows(j['by_site']),
      byColor: rows(j['by_color']),
      monthly: rows(j['monthly']),
      gambit: row(g['gambit']),
      nonGambit: row(g['other']),
      gambitOpenings: rows(g['top']),
      time: j['time'] == null ? null : TimeMetrics.fromJson(j['time'] as Map<String, dynamic>),
    );
  }

  final MetricRow? total;
  final int minGames;
  final List<MetricRow> openings;
  final List<PhaseMetric> phases;
  final MistakeProfile mistakes;
  final List<MetricRow> byTimeClass, bySite, byColor, monthly, gambitOpenings;
  final MetricRow? gambit, nonGambit;
  final TimeMetrics? time;
}
