import 'dart:convert';
import 'dart:io';

import 'package:chess_core/chess_core.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

/// A fake hub with two puzzles that can be switched off to simulate the phone losing the PC.
class FakeHub {
  bool up = true;
  final results = <Map<String, dynamic>>[];

  Map<String, dynamic> puzzle(String id, String cls, int end) => {
        'id': id, 'game_id': 'g', 'ply': 21, 'fen': '8/8/8/8/8/8/8/K6k w - - 0 1', 'color': 'white',
        'played_san': 'Ka2', 'class': cls, 'solution_uci': 'a1b1', 'solution_san': 'Kb1',
        'line_san': ['Kb1'], 'is_new': true, 'opponent': 'x', 'end_time': end,
        'card': {'due': 0, 'stability': 0, 'difficulty': 0, 'reps': 0, 'lapses': 0, 'state': 0, 'last_review': null},
      };

  late final client = MockClient((req) async {
    if (!up) throw const SocketException('down');
    final path = req.url.path;
    if (path == '/api/puzzles/all') {
      return http.Response(jsonEncode({
        'puzzles': [puzzle('a#1', 'mistake', 200), puzzle('b#2', 'blunder', 100)],
        'stats': {'total': 2, 'new': 2, 'due': 0, 'learned': 0, 'solved_today': 0},
      }), 200);
    }
    if (path.endsWith('/result')) {
      results.add(jsonDecode(req.body) as Map<String, dynamic>);
      return http.Response(jsonEncode({'stats': {'total': 2}}), 200);
    }
    if (path == '/api/ping') return http.Response('{"ok": true}', 200);
    return http.Response('{}', 404);
  });
}

void main() {
  test('puzzles work offline and answers reach the PC later', () async {
    final hub = FakeHub();
    final client = HubClient(baseUrl: 'http://pc', client: hub.client, offline: OfflineStore(MemoryStore()));

    expect((await client.allPuzzles()).length, 2); // online: phone keeps a copy

    hub.up = false;
    final next = await client.nextPuzzle();
    expect(next.puzzle!.id, 'b#2', reason: 'blunders come first, same as the hub');

    await client.submitPuzzle('b#2', 3); // offline: queued
    expect(client.offline!.pending, 1);
    final after = await client.allPuzzles();
    expect(after.firstWhere((p) => p.id == 'b#2').lastRating, 3, reason: 'finished list shows it at once');
    expect((await client.nextPuzzle()).puzzle!.id, 'a#1', reason: 'a solved puzzle is not due again today');

    hub.up = true;
    await client.flushOutbox();
    expect(client.offline!.pending, 0);
    expect(hub.results.single['rating'], 3);
    expect(hub.results.single['event_id'], isNotNull, reason: 'the PC ignores a resend');
  });
}
