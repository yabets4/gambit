import 'package:chess_core/chess_core.dart';
import 'package:flutter/material.dart';

/// White's win chance over the game. Tap or drag to jump to a move.
class EvalGraph extends StatelessWidget {
  const EvalGraph({super.key, required this.analysis, required this.ply, required this.onSelect, this.height = 64});

  final GameAnalysis analysis;
  final int ply;
  final ValueChanged<int> onSelect;
  final double height;

  /// The graph in words: how the evaluation went and where the biggest swing was.
  static String summary(GameAnalysis a) {
    final cps = a.whiteCps;
    if (cps.length < 2) return 'Evaluation graph.';
    String pawns(int cp) => cp.abs() >= 1000
        ? (cp > 0 ? 'White winning' : 'Black winning')
        : '${cp >= 0 ? '+' : ''}${(cp / 100).toStringAsFixed(1)}';
    var swing = 0, at = 0;
    for (var i = 1; i < cps.length; i++) {
      final d = (cps[i].clamp(-1000, 1000) - cps[i - 1].clamp(-1000, 1000)).abs();
      if (d > swing) {
        swing = d;
        at = i;
      }
    }
    final mover = at.isOdd ? 'White' : 'Black';
    return 'Evaluation graph. It starts at ${pawns(cps.first)} and ends at ${pawns(cps.last)}. '
        'The biggest swing was after move ${(at + 1) ~/ 2}, played by $mover.';
  }

  @override
  Widget build(BuildContext context) {
    final n = analysis.whiteCps.length;
    void pick(Offset local, double width) {
      if (n == 0) return;
      onSelect(((local.dx / width) * n).round().clamp(0, n));
    }

    return Semantics(
      label: summary(analysis),
      child: LayoutBuilder(
        builder: (context, c) {
          return MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              onTapDown: (d) => pick(d.localPosition, c.maxWidth),
              onHorizontalDragUpdate: (d) => pick(d.localPosition, c.maxWidth),
              child: CustomPaint(size: Size(c.maxWidth, height), painter: _EvalPainter(analysis, ply)),
            ),
          );
        },
      ),
    );
  }
}

class _EvalPainter extends CustomPainter {
  _EvalPainter(this.a, this.ply);
  final GameAnalysis a;
  final int ply;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = const Color(0xFF151413));
    final values = [0.52, ...a.whiteCps.map(whiteWinChance)];
    if (values.length < 2) return;
    final dx = size.width / (values.length - 1);
    final path = Path()..moveTo(0, size.height);
    for (var i = 0; i < values.length; i++) {
      path.lineTo(i * dx, size.height * (1 - values[i]));
    }
    path
      ..lineTo(size.width, size.height)
      ..close();
    canvas.drawPath(path, Paint()..color = const Color(0xFFE8E6E3));
    canvas.drawLine(
      Offset(0, size.height / 2),
      Offset(size.width, size.height / 2),
      Paint()..color = const Color(0x66888888),
    );

    for (final m in a.moves) {
      final notable =
          m.cls == MoveClass.brilliant ||
          m.cls == MoveClass.great ||
          m.cls == MoveClass.mistake ||
          m.cls == MoveClass.miss ||
          m.cls == MoveClass.blunder;
      if (!notable) continue;
      final p = Offset(m.ply * dx, size.height * (1 - values[m.ply]));
      canvas.drawCircle(p, 4.5, Paint()..color = const Color(0xFF151413));
      canvas.drawCircle(p, 3.5, Paint()..color = Color(m.cls.argb));
    }
    final x = ply * dx;
    canvas.drawLine(
      Offset(x, 0),
      Offset(x, size.height),
      Paint()
        ..color = const Color(0xFF81B64C)
        ..strokeWidth = 2,
    );
  }

  @override
  bool shouldRepaint(_EvalPainter old) => old.ply != ply || old.a != a;
}

/// Vertical eval bar next to the board.
class EvalBar extends StatelessWidget {
  const EvalBar({super.key, required this.whiteChance, required this.flipped, required this.height, this.label});
  final double whiteChance;
  final bool flipped;
  final double height;
  final String? label;

  @override
  Widget build(BuildContext context) {
    final whiteAhead = whiteChance >= 0.5;
    return SizedBox(
      width: 16,
      height: height,
      child: Stack(
        children: [
          Container(color: const Color(0xFF403E3B)),
          AnimatedPositioned(
            duration: const Duration(milliseconds: 250),
            curve: Curves.easeOut,
            left: 0,
            right: 0,
            top: flipped ? 0 : null,
            bottom: flipped ? null : 0,
            height: height * whiteChance,
            child: Container(color: const Color(0xFFEDEDED)),
          ),
          if (label != null)
            Positioned(
              left: 0,
              right: 0,
              top: (whiteAhead == flipped) ? 4 : null,
              bottom: (whiteAhead == flipped) ? null : 4,
              child: Text(
                label!,
                textAlign: TextAlign.center,
                maxLines: 1,
                softWrap: false,
                textScaler: TextScaler.noScaling, // a 16 px bar; the graph and board labels say it in words
                style: TextStyle(
                  fontSize: 8,
                  fontWeight: FontWeight.w900,
                  color: whiteAhead ? const Color(0xFF333333) : const Color(0xFFEDEDED),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
