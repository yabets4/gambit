/// Lichess `/api/cloud-eval` client. From the engine spike.
///
/// One request at a time, 404 = not in the cloud, 429 = every caller backs off ~60 s.
library;

import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../importers.dart' show defaultUserAgent;
import 'uci.dart';

class CloudEval {
  const CloudEval(this.depth, this.lines);
  final int depth;
  final List<PvLine> lines;
}

class CloudEvalClient {
  CloudEvalClient({
    this.userAgent = defaultUserAgent,
    http.Client? client,
    this.backoff = const Duration(seconds: 60),
    Future<void> Function(Duration)? sleep,
  })  : _http = client ?? http.Client(),
        _sleep = sleep ?? Future<void>.delayed;

  final String userAgent;
  final Duration backoff;
  final http.Client _http;
  final Future<void> Function(Duration) _sleep;

  Future<void> _tail = Future.value();
  DateTime? _blockedUntil;

  /// Null on a miss (404), after one retry on 429, or on a network error.
  Future<CloudEval?> fetch(String fen, {int multiPv = 3}) {
    final c = Completer<CloudEval?>();
    _tail = _tail.then((_) async {
      try {
        c.complete(await _fetchOnce(fen, multiPv));
      } catch (_) {
        c.complete(null); // offline or a bad answer: fall back to the local engine
      }
    });
    return c.future;
  }

  Future<CloudEval?> _fetchOnce(String fen, int multiPv) async {
    for (var attempt = 0; attempt < 2; attempt++) {
      final wait = _blockedUntil?.difference(DateTime.now());
      if (wait != null && !wait.isNegative) await _sleep(wait);
      final r = await _http
          .get(Uri.https('lichess.org', '/api/cloud-eval', {'fen': fen, 'multiPv': '$multiPv'}),
              headers: {'User-Agent': userAgent, 'Accept': 'application/json'})
          .timeout(const Duration(seconds: 10));
      if (r.statusCode == 404) return null;
      if (r.statusCode == 429) {
        _blockedUntil = DateTime.now().add(backoff);
        continue;
      }
      if (r.statusCode != 200) return null;
      return parseCloudEval(jsonDecode(r.body) as Map<String, dynamic>);
    }
    return null;
  }

  void close() => _http.close();
}

/// `{"fen":..,"knodes":..,"depth":..,"pvs":[{"moves":"e2e4 e7e5","cp":20}|{"mate":3}]}`
CloudEval parseCloudEval(Map<String, dynamic> j) {
  final depth = (j['depth'] as num?)?.toInt() ?? 0;
  final knodes = (j['knodes'] as num?)?.toInt();
  var i = 1;
  return CloudEval(depth, [
    for (final p in (j['pvs'] as List? ?? const []).cast<Map<String, dynamic>>())
      PvLine(
        multiPv: i++,
        depth: depth,
        cp: (p['cp'] as num?)?.toInt(),
        mate: (p['mate'] as num?)?.toInt(),
        moves: (p['moves'] as String).split(' '),
        nodes: knodes == null ? null : knodes * 1000,
      ),
  ]);
}
