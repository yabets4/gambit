/// Explain a reviewed move. Stockfish decides; an AI coach only puts the engine facts into words.
/// Port of `hub/hub/explain.py`.
///
/// Pipeline: facts in plain English (code) -> template text (code) -> coach wording -> validator.
/// The validator drops any sentence that names a move, square, number or tactic not in the facts.
library;

import 'dart:math' as math;

import 'package:dartchess/dartchess.dart';

import '../review.dart';

final sanRe = RegExp(r'\b(O-O-O|O-O|[KQRBN][a-h]?[1-8]?x?[a-h][1-8]|[a-h]x[a-h][1-8](?:=[QRBN])?|[a-h][1-8]=[QRBN])[+#]?');

const classWords = {
  'brilliant': 'a brilliant move (a sound sacrifice)',
  'great': 'a great move (the only good move, or punishing a mistake)',
  'best': "the engine's best move",
  'excellent': 'an excellent move',
  'good': 'a good move',
  'book': 'a known opening move',
  'forced': 'the only legal move',
  'inaccuracy': 'an inaccuracy',
  'mistake': 'a mistake',
  'miss': 'a missed chance',
  'blunder': 'a blunder',
};
const _pieceName = {
  Role.pawn: 'pawn',
  Role.knight: 'knight',
  Role.bishop: 'bishop',
  Role.rook: 'rook',
  Role.queen: 'queen',
  Role.king: 'king',
};
const _bad = {'inaccuracy', 'mistake', 'miss', 'blunder'};

/// Words for a move from the point of view of the side the user played.
class _Words {
  _Words(this.user);
  final String? user;

  /// 'your' / 'their' when we know which side the user played, else "White's" / "Black's".
  String owner(Side color) {
    if (user == null) return color == Side.white ? "White's" : "Black's";
    return (color == Side.white) == (user == 'white') ? 'your' : 'their';
  }

  /// 'Nxe5' -> 'your knight takes their pawn on e5'.
  String describe(Position pos, NormalMove move) {
    final mover = pos.turn;
    final m = pos.normalizeMove(move) as NormalMove;
    final piece = pos.board.pieceAt(m.from);
    final target = pos.board.pieceAt(m.to);
    if (piece?.role == Role.king && target != null && target.color == mover) {
      return '${owner(mover)} king castles ${m.to.file > m.from.file ? 'kingside' : 'queenside'}';
    }
    final name = '${owner(mover)} ${piece == null ? 'piece' : _pieceName[piece.role]}';
    final to = m.to.name;
    String text;
    if (isEnPassant(pos, m)) {
      text = '${owner(mover)} pawn takes en passant on $to';
    } else if (target != null) {
      text = '$name takes ${owner(mover.opposite)} ${_pieceName[target.role]} on $to';
    } else {
      text = '$name from ${m.from.name} to $to';
    }
    if (m.promotion != null) text += ', promoting to a ${_pieceName[m.promotion]}';
    final after = pos.playUnchecked(m);
    if (after.isCheckmate) {
      text += ', checkmate';
    } else if (after.isCheck) {
      text += ', with check';
    }
    return text;
  }

  /// Enemy pieces the piece on [square] attacks that are worth taking (king, higher value, or loose).
  List<String> targetsOf(Position pos, Square square) {
    final piece = pos.board.pieceAt(square);
    if (piece == null) return const [];
    final out = <String>[];
    for (final t in attacks(piece, square, pos.board.occupied).squares) {
      final victim = pos.board.pieceAt(t);
      if (victim == null || victim.color == piece.color) continue;
      final loose = pos.board.attacksTo(t, victim.color).isEmpty;
      if (victim.role == Role.king || pieceValue[victim.role]! > pieceValue[piece.role]! || loose) {
        out.add('${owner(victim.color)} ${_pieceName[victim.role]} on ${t.name}');
      }
    }
    return out;
  }
}

String materialWords(int points) =>
    const {1: 'a pawn', 2: 'two pawns (or the exchange)', 3: 'a minor piece', 5: 'a rook', 9: 'the queen'}[points] ??
    'about $points points of material';

String gamePhase(Position pos) {
  var majorMinor = 0;
  for (final r in const [Role.knight, Role.bishop, Role.rook, Role.queen]) {
    majorMinor += pos.board.piecesOf(Side.white, r).size + pos.board.piecesOf(Side.black, r).size;
  }
  if (pos.fullmoves <= 10) return 'opening';
  return majorMinor <= 6 ? 'endgame' : 'middlegame';
}

List<NormalMove> _lineMoves(Position pos, List<String> sans) {
  final out = <NormalMove>[];
  var p = pos;
  for (final s in sans) {
    final mv = p.parseSan(s);
    if (mv == null) break;
    out.add(mv as NormalMove);
    p = p.playUnchecked(mv);
  }
  return out;
}

/// Python's round(): halves go to the even neighbour.
int _pyRound(num x) {
  final f = x.floor();
  final d = x - f;
  if (d > 0.5) return f + 1;
  if (d < 0.5) return f;
  return f.isEven ? f : f + 1;
}

String _cap(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

List<String> _strings(Object? v) => (v as List?)?.cast<String>() ?? const [];

/// Plain-English facts about one reviewed move (a `moves[]` entry of a review).
Map<String, dynamic> factPacket(Map<String, dynamic> move, {String? userColor}) {
  final w = _Words(userColor);
  final pos = Chess.fromSetup(Setup.parseFen(move['fen_before'] as String));
  final mover = pos.turn;
  final moverName = mover == Side.white ? 'White' : 'Black';
  final isUser = userColor == moverName.toLowerCase();
  // Subject words for the side that moved, always from the user's point of view.
  final (who, subj, subjPoss) = userColor != null
      ? (isUser ? ('You', 'you', 'your') : ('Your opponent', 'your opponent', "your opponent's"))
      : (moverName, moverName, "$moverName's");
  final played = pos.normalizeMove(parseUci(move['uci'] as String)) as NormalMove;
  final after = pos.playUnchecked(played);
  final cls = move['class'] as String;
  final san = move['san'] as String;
  final facts = <String>[];

  facts.add('Game phase: ${gamePhase(pos)}, move ${pos.fullmoves}.${userColor != null ? ' You play ${_cap(userColor)}.' : ''}');
  if (userColor != null && !isUser) facts.add('This move was made by your opponent, not by you.');
  facts.add('$who played $san: ${w.describe(pos, played)}.');
  facts.add('Stockfish rates it as ${classWords[cls] ?? cls}.');
  final wb = _pyRound((move['ep_best'] as num) * 100), wa = _pyRound((move['ep_played'] as num) * 100);
  facts.add(_bad.contains(cls)
      ? '${_cap(subjPoss)} winning chances dropped from $wb% to $wa%.'
      : '${_cap(subjPoss)} winning chances after the move: $wa%.');

  // What the move itself does.
  final castles = pos.board.pieceAt(played.from)?.role == Role.king && pos.board.pieceAt(played.to)?.color == mover;
  final landing = castles
      ? Square.fromCoords(played.to.file > played.from.file ? File.g : File.c, played.from.rank)
      : played.to;
  final hits = w.targetsOf(after, landing);
  if (hits.isNotEmpty && !after.isCheckmate) facts.add('The moved piece now attacks: ${hits.join(', ')}.');
  final fromPiece = pos.board.pieceAt(played.from);
  if (castles) {
    facts.add('Castling tucks the king away and connects the rooks.');
  } else if (pos.fullmoves <= 12 &&
      (fromPiece?.role == Role.knight || fromPiece?.role == Role.bishop) &&
      (played.from.rank == Rank.first || played.from.rank == Rank.eighth)) {
    facts.add('It develops a minor piece off the back rank.');
  }
  final sac = sacrificeSize(pos, played);
  if (sac >= 2) facts.add('It offers ${materialWords(sac)} as a sacrifice.');
  final hanging = [
    for (final s in hangingPieces(after, mover)) '${w.owner(mover)} ${_pieceName[after.board.pieceAt(s)!.role]} on ${s.name}',
  ];
  if (hanging.isNotEmpty && cls != 'brilliant') facts.add('After the move these pieces can be won: ${hanging.join(', ')}.');

  // The opponent's best answer (the punishment, or the expected reply).
  final replySan = _strings(move['reply_pv_san']);
  final replyLine = _lineMoves(after, replySan);
  if (replyLine.isNotEmpty) {
    final first = replyLine.first;
    final desc = w.describe(after, first);
    final after2 = after.playUnchecked(first);
    final punish = _bad.contains(cls);
    final label = userColor != null && !isUser
        ? (punish ? 'Your best answer (to punish it)' : 'Your best answer')
        : (punish ? "The opponent's punishing reply" : "The opponent's best reply");
    final recapture = isCapture(pos, played) && first.to == played.to && isCapture(after, first);
    // They take, and the next move in the line takes back on the same square: an exchange.
    final exchange = isCapture(after, first) &&
        replyLine.length > 1 &&
        replyLine[1].to == first.to &&
        isCapture(after2, replyLine[1]);
    final note = recapture
        ? ' (a recapture, so material is traded)'
        : exchange
            ? ' (then it is taken back on the same square: an exchange, not a free capture)'
            : '';
    facts.add('$label is ${replySan.first}: $desc$note.');
    final replyHits = w.targetsOf(after2, first.to);
    if (replyHits.length >= 2) {
      facts.add('That reply is a double attack (fork) on: ${replyHits.join(', ')}.');
    } else if (replyHits.isNotEmpty) {
      facts.add('That reply attacks: ${replyHits.join(', ')}.');
    }
    final (_, end, mated) = balanceAlong(after, replyLine, mover);
    final lost = materialBalance(pos, mover) - end;
    if (mated) {
      facts.add('The engine line ends in checkmate against $subj.');
    } else if (lost >= 1 && punish) {
      facts.add('Following the engine line, $subj ${subj == 'you' ? 'lose' : 'loses'} ${materialWords(lost)}.');
    }
    facts.add('Engine continuation: ${replySan.take(6).join(' ')}.');
  }

  // The better alternative.
  final bestSan = move['best_san'] as String?;
  final bestPv = _strings(move['best_pv_san']);
  if (bestSan != null && bestSan != san && cls != 'book' && cls != 'forced') {
    final bestLine = _lineMoves(pos, bestPv);
    if (bestLine.isNotEmpty) {
      facts.add("Stockfish's best move was $bestSan: ${w.describe(pos, bestLine.first)}.");
      final b2 = pos.playUnchecked(bestLine.first);
      final bestHits = w.targetsOf(b2, bestLine.first.to);
      if (bestHits.isNotEmpty) facts.add('$bestSan would attack: ${bestHits.join(', ')}.');
      final (_, e2, m2) = balanceAlong(pos, bestLine, mover);
      final gain = e2 - materialBalance(pos, mover);
      if (m2) {
        facts.add('The best line leads to checkmate for $subj.');
      } else if (gain >= 1) {
        facts.add('The best line wins ${materialWords(gain)} for $subj.');
      }
      facts.add('Best line: ${bestPv.take(6).join(' ')}.');
    }
  }

  return {
    'facts': facts,
    'is_user': isUser,
    'move': san,
    'class': cls,
    'engine_best': bestSan,
    'engine_line': bestPv.take(6).toList(),
    'opponent_best_reply_line': replySan.take(6).toList(),
  };
}

/// Moves a coach sentence may name: the move, the engine's best and both lines.
Set<String> allowedMoves(Map<String, dynamic> packet) => {
      for (final m in [
        packet['move'] as String,
        if (packet['engine_best'] != null) packet['engine_best'] as String,
        ..._strings(packet['engine_line']),
        ..._strings(packet['opponent_best_reply_line']),
      ])
        m.replaceAll(RegExp(r'[+#]+$'), ''),
    };

/// Code-only explanation: always correct, used as fallback and shown under the coach text.
String templateText(Map<String, dynamic> p) => [
      for (final f in _strings(p['facts']))
        if (!f.startsWith('Game phase') && !f.startsWith('Engine continuation') && !f.startsWith('Best line')) f,
    ].join(' ');

final _squareRe = RegExp(r'\b[a-h][1-8]\b');
final _numberRe = RegExp(r'\b\d+(?:\.\d+)?%?');
// Tactical / verdict words: a sentence may use one only if the facts support it.
final _claims = <RegExp, List<String>>{
  RegExp(r'\bfork'): ['fork', 'double attack'],
  RegExp(r'double attack'): ['fork', 'double attack'],
  RegExp(r'\bpin(s|ned|ning)?\b'): ['pin'],
  RegExp(r'\bskewer'): ['skewer'],
  RegExp(r'\b(check)?mate\b|\bcheckmat'): ['checkmate'],
  RegExp(r'\bsacrific'): ['sacrifice'],
  RegExp(r'\btrap'): ['trap'],
  RegExp(r'\bdiscovered'): ['discovered'],
  RegExp(r'\bdraw'): ['draw'],
  RegExp(r'\bbrilliant'): ['brilliant'],
  RegExp(r'\bblunder'): ['blunder'],
  RegExp(r'\bmistake'): ['mistake'],
  RegExp(r'\binaccura'): ['inaccuracy'],
  RegExp(r'\bhang(s|ing)?\b|\bloose\b|\bundefended'): ['can be won', 'hanging'],
  RegExp(r'\bwins? (a|the) (queen|rook)'): ['the queen', 'a rook'],
  RegExp(r'\b(gain|win|won|lose|lost|losing|gaining|winning) (a|the|an) (piece|knight|bishop|minor)'): ['a minor piece'],
  RegExp(r'\b(gain|win|won|lose|lost|losing|gaining|winning) (a|the) pawn'): ['a pawn', 'two pawns'],
};
final _wrongOwnerRe = RegExp(r'\byou (played|made|chose|went for|blundered)\b|\byour (move|mistake|blunder)\b');

/// Keep only sentences whose moves, squares, numbers and tactical claims all appear in the facts.
/// Without [factsText] only move names are checked.
String validate(String text, Set<String> allowed, {String factsText = '', bool opponentMove = false}) {
  final factsL = factsText.toLowerCase();
  final factSquares = {for (final m in _squareRe.allMatches(factsText)) m[0]!};
  final factNumbers = {for (final m in _numberRe.allMatches(factsText)) m[0]!};
  final kept = <String>[];
  for (final s in text.trim().split(RegExp(r'(?<=[.!?])\s+'))) {
    final mentioned = {for (final m in sanRe.allMatches(s)) m[1]!.replaceAll(RegExp(r'[+#]+$'), '')};
    if (!allowed.containsAll(mentioned)) continue;
    if (factsText.isNotEmpty) {
      final squares = {for (final m in _squareRe.allMatches(s)) m[0]!}
        ..removeAll({for (final m in mentioned) m.substring(m.length - 2)});
      if (!factSquares.containsAll(squares)) continue;
      if (!factNumbers.containsAll({for (final m in _numberRe.allMatches(s)) m[0]!})) continue;
      final low = s.toLowerCase();
      if (opponentMove && _wrongOwnerRe.hasMatch(low)) continue;
      if (_claims.entries.any((e) => e.key.hasMatch(low) && !e.value.any(factsL.contains))) continue;
    }
    kept.add(s);
  }
  return kept.join(' ').trim();
}

const explainSystemPrompt = '''You are Coach, a warm and sharp chess coach for an ambitious, attacking club player.
You get FACTS computed by the Stockfish engine about one move. Turn them into a short spoken-style explanation.

Write 3 to 5 sentences of natural prose (no lists, no headings, no quotes):
1. Say plainly what the move did and how good it was.
2. Give the concrete reason from the facts: the fork, the loose piece, the material lost, the mate, the attack.
3. Say what the better idea was and why it works, if the facts give one.
4. End with one short, memorable takeaway the player can use in future games.

Rules: talk to the player as "you" when the facts say "You"; use ONLY the facts; never invent moves, pieces,
squares, threats or evaluations; write moves exactly as they appear in the facts (like Nf3 or Qxd4).
Be lively and encouraging, never robotic. For good moves, celebrate briefly and explain the idea.''';

/// Rule-based explanation of one move; [coachText] (already generated by an AI coach, or null)
/// is validated against the facts before it is shown.
Map<String, dynamic> explainMove(Map<String, dynamic> move, {String? userColor, String? coachText}) {
  final packet = factPacket(move, userColor: userColor);
  String? coach;
  var dropped = false;
  if (coachText != null && coachText.trim().isNotEmpty) {
    coach = validate(coachText, allowedMoves(packet),
        factsText: _strings(packet['facts']).join(' '), opponentMove: userColor != null && packet['is_user'] != true);
    dropped = coach != coachText.trim();
    if (coach.length < 20) coach = null;
  }
  return {'facts': packet['facts'], 'template': templateText(packet), 'coach': coach, 'validator_dropped': dropped};
}

/// Expected points as a rough pawn advantage, for wording.
String pawnsWord(double ep) {
  if (ep >= 0.999) return 'winning';
  if (ep <= 0.001) return 'losing';
  final cp = -math.log((1 / ep) - 1) / lichessK;
  return '${cp >= 0 ? '+' : ''}${(cp / 100).toStringAsFixed(1)}';
}
