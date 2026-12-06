/// Whole-game review: grade every move and build the review JSON the app shows.
///
/// Port of `build_review`, `reclassify` and the eval (de)serialisers in `hub/hub/engine.py`.
/// The output map has the same keys and shapes as the hub's `/api/games/{id}` analysis, so
/// `GameAnalysis.fromJson` reads either.
library;

import 'package:dartchess/dartchess.dart';

import 'review.dart';

/// A parsed game: [positions][i] is the position before [moves][i]; the last one is final.
class ParsedGame {
  ParsedGame(this.moves, this.positions);

  /// Standard UCI moves (`e1g1` for castling).
  final List<NormalMove> moves;
  final List<Position> positions;
}

/// Standard UCI form of a legal move: dartchess spells castling king-takes-rook (`e1h1`);
/// engines and the hub use the king's destination (`e1g1`).
NormalMove standardMove(Position pos, NormalMove move) {
  final piece = pos.board.pieceAt(move.from);
  final target = pos.board.pieceAt(move.to);
  if (piece?.role == Role.king && target?.role == Role.rook && target!.color == piece!.color) {
    final file = move.to.file > move.from.file ? File.g : File.c;
    return NormalMove(from: move.from, to: Square.fromCoords(file, move.from.rank));
  }
  return move;
}

/// Parse a PGN's main line. Throws [FormatException] when it cannot be read or has no moves.
ParsedGame parseGame(String pgn) {
  final game = PgnGame.parsePgn(pgn);
  Position pos;
  try {
    pos = PgnGame.startingPosition(game.headers);
  } catch (e) {
    throw FormatException('cannot parse PGN: $e');
  }
  final moves = <NormalMove>[];
  final positions = <Position>[pos];
  for (final node in game.moves.mainline()) {
    final mv = pos.parseSan(node.san);
    if (mv is! NormalMove) throw FormatException('illegal move ${node.san} in PGN');
    moves.add(standardMove(pos, mv));
    pos = pos.playUnchecked(mv);
    positions.add(pos);
  }
  if (moves.isEmpty) throw const FormatException('game has no moves');
  return ParsedGame(moves, positions);
}

/// Compact storage form of the engine output (`raw` in a review), same as the hub's.
List<Map<String, dynamic>> evalsToJson(List<PositionEval> evals) => [
      for (final e in evals)
        {
          't': e.terminalCp,
          'l': [
            for (final l in e.lines)
              [l.move.uci, l.cp, l.mate, [for (final m in l.pv.take(10)) m.uci]],
          ],
        },
    ];

List<PositionEval> evalsFromJson(List<dynamic> raw) => [
      for (final e in raw.cast<Map<String, dynamic>>())
        PositionEval(
          terminalCp: (e['t'] as num?)?.toInt(),
          lines: [
            for (final l in (e['l'] as List).cast<List<dynamic>>())
              EngineLine(
                move: parseUci(l[0] as String),
                cp: (l[1] as num).toInt(),
                mate: (l[2] as num?)?.toInt(),
                pv: [for (final m in (l[3] as List).cast<String>()) parseUci(m)],
              ),
          ],
        ),
    ];

/// Grade every move of a game.
///
/// [evals] has one entry per position (before each move, plus the final position).
/// [book] holds EPDs of named opening positions and the user's repertoire moves; while the game
/// stays inside it, moves are graded Book.
Map<String, dynamic> buildReview(ParsedGame game, List<PositionEval> evals, {Set<String> book = const {}}) {
  final moves = game.moves, boards = game.positions;
  if (evals.length != boards.length) {
    throw ArgumentError('need ${boards.length} evaluations, got ${evals.length}');
  }
  var inBook = true;
  final reviews = <MoveGrade>[];
  String? prevClass;
  for (var i = 0; i < moves.length; i++) {
    final b = boards[i], mv = moves[i];
    if (inBook) inBook = book.isNotEmpty && book.contains(epdOf(boards[i + 1]));
    final c = classifyMove(b, mv, evals[i], evals[i + 1], i > 0 ? moves[i - 1] : null, prevClass, inBook);
    final best = evals[i].lines.isNotEmpty ? evals[i].lines.first : null;
    final afterLines = evals[i + 1].lines;
    reviews.add(MoveGrade(
      ply: i + 1,
      color: b.turn == Side.white ? 'white' : 'black',
      san: sanOf(b, mv),
      uci: mv.uci,
      fenBefore: b.fen,
      cls: c.cls,
      epLoss: c.loss,
      epBest: c.epBest,
      epPlayed: c.epPlayed,
      bestUci: best?.move.uci,
      bestSan: best != null && isLegalMove(b, best.move) ? sanOf(b, best.move) : null,
      bestPvSan: best != null ? pvToSan(b, best.pv) : const [],
      replyPvSan: afterLines.isNotEmpty ? pvToSan(boards[i + 1], afterLines.first.pv) : const [],
      sacrifice: sacrificeSize(b, mv, includePawns: true),
    ));
    prevClass = c.cls;
  }

  // Eval after each move from White's side, for accuracy and the eval graph.
  // whiteMates: mate distance from White's side (+3 = White mates in 3, -2 = Black mates in 2,
  // 0 = the game ended in checkmate; the sign of whiteCps says who won). null = no forced mate.
  final whiteCps = <int>[];
  final whiteMates = <int?>[];
  for (var i = 1; i < boards.length; i++) {
    final cp = evals[i].bestCp;
    final white = boards[i].turn == Side.white;
    whiteCps.add(clampCp(white ? cp : -cp));
    final e = evals[i];
    if (e.terminalCp != null) {
      whiteMates.add(boards[i].isCheckmate ? 0 : null);
    } else if (e.lines.isNotEmpty && e.lines.first.mate != null) {
      final m = e.lines.first.mate!;
      whiteMates.add(white ? m : -m);
    } else {
      whiteMates.add(null);
    }
  }
  for (var i = 0; i < reviews.length; i++) {
    final before = winPct(i > 0 ? whiteCps[i - 1] : 15);
    final after = winPct(whiteCps[i]);
    reviews[i].accuracy =
        reviews[i].color == 'white' ? moveAccuracy(before, after) : moveAccuracy(100 - before, 100 - after);
  }

  final accuracy = gameAccuracy(whiteCps, whiteStarts: boards.first.turn == Side.white);
  final counts = <String, Map<String, int>>{'white': {}, 'black': {}};
  for (final r in reviews) {
    counts[r.color]![r.cls] = (counts[r.color]![r.cls] ?? 0) + 1;
  }

  return {
    'version': reviewVersion,
    'raw': evalsToJson(evals),
    'book_loaded': book.isNotEmpty,
    'start_fen': boards.first.fen,
    'moves': [for (final r in reviews) r.toJson()],
    'white_cps': whiteCps,
    'white_mates': whiteMates,
    'accuracy': {'white': accuracy.white, 'black': accuracy.black},
    'counts': counts,
  };
}

/// Re-grade a stored review with the current rules, without running the engine.
Map<String, dynamic> reclassify(String pgn, Map<String, dynamic> old, {Set<String> book = const {}}) {
  final data = buildReview(parseGame(pgn), evalsFromJson(old['raw'] as List), book: book);
  for (final k in const ['engine', 'nodes', 'multipv']) {
    data[k] = old[k];
  }
  return data;
}

/// EPDs of every named opening position in lichess-org/chess-openings TSV text
/// (columns `eco`, `name`, `pgn`). Used as the Book set for [buildReview].
Set<String> bookPositionsFromTsv(Iterable<String> tsvFiles) {
  final epds = <String>{};
  for (final text in tsvFiles) {
    final lines = text.split('\n');
    if (lines.isEmpty) continue;
    final header = lines.first.trim().split('\t');
    final col = header.indexOf('pgn');
    if (col < 0) continue;
    for (final line in lines.skip(1)) {
      final cells = line.trimRight().split('\t');
      if (cells.length <= col || cells[col].isEmpty) continue;
      Position pos = Chess.initial;
      for (final node in PgnGame.parsePgn(cells[col]).moves.mainline()) {
        final mv = pos.parseSan(node.san);
        if (mv == null) break;
        pos = pos.playUnchecked(mv);
        epds.add(epdOf(pos));
      }
    }
  }
  return epds;
}
