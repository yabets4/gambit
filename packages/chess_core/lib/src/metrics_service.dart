/// Account metrics for the Deep Analysis page: openings, phases, contexts, mistakes, gambits.
/// Port of `hub/hub/metrics.py`.
///
/// Everything is computed from stored games (results, ratings, openings) and, where a game has been
/// reviewed, from its analysis. Nothing here runs the engine.
library;

import 'dart:convert';

import 'store.dart';

final _moves = RegExp(r'\s*\.{3}.*$|\s+\d+\.{1,3}.*$'); // "Game 3...exd4", "Game...4.Nxd4"
const _rootWords = {'Game', 'Defense', 'Defence', 'Opening', 'Gambit', 'Attack', 'System', 'Countergambit'};
// chess.com and Lichess name the same family differently
const _aliases = {
  'Giuoco Piano Game': 'Italian Game',
  'Kings Pawn Opening': 'Kings Pawn Game',
  'Queens Pawn Opening': 'Queens Pawn Game',
};
const _phaseRanges = [('opening', 1, 20), ('middlegame', 21, 70), ('endgame', 71, 10000)];
const _bigErrors = {'mistake', 'blunder', 'miss'};
const _notGraded = {'book', 'forced'};

/// Opening family: 'Sicilian Defense: Najdorf 5.Nc3' and 'Italian Game 4.O O Nf6' collapse to the root.
String openingFamily(String? name) {
  if (name == null || name.isEmpty) return 'Unknown';
  var n = name.split(':').first;
  n = n.replaceAll(_moves, '').replaceAll("'", '').replaceAll('’', '').trim(); // Lichess "King's", chess.com "Kings"
  final words = n.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
  for (var i = 0; i < words.length; i++) {
    if (_rootWords.contains(words[i])) {
      n = words.sublist(0, i + 1).join(' ');
      break;
    }
  }
  n = _aliases[n] ?? n;
  return n.isEmpty ? 'Unknown' : n;
}

/// Python's round(x, digits) for the values shown here.
double _r(double x, [int digits = 1]) {
  final f = digits == 1 ? 10 : digits == 2 ? 100 : 1;
  return (x * f).round() / f;
}

/// Stable sort (Dart's List.sort is not stable; Python's is).
void _stableSort<T>(List<T> list, int Function(T a, T b) compare) {
  final indexed = [for (var i = 0; i < list.length; i++) (i, list[i])];
  indexed.sort((a, b) {
    final c = compare(a.$2, b.$2);
    return c != 0 ? c : a.$1.compareTo(b.$1);
  });
  for (var i = 0; i < list.length; i++) {
    list[i] = indexed[i].$2;
  }
}

double? _score(DbRow g) {
  final r = g['result'], c = g['user_color'];
  if ((c != 'white' && c != 'black') || !const {'1-0', '0-1', '1/2-1/2'}.contains(r)) return null;
  if (r == '1/2-1/2') return 0.5;
  return (r == '1-0') == (c == 'white') ? 1.0 : 0.0;
}

double? _avg(Iterable<num> xs) {
  final l = xs.toList();
  return l.isEmpty ? null : l.fold<double>(0, (s, x) => s + x) / l.length;
}

Map<String, dynamic> _wdl(List<_Game> rows) {
  final n = rows.length;
  final w = rows.where((g) => g.score == 1.0).length;
  final d = rows.where((g) => g.score == 0.5).length;
  final accs = rows.map((g) => g.acc).whereType<double>().toList();
  final ep10 = _avg(rows.map((g) => g.ep10).whereType<double>());
  final sa = _avg(rows.map((g) => g.siteAcc).whereType<double>());
  final acc = _avg(accs);
  return {
    'games': n,
    'wins': w,
    'draws': d,
    'losses': n - w - d,
    'score': n > 0 ? _r(100 * rows.fold<double>(0, (s, g) => s + g.score) / n) : 0.0,
    'accuracy': acc == null ? null : _r(acc),
    'reviewed': accs.length,
    'site_accuracy': sa == null ? null : _r(sa),
    'ep10': ep10 == null ? null : _r(100 * ep10),
  };
}

class UserClock {
  UserClock(this.initial, this.left, this.spent, this.onTime);
  final double initial;
  final List<double> left, spent;
  final bool onTime;
}

class _Game {
  _Game(this.row, this.score);
  final DbRow row;
  final double score;
  int? elo;
  double? acc, siteAcc, ep10;
  late String family;
  List<Map<String, dynamic>> moves = const [];
  UserClock? clock;

  String? get userColor => row['user_color'] as String?;
  String? get opening => row['opening'] as String?;
  int get endTime => row['end_time'] as int? ?? 0;
}

// ---------- time pressure ----------

final _clk = RegExp(r'\[%clk\s+(\d+):(\d+):(\d+(?:\.\d+)?)\]');
final _term = RegExp(r'\[Termination "([^"]*)"\]');
const lowClock = 0.10; // under 10% of the starting clock counts as time trouble
const fastSeconds = 2.0; // a move made this fast is a snap move
const checkpointMoves = [20, 30, 40];

/// '600' or '180+2' -> (initial s, increment s). Daily ('1/86400') and unknown -> null.
(double, double)? parseTimeControl(String? tc) {
  if (tc == null || tc.isEmpty || tc.contains('/') || tc == '-') return null;
  final i = tc.indexOf('+');
  final initial = double.tryParse(i < 0 ? tc : tc.substring(0, i));
  final inc = i < 0 || i == tc.length - 1 ? 0.0 : double.tryParse(tc.substring(i + 1));
  if (initial == null || inc == null) return null;
  return initial > 0 ? (initial, inc) : null;
}

/// Clock left after each ply, in seconds, in game order.
List<double> parseClocks(String? pgn) => [
      for (final m in _clk.allMatches(pgn ?? ''))
        int.parse(m[1]!) * 3600 + int.parse(m[2]!) * 60 + double.parse(m[3]!),
    ];

/// The game ended on the clock (either side). Lichess: 'Time forfeit'; chess.com: '... won on time'.
bool lostOnTime(String? pgn) {
  final t = (_term.firstMatch(pgn ?? '')?[1] ?? '').toLowerCase();
  return t.contains('time forfeit') || t.contains('on time');
}

/// The user's clock after each of their moves, and seconds spent on each (null if untimed).
UserClock? userClock(DbRow g) {
  final tc = parseTimeControl(g['time_control'] as String?);
  if (tc == null) return null;
  final pgn = g['pgn'] as String? ?? '';
  final clocks = parseClocks(pgn);
  if (clocks.length < 2) return null;
  final (initial, inc) = tc;
  final left = [for (var i = g['user_color'] == 'white' ? 0 : 1; i < clocks.length; i += 2) clocks[i]];
  final spent = <double>[];
  var prev = initial;
  for (final c in left) {
    final s = prev - c + inc;
    spent.add(s > 0 ? s : 0.0);
    prev = c;
  }
  return UserClock(initial, left, spent, lostOnTime(pgn));
}

double? _per100(int bad, int n) => n > 0 ? _r(100 * bad / n) : null;

class MetricsService {
  MetricsService(this.db);

  final GambitDb db;

  List<_Game> _load({String? site, String? timeClass, String? color, int? sinceDays}) {
    final where = <String>[], args = <Object?>[];
    if (site != null && site.isNotEmpty) {
      where.add('g.site = ?');
      args.add(site);
    }
    if (timeClass != null && timeClass.isNotEmpty) {
      where.add('g.time_class = ?');
      args.add(timeClass);
    }
    if (color == 'white' || color == 'black') {
      where.add('g.user_color = ?');
      args.add(color);
    }
    if (sinceDays != null && sinceDays > 0) {
      where.add('g.end_time >= ?');
      args.add(nowSeconds() - sinceDays * 86400);
    }
    final sql = 'SELECT g.id, g.site, g.result, g.user_color, g.time_class, g.time_control, g.end_time, g.opening, '
        'g.eco, g.pgn, g.white_elo, g.black_elo, g.site_acc_white, g.site_acc_black, a.acc_white, a.acc_black, a.data '
        'FROM games g LEFT JOIN analyses a ON a.game_id = g.id '
        '${where.isEmpty ? '' : 'WHERE ${where.join(' AND ')}'} ORDER BY g.end_time';
    final out = <_Game>[];
    for (final r in db.select(sql, args)) {
      final score = _score(r);
      if (score == null) continue;
      final white = r['user_color'] == 'white';
      final g = _Game(r, score)
        ..elo = (white ? r['white_elo'] : r['black_elo']) as int?
        ..acc = ((white ? r['acc_white'] : r['acc_black']) as num?)?.toDouble()
        ..siteAcc = ((white ? r['site_acc_white'] : r['site_acc_black']) as num?)?.toDouble()
        ..family = openingFamily(r['opening'] as String?);
      final data = r['data'] as String?;
      if (data != null) {
        List moves;
        try {
          moves = (jsonDecode(data) as Map<String, dynamic>)['moves'] as List? ?? const [];
        } catch (_) {
          moves = const [];
        }
        g.moves = [
          for (final m in moves.cast<Map<String, dynamic>>())
            if (m['color'] == r['user_color']) m,
        ];
        final early = g.moves.where((m) => (m['ply'] as num) <= 20).toList();
        if (early.isNotEmpty) g.ep10 = (early.last['ep_played'] as num?)?.toDouble();
      }
      g.clock = userClock(r);
      out.add(g);
    }
    return out;
  }

  static String _month(int ts) {
    final d = DateTime.fromMillisecondsSinceEpoch(ts * 1000, isUtc: true);
    return '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}';
  }

  static Map<K, List<_Game>> _groupBy<K>(List<_Game> games, K Function(_Game) key) {
    final m = <K, List<_Game>>{};
    for (final g in games) {
      m.putIfAbsent(key(g), () => []).add(g);
    }
    return m;
  }

  List<Map<String, dynamic>> _openingRows(List<_Game> games, int minGames) {
    final rows = <Map<String, dynamic>>[];
    for (final e in _groupBy(games, (g) => (g.family, g.userColor)).entries) {
      final gs = e.value;
      if (gs.length < minGames) continue;
      final row = <String, dynamic>{'name': e.key.$1, 'color': e.key.$2, ..._wdl(gs)};
      final half = gs.length ~/ 2;
      // trend: recent half vs earlier half, games already ordered by time
      row['trend'] = half >= 3
          ? _r((_wdl(gs.sublist(half))['score'] as double) - (_wdl(gs.sublist(0, half))['score'] as double))
          : null;
      row['last_played'] = gs.last.endTime;
      rows.add(row);
    }
    _stableSort<Map<String, dynamic>>(rows, (a, b) {
      final c = (b['games'] as int).compareTo(a['games'] as int);
      return c != 0 ? c : (a['name'] as String).compareTo(b['name'] as String);
    });
    return rows;
  }

  List<Map<String, dynamic>> _phases(List<_Game> games) => [
        for (final (name, lo, hi) in _phaseRanges)
          () {
            final accs = <num>[];
            var bad = 0;
            for (final g in games) {
              for (final m in g.moves) {
                final ply = (m['ply'] as num).toInt();
                if (lo <= ply && ply <= hi && !_notGraded.contains(m['class'])) {
                  accs.add(m['accuracy'] as num);
                  if (_bigErrors.contains(m['class'])) bad++;
                }
              }
            }
            final a = _avg(accs);
            return {
              'phase': name,
              'moves': accs.length,
              'accuracy': a == null ? null : _r(a),
              'big_errors_per_100': _per100(bad, accs.length),
            };
          }(),
      ];

  Map<String, dynamic> _mistakes(List<_Game> games) {
    final reviewed = games.where((g) => g.moves.isNotEmpty).toList();
    final counts = <String, int>{};
    for (final g in reviewed) {
      for (final m in g.moves) {
        counts[m['class'] as String] = (counts[m['class'] as String] ?? 0) + 1;
      }
    }
    final n = reviewed.length;
    return {
      'reviewed': n,
      'per_game': {
        for (final k in const ['brilliant', 'great', 'inaccuracy', 'mistake', 'miss', 'blunder'])
          k: n > 0 ? _r((counts[k] ?? 0) / n, 2) : 0.0,
      },
      'totals': counts,
    };
  }

  List<Map<String, dynamic>> _group(List<_Game> games, String? Function(_Game) key) {
    final rows = [
      for (final e in _groupBy(games, key).entries)
        if (e.key != null && e.key!.isNotEmpty) {'name': e.key, ..._wdl(e.value)},
    ];
    _stableSort<Map<String, dynamic>>(rows, (a, b) => (b['games'] as int).compareTo(a['games'] as int));
    return rows;
  }

  List<Map<String, dynamic>> _monthly(List<_Game> games) {
    final groups = _groupBy(games, (g) => _month(g.endTime));
    return [
      for (final month in groups.keys.toList()..sort())
        () {
          final gs = groups[month]!;
          final elo = _avg(gs.map((g) => g.elo).whereType<int>().where((e) => e != 0));
          return {'month': month, ..._wdl(gs), 'elo': elo?.round()};
        }(),
    ];
  }

  Map<String, dynamic> _time(List<_Game> games) {
    final timed = games.where((g) => g.clock != null).toList();
    final out = <String, dynamic>{'games': timed.length};
    if (timed.isEmpty) return out;
    // clock left at moves 20/30/40, as a share of the starting clock
    out['left'] = [
      for (final n in checkpointMoves)
        () {
          final vals = [
            for (final g in timed)
              if (g.clock!.left.length >= n) g.clock!.left[n - 1] / g.clock!.initial,
          ];
          final a = _avg(vals);
          return {'move': n, 'games': vals.length, 'pct': a == null ? null : _r(100 * a)};
        }(),
    ];

    // games decided on the clock
    final onTime = timed.where((g) => g.clock!.onTime);
    out['flag_losses'] = onTime.where((g) => g.score == 0.0).length;
    out['flag_wins'] = onTime.where((g) => g.score == 1.0).length;
    out['losses'] = timed.where((g) => g.score == 0.0).length;

    // score in games where the user fell into time trouble vs games where they did not
    bool low(_Game g) => g.clock!.left.any((c) => c < lowClock * g.clock!.initial);
    final trouble = timed.where(low).toList(), calm = timed.where((g) => !low(g)).toList();
    out['trouble'] = {'games': trouble.length, 'score': trouble.isEmpty ? null : _wdl(trouble)['score']};
    out['calm'] = {'games': calm.length, 'score': calm.isEmpty ? null : _wdl(calm)['score']};

    // error rate by clock state and by move speed, in reviewed games only
    final buckets = {'low': [0, 0], 'normal': [0, 0], 'fast': [0, 0], 'slow': [0, 0]};
    var reviewed = 0;
    for (final g in timed) {
      if (g.moves.isEmpty) continue;
      reviewed++;
      final clk = g.clock!;
      final idx = <int, Map<String, dynamic>>{};
      for (final m in g.moves) {
        idx[((m['ply'] as num).toInt() - 1) ~/ 2] = m; // user's move number (0-based) -> move
      }
      for (final e in idx.entries) {
        final i = e.key, m = e.value;
        if (i >= clk.left.length || _notGraded.contains(m['class'])) continue;
        final bad = _bigErrors.contains(m['class']) ? 1 : 0;
        final before = i > 0 ? clk.left[i - 1] : clk.initial;
        final b1 = buckets[before < lowClock * clk.initial ? 'low' : 'normal']!;
        b1[0]++;
        b1[1] += bad;
        final b2 = buckets[clk.spent[i] < fastSeconds ? 'fast' : 'slow']!;
        b2[0]++;
        b2[1] += bad;
      }
    }
    out['reviewed'] = reviewed;
    out['errors'] = {
      for (final e in buckets.entries) e.key: {'moves': e.value[0], 'per_100': _per100(e.value[1], e.value[0])},
    };

    // per time control: how often the clock decides it
    final rows = [
      for (final e in _groupBy(timed, (g) => (g.row['time_class'] as String?) ?? '?').entries)
        () {
          final gs = e.value;
          final at30 = _avg([
            for (final g in gs)
              if (g.clock!.left.length >= 30) g.clock!.left[29] / g.clock!.initial,
          ]);
          return {
            'name': e.key,
            'games': gs.length,
            'flag_losses': gs.where((g) => g.clock!.onTime && g.score == 0.0).length,
            'trouble_pct': _r(100 * gs.where(low).length / gs.length),
            'left30': at30 == null ? null : _r(100 * at30),
          };
        }(),
    ];
    _stableSort<Map<String, dynamic>>(rows, (a, b) => (b['games'] as int).compareTo(a['games'] as int));
    out['by_time_class'] = rows;
    return out;
  }

  /// Every game the user played, grouped by opening family (both colors). Accuracy only from
  /// reviewed games, so it can be missing.
  List<Map<String, dynamic>> openingTable({int limit = 12, int minGames = 3}) {
    final rows = <Map<String, dynamic>>[];
    for (final e in _groupBy(_load(), (g) => g.family).entries) {
      if (e.value.length < minGames || e.key == 'Unknown') continue;
      final w = _wdl(e.value);
      rows.add({
        'opening': e.key,
        'games': w['games'],
        'score': (w['score'] as double).round(),
        'accuracy': w['accuracy'],
        'reviewed': w['reviewed'],
      });
    }
    _stableSort<Map<String, dynamic>>(rows, (a, b) => (b['games'] as int).compareTo(a['games'] as int));
    return rows.take(limit).toList();
  }

  Map<String, dynamic> compute({String? site, String? timeClass, String? color, int? sinceDays, int minGames = 5}) {
    final games = _load(site: site, timeClass: timeClass, color: color, sinceDays: sinceDays);
    bool isGambit(_Game g) => (g.opening ?? '').toLowerCase().contains('gambit');
    final gambit = games.where(isGambit).toList(), other = games.where((g) => !isGambit(g)).toList();
    return {
      'total': games.isEmpty ? null : _wdl(games),
      'min_games': minGames,
      'openings': _openingRows(games, minGames),
      'phases': _phases(games),
      'mistakes': _mistakes(games),
      'by_time_class': _group(games, (g) => g.row['time_class'] as String?),
      'by_site': _group(games, (g) => g.row['site'] as String?),
      'by_color': _group(games, (g) => g.userColor),
      'monthly': _monthly(games),
      'time': _time(games),
      'gambits': {
        'gambit': gambit.isEmpty ? null : _wdl(gambit),
        'other': other.isEmpty ? null : _wdl(other),
        'top': _openingRows(gambit, minGames ~/ 2 > 2 ? minGames ~/ 2 : 2).take(8).toList(),
      },
    };
  }
}
