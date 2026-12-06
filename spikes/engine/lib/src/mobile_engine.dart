import 'dart:async';

import 'package:multistockfish/multistockfish.dart';

import 'position_eval.dart';

/// multistockfish (Android/iOS) wrapper. light flavor = SF19 + ~1 MB net.
class MobileEngine {
  MobileEngine._(this._sf, this.multiPv);
  final Stockfish _sf;
  final int multiPv;
  Future<void> _tail = Future.value();

  static Future<MobileEngine> start({
    StockfishFlavor flavor = StockfishFlavor.light,
    String? nnuePath,
    int multiPv = 3,
    int threads = 2,
    int hashMb = 32,
  }) async {
    final sf = await Stockfish.create(flavor: flavor, nnuePath: nnuePath);
    sf.stdin = 'setoption name Threads value $threads';
    sf.stdin = 'setoption name Hash value $hashMb';
    sf.stdin = 'setoption name MultiPV value $multiPv';
    return MobileEngine._(sf, multiPv);
  }

  /// Fixed node budget. FEN must be pre-validated (dartchess): bad FEN can
  /// kill the engine; the handle then ends in StockfishState.error.
  Future<PositionEval?> analyse(String fen, {required int nodes}) {
    final c = Completer<PositionEval?>();
    _tail = _tail.then((_) async {
      final col = EvalCollector(fen);
      final done = Completer<void>();
      final sub = _sf.stdout.listen((l) {
        if (col.feed(l) && !done.isCompleted) done.complete();
      });
      _sf.stdin = 'ucinewgame';
      _sf.stdin = 'position fen $fen';
      _sf.stdin = 'go nodes $nodes';
      try {
        await done.future.timeout(const Duration(seconds: 60));
        c.complete(col.result());
      } catch (e, s) {
        _sf.stdin = 'stop';
        c.completeError(e, s);
      } finally {
        await sub.cancel();
      }
    });
    return c.future;
  }

  Future<void> dispose() => _sf.dispose();
}
