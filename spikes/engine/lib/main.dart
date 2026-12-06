import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shelf/shelf.dart';
import 'package:sqlite3/sqlite3.dart';

import 'src/cloud_eval.dart';
import 'src/desktop_uci.dart';
import 'src/mobile_engine.dart';
import 'src/position_eval.dart';

const fens = [
  'rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1',
  'r1bqkbnr/pppp1ppp/2n5/4p3/4P3/5N2/PPPP1PPP/RNBQKB1R w KQkq - 2 3',
  'r3k2r/pp1n1ppp/2p1pn2/q2p4/1bPP4/2N1PN2/PP1B1PPP/R2QKB1R w KQkq - 0 9',
];

void main() => runApp(const MaterialApp(home: SpikePage()));

class SpikePage extends StatefulWidget {
  const SpikePage({super.key});
  @override
  State<SpikePage> createState() => _S();
}

class _S extends State<SpikePage> {
  final log = <String>[];
  void add(String s) => setState(() => log.add(s));

  Future<void> run() async {
    // Touch every package so the toolchain links them.
    final db = sqlite3.openInMemory();
    add('sqlite ${sqlite3.version}');
    db.close();
    const FlutterSecureStorage();
    final _ = Pipeline().addMiddleware(logRequests());
    add('secure_storage + shelf linked');

    final cloud = CloudEvalClient(version: '0.0.1-spike');
    for (final f in fens) {
      add('cloud: ${await cloud.fetch(f)}');
    }
    if (Platform.isAndroid) {
      final e = await MobileEngine.start();
      for (final f in fens) {
        final sw = Stopwatch()..start();
        final r = await e.analyse(f, nodes: 200000);
        final n = r?.top.nodes ?? 0;
        add('local: $r  ${(n / (sw.elapsedMilliseconds / 1000)).round()} n/s');
      }
      await e.dispose();
    } else {
      final exe = Platform.environment['SF19_PATH'];
      if (exe == null) return add('set SF19_PATH for desktop engine');
      final e = DesktopUci(exe);
      for (final f in [...fens, 'bad fen']) {
        try {
          add('local: ${await e.analyse(f, nodes: 200000)}');
        } on FormatException catch (x) {
          add('rejected: ${x.message}');
        }
      }
      await e.dispose();
    }
  }

  @override
  Widget build(BuildContext c) => Scaffold(
        appBar: AppBar(title: const Text('engine spike')),
        floatingActionButton: FloatingActionButton(onPressed: run, child: const Icon(Icons.play_arrow)),
        body: ListView(children: [for (final l in log) ListTile(title: Text(l))]),
      );
}

typedef Unused = PositionEval;
