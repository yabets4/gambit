import 'package:chess_core/chess_core.dart' show describePosition;
import 'package:chessground/chessground.dart';
import 'package:dartchess/dartchess.dart' show NormalMove;
import 'package:flutter/widgets.dart';

/// Gives a board a spoken description (pieces, side to move, last move) for screen readers.
/// Follows [controller] when given, so the label stays current as moves are played.
class BoardLabel extends StatelessWidget {
  const BoardLabel({super.key, this.fen, this.controller, this.note, required this.child})
    : assert(fen != null || controller != null);

  final String? fen;
  final ChessboardController? controller;

  /// Extra words after the position, e.g. the grade of the selected move.
  final String? note;
  final Widget child;

  static String label(String fen, {String? lastMove, String? note}) => [
    'Chess board.',
    describePosition(fen),
    if (lastMove != null) 'Last move $lastMove.',
    if (note != null && note.isNotEmpty) note,
  ].join(' ');

  @override
  Widget build(BuildContext context) {
    final c = controller;
    if (c == null)
      return Semantics(
        container: true,
        image: true,
        label: label(fen!, note: note),
        child: child,
      );
    return ListenableBuilder(
      listenable: c,
      builder: (_, child) {
        final m = c.lastMove;
        final last = m is NormalMove ? '${m.from.name} to ${m.to.name}' : null;
        return Semantics(
          container: true,
          label: label(c.fen, lastMove: last, note: note),
          child: child,
        );
      },
      child: child,
    );
  }
}
