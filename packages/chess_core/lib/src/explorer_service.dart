/// Opening explorer: what strong players play in a position (Lichess explorer API).
/// Port of `hub/hub/explorer.py`.
///
/// masters: explorer.lichess.ovh/masters, open, OTB games of 2200+ players.
/// lichess: explorer.lichess.ovh/lichess, online games; needs a free Lichess token.
///
/// Results are cached in agent_cache for a week so browsing the move tree stays fast and polite.
library;

import 'dart:convert';

import 'package:dartchess/dartchess.dart';
import 'package:http/http.dart' as http;

import 'importers.dart' show defaultUserAgent;
import 'review.dart' show epdOf;
import 'store.dart';

const explorerTtl = 7 * 24 * 3600;

class ExplorerException implements Exception {
  ExplorerException(this.message);
  final String message;
  @override
  String toString() => message;
}

class ExplorerService {
  ExplorerService(this.db, {http.Client? client, this.userAgent = defaultUserAgent})
      : _http = client ?? http.Client();

  final GambitDb db;
  final http.Client _http;
  final String userAgent;

  Future<Map<String, dynamic>> lookup(String fen, {String source = 'masters', String? token}) async {
    if (source != 'masters' && source != 'lichess') throw ExplorerException('source must be masters or lichess');
    final Position pos;
    try {
      pos = Chess.fromSetup(Setup.parseFen(fen));
    } catch (e) {
      throw ExplorerException('bad FEN: $e');
    }
    final key = 'explorer:$source:${epdOf(pos)}'; // move counters do not change the stats
    final cached = db.cacheGet(key, maxAgeSeconds: explorerTtl);
    if (cached != null) return cached;

    final headers = {'User-Agent': userAgent};
    final params = <String, String>{'fen': pos.fen, 'moves': '12', 'topGames': '0'};
    if (source == 'lichess') {
      if (token == null || token.isEmpty) {
        throw ExplorerException('add a Lichess token in Settings to use the Lichess database');
      }
      headers['Authorization'] = 'Bearer $token';
      params.addAll({'speeds': 'blitz,rapid,classical', 'ratings': '1600,1800,2000,2200', 'recentGames': '0'});
    }
    final http.Response r;
    try {
      r = await _http
          .get(Uri.https('explorer.lichess.ovh', '/$source', params), headers: headers)
          .timeout(const Duration(seconds: 15));
    } catch (e) {
      throw ExplorerException('explorer unreachable: $e');
    }
    if (r.statusCode == 401) throw ExplorerException('Lichess refused the token: check it in Settings');
    if (r.statusCode == 429) throw ExplorerException('Lichess rate limit: wait a minute');
    if (r.statusCode >= 400) throw ExplorerException('explorer error ${r.statusCode}');
    final out = explorerResult(source, jsonDecode(r.body) as Map<String, dynamic>);
    db.cachePut(key, out);
    return out;
  }

  void close() => _http.close();
}

/// The explorer answer reduced to what the app shows.
Map<String, dynamic> explorerResult(String source, Map<String, dynamic> d) => {
      'source': source,
      'white': d['white'] ?? 0,
      'draws': d['draws'] ?? 0,
      'black': d['black'] ?? 0,
      'opening': (d['opening'] as Map<String, dynamic>?)?['name'],
      'moves': [
        for (final m in (d['moves'] as List? ?? const []).cast<Map<String, dynamic>>())
          if ((m['white'] as int) + (m['draws'] as int) + (m['black'] as int) > 0)
            {
              'san': m['san'],
              'uci': m['uci'],
              'white': m['white'],
              'draws': m['draws'],
              'black': m['black'],
              'rating': m['averageRating'],
            },
      ],
    };
