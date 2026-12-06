/// One principal variation from a UCI `info` line.
class PvLine {
  const PvLine({
    required this.multiPv,
    required this.depth,
    this.cp,
    this.mate,
    required this.moves,
    this.nodes,
    this.nps,
  });

  final int multiPv;
  final int depth;

  /// Centipawns from the side to move. Null when [mate] is set.
  final int? cp;

  /// Moves to mate, signed from the side to move. Null when [cp] is set.
  final int? mate;
  final List<String> moves;
  final int? nodes;
  final int? nps;

  String get best => moves.first;
}

/// Eval of one position: the deepest PV per multipv slot.
class PositionEval {
  PositionEval(this.fen, this.pvs, {this.source = 'local'});

  final String fen;
  final List<PvLine> pvs;

  /// `local` or `cloud`.
  final String source;

  PvLine get top => pvs.first;
  String get bestMove => top.best;
  int get depth => top.depth;

  @override
  String toString() => 'PositionEval($source d$depth ${pvs.map((p) => '${p.mate != null ? 'M${p.mate}' : p.cp}:${p.best}').join(' ')})';
}

/// Parses `info depth 20 multipv 2 score cp 31 nodes N nps N pv e2e4 e7e5`.
/// Returns null for lines with no score+pv (currmove, string, bound-only).
PvLine? parseInfoLine(String line) {
  if (!line.startsWith('info ')) return null;
  final t = line.split(RegExp(r'\s+'));
  int? depth, multiPv, cp, mate, nodes, nps;
  var moves = <String>[];
  var bound = false;
  for (var i = 1; i < t.length; i++) {
    switch (t[i]) {
      case 'depth':
        depth = int.tryParse(t[++i]);
      case 'multipv':
        multiPv = int.tryParse(t[++i]);
      case 'nodes':
        nodes = int.tryParse(t[++i]);
      case 'nps':
        nps = int.tryParse(t[++i]);
      case 'score':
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
  if (bound || moves.isEmpty || (cp == null && mate == null) || depth == null) {
    return null;
  }
  return PvLine(
    multiPv: multiPv ?? 1,
    depth: depth,
    cp: cp,
    mate: mate,
    moves: moves,
    nodes: nodes,
    nps: nps,
  );
}

/// Collects info lines until `bestmove`, keeps deepest line per multipv slot.
class EvalCollector {
  EvalCollector(this.fen);
  final String fen;
  final _slots = <int, PvLine>{};
  bool done = false;

  /// Feed one engine output line. Returns true once `bestmove` seen.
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

  PositionEval? result() {
    if (_slots.isEmpty) return null;
    final keys = _slots.keys.toList()..sort();
    return PositionEval(fen, [for (final k in keys) _slots[k]!]);
  }
}
