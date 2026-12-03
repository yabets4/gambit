import 'package:chessground/chessground.dart';
import 'package:dartchess/dartchess.dart';
import 'package:flutter/material.dart';

import 'theme.dart';

/// Pick the board colours and piece set. Saved on this device; every board follows at once.
class BoardLookPicker extends StatelessWidget {
  const BoardLookPicker({super.key, required this.phone});
  final bool phone;

  // An Italian Game position: shows every piece type on both colours of square.
  static const _fen = 'r1bqk2r/pppp1ppp/2n2n2/2b1p3/2B1P3/2NP1N2/PPP2PPP/R1BQK2R b KQkq - 0 5';

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder(
      valueListenable: BoardLook.instance,
      builder: (context, look, _) {
        final s = boardSettings;
        final preview = StaticChessboard(
          size: phone ? 260 : 220,
          orientation: Side.white,
          fen: _fen,
          lastMove: NormalMove.fromUci('d2d3'),
          settings: StaticChessboardSettings(
            colorScheme: s.colorScheme,
            pieceAssets: s.pieceAssets,
            borderRadius: const BorderRadius.all(Radius.circular(8)),
          ),
        );
        final controls = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Pieces', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5)),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final e in pieceSets.entries)
              _Choice(
                selected: look.pieces == e.key,
                label: e.key,
                onTap: () => BoardLook.instance.set(pieces: e.key),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Image(image: e.value.assets[PieceKind.whiteKnight]!, width: 26, height: 26),
                  Image(image: e.value.assets[PieceKind.blackQueen]!, width: 26, height: 26),
                ]),
              ),
          ]),
          const SizedBox(height: 16),
          const Text('Board', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5)),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final e in boardThemes.entries)
              _Choice(
                selected: look.board == e.key,
                label: e.key,
                onTap: () => BoardLook.instance.set(board: e.key),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: SizedBox(
                    width: 52,
                    height: 26,
                    child: Row(children: [
                      for (var i = 0; i < 4; i++)
                        Expanded(
                          child: ColoredBox(
                            color: i.isEven ? e.value.lightSquare : e.value.darkSquare,
                            child: const SizedBox.expand(),
                          ),
                        ),
                    ]),
                  ),
                ),
              ),
          ]),
        ]);
        return Padding(
          padding: const EdgeInsets.all(16),
          child: phone
              ? Column(children: [preview, const SizedBox(height: 16), controls])
              : Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  preview,
                  const SizedBox(width: 20),
                  Expanded(child: controls),
                ]),
        );
      },
    );
  }
}

class _Choice extends StatelessWidget {
  const _Choice({required this.selected, required this.label, required this.onTap, required this.child});
  final bool selected;
  final String label;
  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) => Pressable(
        onTap: () {
          Haptics.tick();
          onTap();
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          padding: const EdgeInsets.fromLTRB(8, 6, 10, 6),
          decoration: BoxDecoration(
            color: selected ? Palette.brandDim.withValues(alpha: 0.6) : Palette.panelHi,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: selected ? Palette.brand : Palette.line, width: selected ? 1.2 : 0.5),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            child,
            const SizedBox(width: 8),
            Text(label, style: TextStyle(fontSize: 12.5, fontWeight: selected ? FontWeight.w700 : FontWeight.w500)),
          ]),
        ),
      );
}
