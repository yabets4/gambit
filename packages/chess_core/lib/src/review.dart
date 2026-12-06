/// Game Review math: win chances, move classification, accuracy.
///
/// A line-for-line port of `hub/hub/review.py`. Keep the two in step until the Python hub is
/// archived: the parity harness (`tool/parity_review.dart`) diffs them on real games.
///
/// Sources (see reports/Personal chess trainer app plan.md):
/// - Expected-points bands: chess.com help "How are moves classified?"
///   Best 0, Excellent <=0.02, Good <=0.05, Inaccuracy <=0.10, Mistake <=0.20, Blunder >0.20.
/// - Blunder must lose material or allow mate (chess.com update, Nov 2022), else Mistake.
/// - Win% curve and accuracy formulas: Lichess scalachess eval.scala and lila AccuracyPercent.scala.
/// - Brilliant / Great tests: adapted from Chesskit and freechess open-source clones.
///
/// Everything here is pure: it takes engine output, not an engine.
library;

import 'dart:math' as math;

import 'package:dartchess/dartchess.dart';

/// Bump when classification rules change; old reviews get re-graded. Same number as the hub.
const int reviewVersion = 7;
const int cpClamp = 1000;
const double lichessK = 0.00368208;

const Map<Role, int> pieceValue = {
  Role.pawn: 1,
  Role.knight: 3,
  Role.bishop: 3,
  Role.rook: 5,
  Role.queen: 9,
  Role.king: 0,
};

const List<String> reviewClasses = [
  'brilliant', 'great', 'best', 'excellent', 'good', 'book', 'forced',
  'inaccuracy', 'mistake', 'miss', 'blunder',
];

// ---------------- win chances ----------------

int clampCp(int cp) => cp.clamp(-cpClamp, cpClamp);

/// Win% (0..100) for the side the cp is measured from (Lichess formula).
double winPct(int cp, [double k = lichessK]) {
  final c = clampCp(cp);
  return 50 + 50 * (2 / (1 + math.exp(-k * c)) - 1);
}

/// Expected points 0..1.
double expectedPoints(int cp, [double k = lichessK]) => winPct(cp, k) / 100;

// ---------------- engine data ----------------

/// One MultiPV line. Moves are standard UCI (`e1g1` for castling), as engines send them.
class EngineLine {
  EngineLine({required this.move, required this.cp, this.mate, List<NormalMove>? pv}) : pv = pv ?? const [];

  final NormalMove move;

  /// From the side to move; mate mapped to +-cpClamp*10, then clamped.
  final int cp;

  /// Moves to mate from the side to move (+ = side to move mates).
  final int? mate;
  final List<NormalMove> pv;
}

class PositionEval {
  PositionEval({required this.lines, this.terminalCp});

  /// MultiPV, best first; empty if the game is over.
  final List<EngineLine> lines;

  /// Set when the position is game over (mate/stalemate).
  final int? terminalCp;

  int get bestCp => terminalCp ?? (lines.isNotEmpty ? lines.first.cp : 0);
}

// ---------------- move helpers ----------------

NormalMove parseUci(String uci) => NormalMove.fromUci(uci);

/// Castling moves in two spellings (`e1g1` and dartchess's king-takes-rook `e1h1`) compare equal.
String moveKey(Position pos, NormalMove move) => pos.normalizeMove(move).uci;

bool sameMove(Position pos, NormalMove a, NormalMove b) => moveKey(pos, a) == moveKey(pos, b);

bool isLegalMove(Position pos, NormalMove move) => pos.isLegal(move);

/// Play a legal move given in either castling spelling.
Position playMove(Position pos, NormalMove move) => pos.playUnchecked(pos.normalizeMove(move));

/// SAN of a legal move, with + or #.
String sanOf(Position pos, NormalMove move) => pos.makeSanUnchecked(pos.normalizeMove(move)).$2;

/// True for captures, en passant included. Castling (king onto own rook) is not a capture.
bool isCapture(Position pos, NormalMove move) {
  final target = pos.board.pieceAt(move.to);
  if (target != null) return target.color != pos.turn;
  final piece = pos.board.pieceAt(move.from);
  return piece != null && piece.role == Role.pawn && move.from.file != move.to.file;
}

bool isEnPassant(Position pos, NormalMove move) {
  final piece = pos.board.pieceAt(move.from);
  return piece != null &&
      piece.role == Role.pawn &&
      move.from.file != move.to.file &&
      pos.board.pieceAt(move.to) == null;
}

/// Every legal move, promotions expanded to all four pieces (as python-chess lists them).
List<NormalMove> legalMoveList(Position pos) {
  final out = <NormalMove>[];
  pos.legalMoves.forEach((from, targets) {
    final pawn = pos.board.pieceAt(from)?.role == Role.pawn;
    for (final to in targets.squares) {
      if (pawn && (to.rank == Rank.first || to.rank == Rank.eighth)) {
        for (final r in const [Role.queen, Role.rook, Role.bishop, Role.knight]) {
          out.add(NormalMove(from: from, to: to, promotion: r));
        }
      } else {
        out.add(NormalMove(from: from, to: to));
      }
    }
  });
  return out;
}

int legalMoveCount(Position pos) => legalMoveList(pos).length;

/// EPD key of a position: the first four FEN fields (board, turn, castling, legal ep square).
String epdOf(Position pos) => pos.fen.split(' ').take(4).join(' ');

// ---------------- material helpers ----------------

int materialBalance(Position pos, Side color) {
  var total = 0;
  pieceValue.forEach((role, value) {
    total += value * (pos.board.piecesOf(color, role).size - pos.board.piecesOf(color.opposite, role).size);
  });
  return total;
}

/// Play [moves] from [pos]. Returns (start balance, settled end balance, ended in mate for [color]).
///
/// The end balance is read only at quiet points: [color] to move and its next move in the line
/// is not a capture (no recapture pending). A line cut mid-exchange then does not mislead.
(int, int, bool) balanceAlong(Position pos, List<NormalMove> moves, Side color, {int maxPlies = 6}) {
  var b = pos;
  final start = materialBalance(b, color);
  var settled = start;
  var mateForColor = false;
  final line = moves.take(maxPlies).toList();
  for (var i = 0; i < line.length; i++) {
    final mv = line[i];
    if (!isLegalMove(b, mv)) break;
    b = playMove(b, mv);
    if (b.isCheckmate) {
      mateForColor = b.turn != color;
      settled = materialBalance(b, color);
      break;
    }
    if (b.turn == color) {
      final nxt = i + 1 < line.length ? line[i + 1] : null;
      if (nxt == null || !isLegalMove(b, nxt) || !isCapture(b, nxt)) {
        settled = materialBalance(b, color);
      }
    }
  }
  return (start, settled, mateForColor);
}

int _valueOf(Role role) => pieceValue[role] == 0 ? 100 : pieceValue[role]!;

/// Cheapest legal capture onto [square] for the side to move, as (attacker value, move).
/// Under-promotions are skipped.
(int, NormalMove)? _cheapestCapture(Position pos, Square square) {
  (int, NormalMove)? best;
  pos.legalMoves.forEach((from, targets) {
    if (!targets.has(square)) return;
    final piece = pos.board.pieceAt(from)!;
    final target = pos.board.pieceAt(square);
    final ep = piece.role == Role.pawn && from.file != square.file && target == null;
    if ((target == null || target.color == pos.turn) && !ep) return;   // castling or quiet move
    final promo = piece.role == Role.pawn && (square.rank == Rank.first || square.rank == Rank.eighth);
    final mv = NormalMove(from: from, to: square, promotion: promo ? Role.queen : null);
    final value = _valueOf(piece.role);
    if (best == null || value < best!.$1) best = (value, mv);
  });
  return best;
}

/// Static exchange evaluation: material the side to move wins by capturing on [square] with its
/// cheapest attackers in turn (0 if capturing does not pay).
///
/// Plays real legal moves, so pins, captures that leave the king in check, a king taking a
/// defended piece and x-ray attackers behind the first capturer are all handled.
int see(Position pos, Square square) {
  final target = pos.board.pieceAt(square);
  if (target == null) return 0;
  var b = pos;
  final gains = <int>[];
  var onSquare = _valueOf(target.role);
  while (true) {
    final cap = _cheapestCapture(b, square);
    if (cap == null) break;
    var (attackerValue, mv) = cap;
    var gain = onSquare;
    if (mv.promotion != null) {
      gain += pieceValue[Role.queen]! - 1;
      attackerValue = pieceValue[Role.queen]!;
    }
    gains.add(gain);
    onSquare = attackerValue;
    b = b.playUnchecked(mv);
  }
  var score = 0;
  for (final g in gains.reversed) {
    score = math.max(0, g - score);
  }
  return score;
}

/// SEE on [square] as if the opponent of [mover] were to move.
int seeForOpponent(Position pos, Square square, Side mover) =>
    see(pos.copyWith(turn: mover.opposite, epSquare: null), square);

/// Net material the mover gives up with [move] (0 if none), counting what the move captured.
///
/// Looks at the moved piece and every other piece of the mover that the move leaves en prise,
/// and counts only material that was not already lost before the move. Pawns count only with
/// [includePawns] (gambits); Brilliant needs a real piece.
int sacrificeSize(Position pos, NormalMove move, {bool includePawns = false}) {
  final mover = pos.turn;
  final captured = pos.board.pieceAt(move.to);
  var capturedValue = isEnPassant(pos, move)
      ? 1
      : (captured != null && captured.color != mover ? pieceValue[captured.role]! : 0);
  if (move.promotion != null) capturedValue += pieceValue[move.promotion]! - 1;
  final after = playMove(pos, move);
  var worst = 0;
  for (final s in after.board.bySide(mover).squares) {
    final piece = after.board.pieceAt(s);
    if (piece == null || piece.role == Role.king) continue;
    if (piece.role == Role.pawn && !includePawns) continue;
    final loss = see(after, s); // opponent is to move in `after`
    if (loss == 0) continue;
    final origin = s == move.to ? move.from : s;
    final already = seeForOpponent(pos, origin, mover);
    worst = math.max(worst, loss - already);
  }
  return math.max(0, worst - capturedValue);
}

/// True if [move] mates now or keeps a forced mate for the mover.
bool givesMate(Position pos, NormalMove move, PositionEval after, EngineLine? same) {
  if (same != null && same.mate != null) return same.mate! > 0;
  if (playMove(pos, move).isCheckmate) return true;
  final reply = after.lines.isNotEmpty ? after.lines.first : null;
  return reply != null && reply.mate != null && reply.mate! < 0;
}

/// Non-pawn pieces of [color] that can be won: undefended, or attacked by something cheaper.
List<Square> hangingPieces(Position pos, Side color) {
  final result = <Square>[];
  for (final sq in pos.board.bySide(color).squares) {
    final piece = pos.board.pieceAt(sq);
    if (piece == null || piece.role == Role.pawn || piece.role == Role.king) continue;
    final attackers = pos.board.attacksTo(sq, color.opposite);
    if (attackers.isEmpty) continue;
    final defenders = pos.board.attacksTo(sq, color);
    final cheapest = attackers.squares.map((a) => _valueOf(pos.board.pieceAt(a)!.role)).reduce(math.min);
    if (defenders.isEmpty || cheapest < pieceValue[piece.role]!) result.add(sq);
  }
  return result;
}

// ---------------- classification ----------------

/// One graded move, serialised exactly like the hub's `MoveReview.to_json`.
class MoveGrade {
  MoveGrade({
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
    required this.bestPvSan,
    required this.replyPvSan,
    this.accuracy = 100.0,
    this.sacrifice = 0,
  });

  final int ply;
  final String color, san, uci, fenBefore, cls;
  final double epLoss, epBest, epPlayed;
  final String? bestUci, bestSan;
  final List<String> bestPvSan;

  /// Opponent's best continuation after the played move.
  final List<String> replyPvSan;
  double accuracy;

  /// Net material offered, pawns included (sacrifice journal).
  final int sacrifice;

  Map<String, dynamic> toJson() => {
        'ply': ply,
        'color': color,
        'san': san,
        'uci': uci,
        'fen_before': fenBefore,
        'class': cls,
        'ep_loss': roundTo(epLoss, 4),
        'ep_best': roundTo(epBest, 4),
        'ep_played': roundTo(epPlayed, 4),
        'best_uci': bestUci,
        'best_san': bestSan,
        'best_pv_san': bestPvSan,
        'reply_pv_san': replyPvSan,
        'accuracy': roundTo(accuracy, 1),
        'sacrifice': sacrifice,
      };
}

double roundTo(double x, int digits) {
  final f = math.pow(10, digits);
  return (x * f).round() / f;
}

String band(double loss) {
  if (loss <= 0.0) return 'best';
  if (loss <= 0.02) return 'excellent';
  if (loss <= 0.05) return 'good';
  if (loss <= 0.10) return 'inaccuracy';
  if (loss <= 0.20) return 'mistake';
  return 'blunder';
}

List<String> pvToSan(Position pos, List<NormalMove> moves, {int limit = 8}) {
  var b = pos;
  final out = <String>[];
  for (final mv in moves.take(limit)) {
    if (!isLegalMove(b, mv)) break;
    out.add(sanOf(b, mv));
    b = playMove(b, mv);
  }
  return out;
}

/// Result of [classifyMove].
typedef Classification = ({String cls, double loss, double epBest, double epPlayed});

/// Classify [move] played in [pos].
Classification classifyMove(
  Position pos,
  NormalMove move,
  PositionEval before,
  PositionEval after,
  NormalMove? prevMove,
  String? prevClass,
  bool inBook,
) {
  final mover = pos.turn;
  final legalCount = legalMoveCount(pos);
  final best = before.lines.isNotEmpty ? before.lines.first : null;
  final epBest = expectedPoints(before.bestCp);

  // Score of the played move from the mover's side. Prefer the MultiPV line for the same move
  // (same search) over the next position's eval, which can differ by search noise.
  EngineLine? same;
  for (final l in before.lines) {
    if (sameMove(pos, l.move, move)) {
      same = l;
      break;
    }
  }
  final playedCp = same != null ? same.cp : -after.bestCp;
  final epPlayed = expectedPoints(playedCp);
  final isTop = best != null && sameMove(pos, best.move, move);
  final loss = isTop ? 0.0 : math.max(0.0, epBest - epPlayed);

  Classification out(String cls) => (cls: cls, loss: loss, epBest: epBest, epPlayed: epPlayed);

  if (inBook) return out('book');
  if (legalCount == 1) return out('forced');

  final second = before.lines.length > 1 ? before.lines[1] : null;
  // Best alternative to the move actually played.
  final alt = isTop ? second : best;
  final epAlt = alt != null ? expectedPoints(alt.cp) : null;

  if (loss <= 0.02) {
    // Brilliant: a sound sacrifice of at least a minor piece's worth (net >= 2 points), taken or
    // declined, while not losing and not already completely winning.
    final alreadyWon = epAlt != null && epAlt >= 0.97;
    if (epPlayed >= 0.45 && !alreadyWon && sacrificeSize(pos, move) >= 2) return out('brilliant');

    final isRecapture = prevMove != null && isCapture(pos, move) && move.to == prevMove.to;
    // Great is rare on chess.com: the only move that keeps the result, or the one move that
    // punishes a real error. Not when every reasonable move already wins.
    final gap = epAlt != null ? epPlayed - epAlt : 0.0;
    final decisive = epAlt != null && epAlt < 0.85;
    final onlyMove = isTop && gap >= 0.15;
    final punishes = const {'mistake', 'blunder', 'miss'}.contains(prevClass) && isTop && gap >= 0.10;
    if (!isRecapture && decisive && (onlyMove || punishes)) return out('great');
  }

  var cls = band(loss);
  // "Best" is the engine's move, or one its own MultiPV search scored exactly as high. A move
  // outside the MultiPV whose next-position eval happens to match (search noise) is Excellent.
  if (cls == 'best' && !isTop && (same == null || best == null || same.cp < best.cp)) cls = 'excellent';

  // Missed mate: a short forced mate was on the board and the move gives it up.
  final bestMate = best != null && best.mate != null && best.mate! > 0 ? best.mate : null;
  if (bestMate != null && bestMate <= 3 && !givesMate(pos, move, after, same)) return out('miss');

  // Miss: opponent just erred, the best reply kept us winning, our move threw it back.
  if (const {'inaccuracy', 'mistake', 'blunder', 'miss'}.contains(prevClass) &&
      const {'inaccuracy', 'mistake', 'blunder'}.contains(cls) &&
      epBest >= 0.70 &&
      epPlayed <= 0.60) {
    return out('miss');
  }

  // Opening gambit: an early pawn or minor-piece sacrifice that keeps a playable game is a plan,
  // not an error. A blunder (> 0.20 expected points) is never excused this way.
  if ((cls == 'inaccuracy' || cls == 'mistake') && pos.fullmoves <= 12 && epPlayed >= 0.30) {
    final s = sacrificeSize(pos, move, includePawns: true);
    if (s >= 1 && s <= 3) return out('good');
  }

  if (cls == 'blunder') {
    final bAfter = playMove(pos, move);
    final reply = after.lines.isNotEmpty ? after.lines.first : null;
    final allowsMate = reply != null && reply.mate != null && reply.mate! > 0;
    final (_, end, _) = balanceAlong(bAfter, reply?.pv ?? const [], mover);
    final losesMaterial = end < materialBalance(pos, mover);
    if (!(allowsMate || losesMaterial)) cls = 'mistake';
  }
  return out(cls);
}

// ---------------- accuracy (Lichess) ----------------

/// Per-move accuracy from the mover's win% before and after (0..100 each).
double moveAccuracy(double winBefore, double winAfter) {
  if (winAfter >= winBefore) return 100.0;
  final diff = winBefore - winAfter;
  final raw = 103.1668100711649 * math.exp(-0.04354415386753951 * diff) - 3.166924740191411;
  return (raw + 1).clamp(0.0, 100.0);
}

double _stdev(List<double> xs) {
  final m = xs.reduce((a, b) => a + b) / xs.length;
  return math.sqrt(xs.map((x) => (x - m) * (x - m)).reduce((a, b) => a + b) / xs.length);
}

/// Lichess game accuracy. [whiteCps] = eval after each move, from White's side.
({double? white, double? black}) gameAccuracy(List<int> whiteCps, {bool whiteStarts = true}) {
  if (whiteCps.isEmpty) return (white: null, black: null);
  final wins = [winPct(15), for (final cp in whiteCps) winPct(cp)]; // 15 = Lichess initial eval
  final window = (whiteCps.length ~/ 10).clamp(2, 8);
  final windows = <List<double>>[
    for (var i = 0; i < math.max(0, math.min(window, wins.length) - 2); i++) wins.sublist(0, window),
    for (var i = 0; i <= wins.length - window; i++) wins.sublist(i, i + window),
  ];
  final weights = [for (final w in windows) _stdev(w).clamp(0.5, 12.0)];

  final per = <String, List<(double, double)>>{'white': [], 'black': []};
  for (var i = 0; i < wins.length - 1; i++) {
    final prev = wins[i], nxt = wins[i + 1];
    final whiteToMove = (i % 2 == 0) == whiteStarts;
    final weight = i < weights.length ? weights[i] : weights.last;
    if (whiteToMove) {
      per['white']!.add((moveAccuracy(prev, nxt), weight));
    } else {
      per['black']!.add((moveAccuracy(100 - prev, 100 - nxt), weight));
    }
  }

  double? score(List<(double, double)> items) {
    if (items.isEmpty) return null;
    final weighted = items.map((e) => e.$1 * e.$2).reduce((a, b) => a + b) / items.map((e) => e.$2).reduce((a, b) => a + b);
    final harmonic = items.length / items.map((e) => 1 / math.max(1.0, e.$1)).reduce((a, b) => a + b);
    return roundTo((weighted + harmonic) / 2, 1);
  }

  return (white: score(per['white']!), black: score(per['black']!));
}
