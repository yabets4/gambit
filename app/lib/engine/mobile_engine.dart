import 'dart:async';

import 'package:chess_core/chess_core.dart';
import 'package:multistockfish/multistockfish.dart';

/// Stockfish inside the app on Android (multistockfish: SF with a small embedded net).
/// Android forbids running downloaded programs, so the engine has to ship in the APK.
class MobileEngine implements UciEngine {
  MobileEngine._(this._sf);

  Stockfish _sf;
  Future<void> _tail = Future.value();
  int _multiPv = 0;

  static Future<MobileEngine> start({int threads = 2, int hashMb = 32}) async {
    final e = MobileEngine._(await _create(threads, hashMb));
    e._threads = threads;
    e._hash = hashMb;
    return e;
  }

  int _threads = 2, _hash = 32;

  static Future<Stockfish> _create(int threads, int hashMb) async {
    final sf = await Stockfish.create(flavor: StockfishFlavor.light);
    sf.stdin = 'setoption name Threads value $threads';
    sf.stdin = 'setoption name Hash value $hashMb';
    return sf;
  }

  @override
  String get name => 'Stockfish (phone)';

  @override
  Future<List<PvLine>> analyse(String fen, {required int nodes, int multiPv = 3}) {
    if (!isValidFen(fen)) throw FormatException('invalid FEN', fen);
    final c = Completer<List<PvLine>>();
    _tail = _tail.then((_) async {
      for (var attempt = 0; attempt < 2; attempt++) {
        try {
          if (_sf.state.value == StockfishState.error || _sf.state.value == StockfishState.disposed) {
            _sf = await _create(_threads, _hash); // the engine died: start a fresh one
            _multiPv = 0;
          }
          if (_multiPv != multiPv) {
            _sf.stdin = 'setoption name MultiPV value $multiPv';
            _multiPv = multiPv;
          }
          final col = EvalCollector();
          final done = Completer<void>();
          final sub = _sf.stdout.listen((l) {
            if (col.feed(l) && !done.isCompleted) done.complete();
          });
          _sf.stdin = 'position fen $fen';
          _sf.stdin = 'go nodes $nodes';
          try {
            await done.future.timeout(const Duration(minutes: 2));
          } finally {
            await sub.cancel();
          }
          c.complete(col.result());
          return;
        } catch (e, s) {
          try {
            _sf.stdin = 'stop';
          } catch (_) {}
          if (attempt == 1) c.completeError(e, s);
        }
      }
    });
    return c.future;
  }

  @override
  Future<void> dispose() async => _sf.dispose();
}
