/// UCI engine output: info-line parser and MultiPV collector. From the engine spike.
library;

/// One principal variation from a UCI `info` line (or a Lichess cloud eval).
class PvLine {
  const PvLine({required this.multiPv, required this.depth, this.cp, this.mate, required this.moves, this.nodes});

  final int multiPv;
  final int depth;

  /// Centipawns from the side to move. Null when [mate] is set.
  final int? cp;

  /// Moves to mate, signed from the side to move. Null when [cp] is set.
  final int? mate;

  /// Standard UCI moves (`e1g1` for castling).
  final List<String> moves;
  final int? nodes;
}

/// Parses `info depth 20 multipv 2 score cp 31 nodes N nps N pv e2e4 e7e5`.
/// Returns null for lines with no score+pv (currmove, string, bound-only).
PvLine? parseInfoLine(String line) {
  if (!line.startsWith('info ')) return null;
  final t = line.trim().split(RegExp(r'\s+'));
  int? depth, multiPv, cp, mate, nodes;
  var moves = <String>[];
  var bound = false;
  for (var i = 1; i < t.length; i++) {
    switch (t[i]) {
      case 'depth':
        depth = i + 1 < t.length ? int.tryParse(t[++i]) : null;
      case 'multipv':
        multiPv = i + 1 < t.length ? int.tryParse(t[++i]) : null;
      case 'nodes':
        nodes = i + 1 < t.length ? int.tryParse(t[++i]) : null;
      case 'score':
        if (i + 2 >= t.length) break;
        final kind = t[++i];
        final v = int.tryParse(t[++i]);
        if (kind == 'cp') cp = v;
        if (kind == 'mate') mate = v;
      case 'lowerbound' || 'upperbound':
        bound = true;
      case 'pv':
        moves = t.sublist(i + 1);
        i = t.length;
    }
  }
  if (bound || moves.isEmpty || (cp == null && mate == null) || depth == null) return null;
  return PvLine(multiPv: multiPv ?? 1, depth: depth, cp: cp, mate: mate, moves: moves, nodes: nodes);
}

/// Collects info lines until `bestmove`, keeping the deepest line per multipv slot.
class EvalCollector {
  final _slots = <int, PvLine>{};
  bool done = false;

  /// Feed one engine output line. Returns true once `bestmove` is seen.
  bool feed(String line) {
    if (line.startsWith('bestmove')) {
      done = true;
      return true;
    }
    final pv = parseInfoLine(line);
    if (pv != null) {
      final old = _slots[pv.multiPv];
      if (old == null || pv.depth >= old.depth) _slots[pv.multiPv] = pv;
    }
    return false;
  }

  List<PvLine> result() => [for (final k in _slots.keys.toList()..sort()) _slots[k]!];
}

/// Anything that can search a position: the desktop UCI process or the phone plugin.
abstract class UciEngine {
  String get name;

  /// Search [fen] (already validated) for [nodes] nodes with [multiPv] lines, best first.
  Future<List<PvLine>> analyse(String fen, {required int nodes, int multiPv = 3});

  Future<void> dispose();
}
