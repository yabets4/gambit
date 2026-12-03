import 'dart:convert';
import 'dart:io';

import 'package:chess_core/chess_core.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

/// A hub that answers some endpoints, garbles one, and can drop off the network mid-pull.
class FlakyHub {
  final hits = <String>[];
  String? dropAt;       // throw a network error from this path on
  bool dropped = false;

  late final client = MockClient((req) async {
    final p = req.url.path;
    hits.add(p);
    if (dropped || p == dropAt) {
      dropped = true;
      throw const SocketException('PC went to sleep');
    }
    Object? body = switch (p) {
      '/api/openings' => {'repertoires': [], 'due': 0, 'new_lines': 0},
      '/api/status' => {'engine_available': true},
      '/api/games/openings' => 'not a map',              // garbled: must not stop the pull
      '/api/insights' => {'insights': null},
      '/api/puzzles/all' => {'puzzles': [], 'stats': {}},
      '/api/metrics' => {'total': null},
      '/api/journal' => {'entries': [], 'counts': {}},
      '/api/games' => {'total': 0, 'games': [], 'stats': {}},
      _ => null,
    };
    if (body == null) return http.Response('{"detail":"not found"}', 404);
    return http.Response(jsonEncode(body), 200);
  });
}

void main() {
  test('a part that fails to parse is skipped and the rest still downloads', () async {
    final hub = FlakyHub();
    final store = OfflineStore(MemoryStore());
    final c = HubClient(baseUrl: 'http://hub', client: hub.client, offline: store);
    await c.pull();
    expect(hub.hits, containsAll(['/api/insights', '/api/metrics', '/api/journal', '/api/games']));
    expect(await store.cacheGet('/api/journal?filter=all'), isNotNull);
    expect(c.lastSync, isNotNull);
  });

  test('losing the connection stops the pull quietly', () async {
    final hub = FlakyHub()..dropAt = '/api/insights';
    final store = OfflineStore(MemoryStore());
    final c = HubClient(baseUrl: 'http://hub', client: hub.client, offline: store);
    await c.pull();                                       // must not throw
    expect(hub.hits.where((p) => p == '/api/journal'), isEmpty);
    expect(c.lastSync, isNull);
    expect(await store.cacheGet('/api/status'), isNotNull, reason: 'parts before the drop are kept');
  });
}
