// Parity check: Dart review grading vs the Python hub, on real stored games.
//
//   hub:        .venv\Scripts\python tools\export_parity.py C:\tmp\parity.json
//   chess_core: dart run tool/parity_review.dart C:\tmp\parity.json
//
// Every move's class, SAN, best move and lines, sacrifice size and expected points must match,
// plus the eval graph and game accuracy. Exits 1 on any mismatch. The Python hub is archived
// only after this passes on the full game set.
import 'dart:convert';
import 'dart:io';

import 'package:chess_core/chess_core.dart';

const epTolerance = 1e-3;
const accTolerance = 0.11;

void main(List<String> args) {
  if (args.isEmpty) {
    stderr.writeln('usage: dart run tool/parity_review.dart EXPORT.json [--verbose]');
    exit(2);
  }
  final verbose = args.contains('--verbose');
  final data = jsonDecode(File(args.first).readAsStringSync()) as Map<String, dynamic>;
  final book = (data['book'] as List).cast<String>().toSet();
  final games = (data['games'] as List).cast<Map<String, dynamic>>();

  var badGames = 0, moves = 0, badMoves = 0;
  final byField = <String, int>{};
  final classDiffs = <String, int>{};

  for (final g in games) {
    final problems = <String>[];
    void bad(String field, String detail) {
      byField[field] = (byField[field] ?? 0) + 1;
      problems.add('$field: $detail');
    }

    Map<String, dynamic> got;
    try {
      got = reclassify(g['pgn'] as String, {'raw': g['raw']}, book: book);
    } catch (e) {
      bad('error', '$e');
      badGames++;
      stdout.writeln('${g['id']}: ${problems.join('; ')}');
      continue;
    }
    final want = g['expected'] as Map<String, dynamic>;
    final wm = (want['moves'] as List).cast<Map<String, dynamic>>();
    final gm = (got['moves'] as List).cast<Map<String, dynamic>>();
    if (wm.length != gm.length) bad('moves', 'count ${gm.length} vs ${wm.length}');

    for (var i = 0; i < wm.length && i < gm.length; i++) {
      moves++;
      final w = wm[i], d = gm[i];
      var moveBad = false;
      void field(String k, bool same) {
        if (!same) {
          moveBad = true;
          bad(k, 'ply ${w['ply']} ${w['san']}: dart=${d[k]} python=${w[k]}');
        }
      }

      for (final k in const ['san', 'uci', 'fen_before', 'best_uci', 'best_san', 'sacrifice', 'color']) {
        field(k, d[k] == w[k]);
      }
      field('best_pv_san', _listEq(d['best_pv_san'], w['best_pv_san']));
      field('reply_pv_san', _listEq(d['reply_pv_san'], w['reply_pv_san']));
      for (final k in const ['ep_loss', 'ep_best', 'ep_played']) {
        field(k, ((d[k] as num) - (w[k] as num)).abs() <= epTolerance);
      }
      field('accuracy', ((d['accuracy'] as num) - (w['accuracy'] as num)).abs() <= accTolerance);
      if (d['class'] != w['class']) {
        classDiffs['${w['class']} -> ${d['class']}'] = (classDiffs['${w['class']} -> ${d['class']}'] ?? 0) + 1;
      }
      field('class', d['class'] == w['class']);
      if (moveBad) badMoves++;
    }

    if (!_listEq(got['white_cps'], want['white_cps'])) bad('white_cps', 'differ');
    if (!_listEq(got['white_mates'], want['white_mates'])) bad('white_mates', 'differ');
    for (final side in const ['white', 'black']) {
      final a = (got['accuracy'] as Map)[side] as num?, b = (want['accuracy'] as Map)[side] as num?;
      if ((a == null) != (b == null) || (a != null && (a - b!).abs() > accTolerance)) {
        bad('game_accuracy', '$side dart=$a python=$b');
      }
    }
    if (problems.isNotEmpty) {
      badGames++;
      stdout.writeln('${g['id']}: ${problems.length} differences');
      for (final p in problems.take(verbose ? problems.length : 5)) {
        stdout.writeln('  $p');
      }
    }
  }

  stdout.writeln('\n${games.length} games, $moves moves, book ${book.length} positions');
  stdout.writeln('games with differences: $badGames, moves with differences: $badMoves');
  if (byField.isNotEmpty) stdout.writeln('by field: $byField');
  if (classDiffs.isNotEmpty) stdout.writeln('class changes (python -> dart): $classDiffs');
  stdout.writeln(badGames == 0 ? 'PARITY OK' : 'PARITY FAILED');
  exit(badGames == 0 ? 0 : 1);
}

bool _listEq(Object? a, Object? b) {
  if (a is! List || b is! List || a.length != b.length) return a == b;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
