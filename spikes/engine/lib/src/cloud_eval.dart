import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'position_eval.dart';

/// Lichess `/api/cloud-eval` client. One request at a time, 404 = miss,
/// 429 = back off ~60 s (all callers wait), identifying User-Agent.
class CloudEvalClient {
  CloudEvalClient({
    required this.version,
    this.repoUrl = 'https://github.com/OWNER/gambit',
    http.Client? client,
    this.backoff = const Duration(seconds: 60),
    Future<void> Function(Duration)? sleep,
  })  : _http = client ?? http.Client(),
        _sleep = sleep ?? Future.delayed;

  final String version;
  final String repoUrl;
  final Duration backoff;
  final http.Client _http;
  final Future<void> Function(Duration) _sleep;

  String get userAgent => 'Gambit/$version (+$repoUrl)';

  // Serial queue: each call chains on the previous one.
  Future<void> _tail = Future.value();
  DateTime? _blockedUntil;

  /// Returns null on miss (404), after one retry on 429, or on network error.
  Future<PositionEval?> fetch(String fen, {int multiPv = 3}) {
    final c = Completer<PositionEval?>();
    _tail = _tail.then((_) async {
      try {
        c.complete(await _fetchOnce(fen, multiPv));
      } catch (e, s) {
        c.completeError(e, s);
      }
    });
    return c.future;
  }

  Future<PositionEval?> _fetchOnce(String fen, int multiPv) async {
    for (var attempt = 0; attempt < 2; attempt++) {
      final wait = _blockedUntil?.difference(DateTime.now());
      if (wait != null && !wait.isNegative) await _sleep(wait);
      final uri = Uri.https('lichess.org', '/api/cloud-eval', {
        'fen': fen,
        'multiPv': '$multiPv',
      });
      final r = await _http.get(uri, headers: {
        'User-Agent': userAgent,
        'Accept': 'application/json',
      });
      if (r.statusCode == 404) return null;
      if (r.statusCode == 429) {
        _blockedUntil = DateTime.now().add(backoff);
        continue;
      }
      if (r.statusCode != 200) return null;
      return parseCloudEval(fen, jsonDecode(r.body) as Map<String, dynamic>);
    }
    return null;
  }

  void close() => _http.close();
}

/// `{"fen":..,"knodes":..,"depth":..,"pvs":[{"moves":"e2e4 e7e5","cp":20}|{"mate":3}]}`
PositionEval parseCloudEval(String fen, Map<String, dynamic> j) {
  final depth = j['depth'] as int? ?? 0;
  final knodes = j['knodes'] as int?;
  final pvs = <PvLine>[];
  var i = 1;
  for (final p in (j['pvs'] as List).cast<Map<String, dynamic>>()) {
    pvs.add(PvLine(
      multiPv: i++,
      depth: depth,
      cp: p['cp'] as int?,
      mate: p['mate'] as int?,
      moves: (p['moves'] as String).split(' '),
      nodes: knodes == null ? null : knodes * 1000,
    ));
  }
  return PositionEval(fen, pvs, source: 'cloud');
}
