/// Offline support: disk cache of hub answers, a queue of writes made while the hub was
/// unreachable, and a local copy of the spaced-repetition scheduler so training keeps working.
///
/// The hub stays the source of truth. Everything here is a stand-in until the phone can reach it.
library;

import 'dart:convert';
import 'dart:math' as math;

import 'openings.dart';

/// Where the phone keeps bytes. The app supplies a file-backed one; tests use [MemoryStore].
abstract class KeyValueStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);

  /// Remove everything (used when the phone is paired with a different hub).
  Future<void> clear();
}

class MemoryStore implements KeyValueStore {
  final Map<String, String> data = {};

  @override
  Future<String?> read(String key) async => data[key];
  @override
  Future<void> write(String key, String value) async => data[key] = value;
  @override
  Future<void> delete(String key) async => data.remove(key);
  @override
  Future<void> clear() async => data.clear();
}

/// Cache of hub answers plus the outbox of writes waiting to reach the hub.
class OfflineStore {
  OfflineStore(this._kv);

  final KeyValueStore _kv;
  final Map<String, dynamic> _mem = {};
  final List<Map<String, dynamic>> _outbox = [];
  bool _loaded = false;

  /// Writes the hub refused (it answered with a client error), so they were dropped.
  int dropped = 0;

  int get pending => _outbox.length;
  List<Map<String, dynamic>> get outbox => List.unmodifiable(_outbox);

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    final raw = await _kv.read('outbox');
    if (raw != null) {
      try {
        for (final o in jsonDecode(raw) as List) {
          _outbox.add(Map<String, dynamic>.from(o as Map));
        }
      } catch (_) {}
    }
    dropped = int.tryParse(await _kv.read('dropped') ?? '') ?? 0;
  }

  Future<dynamic> cacheGet(String key) async {
    if (_mem.containsKey(key)) return _mem[key];
    final raw = await _kv.read('c:$key');
    if (raw == null) return null;
    try {
      return _mem[key] = jsonDecode(raw);
    } catch (_) {
      return null;
    }
  }

  Future<void> cachePut(String key, Object? json) async {
    _mem[key] = json;
    await _kv.write('c:$key', jsonEncode(json));
  }

  Future<void> enqueue(Map<String, dynamic> op) async {
    await load();
    _outbox.add(op);
    await _saveOutbox();
  }

  Future<void> removeFirst({bool dropped = false}) async {
    if (_outbox.isEmpty) return;
    _outbox.removeAt(0);
    await _saveOutbox();
    if (dropped) {
      this.dropped++;
      await _kv.write('dropped', '${this.dropped}');
    }
  }

  Future<void> _saveOutbox() => _kv.write('outbox', jsonEncode(_outbox));

  /// Drop the cached hub answers but keep changes still waiting to reach the hub.
  Future<void> clearCache() async {
    await load();
    _mem.clear();
    await _kv.clear();
    if (_outbox.isNotEmpty) await _saveOutbox();
    if (dropped > 0) await _kv.write('dropped', '$dropped');
  }

  Future<void> clearAll() async {
    _mem.clear();
    _outbox.clear();
    dropped = 0;
    await _kv.clear();
  }
}

/// Id for a queued write. The hub ignores a review it has already seen under the same id.
String newEventId() {
  final r = math.Random.secure();
  return '${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}-${r.nextInt(1 << 31).toRadixString(36)}';
}

// ---------------------------------------------------------------------------------------------
// FSRS-5, a line-for-line port of hub/hub/fsrs.py. While offline the phone schedules cards with
// it; when the hub gets the answers it recomputes them from its own full-precision state.
// ---------------------------------------------------------------------------------------------

class FsrsCard {
  FsrsCard({this.due = 0, this.stability = 0, this.difficulty = 0, this.reps = 0, this.lapses = 0, this.state = 0, this.lastReview});

  factory FsrsCard.fromRep(RepCard c) => FsrsCard(
        due: c.due.millisecondsSinceEpoch ~/ 1000,
        stability: c.stability,
        difficulty: c.difficulty,
        reps: c.reps,
        lapses: c.lapses,
        state: c.state,
        lastReview: c.lastReview,
      );

  factory FsrsCard.fromJson(Map<String, dynamic> j) => FsrsCard(
        due: (j['due'] as num?)?.toInt() ?? 0,
        stability: (j['stability'] as num?)?.toDouble() ?? 0,
        difficulty: (j['difficulty'] as num?)?.toDouble() ?? 0,
        reps: (j['reps'] as num?)?.toInt() ?? 0,
        lapses: (j['lapses'] as num?)?.toInt() ?? 0,
        state: (j['state'] as num?)?.toInt() ?? 0,
        lastReview: (j['last_review'] as num?)?.toInt(),
      );

  Map<String, dynamic> toJson() => {
        'due': due,
        'stability': stability,
        'difficulty': difficulty,
        'reps': reps,
        'lapses': lapses,
        'state': state,
        'last_review': lastReview,
      };

  int due;
  double stability, difficulty;
  int reps, lapses, state;
  int? lastReview;

  FsrsCard copy() =>
      FsrsCard(due: due, stability: stability, difficulty: difficulty, reps: reps, lapses: lapses, state: state, lastReview: lastReview);
}

class Fsrs {
  static const w = [0.40255, 1.18385, 3.173, 15.69105, 7.1949, 0.5345, 1.4604, 0.0046, 1.54575, 0.1192, 1.01925, 1.9395, 0.11, 0.29605, 2.2698, 0.2315, 2.9898, 0.51655, 0.6621];
  static const decay = -0.5;
  static const factor = 19 / 81;
  static const retention = 0.9;
  static const day = 86400;
  static const relearnSeconds = 10 * 60;
  static const maxIntervalDays = 365;
  static const stateNew = 0, stateLearning = 1, stateReview = 2, stateRelearning = 3;

  static double retrievability(double elapsedDays, double s) =>
      s <= 0 ? 0.0 : math.pow(1 + factor * elapsedDays / s, decay).toDouble();

  static double _initDifficulty(int g) => math.min(10.0, math.max(1.0, w[4] - math.exp(w[5] * (g - 1)) + 1));

  static double _nextDifficulty(double d, int g) {
    final delta = -w[6] * (g - 3);
    final d2 = d + delta * (10 - d) / 9;
    final d3 = w[7] * _initDifficulty(4) + (1 - w[7]) * d2;
    return math.min(10.0, math.max(1.0, d3));
  }

  static double _recall(double d, double s, double r, int g) {
    final hard = g == 2 ? w[15] : 1.0;
    final easy = g == 4 ? w[16] : 1.0;
    return s * (math.exp(w[8]) * (11 - d) * math.pow(s, -w[9]) * (math.exp(w[10] * (1 - r)) - 1) * hard * easy + 1);
  }

  static double _forget(double d, double s, double r) =>
      math.min(s, w[11] * math.pow(d, -w[12]) * (math.pow(s + 1, w[13]) - 1) * math.exp(w[14] * (1 - r)));

  static double _shortTerm(double s, int g) => s * math.exp(w[17] * (g - 3 + w[18]));

  /// Python's round(): halves go to the even number.
  static int _pyRound(double x) {
    final f = x.floorToDouble();
    final d = x - f;
    final fi = f.toInt();
    if (d < 0.5) return fi;
    if (d > 0.5) return fi + 1;
    return fi.isEven ? fi : fi + 1;
  }

  static int intervalDays(double stability) {
    final days = stability / factor * (math.pow(retention, 1 / decay) - 1);
    return math.min(maxIntervalDays, math.max(1, _pyRound(days)));
  }

  /// The card after one answer (1 wrong, 2 hint, 3 right, 4 easy) at unix time [now].
  static FsrsCard review(FsrsCard card, int rating, int now) {
    final g = rating.clamp(1, 4);
    final c = card.copy();
    if (c.state == stateNew || c.reps == 0) {
      c.stability = w[g - 1];
      c.difficulty = _initDifficulty(g);
    } else {
      final elapsed = math.max(0.0, (now - (c.lastReview ?? now)) / day);
      if (elapsed < 1) {
        c.stability = _shortTerm(c.stability, g);
      } else {
        final r = retrievability(elapsed, c.stability);
        c.stability = g == 1 ? _forget(c.difficulty, c.stability, r) : _recall(c.difficulty, c.stability, r, g);
      }
      c.difficulty = _nextDifficulty(c.difficulty, g);
    }
    c.stability = math.max(0.1, c.stability);
    c.reps += 1;
    if (g == 1) {
      if (c.state == stateReview) c.lapses += 1;
      c.state = (c.state == stateReview || c.state == stateRelearning) ? stateRelearning : stateLearning;
      c.due = now + relearnSeconds;
    } else {
      c.state = stateReview;
      c.due = now + intervalDays(c.stability) * day;
    }
    c.lastReview = now;
    return c;
  }
}

// ---------------------------------------------------------------------------------------------
// Local trainer: picks the next line from cached repertoires, as hub/hub/openings.py does.
// ---------------------------------------------------------------------------------------------

class _Line {
  _Line({
    required this.rep,
    required this.chapter,
    required this.line,
    required this.path,
    required this.order,
    required this.nowSec,
  });

  final RepertoireDetail rep;
  final RepChapter chapter;
  final RepLine line;
  final List<RepNode> path;
  final int order;
  final int nowSec;

  List<RepNode> get userNodes => [for (final n in path) if (n.user) n];
  bool get learned => userNodes.isNotEmpty && userNodes.every((n) => n.card != null);
  int get dueCount => userNodes.where((n) => n.card != null && _secs(n.card!) <= nowSec).length;
  int get oldestDue => userNodes.where((n) => n.card != null).map((n) => _secs(n.card!)).reduce(math.min);
}

int _secs(RepCard c) => c.due.millisecondsSinceEpoch ~/ 1000;

class LocalTrainer {
  static List<_Line> _lines(RepertoireDetail rep, int now) {
    final byId = {for (final n in rep.nodes) n.id: n};
    final out = <_Line>[];
    for (final ch in rep.chapters) {
      for (final ln in ch.lines) {
        final path = <RepNode>[];
        var n = byId[ln.leafId];
        while (n != null) {
          path.add(n);
          n = n.parent == 0 ? null : byId[n.parent];
        }
        if (path.isEmpty) continue;
        out.add(_Line(rep: rep, chapter: ch, line: ln, path: path.reversed.toList(), order: out.length, nowSec: now));
      }
    }
    return out;
  }

  static TrainItem _payload(_Line l, String mode) => TrainItem(
        mode: mode,
        repId: l.rep.repertoire.id,
        repName: l.rep.repertoire.name,
        color: l.rep.repertoire.color,
        chapter: l.chapter.title,
        chapterIntro: l.chapter.intro,
        leafId: l.line.leafId,
        name: l.line.name,
        moves: [
          for (final n in l.path)
            TrainMove(
              nodeId: n.id,
              ply: n.ply,
              san: n.san,
              uci: n.uci,
              comment: n.comment,
              title: n.title,
              user: n.user,
              known: n.user && n.card != null,
              due: n.user && n.card != null && _secs(n.card!) <= l.nowSec,
            ),
        ],
      );

  /// [reps] are the repertoires to consider, in id order (already filtered to enabled ones, or the
  /// single one asked for). Same rules as the hub: review the most overdue line, else learn the
  /// first line not learned yet.
  static TrainItem? nextItem(List<RepertoireDetail> reps, {String mode = 'auto', int? leafId, required int now}) {
    if (mode == 'auto') {
      return nextItem(reps, mode: 'review', now: now) ?? nextItem(reps, mode: 'learn', now: now);
    }
    _Line? best;
    List<int>? bestKey;
    for (final rep in reps) {
      final lines = _lines(rep, now);
      if (leafId != null) {
        for (final l in lines) {
          if (l.line.leafId == leafId) return _payload(l, l.learned && mode != 'learn' ? 'review' : 'learn');
        }
        continue;
      }
      if (mode == 'learn') {
        for (final l in lines) {
          if (!l.learned && l.userNodes.isNotEmpty) return _payload(l, 'learn');
        }
        continue;
      }
      for (final l in lines) {
        if (!l.learned || l.dueCount == 0) continue;
        final key = [l.oldestDue ~/ 3600, -l.dueCount, l.order];
        if (bestKey == null || _less(key, bestKey)) {
          best = l;
          bestKey = key;
        }
      }
    }
    return best == null ? null : _payload(best, 'review');
  }

  static bool _less(List<int> a, List<int> b) {
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return a[i] < b[i];
    }
    return false;
  }

  // ---- edits applied to the cached repertoire JSON so the phone sees its own offline changes ----

  /// Apply training answers [{node_id, rating}] to a cached `/api/openings/repertoires/{id}` body.
  static void applyAnswers(Map<String, dynamic> detail, String mode, List<dynamic> results, int now) {
    final nodes = {for (final n in detail['nodes'] as List) (n as Map<String, dynamic>)['id'] as int: n};
    for (final r in results) {
      final res = r as Map;
      final n = nodes[(res['node_id'] as num).toInt()];
      if (n == null || n['user'] != true) continue;
      final rating = (res['rating'] as num).toInt();
      final old = n['card'] as Map<String, dynamic>?;
      if (old != null && mode == 'learn' && (old['due'] as num) > now && rating >= 3) continue;
      final next = Fsrs.review(old == null ? FsrsCard() : FsrsCard.fromJson(old), rating, now);
      n['card'] = next.toJson();
    }
  }

  static void applyComment(Map<String, dynamic> detail, int nodeId, String comment) {
    for (final n in detail['nodes'] as List) {
      final m = n as Map<String, dynamic>;
      if (m['id'] == nodeId) {
        m['comment'] = comment.trim().isEmpty ? null : comment.trim();
        m['title'] = null;
      }
    }
  }

  static void applyDelete(Map<String, dynamic> detail, int nodeId) {
    final nodes = (detail['nodes'] as List).cast<Map<String, dynamic>>();
    final doomed = <int>{nodeId};
    var grew = true;
    while (grew) {
      grew = false;
      for (final n in nodes) {
        if (!doomed.contains(n['id']) && doomed.contains(n['parent'])) {
          doomed.add(n['id'] as int);
          grew = true;
        }
      }
    }
    detail['nodes'] = [for (final n in nodes) if (!doomed.contains(n['id'])) n];
    for (final ch in detail['chapters'] as List) {
      (ch as Map<String, dynamic>)['lines'] = [
        for (final l in ch['lines'] as List) if (!doomed.contains((l as Map)['leaf_id'])) l,
      ];
    }
    detail['chapters'] = [for (final ch in detail['chapters'] as List) if ((ch as Map)['lines'].isNotEmpty) ch];
  }
}
