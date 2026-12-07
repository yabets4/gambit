/// Import the user's own games from chess.com and Lichess (public APIs, no login).
///
/// Port of `hub/hub/importers.py`. Requests go one at a time, with one polite retry after
/// HTTP 429, as both sites ask. Each game is a map with the same keys as the `games` table.
library;

import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

/// Default User-Agent. Both sites ask for an app name and a way to reach its author.
const defaultUserAgent = 'Gambit/1.0 (+https://github.com/yabets4/gambit)';

typedef Progress = void Function(String message);

class ImportException implements Exception {
  ImportException(this.message);
  final String message;
  @override
  String toString() => message;
}

class GameImporter {
  GameImporter({http.Client? client, this.userAgent = defaultUserAgent, Future<void> Function(Duration)? sleep})
      : _http = client ?? http.Client(),
        _sleep = sleep ?? Future<void>.delayed;

  final http.Client _http;
  final String userAgent;
  final Future<void> Function(Duration) _sleep;

  Map<String, String> get _headers => {'User-Agent': userAgent};

  /// GET with one retry after a 61 s wait on HTTP 429.
  Future<http.Response> _get(Uri url, {Map<String, String> headers = const {}}) async {
    for (var attempt = 0; attempt < 2; attempt++) {
      final r = await _http.get(url, headers: {..._headers, ...headers}).timeout(const Duration(seconds: 60));
      if (r.statusCode == 429 && attempt == 0) {
        await _sleep(const Duration(seconds: 61));
        continue;
      }
      if (r.statusCode == 404) throw ImportException('not found: $url (check the username)');
      if (r.statusCode >= 400) throw ImportException('HTTP ${r.statusCode} from ${url.host}');
      return r;
    }
    throw ImportException('${url.host} keeps refusing requests (rate limit); try again in a few minutes');
  }

  // ---------------- chess.com ----------------

  /// Games that ended after [since] (unix seconds). Archives are fetched one at a time.
  Stream<Map<String, dynamic>> chesscomGames(String username, int since, Progress progress) async* {
    final user = username.toLowerCase();
    final archives = ((jsonDecode((await _get(Uri.parse('https://api.chess.com/pub/player/$user/games/archives'))).body)
            as Map)['archives'] as List)
        .cast<String>();
    for (var i = 0; i < archives.length; i++) {
      final url = archives[i];
      final parts = url.replaceAll(RegExp(r'/+$'), '').split('/');
      final y = int.parse(parts[parts.length - 2]), m = int.parse(parts.last);
      // Skip whole months that ended before `since`.
      final monthEnd = DateTime(m == 12 ? y + 1 : y, m == 12 ? 1 : m + 1).millisecondsSinceEpoch ~/ 1000;
      if (monthEnd < since) continue;
      progress('chess.com archive $y-${m.toString().padLeft(2, '0')} (${i + 1}/${archives.length})');
      final games = ((jsonDecode((await _get(Uri.parse(url))).body) as Map)['games'] as List? ?? const [])
          .cast<Map<String, dynamic>>();
      for (final g in games) {
        final row = chesscomRow(g, user);
        if (row != null && (row['end_time'] as int) > since) yield row;
      }
    }
  }

  // ---------------- Lichess ----------------

  /// Games after [since] (unix seconds), streamed as NDJSON.
  Stream<Map<String, dynamic>> lichessGames(String username, int since, Progress progress, {String? token}) async* {
    final params = {
      'pgnInJson': 'true',
      'clocks': 'true',
      'opening': 'true',
      'accuracy': 'true',
      'evals': 'false',
      'perfType': 'ultraBullet,bullet,blitz,rapid,classical,correspondence',
      if (since > 0) 'since': '${since * 1000 + 1}',
    };
    progress('Lichess export');
    final req = http.Request('GET', Uri.https('lichess.org', '/api/games/user/$username', params))
      ..headers.addAll({..._headers, 'Accept': 'application/x-ndjson', if (token != null && token.isNotEmpty) 'Authorization': 'Bearer $token'});
    final res = await _http.send(req).timeout(const Duration(seconds: 120));
    if (res.statusCode == 429) throw ImportException('Lichess rate limit hit; try again in a minute');
    if (res.statusCode == 404) throw ImportException('Lichess user $username not found');
    if (res.statusCode >= 400) throw ImportException('HTTP ${res.statusCode} from lichess.org');
    var n = 0;
    await for (final line in res.stream.transform(utf8.decoder).transform(const LineSplitter())) {
      if (line.trim().isEmpty) continue;
      final row = lichessRow(jsonDecode(line) as Map<String, dynamic>, username);
      if (row == null) continue;
      n++;
      if (n % 50 == 0) progress('Lichess export: $n games');
      yield row;
    }
  }

  void close() => _http.close();
}

// ---------------- row mapping (pure, tested) ----------------

String? pgnHeader(String pgn, String name) {
  final tag = '[$name "';
  final start = pgn.indexOf(tag);
  if (start < 0) return null;
  final from = start + tag.length;
  final end = pgn.indexOf('"]', from);
  return end > from ? pgn.substring(from, end) : null;
}

String _chesscomResult(String white, String black) {
  if (white == 'win') return '1-0';
  if (black == 'win') return '0-1';
  return '1/2-1/2';
}

/// One chess.com archive game as a `games` row, or null if it is not standard chess.
Map<String, dynamic>? chesscomRow(Map<String, dynamic> g, String userLower) {
  final pgn = g['pgn'] as String?;
  if (g['rules'] != 'chess' || pgn == null || pgn.isEmpty) return null;
  final w = g['white'] as Map<String, dynamic>, b = g['black'] as Map<String, dynamic>;
  final acc = g['accuracies'] as Map<String, dynamic>? ?? const {};
  final wName = w['username'] as String, bName = b['username'] as String;
  final ecoUrl = pgnHeader(pgn, 'ECOUrl') ?? '';
  final url = g['url'] as String;
  return {
    'id': 'chesscom:${url.replaceAll(RegExp(r'/+$'), '').split('/').last}',
    'site': 'chesscom',
    'url': url,
    'pgn': pgn,
    'white': wName,
    'black': bName,
    'white_elo': w['rating'],
    'black_elo': b['rating'],
    'result': _chesscomResult(w['result'] as String? ?? '', b['result'] as String? ?? ''),
    'user_color': wName.toLowerCase() == userLower ? 'white' : (bName.toLowerCase() == userLower ? 'black' : null),
    'time_class': g['time_class'],
    'time_control': g['time_control'],
    'end_time': (g['end_time'] as num?)?.toInt() ?? 0,
    'eco': pgnHeader(pgn, 'ECO'),
    'opening': ecoUrl.isEmpty ? null : ecoUrl.split('/').last.replaceAll('-', ' '),
    'site_acc_white': (acc['white'] as num?)?.toDouble(),
    'site_acc_black': (acc['black'] as num?)?.toDouble(),
  };
}

/// One Lichess export line as a `games` row, or null if it is not standard chess.
Map<String, dynamic>? lichessRow(Map<String, dynamic> g, String username) {
  final pgn = g['pgn'] as String?;
  if (g['variant'] != 'standard' || pgn == null || pgn.isEmpty) return null;
  final players = g['players'] as Map<String, dynamic>? ?? const {};
  final w = players['white'] as Map<String, dynamic>? ?? const {};
  final b = players['black'] as Map<String, dynamic>? ?? const {};
  String name(Map<String, dynamic> p) =>
      (p['user'] as Map<String, dynamic>?)?['name'] as String? ?? (p['aiLevel'] != null ? 'AI' : '?');
  final wName = name(w), bName = name(b);
  final winner = g['winner'];
  final clock = g['clock'] as Map<String, dynamic>?;
  final opening = g['opening'] as Map<String, dynamic>?;
  final u = username.toLowerCase();
  return {
    'id': 'lichess:${g['id']}',
    'site': 'lichess',
    'url': 'https://lichess.org/${g['id']}',
    'pgn': pgn,
    'white': wName,
    'black': bName,
    'white_elo': w['rating'],
    'black_elo': b['rating'],
    'result': winner == 'white' ? '1-0' : winner == 'black' ? '0-1' : '1/2-1/2',
    'user_color': wName.toLowerCase() == u ? 'white' : (bName.toLowerCase() == u ? 'black' : null),
    'time_class': g['speed'],
    'time_control': clock == null ? null : '${clock['initial']}+${clock['increment']}',
    'end_time': ((g['lastMoveAt'] ?? g['createdAt'] ?? 0) as num).toInt() ~/ 1000,
    'eco': opening?['eco'],
    'opening': opening?['name'],
    'site_acc_white': ((w['analysis'] as Map<String, dynamic>?)?['accuracy'] as num?)?.toDouble(),
    'site_acc_black': ((b['analysis'] as Map<String, dynamic>?)?['accuracy'] as num?)?.toDouble(),
  };
}
