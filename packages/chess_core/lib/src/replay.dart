import 'dart:math' as math;

import 'package:dartchess/dartchess.dart';

/// Positions of a reviewed game: index 0 = start, index k = after k moves.
List<Position> replayPositions(String startFen, Iterable<String> ucis) {
  Position pos = Chess.fromSetup(Setup.parseFen(startFen));
  final out = <Position>[pos];
  for (final uci in ucis) {
    final move = Move.parse(uci);
    if (move == null || !pos.isLegal(move)) break;
    pos = pos.play(move);
    out.add(pos);
  }
  return out;
}

/// Win chance 0..1 for White from centipawns (Lichess curve, same as the hub).
double whiteWinChance(int cp) {
  final c = cp.clamp(-1000, 1000);
  return 1 / (1 + math.exp(-0.00368208 * c));
}
