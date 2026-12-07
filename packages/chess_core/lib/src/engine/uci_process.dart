/// Stockfish (or any UCI engine) as a subprocess, for Windows and Linux. From the engine spike.
///
/// Jobs run one at a time. If the process dies mid-job it is restarted and the job retried once.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dartchess/dartchess.dart';

import 'uci.dart';

/// True if dartchess accepts [fen] as a legal position. Stockfish exits on a bad FEN, so every
/// FEN goes through this before reaching the engine.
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
  String toString() => 'the chess engine stopped unexpectedly';
}

class UciProcess implements UciEngine {
  UciProcess(this.exePath, {this.threads = 2, this.hashMb = 64});

  final String exePath;
  final int threads, hashMb;

  @override
  String get name => 'Stockfish';

  Process? _p;
  StreamController<String>? _lines;
  int _multiPv = 0;
  int restarts = 0;
  Future<void> _tail = Future.value();

  Future<void> _start() async {
    final p = await Process.start(exePath, const []);
    _p = p;
    _multiPv = 0;
    final lines = StreamController<String>.broadcast();
    _lines = lines;
    p.stdout.transform(utf8.decoder).transform(const LineSplitter()).listen(lines.add, onDone: () {
      if (identical(_p, p)) _p = null;
      lines.close();
    });
    p.stderr.drain<void>();
    _send('uci');
    await _waitFor('uciok');
    _send('setoption name Threads value $threads');
    _send('setoption name Hash value $hashMb');
    _send('isready');
    await _waitFor('readyok');
  }

  void _send(String s) => _p?.stdin.writeln(s);

  Future<void> _waitFor(String prefix, {Duration timeout = const Duration(seconds: 10)}) async {
    try {
      await _lines!.stream.firstWhere((x) => x.startsWith(prefix)).timeout(timeout);
    } on StateError {
      throw EngineCrashed();
    } on TimeoutException {
      throw EngineCrashed();
    }
  }

  Future<void> _ensure() async {
    if (_p != null) return;
    if (_lines != null) restarts++;
    await _start();
  }

  @override
  Future<List<PvLine>> analyse(String fen, {required int nodes, int multiPv = 3}) {
    if (!isValidFen(fen)) throw FormatException('invalid FEN', fen);
    final c = Completer<List<PvLine>>();
    _tail = _tail.then((_) async {
      for (var attempt = 0; attempt < 2; attempt++) {
        try {
          await _ensure();
          if (_multiPv != multiPv) {
            _send('setoption name MultiPV value $multiPv');
            _multiPv = multiPv;
          }
          final col = EvalCollector();
          final done = Completer<void>();
          final sub = _lines!.stream.listen((x) {
            if (col.feed(x) && !done.isCompleted) done.complete();
          }, onDone: () {
            if (!done.isCompleted) done.completeError(EngineCrashed());
          });
          _send('position fen $fen');
          _send('go nodes $nodes');
          try {
            await done.future.timeout(const Duration(minutes: 2), onTimeout: () => throw EngineCrashed());
          } finally {
            await sub.cancel();
          }
          c.complete(col.result());
          return;
        } on EngineCrashed catch (e, s) {
          _p?.kill();
          _p = null;
          if (attempt == 1) c.completeError(e, s);
        } catch (e, s) {
          c.completeError(e, s);
          return;
        }
      }
    });
    return c.future;
  }

  @override
  Future<void> dispose() async {
    final p = _p;
    if (p == null) return;
    _send('quit');
    await p.exitCode.timeout(const Duration(seconds: 2), onTimeout: () {
      p.kill();
      return -1;
    });
    _p = null;
  }
}
