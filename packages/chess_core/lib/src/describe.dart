// Positions and moves in words, for screen readers (TalkBack, NVDA, VoiceOver).
import 'package:dartchess/dartchess.dart';

const _roleWords = {
  Role.king: 'king', Role.queen: 'queen', Role.rook: 'rook', Role.bishop: 'bishop', Role.knight: 'knight', Role.pawn: 'pawn',
};
const _order = [Role.king, Role.queen, Role.rook, Role.bishop, Role.knight, Role.pawn];

String _plural(String word, int n) => n == 1 ? word : '${word}s';

/// "White to move. White: king g1, queen d1, rooks a1 and f1, … Black: …"
String describePosition(String fen) {
  final Position pos;
  try {
    pos = Chess.fromSetup(Setup.parseFen(fen));
  } catch (_) {
    return 'Chess board';
  }
  String side(Side s) {
    final parts = <String>[];
    for (final role in _order) {
      final squares = [for (final sq in pos.board.piecesOf(s, role).squares) sq.name]..sort();
      if (squares.isEmpty) continue;
      final list = squares.length == 1
          ? squares.first
          : '${squares.sublist(0, squares.length - 1).join(', ')} and ${squares.last}';
      parts.add('${_plural(_roleWords[role]!, squares.length)} $list');
    }
    return parts.join(', ');
  }

  final turn = pos.turn == Side.white ? 'White' : 'Black';
  final state = pos.isCheckmate
      ? '$turn is checkmated.'
      : pos.isStalemate
          ? 'Stalemate.'
          : '$turn to move${pos.isCheck ? ', in check' : ''}.';
  return '$state White: ${side(Side.white)}. Black: ${side(Side.black)}.';
}

/// A SAN move in words: "Nxf7+" -> "knight takes f7, check".
String describeSan(String san) {
  var s = san.trim();
  if (s.isEmpty) return '';
  final suffix = <String>[];
  if (s.endsWith('#')) {
    suffix.add('checkmate');
    s = s.substring(0, s.length - 1);
  } else if (s.endsWith('+')) {
    suffix.add('check');
    s = s.substring(0, s.length - 1);
  }
  s = s.replaceAll(RegExp(r'[!?]+$'), '');
  String words;
  if (s == 'O-O' || s == '0-0') {
    words = 'castles short';
  } else if (s == 'O-O-O' || s == '0-0-0') {
    words = 'castles long';
  } else {
    final m = RegExp(r'^([KQRBN])?([a-h]?[1-8]?)(x)?([a-h][1-8])(?:=([QRBN]))?$').firstMatch(s);
    if (m == null) return san;
    const names = {'K': 'king', 'Q': 'queen', 'R': 'rook', 'B': 'bishop', 'N': 'knight'};
    final piece = m[1] != null ? names[m[1]]! : 'pawn';
    final from = (m[2] ?? '').isEmpty ? '' : ' from ${m[2]}';
    words = '$piece$from ${m[3] != null ? 'takes' : 'to'} ${m[4]}${m[5] != null ? ', promotes to ${names[m[5]]}' : ''}';
  }
  return [words, ...suffix].join(', ');
}
