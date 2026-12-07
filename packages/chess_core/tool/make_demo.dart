// Builds the demo data the app offers before any account is set up ("Try with sample games"):
// three famous public-domain games, reviewed with Stockfish, as a merge bundle.
//
//   dart run tool/make_demo.dart <path to stockfish> [nodes]
//
// Output: assets/demo/demo.json (a bundle for importBundle).
import 'dart:convert';
import 'dart:io';

import 'package:chess_core/chess_core.dart';

const games = [
  (
    id: 'demo:opera',
    white: 'Paul Morphy',
    black: 'Duke Karl / Count Isouard',
    result: '1-0',
    end: 1858,
    event: 'Paris Opera, 1858',
    pgn: '1. e4 e5 2. Nf3 d6 3. d4 Bg4 4. dxe5 Bxf3 5. Qxf3 dxe5 6. Bc4 Nf6 7. Qb3 Qe7 8. Nc3 c6 9. Bg5 b5 '
        '10. Nxb5 cxb5 11. Bxb5+ Nbd7 12. O-O-O Rd8 13. Rxd7 Rxd7 14. Rd1 Qe6 15. Bxd7+ Nxd7 16. Qb8+ Nxb8 17. Rd8# 1-0',
  ),
  (
    id: 'demo:immortal',
    white: 'Adolf Anderssen',
    black: 'Lionel Kieseritzky',
    result: '1-0',
    end: 1851,
    event: 'London, 1851 (the Immortal Game)',
    pgn: '1. e4 e5 2. f4 exf4 3. Bc4 Qh4+ 4. Kf1 b5 5. Bxb5 Nf6 6. Nf3 Qh6 7. d3 Nh5 8. Nh4 Qg5 9. Nf5 c6 '
        '10. g4 Nf6 11. Rg1 cxb5 12. h4 Qg6 13. h5 Qg5 14. Qf3 Ng8 15. Bxf4 Qf6 16. Nc3 Bc5 17. Nd5 Qxb2 '
        '18. Bd6 Bxg1 19. e5 Qxa1+ 20. Ke2 Na6 21. Nxg7+ Kd8 22. Qf6+ Nxf6 23. Be7# 1-0',
  ),
  (
    id: 'demo:evergreen',
    white: 'Adolf Anderssen',
    black: 'Jean Dufresne',
    result: '1-0',
    end: 1852,
    event: 'Berlin, 1852 (the Evergreen Game)',
    pgn: '1. e4 e5 2. Nf3 Nc6 3. Bc4 Bc5 4. b4 Bxb4 5. c3 Ba5 6. d4 exd4 7. O-O d3 8. Qb3 Qf6 9. e5 Qg6 '
        '10. Re1 Nge7 11. Ba3 b5 12. Qxb5 Rb8 13. Qa4 Bb6 14. Nbd2 Bb7 15. Ne4 Qf5 16. Bxd3 Qh5 17. Nf6+ gxf6 '
        '18. exf6 Rg8 19. Rad1 Qxf3 20. Rxe7+ Nxe7 21. Qxd7+ Kxd7 22. Bf5+ Ke8 23. Bd7+ Kf8 24. Bxe7# 1-0',
  ),
];

Future<void> main(List<String> args) async {
  if (args.isEmpty) {
    stderr.writeln('usage: dart run tool/make_demo.dart <stockfish> [nodes]');
    exit(2);
  }
  final nodes = args.length > 1 ? int.parse(args[1]) : 1000000;
  final db = GambitDb.memory()..saveSettings({'review_nodes': nodes});
  final engine = EngineService(db, local: UciProcess(args.first, threads: 4, hashMb: 256), useCloud: false);
  final jobs = JobQueue(db, engine: engine);
  final book = <String>{};
  for (final f in ['a', 'b', 'c', 'd', 'e']) {
    book.addAll(bookPositionsFromTsv([File('assets/openings/$f.tsv').readAsStringSync()]));
  }
  db.upsertGames([
    for (final g in games)
      {
        'id': g.id, 'site': 'demo', 'url': null,
        'pgn': '[Event "${g.event}"]\n[White "${g.white}"]\n[Black "${g.black}"]\n[Result "${g.result}"]\n\n${g.pgn}',
        'white': g.white, 'black': g.black, 'white_elo': null, 'black_elo': null, 'result': g.result, 'user_color': 'white',
        'time_class': 'classical', 'time_control': null,
        // the year as a timestamp: they sort oldest last, newest first, and show as their real year
        'end_time': DateTime.utc(g.end, 6, 1).millisecondsSinceEpoch ~/ 1000,
        'eco': null, 'opening': null, 'site_acc_white': null, 'site_acc_black': null,
      },
  ]);
  final job = JobQueue(db, engine: engine, book: () => book);
  for (final g in games) {
    stdout.writeln('reviewing ${g.event}…');
    job.enqueue('analyze', g.id);
  }
  await job.idle();
  for (final g in games) {
    final a = db.getAnalysis(g.id);
    if (a == null) throw StateError('no review for ${g.id}: ${db.recentJobs(5).map((j) => j['message']).join('; ')}');
    stdout.writeln('${g.id}: accuracy ${a['accuracy']}');
  }
  final bundle = exportBundle(db);
  final out = File('assets/demo/demo.json')..createSync(recursive: true);
  out.writeAsStringSync(jsonEncode(bundle));
  stdout.writeln('wrote ${out.path} (${out.lengthSync() ~/ 1024} KB)');
  await jobs.dispose();
  await job.dispose();
  await engine.dispose();
  db.close();
}
