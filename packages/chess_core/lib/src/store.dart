/// SQLite store for the on-device Gambit core. Port of `hub/hub/db.py` plus the puzzle and
/// Gambit-chat tables, with the same columns, so a hub database can be opened as is and
/// pairing can merge rows between devices.
///
/// Settings live in a `settings` key/value table here (the hub kept a JSON file).
library;

import 'dart:convert';

import 'package:sqlite3/sqlite3.dart';

const _schema = '''
CREATE TABLE IF NOT EXISTS games (
    id TEXT PRIMARY KEY,
    site TEXT NOT NULL,
    url TEXT,
    pgn TEXT NOT NULL,
    white TEXT, black TEXT,
    white_elo INTEGER, black_elo INTEGER,
    result TEXT,
    user_color TEXT,
    time_class TEXT,
    time_control TEXT,
    end_time INTEGER,
    eco TEXT, opening TEXT,
    site_acc_white REAL,
    site_acc_black REAL,
    imported_at INTEGER
);
CREATE INDEX IF NOT EXISTS games_end_time ON games(end_time DESC);

CREATE TABLE IF NOT EXISTS analyses (
    game_id TEXT PRIMARY KEY REFERENCES games(id) ON DELETE CASCADE,
    version INTEGER NOT NULL,
    acc_white REAL, acc_black REAL,
    data TEXT NOT NULL,
    created_at INTEGER
);

CREATE TABLE IF NOT EXISTS jobs (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    kind TEXT NOT NULL,
    game_id TEXT,
    status TEXT NOT NULL,
    progress REAL DEFAULT 0,
    message TEXT,
    created_at INTEGER, updated_at INTEGER
);

CREATE TABLE IF NOT EXISTS repertoires (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    slug TEXT UNIQUE,
    name TEXT NOT NULL,
    color TEXT NOT NULL,
    description TEXT,
    builtin INTEGER DEFAULT 0,
    enabled INTEGER DEFAULT 1,
    content_hash TEXT,
    created_at INTEGER
);
CREATE TABLE IF NOT EXISTS rep_chapters (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    rep_id INTEGER NOT NULL REFERENCES repertoires(id) ON DELETE CASCADE,
    ord INTEGER NOT NULL,
    title TEXT NOT NULL,
    intro TEXT
);
CREATE TABLE IF NOT EXISTS rep_nodes (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    rep_id INTEGER NOT NULL REFERENCES repertoires(id) ON DELETE CASCADE,
    parent_id INTEGER NOT NULL,
    chapter_id INTEGER,
    ply INTEGER NOT NULL,
    san TEXT NOT NULL,
    uci TEXT NOT NULL,
    epd TEXT NOT NULL,
    comment TEXT,
    source TEXT DEFAULT 'user',
    UNIQUE (rep_id, parent_id, uci)
);
CREATE INDEX IF NOT EXISTS rep_nodes_parent ON rep_nodes(rep_id, parent_id);
CREATE TABLE IF NOT EXISTS rep_cards (
    node_id INTEGER PRIMARY KEY REFERENCES rep_nodes(id) ON DELETE CASCADE,
    rep_id INTEGER NOT NULL,
    due INTEGER NOT NULL,
    stability REAL, difficulty REAL,
    reps INTEGER DEFAULT 0, lapses INTEGER DEFAULT 0,
    state INTEGER DEFAULT 0,
    last_review INTEGER
);
CREATE INDEX IF NOT EXISTS rep_cards_due ON rep_cards(rep_id, due);
CREATE TABLE IF NOT EXISTS rep_reviews (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    node_id INTEGER, rep_id INTEGER,
    ts INTEGER NOT NULL,
    rating INTEGER NOT NULL,
    mode TEXT
);
CREATE INDEX IF NOT EXISTS rep_reviews_ts ON rep_reviews(ts);

CREATE TABLE IF NOT EXISTS applied_events (
    id TEXT PRIMARY KEY,
    applied_at INTEGER
);

CREATE TABLE IF NOT EXISTS journal_notes (
    game_id TEXT NOT NULL REFERENCES games(id) ON DELETE CASCADE,
    ply INTEGER NOT NULL,
    note TEXT NOT NULL DEFAULT '',
    starred INTEGER NOT NULL DEFAULT 0,
    created_at INTEGER, updated_at INTEGER,
    PRIMARY KEY (game_id, ply)
);

CREATE TABLE IF NOT EXISTS agent_cache (
    key TEXT PRIMARY KEY,
    data TEXT NOT NULL,
    created_at INTEGER
);

CREATE TABLE IF NOT EXISTS puzzles (
    id TEXT PRIMARY KEY,
    game_id TEXT NOT NULL,
    ply INTEGER NOT NULL,
    fen TEXT NOT NULL,
    color TEXT NOT NULL,
    played_san TEXT,
    cls TEXT,
    ep_loss REAL,
    solution_uci TEXT NOT NULL,
    solution_san TEXT NOT NULL,
    line_json TEXT,
    created_at INTEGER,
    due INTEGER DEFAULT 0,
    stability REAL DEFAULT 0, difficulty REAL DEFAULT 0,
    reps INTEGER DEFAULT 0, lapses INTEGER DEFAULT 0,
    state INTEGER DEFAULT 0,
    last_review INTEGER
);
CREATE INDEX IF NOT EXISTS puzzles_due ON puzzles(state, due);
CREATE TABLE IF NOT EXISTS puzzle_sources (
    game_id TEXT PRIMARY KEY,
    created_at INTEGER
);
CREATE TABLE IF NOT EXISTS puzzle_reviews (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    puzzle_id TEXT NOT NULL,
    ts INTEGER NOT NULL,
    rating INTEGER NOT NULL,
    cp_found INTEGER, cp_total INTEGER, cp_skipped INTEGER
);

CREATE TABLE IF NOT EXISTS gambit_messages (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    conv TEXT NOT NULL,
    role TEXT NOT NULL,
    text TEXT NOT NULL DEFAULT '',
    steps TEXT NOT NULL DEFAULT '[]',
    status TEXT NOT NULL DEFAULT 'done',
    backend TEXT,
    context TEXT,
    created_at INTEGER,
    updated_at INTEGER
);
CREATE INDEX IF NOT EXISTS gambit_conv ON gambit_messages (conv, id);

CREATE TABLE IF NOT EXISTS settings (
    key TEXT PRIMARY KEY,
    value TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS eval_cache (
    fen TEXT NOT NULL,
    multipv INTEGER NOT NULL,
    data TEXT NOT NULL,
    source TEXT,
    depth INTEGER,
    created_at INTEGER,
    PRIMARY KEY (fen, multipv)
);

CREATE TABLE IF NOT EXISTS devices (
    id TEXT PRIMARY KEY,
    name TEXT NOT NULL,
    hash TEXT NOT NULL UNIQUE,
    created INTEGER,
    last_seen INTEGER
);
''';

/// Device settings with their defaults. Keys match the hub's settings, plus new ones.
const Map<String, Object?> defaultSettings = {
  'chesscom_username': '',
  'lichess_username': '',
  'review_nodes': 300000,
  'review_multipv': 3,
  'live_nodes': 1000000,
  'stockfish_path': '',
  'engine_threads': 2,
  'engine_hash_mb': 64,
  'coach_backend': 'none',
  'opencode_model': 'opencode/deepseek-v4.1-flash-free',
  'agy_model': 'gemini-3.8-flash-medium',
  'coach_model': '',
  'coach_base_url': '',
  'lichess_token': '',
  'use_cloud_eval': true,
  'user_agent': '',
  'onboarded': false,
};

int nowSeconds() => DateTime.now().millisecondsSinceEpoch ~/ 1000;

typedef DbRow = Map<String, Object?>;

class GambitDb {
  GambitDb._(this.db) {
    db.execute('PRAGMA foreign_keys=ON');
    db.execute(_schema);
    // A hub database made before the Real Chess checkpoint lacks these columns.
    final cols = {for (final r in db.select('PRAGMA table_info(puzzle_reviews)')) r['name']};
    for (final c in const ['cp_found', 'cp_total', 'cp_skipped']) {
      if (!cols.contains(c)) db.execute('ALTER TABLE puzzle_reviews ADD COLUMN $c INTEGER');
    }
  }

  /// Open (and create) the database file at [path].
  factory GambitDb.open(String path) {
    final d = sqlite3.open(path);
    d.execute('PRAGMA journal_mode=WAL');
    return GambitDb._(d);
  }

  /// An empty in-memory database (tests, demo mode).
  factory GambitDb.memory() => GambitDb._(sqlite3.openInMemory());

  final Database db;

  void close() => db.close();

  List<DbRow> select(String sql, [List<Object?> args = const []]) =>
      [for (final r in db.select(sql, args)) Map<String, Object?>.from(r)];

  DbRow? one(String sql, [List<Object?> args = const []]) {
    final rows = select(sql, args);
    return rows.isEmpty ? null : rows.first;
  }

  /// Run one statement; returns the number of rows it changed.
  int run(String sql, [List<Object?> args = const []]) {
    db.execute(sql, args);
    return db.updatedRows;
  }

  /// Run [body] in one transaction. Inside another transaction it simply joins it.
  T transaction<T>(T Function() body) {
    if (!db.autocommit) return body();
    db.execute('BEGIN');
    try {
      final out = body();
      db.execute('COMMIT');
      return out;
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    }
  }

  // ---------------- settings ----------------

  Map<String, Object?> settings() {
    final out = Map<String, Object?>.from(defaultSettings);
    for (final r in select('SELECT key, value FROM settings')) {
      out[r['key'] as String] = jsonDecode(r['value'] as String);
    }
    return out;
  }

  Map<String, Object?> saveSettings(Map<String, Object?> update) {
    transaction(() {
      update.forEach((k, v) {
        if (defaultSettings.containsKey(k)) {
          run('INSERT INTO settings (key, value) VALUES (?, ?) '
              'ON CONFLICT(key) DO UPDATE SET value = excluded.value', [k, jsonEncode(v)]);
        }
      });
    });
    return settings();
  }

  ({String chesscom, String lichess}) usernames() {
    final s = settings();
    return (chesscom: s['chesscom_username'] as String? ?? '', lichess: s['lichess_username'] as String? ?? '');
  }

  // ---------------- games ----------------

  static const _gameCols = [
    'id', 'site', 'url', 'pgn', 'white', 'black', 'white_elo', 'black_elo', 'result', 'user_color',
    'time_class', 'time_control', 'end_time', 'eco', 'opening', 'site_acc_white', 'site_acc_black',
  ];

  /// Insert new games; for known ids only fill in site accuracies that arrived later.
  int upsertGames(Iterable<DbRow> rows) {
    final stmt = db.prepare(
      'INSERT INTO games (${_gameCols.join(', ')}, imported_at) VALUES (${List.filled(_gameCols.length + 1, '?').join(', ')}) '
      'ON CONFLICT(id) DO UPDATE SET '
      'site_acc_white = COALESCE(excluded.site_acc_white, games.site_acc_white), '
      'site_acc_black = COALESCE(excluded.site_acc_black, games.site_acc_black)',
    );
    var count = 0;
    try {
      transaction(() {
        for (final r in rows) {
          stmt.execute([for (final c in _gameCols) r[c], r['imported_at'] ?? nowSeconds()]);
          count++;
        }
      });
    } finally {
      stmt.close();
    }
    return count;
  }

  int latestEndTime(String site) =>
      (one('SELECT MAX(end_time) AS t FROM games WHERE site = ?', [site])?['t'] as int?) ?? 0;

  (String, List<Object?>) _filters(String? site, String? timeClass, [String? opening]) {
    final where = <String>[], args = <Object?>[];
    if (site != null && site.isNotEmpty) {
      where.add('g.site = ?');
      args.add(site);
    }
    if (timeClass != null && timeClass.isNotEmpty) {
      where.add('g.time_class = ?');
      args.add(timeClass);
    }
    if (opening != null && opening.isNotEmpty) {
      where.add(r"(g.opening = ? OR g.opening LIKE ? ESCAPE '\')");
      args.add(opening);
      args.add('${opening.replaceAll(r'\', r'\\').replaceAll('%', r'\%').replaceAll('_', r'\_')}:%');
    }
    return (where.isEmpty ? '' : 'WHERE ${where.join(' AND ')}', args);
  }

  List<DbRow> openingFamilies() => select(
      "SELECT CASE WHEN instr(opening, ':') > 0 THEN substr(opening, 1, instr(opening, ':') - 1) "
      "ELSE opening END AS name, COUNT(*) AS games FROM games WHERE opening IS NOT NULL AND opening <> '' "
      'GROUP BY name ORDER BY games DESC, name');

  List<DbRow> listGames({int limit = 50, int offset = 0, String? site, String? timeClass, String? opening}) {
    final (where, args) = _filters(site, timeClass, opening);
    return select(
      'SELECT g.id, g.site, g.url, g.white, g.black, g.white_elo, g.black_elo, g.result, g.user_color, '
      'g.time_class, g.time_control, g.end_time, g.eco, g.opening, g.site_acc_white, g.site_acc_black, '
      'a.acc_white, a.acc_black, (a.game_id IS NOT NULL) AS analyzed '
      'FROM games g LEFT JOIN analyses a ON a.game_id = g.id $where '
      'ORDER BY g.end_time DESC LIMIT ? OFFSET ?',
      [...args, limit, offset],
    );
  }

  int countGames({String? site, String? timeClass, String? opening}) {
    final (where, args) = _filters(site, timeClass, opening);
    return one('SELECT COUNT(*) AS n FROM games g $where', args)!['n'] as int;
  }

  DbRow gameStats({String? site, String? timeClass, String? opening}) {
    final (where, args) = _filters(site, timeClass, opening);
    return one(
      "SELECT SUM(CASE WHEN (g.result='1-0' AND g.user_color='white') OR (g.result='0-1' AND g.user_color='black') THEN 1 ELSE 0 END) AS wins, "
      "SUM(CASE WHEN (g.result='0-1' AND g.user_color='white') OR (g.result='1-0' AND g.user_color='black') THEN 1 ELSE 0 END) AS losses, "
      "SUM(CASE WHEN g.result='1/2-1/2' AND g.user_color IS NOT NULL THEN 1 ELSE 0 END) AS draws, "
      'COUNT(a.game_id) AS reviewed, '
      "AVG(CASE g.user_color WHEN 'white' THEN a.acc_white WHEN 'black' THEN a.acc_black END) AS avg_acc, "
      "AVG(CASE g.user_color WHEN 'white' THEN g.site_acc_white WHEN 'black' THEN g.site_acc_black END) AS avg_site_acc "
      'FROM games g LEFT JOIN analyses a ON a.game_id = g.id $where',
      args,
    )!;
  }

  DbRow? getGame(String id) => one('SELECT * FROM games WHERE id = ?', [id]);

  List<String> unanalyzedGameIds(int limit) => [
        for (final r in select(
            'SELECT g.id FROM games g LEFT JOIN analyses a ON a.game_id = g.id '
            'WHERE a.game_id IS NULL OR a.version < 2 ORDER BY g.end_time DESC LIMIT ?',
            [limit]))
          r['id'] as String,
      ];

  // ---------------- analyses ----------------

  void saveAnalysis(String gameId, Map<String, dynamic> data) {
    final acc = data['accuracy'] as Map;
    run('INSERT OR REPLACE INTO analyses (game_id, version, acc_white, acc_black, data, created_at) VALUES (?, ?, ?, ?, ?, ?)',
        [gameId, data['version'], acc['white'], acc['black'], jsonEncode(data), nowSeconds()]);
  }

  List<String> staleAnalysisIds(int version) => [
        for (final r in select(
            r"SELECT game_id FROM analyses WHERE version != ? AND json_extract(data, '$.raw') IS NOT NULL", [version]))
          r['game_id'] as String,
      ];

  Map<String, dynamic>? getAnalysis(String gameId) {
    final r = one('SELECT data FROM analyses WHERE game_id = ?', [gameId]);
    return r == null ? null : jsonDecode(r['data'] as String) as Map<String, dynamic>;
  }

  // ---------------- jobs ----------------

  int createJob(String kind, [String? gameId]) {
    run("INSERT INTO jobs (kind, game_id, status, created_at, updated_at) VALUES (?, ?, 'queued', ?, ?)",
        [kind, gameId, nowSeconds(), nowSeconds()]);
    return db.lastInsertRowId;
  }

  void updateJob(int id, {String? status, double? progress, String? message}) {
    final sets = ['updated_at = ?'];
    final args = <Object?>[nowSeconds()];
    if (status != null) {
      sets.add('status = ?');
      args.add(status);
    }
    if (progress != null) {
      sets.add('progress = ?');
      args.add(progress);
    }
    if (message != null) {
      sets.add('message = ?');
      args.add(message);
    }
    run('UPDATE jobs SET ${sets.join(', ')} WHERE id = ?', [...args, id]);
  }

  List<DbRow> recentJobs([int limit = 30]) => select('SELECT * FROM jobs ORDER BY id DESC LIMIT ?', [limit]);

  DbRow? getJob(int id) => one('SELECT * FROM jobs WHERE id = ?', [id]);

  /// Jobs left running or queued by a previous run can never finish.
  void failStaleJobs() =>
      run("UPDATE jobs SET status = 'error', message = 'app restarted' WHERE status IN ('queued', 'running')");

  // ---------------- caches ----------------

  Map<String, dynamic>? cacheGet(String key, {int? maxAgeSeconds}) {
    final r = one('SELECT data, created_at FROM agent_cache WHERE key = ?', [key]);
    if (r == null) return null;
    if (maxAgeSeconds != null && nowSeconds() - (r['created_at'] as int? ?? 0) > maxAgeSeconds) return null;
    return jsonDecode(r['data'] as String) as Map<String, dynamic>;
  }

  void cachePut(String key, Map<String, dynamic> data) =>
      run('INSERT OR REPLACE INTO agent_cache (key, data, created_at) VALUES (?, ?, ?)', [key, jsonEncode(data), nowSeconds()]);

  /// True the first time [eventId] is seen (offline writes replayed from a phone).
  bool markEvent(String? eventId) {
    if (eventId == null || eventId.isEmpty) return true;
    if (one('SELECT 1 AS x FROM applied_events WHERE id = ?', [eventId]) != null) return false;
    run('INSERT INTO applied_events (id, applied_at) VALUES (?, ?)', [eventId, nowSeconds()]);
    return true;
  }
}
