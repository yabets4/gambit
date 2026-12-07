import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'gambit.dart';
import 'journal.dart';
import 'metrics.dart';
import 'models.dart';
import 'offline.dart';
import 'openings.dart';

class HubException implements Exception {
  HubException(this.statusCode, this.message);
  final int statusCode;
  final String message;
  @override
  String toString() => 'Hub error $statusCode: $message';
}

/// Talks to the PC hub. Same client on desktop (localhost) and phone (LAN/Tailscale + token).
///
/// With an [offline] store (the phone) it also keeps working when the PC is unreachable:
///  * every cacheable GET is saved and served from disk when the hub does not answer;
///  * training answers and repertoire edits are queued and replayed, in order, once it answers;
///  * [nextTrain] picks lines from the cached repertoires and schedules cards locally.
class HubClient {
  HubClient({required this.baseUrl, this.token, http.Client? client, this.offline}) : _http = client ?? http.Client();

  final String baseUrl;
  final String? token;
  final http.Client _http;
  final OfflineStore? offline;

  Map<String, String> get _headers => {
        'Content-Type': 'application/json',
        // The hub refuses same-PC writes without this header, so other websites can't send them.
        'X-Gambit-Client': 'gambit-app',
        if (token != null && token!.isNotEmpty) 'X-Hub-Token': token!,
      };

  Uri _u(String path, [Map<String, String>? q]) =>
      Uri.parse('${baseUrl.replaceAll(RegExp(r'/+$'), '')}$path').replace(queryParameters: q);

  // ---------------- connection state ----------------

  DateTime _offlineUntil = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime? _lastPull;
  DateTime? lastSync;
  final _changes = StreamController<void>.broadcast();

  /// Fires when the online/offline state, the outbox or the last sync time changes.
  Stream<void> get changes => _changes.stream;

  /// True for a short while after a request failed to reach the hub.
  bool get isOffline => DateTime.now().isBefore(_offlineUntil);

  /// Writes waiting for the hub.
  int get pendingChanges => offline?.pending ?? 0;

  void _emit() {
    if (!_changes.isClosed) _changes.add(null);
  }

  void _markOffline() {
    final was = isOffline;
    _offlineUntil = DateTime.now().add(const Duration(seconds: 20));
    if (!was) _emit();
  }

  void _markOnline() {
    final was = isOffline;
    _offlineUntil = DateTime.fromMillisecondsSinceEpoch(0);
    if (was) _emit();
  }

  /// The hub was not reached (timeout, no route, refused). Not an answer like 404.
  static bool isNetworkError(Object e) => e is! HubException && e is! FormatException;

  Future<dynamic> _send(Future<http.Response> req, {Duration timeout = const Duration(seconds: 180)}) async {
    final http.Response r;
    try {
      r = await req.timeout(timeout);
    } catch (e) {
      if (isNetworkError(e)) _markOffline();
      rethrow;
    }
    _markOnline();
    if (r.statusCode >= 400) {
      String msg = r.body;
      try {
        msg = (jsonDecode(r.body) as Map<String, dynamic>)['detail'].toString();
      } catch (_) {}
      throw HubException(r.statusCode, msg);
    }
    return jsonDecode(utf8.decode(r.bodyBytes));
  }

  // ---------------- cached reads ----------------

  /// Answers that must be live (or hold secrets) are never cached.
  static bool _cacheable(String path) =>
      !(path == '/api/ping' ||
          path == '/api/jobs' ||
          path == '/api/explorer' ||
          path == '/api/openings/next' ||
          path.startsWith('/api/puzzles') ||
          path.startsWith('/api/gambit') ||
          path.startsWith('/api/pair') ||
          path == '/api/export' ||
          path.startsWith('/api/devices'));

  static String _key(String path, [Map<String, String>? q]) {
    if (q == null || q.isEmpty) return path;
    final keys = q.keys.toList()..sort();
    return '$path?${[for (final k in keys) '$k=${q[k]}'].join('&')}';
  }

  Future<dynamic> _get(String path, [Map<String, String>? q]) async {
    final store = offline;
    final key = store != null && _cacheable(path) ? _key(path, q) : null;
    if (key != null && isOffline) {
      final cached = await store!.cacheGet(key);
      if (cached != null) return cached;
    }
    // With a saved copy to fall back on, do not keep the phone waiting long for a PC that may be
    // asleep or out of range: show the copy after a few seconds instead of fifteen.
    final hasCopy = key != null && await store!.cacheGet(key) != null;
    try {
      final j = await _send(_http.get(_u(path, q), headers: _headers),
          timeout: hasCopy ? const Duration(seconds: 5) : const Duration(seconds: 15));
      if (key != null) await store!.cachePut(key, j);
      return j;
    } catch (e) {
      if (key != null && isNetworkError(e)) {
        final cached = await store!.cacheGet(key);
        if (cached != null) return cached;
      }
      rethrow;
    }
  }

  Future<dynamic> _put(String path, Object? body) =>
      _send(_http.put(_u(path), headers: _headers, body: jsonEncode(body)));
  Future<dynamic> _delete(String path) => _send(_http.delete(_u(path), headers: _headers));
  Future<dynamic> _post(String path, [Object? body, Map<String, String>? q]) =>
      _send(_http.post(_u(path, q), headers: _headers, body: body == null ? null : jsonEncode(body)));

  /// True if a Gambit hub answers at [baseUrl].
  Future<bool> ping() async {
    try {
      final j = await _send(_http.get(_u('/api/ping'), headers: _headers), timeout: const Duration(seconds: 4))
          as Map<String, dynamic>;
      return j['app'] == 'gambit-hub';
    } catch (_) {
      return false;
    }
  }

  // ---------------- offline writes ----------------

  static String _detailKey(int repId) => _key('/api/openings/repertoires/$repId');

  /// Run [direct] when the hub is reachable and nothing is queued ahead of it; otherwise (or if the
  /// hub drops out) queue [op] and apply it to the cached data. Returns [direct]'s result, or
  /// [whenQueued] if the write was queued.
  Future<T> _write<T>(Map<String, dynamic> op, Future<T> Function() direct, T whenQueued) async {
    final store = offline;
    if (store == null) return direct();
    await store.load();
    op['id'] = newEventId();
    op['ts'] = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    if (store.pending == 0 && !isOffline) {
      try {
        return await direct();
      } catch (e) {
        if (!isNetworkError(e)) rethrow;
      }
    }
    await store.enqueue(op);
    await _applyLocally(op);
    _emit();
    if (!isOffline) unawaited(flushOutbox());
    return whenQueued;
  }

  Future<void> _applyLocally(Map<String, dynamic> op) async {
    if (op['kind'] == 'puzzle') return _applyPuzzle(op);
    final store = offline!;
    final repId = op['rep_id'] as int?;
    if (repId == null) return;
    final cached = await store.cacheGet(_detailKey(repId));
    if (cached is! Map) return;
    final detail = Map<String, dynamic>.from(jsonDecode(jsonEncode(cached)) as Map);
    switch (op['kind']) {
      case 'train':
        LocalTrainer.applyAnswers(detail, op['mode'] as String, op['results'] as List, op['ts'] as int);
      case 'comment':
        LocalTrainer.applyComment(detail, op['node_id'] as int, op['comment'] as String);
      case 'delete_node':
        LocalTrainer.applyDelete(detail, op['node_id'] as int);
      default:
        return; // add_line: node ids come from the hub, so the line shows up after the next sync
    }
    await store.cachePut(_detailKey(repId), detail);
  }

  Future<void> _replay(Map<String, dynamic> op) async {
    final rep = op['rep_id'];
    switch (op['kind']) {
      case 'train':
        await _post('/api/openings/result', {
          'rep_id': rep,
          'mode': op['mode'],
          'results': op['results'],
          'ts': op['ts'],
          'event_id': op['id'],
        });
      case 'add_line':
        await _post('/api/openings/repertoires/$rep/lines', {'sans': op['sans'], if (op['comment'] != null) 'comment': op['comment']});
      case 'comment':
        await _put('/api/openings/repertoires/$rep/nodes/${op['node_id']}', {'comment': op['comment']});
      case 'delete_node':
        await _delete('/api/openings/repertoires/$rep/nodes/${op['node_id']}');
      case 'puzzle':
        await _post('/api/puzzles/${Uri.encodeComponent(op['puzzle_id'] as String)}/result',
            {'rating': op['rating'], 'ts': op['ts'], 'event_id': op['id'], if (op['checkpoint'] != null) 'checkpoint': op['checkpoint']});
    }
  }

  bool _flushing = false;

  /// Send queued writes to the hub, oldest first. Stops at the first one the hub cannot be asked
  /// about (no connection, server error, bad token) and keeps it. A write the hub rejects as invalid
  /// (for example its repertoire was deleted on the PC) is dropped and counted.
  Future<void> flushOutbox() async {
    final store = offline;
    if (store == null || _flushing) return;
    await store.load();
    _flushing = true;
    try {
      while (store.pending > 0) {
        final op = store.outbox.first;
        var drop = false;
        try {
          await _replay(op);
        } catch (e) {
          if (isNetworkError(e)) break;
          final code = e is HubException ? e.statusCode : 0;
          if (code >= 500 || code == 401 || code == 403) break;
          drop = true;
        }
        await store.removeFirst(dropped: drop);
        _emit();
      }
    } finally {
      _flushing = false;
      _emit();
    }
  }

  /// One sync round: check the hub is there, send queued writes, then (if the queue is empty and
  /// it has been a while, or [force]) refresh the cache. Safe to call often.
  Future<void> syncNow({bool force = false}) async {
    final store = offline;
    if (store == null) return;
    await store.load();
    if (!await ping()) return;
    await flushOutbox();
    if (store.pending > 0) return;
    lastSync = DateTime.now();
    final last = _lastPull;
    if (force || last == null || DateTime.now().difference(last) > const Duration(minutes: 5)) {
      await pull();
    }
  }

  /// Refresh everything the phone shows offline: openings, repertoires (with card state), the
  /// recent games and their reviews, insights, deep analysis, the journal.
  ///
  /// Each part is fetched on its own: a part the hub cannot serve (an old hub without that
  /// endpoint, an answer that does not parse) is skipped and the rest still downloads. Losing
  /// the connection stops the pull; the next sync starts again.
  Future<void> pull({int recentGames = 25, int pageSize = 40}) async {
    final store = offline;
    if (store == null) return;
    Future<bool> step(Future<void> Function() part) async {
      try {
        await part();
        return true;
      } on HubException {
        return true;          // the hub answered: this part is just unavailable
      } on FormatException {
        return true;
      } on TypeError {
        return true;          // unexpected shape: skip this part, keep going
      } catch (e) {
        if (isNetworkError(e)) return false;
        rethrow;
      }
    }

    final parts = <Future<void> Function()>[
      () async {
        final ov = await openings();
        for (final r in ov.repertoires) {
          await repertoire(r.id);
        }
      },
      status,
      gameOpenings,
      insights,
      allPuzzles,
      metrics,
      journal,
      () async {
        final page = await games(limit: pageSize);
        for (final g in page.games.take(recentGames)) {
          final key = _key('/api/games/${Uri.encodeComponent(g.id)}');
          final cached = await store.cacheGet(key);
          // A cached review never changes; fetch only games we lack or that got reviewed since.
          if (cached is Map && (cached['analysis'] != null || !g.analyzed)) continue;
          if (!await step(() => game(g.id))) throw TimeoutException('hub went away');
        }
      },
    ];
    for (final part in parts) {
      if (!await step(part)) return;
    }
    _lastPull = DateTime.now();
    lastSync = _lastPull;
    _emit();
  }

  /// PC only: start pairing. Returns the 6-digit code and the PC's LAN addresses.
  Future<({String code, List<String> addresses, int port})> pairStart() async {
    final j = (await _post('/api/pair/start')) as Map<String, dynamic>;
    return (code: j['code'] as String, addresses: List<String>.from(j['addresses'] as List), port: j['port'] as int);
  }

  /// Phone: trade the code shown on the PC for the hub token.
  /// Trade the PC's 6-digit code for this device's own token. [name] shows in the PC's device list.
  Future<String> pairClaim(String code, {String? name}) async =>
      ((await _post('/api/pair/claim', {'code': code, 'name': ?name})) as Map<String, dynamic>)['token']
          as String;

  /// Devices paired with this PC (only answered on the PC itself).
  Future<List<PairedDevice>> devices() async => [
        for (final d in (await _get('/api/devices')) as List) PairedDevice.fromJson(d as Map<String, dynamic>),
      ];

  /// Revoke a paired device's token; it must pair again.
  /// Everything on this device, to hand over to a PC when pairing (see `merge.dart`).
  Future<Map<String, dynamic>> exportBundle() async => (await _get('/api/export')) as Map<String, dynamic>;

  /// Import a phone's [bundle] into this hub. Returns what changed per kind.
  Future<Map<String, int>> mergeBundle(Map<String, dynamic> bundle) async =>
      ((await _post('/api/merge', bundle)) as Map<String, dynamic>).map((k, v) => MapEntry(k, (v as num).toInt()));

  Future<void> revokeDevice(String id) => _delete('/api/devices/${Uri.encodeComponent(id)}');

  Future<HubStatus> status() async => HubStatus.fromJson(await _get('/api/status') as Map<String, dynamic>);

  /// Which coaches exist and which one is selected (`/api/agent`).
  Future<Map<String, dynamic>> coachStatus() async => (await _get('/api/agent')) as Map<String, dynamic>;

  /// Ask the selected coach a tiny question to check it works: {ok, backend, text | error}.
  Future<Map<String, dynamic>> testCoach() async =>
      (await _send(_http.post(_u('/api/agent/test'), headers: _headers), timeout: const Duration(seconds: 120))) as Map<String, dynamic>;

  Future<Map<String, dynamic>> settings() async => (await _get('/api/settings')) as Map<String, dynamic>;

  Future<Map<String, dynamic>> saveSettings(Map<String, dynamic> update) async =>
      (await _send(_http.put(_u('/api/settings'), headers: _headers, body: jsonEncode(update)))) as Map<String, dynamic>;

  Future<int> sync() async => ((await _post('/api/sync')) as Map<String, dynamic>)['job_id'] as int;

  Future<List<HubJob>> jobs({int limit = 30}) async => [
        for (final j in (await _get('/api/jobs', {'limit': '$limit'})) as List) HubJob.fromJson(j as Map<String, dynamic>),
      ];

  /// Opening families in the user's games, most played first.
  Future<List<({String name, int games})>> gameOpenings() async {
    final j = (await _get('/api/games/openings', const {})) as Map<String, dynamic>;
    return [
      for (final o in j['openings'] as List)
        (name: (o as Map<String, dynamic>)['name'] as String, games: o['games'] as int),
    ];
  }

  Future<GameList> games({int limit = 50, int offset = 0, String? site, String? timeClass, String? opening}) async {
    final j = (await _get('/api/games', {
      'limit': '$limit',
      'offset': '$offset',
      if (site != null) 'site': site,
      if (timeClass != null) 'time_class': timeClass,
      if (opening != null) 'opening': opening,
    })) as Map<String, dynamic>;
    return GameList(
      total: j['total'] as int,
      games: [for (final g in j['games'] as List) GameSummary.fromJson(g as Map<String, dynamic>)],
      stats: GameStats.fromJson((j['stats'] as Map<String, dynamic>?) ?? const {}),
    );
  }

  Future<GameDetail> game(String id) async =>
      GameDetail.fromJson((await _get('/api/games/${Uri.encodeComponent(id)}')) as Map<String, dynamic>);

  Future<int> analyze(String id) async =>
      ((await _post('/api/games/${Uri.encodeComponent(id)}/analyze')) as Map<String, dynamic>)['job_id'] as int;

  Future<int> analyzeRecent({int limit = 10}) async =>
      (((await _post('/api/analyze_recent', null, {'limit': '$limit'})) as Map<String, dynamic>)['job_ids'] as List).length;

  Future<Explanation> explain(String id, int ply, {bool useLlm = true}) async => Explanation.fromJson(
        (await _post('/api/games/${Uri.encodeComponent(id)}/explain', {'ply': ply, 'use_llm': useLlm})) as Map<String, dynamic>,
      );

  // ---------------- opening trainer ----------------

  Future<OpeningsOverview> openings() async =>
      OpeningsOverview.fromJson((await _get('/api/openings')) as Map<String, dynamic>);

  Future<RepertoireDetail> repertoire(int id) async =>
      RepertoireDetail.fromJson((await _get('/api/openings/repertoires/$id')) as Map<String, dynamic>);

  Future<int> createRepertoire(String name, String color, {String description = '', String? pgn}) async =>
      ((await _post('/api/openings/repertoires', {
        'name': name,
        'color': color,
        'description': description,
        if (pgn != null) 'pgn': pgn,
      })) as Map<String, dynamic>)['id'] as int;

  Future<void> updateRepertoire(int id, {String? name, String? description, bool? enabled}) => _put(
        '/api/openings/repertoires/$id',
        {if (name != null) 'name': name, if (description != null) 'description': description, if (enabled != null) 'enabled': enabled},
      );

  Future<void> deleteRepertoire(int id) => _delete('/api/openings/repertoires/$id');

  Future<void> resetRepertoire(int id) => _post('/api/openings/repertoires/$id/reset');

  /// Merge a PGN (games and variations) into a repertoire. Returns the number of games read.
  Future<int> importPgn(int id, String pgn) async =>
      ((await _post('/api/openings/repertoires/$id/import', {'pgn': pgn})) as Map<String, dynamic>)['games'] as int;

  /// Add a line given as SAN moves from the start. Returns the id of its last node.
  /// Offline, the line is queued and returns -1 (it appears after the next sync).
  Future<int> addLine(int id, List<String> sans, {String? comment}) {
    final op = <String, dynamic>{'kind': 'add_line', 'rep_id': id, 'sans': List.of(sans), 'comment': comment};
    return _write(
      op,
      () async => ((await _post('/api/openings/repertoires/$id/lines', {'sans': sans, if (comment != null) 'comment': comment}))
          as Map<String, dynamic>)['node_id'] as int,
      -1,
    );
  }

  Future<void> deleteNode(int id, int nodeId) => _write(
        {'kind': 'delete_node', 'rep_id': id, 'node_id': nodeId},
        () => _delete('/api/openings/repertoires/$id/nodes/$nodeId'),
        null,
      );

  Future<void> setComment(int id, int nodeId, String comment) => _write(
        {'kind': 'comment', 'rep_id': id, 'node_id': nodeId, 'comment': comment},
        () => _put('/api/openings/repertoires/$id/nodes/$nodeId', {'comment': comment}),
        null,
      );

  /// Next line to train. mode: auto | review | learn. Null when nothing is left.
  ///
  /// Offline (or with answers still queued) the line comes from the cached repertoires.
  Future<TrainItem?> nextTrain({String mode = 'auto', int? repId, int? leafId}) async {
    if (offline != null && offline!.pending > 0 && !isOffline) await flushOutbox();
    final useLocal = offline != null && (offline!.pending > 0 || isOffline);
    if (!useLocal) {
      try {
        final j = (await _get('/api/openings/next', {
          'mode': mode,
          if (repId != null) 'rep_id': '$repId',
          if (leafId != null) 'leaf_id': '$leafId',
        })) as Map<String, dynamic>;
        final item = j['item'];
        return item == null ? null : TrainItem.fromJson(item as Map<String, dynamic>);
      } catch (e) {
        if (offline == null || !isNetworkError(e)) rethrow;
      }
    }
    return _nextLocal(mode, repId, leafId);
  }

  Future<TrainItem?> _nextLocal(String mode, int? repId, int? leafId) async {
    final List<int> ids;
    try {
      final ov = await openings();
      ids = repId != null
          ? [repId]
          : ([for (final r in ov.repertoires) if (r.enabled) r.id]..sort());
    } catch (_) {
      throw HubException(0, 'The PC is not reachable and no openings are saved on this phone yet. Connect once to download them.');
    }
    final reps = <RepertoireDetail>[];
    for (final id in ids) {
      try {
        reps.add(await repertoire(id));
      } catch (_) {}
    }
    return LocalTrainer.nextItem(reps, mode: mode, leafId: leafId, now: DateTime.now().millisecondsSinceEpoch ~/ 1000);
  }

  /// Ratings: 1 wrong, 2 needed a hint, 3 right first time.
  Future<void> submitTrain(int repId, String mode, List<({int nodeId, int rating})> results) {
    final answers = [for (final r in results) {'node_id': r.nodeId, 'rating': r.rating}];
    final op = <String, dynamic>{'kind': 'train', 'rep_id': repId, 'mode': mode, 'results': answers};
    // The id and time are fixed before the first try, so a retry after a lost reply cannot count twice.
    return _write(
      op,
      () => _post('/api/openings/result', {
        'rep_id': repId,
        'mode': mode,
        'results': answers,
        'ts': op['ts'],
        'event_id': op['id'],
      }),
      null,
    );
  }

  Future<Coverage> coverage(int id) async =>
      Coverage.fromJson((await _get('/api/openings/repertoires/$id/coverage')) as Map<String, dynamic>);

  // ---------------- agent coach ----------------

  /// The agent researches [topic] and builds a Stockfish-checked course. Returns the job id;
  /// when done, the job message starts with `rep:ID`.
  Future<int> buildCourse(String topic, String color, {String? name}) async =>
      ((await _post('/api/openings/build', {'topic': topic, 'color': color, if (name != null) 'name': name}))
          as Map<String, dynamic>)['job_id'] as int;

  /// Ask the agent to answer an uncovered opponent move (moves from the start).
  Future<int> agentFill(int repId, List<String> sans) async =>
      ((await _post('/api/openings/repertoires/$repId/agent_fill', {'sans': sans})) as Map<String, dynamic>)['job_id'] as int;

  Future<Metrics> metrics({String? site, String? timeClass, String? color, int? sinceDays, int minGames = 5}) async =>
      Metrics.fromJson((await _get('/api/metrics', {
        if (site != null) 'site': site,
        if (timeClass != null) 'time_class': timeClass,
        if (color != null) 'color': color,
        if (sinceDays != null) 'since_days': '$sinceDays',
        'min_games': '$minGames',
      })) as Map<String, dynamic>);

  Future<Insights?> insights() async {
    final j = (await _get('/api/insights')) as Map<String, dynamic>;
    return j['insights'] == null ? null : Insights.fromJson(j['insights'] as Map<String, dynamic>);
  }

  Future<int> refreshInsights() async =>
      ((await _post('/api/insights/refresh')) as Map<String, dynamic>)['job_id'] as int;

  // ---------------- sacrifice journal / brilliant archive ----------------

  /// Your Brilliant moves and sacrifices, newest game first. Cached on the phone for offline reading.
  Future<Journal> journal({JournalFilter filter = JournalFilter.all}) async =>
      Journal.fromJson((await _get('/api/journal', {'filter': filter.name})) as Map<String, dynamic>);

  /// Set the note and/or star on one move. Needs the hub (notes are not queued offline).
  Future<({String note, bool starred})> saveJournal(String gameId, int ply, {String? note, bool? starred}) async {
    final j = (await _put('/api/journal/${Uri.encodeComponent(gameId)}/$ply', {
      if (note != null) 'note': note,
      if (starred != null) 'starred': starred,
    })) as Map<String, dynamic>;
    return (note: j['note'] as String? ?? '', starred: j['starred'] as bool? ?? false);
  }

  // ---------------- puzzles from your mistakes ----------------

  static const _puzzlesKey = 'puzzles:all';

  /// Every puzzle with its schedule and last answer. Online it refreshes the phone's copy from the
  /// PC; offline it returns that copy (with answers made offline already applied).
  Future<List<Puzzle>> allPuzzles() async {
    final raw = await _puzzleList();
    return [for (final p in raw) Puzzle.fromJson(p)];
  }

  Future<List<Map<String, dynamic>>> _puzzleList() async {
    final store = offline;
    if (store == null || (!isOffline && store.pending == 0)) {
      try {
        final j = (await _get('/api/puzzles/all')) as Map<String, dynamic>;
        final list = [for (final p in j['puzzles'] as List) Map<String, dynamic>.from(p as Map)];
        await store?.cachePut(_puzzlesKey, list);
        return list;
      } catch (e) {
        if (store == null || !isNetworkError(e)) rethrow;
      }
    }
    final cached = await store.cacheGet(_puzzlesKey);
    if (cached is! List) {
      throw StateError('Puzzles are not on this phone yet. Connect to the PC once.');
    }
    return [for (final p in cached) Map<String, dynamic>.from(p as Map)];
  }

  static int _pState(Map p) => ((p['card'] as Map?)?['state'] as num?)?.toInt() ?? 0;
  static int _pDue(Map p) => ((p['card'] as Map?)?['due'] as num?)?.toInt() ?? 0;

  static PuzzleStats _localStats(List<Map<String, dynamic>> list, int now) {
    final dayStart = now - now % 86400;
    return PuzzleStats(
      total: list.length,
      fresh: list.where((p) => _pState(p) == 0).length,
      due: list.where((p) => _pState(p) != 0 && _pDue(p) <= now).length,
      learned: list.where((p) => _pState(p) == 2).length,
      solvedToday: list
          .where((p) => ((p['last_ts'] as num?) ?? 0) >= dayStart && ((p['last_rating'] as num?) ?? 0) >= 3)
          .length,
    );
  }

  /// Same order as the hub: due reviews (oldest first), then new ones (blunders, misses, mistakes;
  /// newest game first).
  static Map<String, dynamic>? _localNext(List<Map<String, dynamic>> list, int now, String? exclude) {
    final pool = list.where((p) => p['id'] != exclude).toList();
    final dueList = pool.where((p) => _pState(p) != 0 && _pDue(p) <= now).toList()
      ..sort((a, b) => _pDue(a).compareTo(_pDue(b)));
    if (dueList.isNotEmpty) return dueList.first;
    int rank(Map p) => switch (p['class']) { 'blunder' => 0, 'miss' => 1, _ => 2 };
    final fresh = pool.where((p) => _pState(p) == 0).toList()
      ..sort((a, b) {
        final r = rank(a).compareTo(rank(b));
        return r != 0 ? r : ((b['end_time'] as num?) ?? 0).compareTo((a['end_time'] as num?) ?? 0);
      });
    return fresh.isEmpty ? null : fresh.first;
  }

  Future<({Puzzle? puzzle, PuzzleStats stats})> nextPuzzle({String? exclude}) async {
    final store = offline;
    if (store == null || (!isOffline && store.pending == 0)) {
      try {
        final j = (await _get('/api/puzzles/next', exclude == null ? null : {'exclude': exclude})) as Map<String, dynamic>;
        return (
          puzzle: j['puzzle'] == null ? null : Puzzle.fromJson(j['puzzle'] as Map<String, dynamic>),
          stats: PuzzleStats.fromJson(j['stats'] as Map<String, dynamic>),
        );
      } catch (e) {
        if (store == null || !isNetworkError(e)) rethrow;
      }
    }
    final list = await _puzzleList();
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final p = _localNext(list, now, exclude);
    return (puzzle: p == null ? null : Puzzle.fromJson(p), stats: _localStats(list, now));
  }

  /// [rating]: 1 wrong / gave up, 2 needed a hint, 3 solved first try. Works offline: the answer
  /// is queued and sent to the PC when it is reachable again.
  /// [checkpoint]: the Real Chess checkpoint result for this answer, or null when it was off.
  Future<PuzzleStats> submitPuzzle(String id, int rating, {CheckpointResult? checkpoint}) async {
    final op = <String, dynamic>{
      'kind': 'puzzle',
      'puzzle_id': id,
      'rating': rating,
      if (checkpoint != null) 'checkpoint': checkpoint.toJson(),
    };
    final stats = await _write<PuzzleStats?>(
      op,
      () async {
        final j = (await _post('/api/puzzles/${Uri.encodeComponent(id)}/result',
            {'rating': rating, if (checkpoint != null) 'checkpoint': checkpoint.toJson()})) as Map<String, dynamic>;
        await _applyPuzzle(op); // keep the phone's copy in step with the PC
        return PuzzleStats.fromJson(j['stats'] as Map<String, dynamic>);
      },
      null,
    );
    if (stats != null) return stats;
    final cached = await offline!.cacheGet(_puzzlesKey);
    final list = cached is List ? [for (final p in cached) Map<String, dynamic>.from(p as Map)] : <Map<String, dynamic>>[];
    return _localStats(list, DateTime.now().millisecondsSinceEpoch ~/ 1000);
  }

  /// Apply one puzzle answer to the phone's copy with the local FSRS port.
  Future<void> _applyPuzzle(Map<String, dynamic> op) async {
    final store = offline;
    if (store == null) return;
    final cached = await store.cacheGet(_puzzlesKey);
    if (cached is! List) return;
    final now = (op['ts'] as int?) ?? DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final list = [for (final p in cached) Map<String, dynamic>.from(p as Map)];
    for (final p in list) {
      if (p['id'] != op['puzzle_id']) continue;
      final card = FsrsCard.fromJson(Map<String, dynamic>.from((p['card'] as Map?) ?? const {}));
      p['card'] = Fsrs.review(card, op['rating'] as int, now).toJson();
      p['last_rating'] = op['rating'];
      p['last_ts'] = now;
      p['is_new'] = false;
    }
    await store.cachePut(_puzzlesKey, list);
  }

  /// A move other than the stored answer: is it nearly as good? (live Stockfish on the hub)
  /// First-try solve rates with and without the Real Chess checkpoint.
  Future<CheckpointStats> checkpointStats() async =>
      CheckpointStats.fromJson((await _get('/api/puzzles/checkpoint')) as Map<String, dynamic>);

  Future<bool> checkPuzzleMove(String id, String uci) async =>
      ((await _post('/api/puzzles/${Uri.encodeComponent(id)}/check', {'uci': uci})) as Map<String, dynamic>)['ok'] == true;

  /// Cached AI insight for one game, or null if never made.
  Future<Map<String, dynamic>?> gameInsight(String id) async =>
      ((await _get('/api/games/$id/insight')) as Map<String, dynamic>)['insight'] as Map<String, dynamic>?;

  /// Ask the coach for an AI insight on one game. The hub reviews it with Stockfish first only if
  /// it was never reviewed; a cached insight comes back at once (jobId null) unless [refresh].
  Future<({int? jobId, Map<String, dynamic>? insight})> makeGameInsight(String id, {bool refresh = false}) async {
    final j = (await _post('/api/games/$id/insight', null, refresh ? {'refresh': 'true'} : null)) as Map<String, dynamic>;
    return (jobId: j['job_id'] as int?, insight: j['insight'] as Map<String, dynamic>?);
  }

  /// Wait for a job to finish (polls the hub every [every]).
  Future<HubJob> waitJob(int id, {Duration every = const Duration(seconds: 2), void Function(HubJob)? onUpdate}) async {
    while (true) {
      final j = (await jobs(limit: 60)).where((x) => x.id == id).firstOrNull;
      if (j != null) {
        onUpdate?.call(j);
        if (!j.active) return j;
      }
      await Future<void>.delayed(every);
    }
  }

  // ---------------- opening explorer ----------------

  /// [source] is 'masters' (open) or 'lichess' (needs a Lichess token in the hub settings).
  Future<ExplorerResult> explorer(String fen, {String source = 'masters'}) async =>
      ExplorerResult.fromJson(await _get('/api/explorer', {'fen': fen, 'source': source}) as Map<String, dynamic>);

  /// Live Stockfish on the hub for any position (about a second; cached).
  Future<LiveEval> liveEval(String fen, {int multipv = 3}) async =>
      LiveEval.fromJson(await _post('/api/eval', {'fen': fen, 'multipv': multipv}) as Map<String, dynamic>);

  /// Stop the hub (only the app on the same PC may). Used when the desktop app closes.
  Future<void> shutdownHub() async {
    await _post('/api/shutdown');
  }

  // ---------------- Gambit (chat agent) ----------------

  /// Send a message to Gambit. Starts a new conversation when [conv] is null. [context] says what
  /// is on screen ({page, fen, game_id}) so Gambit can talk about it.
  Future<({String conv, int replyId})> gambitSend(String text, {String? conv, Map<String, dynamic>? context}) async {
    final j = (await _post('/api/gambit/send', {
      'text': text,
      if (conv != null) 'conv': conv,
      if (context != null) 'context': context,
    })) as Map<String, dynamic>;
    return (conv: j['conv'] as String, replyId: j['reply_id'] as int);
  }

  Future<List<GambitMessage>> gambitMessages(String conv) async {
    final j = (await _get('/api/gambit/conversations/${Uri.encodeComponent(conv)}')) as Map<String, dynamic>;
    return [for (final m in j['messages'] as List) GambitMessage.fromJson(m as Map<String, dynamic>)];
  }

  Future<List<GambitConversation>> gambitConversations() async {
    final j = (await _get('/api/gambit/conversations')) as Map<String, dynamic>;
    return [for (final c in j['conversations'] as List) GambitConversation.fromJson(c as Map<String, dynamic>)];
  }

  Future<void> gambitDelete(String conv) => _delete('/api/gambit/conversations/${Uri.encodeComponent(conv)}');
}
