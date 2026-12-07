// Manual check: download, verify and unpack Stockfish into the folder given, then ask it for `uci`.
// Usage: dart run tool/try_download.dart <dir>
import 'dart:io';

import 'package:chess_core/chess_core.dart';

Future<void> main(List<String> args) async {
  final asset = stockfishAssetForHost()!;
  var last = -1;
  final exe = await downloadStockfish(asset, Directory(args[0]), consented: true, progress: (got, total) {
    final pct = got * 100 ~/ total;
    if (pct ~/ 10 != last) stdout.writeln('${last = pct ~/ 10}0%');
  });
  stdout.writeln('installed ${exe.path} (${exe.lengthSync()} bytes)');
  final e = UciProcess(exe.path);
  final lines = await e.analyse('rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1', nodes: 50000);
  stdout.writeln('best ${lines.first.moves.first} cp ${lines.first.cp}');
  await e.dispose();
}
