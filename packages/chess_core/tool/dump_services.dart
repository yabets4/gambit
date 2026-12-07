// Dump metrics, journal and openings for a database, to compare with the Python hub.
// Usage: dart run tool/dump_services.dart <db> <out.json>
import 'dart:convert';
import 'dart:io';

import 'package:chess_core/chess_core.dart';

void main(List<String> args) {
  final db = GambitDb.open(args[0]);
  final o = OpeningsService(db);
  final m = MetricsService(db);
  final out = {
    'metrics': m.compute(minGames: 3),
    'table': m.openingTable(),
    'journal': JournalService(db).entries(),
    'openings': {
      for (final r in db.select('SELECT id FROM repertoires'))
        '${r['id']}': {'detail': o.detail(r['id'] as int), 'coverage': o.coverage(r['id'] as int)},
    },
  };
  File(args[1]).writeAsStringSync(jsonEncode(out, toEncodable: (x) => x is Set ? x.toList() : '$x'));
  db.close();
}
