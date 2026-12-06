import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dartchess/dartchess.dart';

import 'position_eval.dart';

/// True if dartchess accepts [fen] as a legal position. SF19 exits on a bad
/// FEN, so every FEN goes through this before reaching the engine.
bool isValidFen(String fen) {
  try {
    Chess.fromSetup(Setup.parseFen(fen));
    return true;
  } catch (_) {
    return false;
  }
}

class EngineCrashed implements Exception {
  @override
  String toString() => 'EngineCrashed';
}

/// UCI subprocess wrapper (SF19 universal binary on Windows/Linux).
/// Serial jobs; auto-restarts if the process dies mid-job or between jobs.
class DesktopUci {
  DesktopUci(this.exePath, {this.threads = 2, this.hashMb = 64, this.multiPv = 3});

  final String exePath;
  final int threads, hashMb, multiPv;

  Process? _p;
  StreamSubscription<String>? _sub;
  StreamController<String>? _lines;
  int restarts = 0;
  Future<void> _tail = Future.value();

  Future<void> _start() async {
    final p = await Process.start(exePath, const []);
    _p = p;
    final lines = StreamController<String>.broadcast();
    _lines = lines;
    _sub = p.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(lines.add, onDone: () {
      if (identical(_p, p)) _p = null;
      lines.close();
    });
    p.stderr.drain<void>();
    _send('uci');
    await _waitFor('uciok');
    _send('setoption name Threads value $threads');
    _send('setoption name Hash value $hashMb');
    _send('setoption name MultiPV value $multiPv');
    _send('isready');
    await _waitFor('readyok');
  }

  void _send(String s) => _p?.stdin.writeln(s);

  Future<void> _waitFor(String prefix, {Duration timeout = const Duration(seconds: 10)}) async {
    final l = _lines!;
    try {
      await l.stream.firstWhere((x) => x.startsWith(prefix)).timeout(timeout);
    } on StateError {
      throw EngineCrashed();
    }
  }

  Future<void> _ensure() async {
    if (_p == null) {
      if (_lines != null) restarts++;
      await _sub?.cancel();
      await _start();
    }
  }

  /// Evaluate [fen] with MultiPV, either fixed [nodes] or [movetime].
  /// Retries once after restart if the process died. Throws [FormatException]
  /// for an invalid FEN (engine never sees it).
  Future<PositionEval?> analyse(String fen, {int? nodes, Duration? movetime}) {
    if (!isValidFen(fen)) throw FormatException('invalid FEN', fen);
    final c = Completer<PositionEval?>();
    _tail = _tail.then((_) async {
      for (var attempt = 0; attempt < 2; attempt++) {
        try {
          await _ensure();
          final col = EvalCollector(fen);
          final done = Completer<void>();
          final l = _lines!;
          final sub = l.stream.listen((x) {
            if (col.feed(x) && !done.isCompleted) done.complete();
          }, onDone: () {
            if (!done.isCompleted) done.completeError(EngineCrashed());
          });
          _send('ucinewgame');
          _send('position fen $fen');
          _send(nodes != null
              ? 'go nodes $nodes'
              : 'go movetime ${(movetime ?? const Duration(seconds: 1)).inMilliseconds}');
          try {
            await done.future;
          } finally {
            await sub.cancel();
          }
          c.complete(col.result());
          return;
        } on EngineCrashed {
          _p?.kill();
          _p = null;
          if (attempt == 1) c.completeError(EngineCrashed());
        }
      }
    });
    return c.future;
  }

  Future<void> dispose() async {
    _send('quit');
    await _p?.exitCode.timeout(const Duration(seconds: 2), onTimeout: () {
      _p?.kill();
      return -1;
    });
    await _sub?.cancel();
    _p = null;
  }
}
