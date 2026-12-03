import 'move_class.dart';

double? _d(Object? v) => (v as num?)?.toDouble();

/// Which entries the journal shows.
enum JournalFilter { all, brilliant, sacrifice, starred }

/// Why a move is in the journal.
enum JournalKind {
  brilliant,
  sacrifice,

  /// Starred or noted, but a later grading no longer calls it a sacrifice.
  saved;

  static JournalKind parse(String? s) =>
      JournalKind.values.firstWhere((k) => k.name == s, orElse: () => JournalKind.saved);
}

/// One of your own Brilliant moves or sacrifices, with your note on it.
class JournalEntry {
  JournalEntry({
    required this.gameId,
    required this.ply,
    required this.color,
    required this.kind,
    required this.san,
    required this.uci,
    required this.fenBefore,
    required this.cls,
    required this.sacrifice,
    required this.sound,
    this.epBefore,
    this.epPlayed,
    this.epLoss,
    this.bestSan,
    this.bestPvSan = const [],
    this.replyPvSan = const [],
    this.note = '',
    this.starred = false,
    this.opponent,
    this.opponentElo,
    this.result,
    this.endTime,
    this.opening,
    this.url,
  });

  factory JournalEntry.fromJson(Map<String, dynamic> j) {
    final g = (j['game'] as Map?)?.cast<String, dynamic>() ?? const {};
    final white = j['color'] == 'white';
    final end = g['end_time'] as int?;
    return JournalEntry(
      gameId: j['game_id'] as String,
      ply: j['ply'] as int,
      color: j['color'] as String,
      kind: JournalKind.parse(j['kind'] as String?),
      san: j['san'] as String,
      uci: j['uci'] as String,
      fenBefore: j['fen_before'] as String,
      cls: MoveClass.parse(j['class'] as String?),
      sacrifice: (j['sacrifice'] as num?)?.toInt() ?? 0,
      sound: j['sound'] as bool? ?? false,
      epBefore: _d(j['ep_before']),
      epPlayed: _d(j['ep_played']),
      epLoss: _d(j['ep_loss']),
      bestSan: j['best_san'] as String?,
      bestPvSan: [for (final s in (j['best_pv_san'] as List? ?? const [])) s as String],
      replyPvSan: [for (final s in (j['reply_pv_san'] as List? ?? const [])) s as String],
      note: j['note'] as String? ?? '',
      starred: j['starred'] as bool? ?? false,
      opponent: (white ? g['black'] : g['white']) as String?,
      opponentElo: (white ? g['black_elo'] : g['white_elo']) as int?,
      result: g['result'] as String?,
      endTime: end == null ? null : DateTime.fromMillisecondsSinceEpoch(end * 1000),
      opening: g['opening'] as String?,
      url: g['url'] as String?,
    );
  }

  final String gameId;
  final int ply;
  final String color;
  final JournalKind kind;
  final String san, uci, fenBefore;
  final MoveClass cls;

  /// Net material offered, in pawns (1 = a pawn, 3 = a minor piece).
  final int sacrifice;

  /// Graded Good or better by the engine.
  final bool sound;
  final double? epBefore, epPlayed, epLoss;
  final String? bestSan;
  final List<String> bestPvSan, replyPvSan;
  String note;
  bool starred;
  final String? opponent;
  final int? opponentElo;
  final String? result;
  final DateTime? endTime;
  final String? opening;
  final String? url;

  int get moveNumber => (ply + 1) ~/ 2;

  /// "4. Bxf7+" or "12... Nxe4".
  String get moveLabel => '$moveNumber${color == 'white' ? '.' : '...'} $san';

  /// 'win' | 'loss' | 'draw' | null from your side.
  String? get outcome => switch (result) {
        '1/2-1/2' => 'draw',
        '1-0' => color == 'white' ? 'win' : 'loss',
        '0-1' => color == 'black' ? 'win' : 'loss',
        _ => null,
      };

  /// "a pawn", "2 points", "a rook" ... for the net sacrifice size.
  String get sacrificeLabel => switch (sacrifice) {
        <= 0 => 'no material',
        1 => 'a pawn',
        3 => 'a piece',
        5 => 'a rook',
        9 => 'the queen',
        _ => '$sacrifice points',
      };
}

class JournalCounts {
  const JournalCounts({this.all = 0, this.brilliant = 0, this.sacrifice = 0, this.starred = 0, this.noted = 0});
  factory JournalCounts.fromJson(Map<String, dynamic> j) => JournalCounts(
        all: j['all'] as int? ?? 0,
        brilliant: j['brilliant'] as int? ?? 0,
        sacrifice: j['sacrifice'] as int? ?? 0,
        starred: j['starred'] as int? ?? 0,
        noted: j['noted'] as int? ?? 0,
      );
  final int all, brilliant, sacrifice, starred, noted;

  int of(JournalFilter f) => switch (f) {
        JournalFilter.all => all,
        JournalFilter.brilliant => brilliant,
        JournalFilter.sacrifice => sacrifice,
        JournalFilter.starred => starred,
      };
}

class Journal {
  const Journal({required this.entries, required this.counts});
  factory Journal.fromJson(Map<String, dynamic> j) => Journal(
        entries: [for (final e in (j['entries'] as List? ?? const [])) JournalEntry.fromJson(e as Map<String, dynamic>)],
        counts: JournalCounts.fromJson((j['counts'] as Map?)?.cast<String, dynamic>() ?? const {}),
      );
  final List<JournalEntry> entries;
  final JournalCounts counts;
}
