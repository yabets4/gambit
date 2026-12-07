import 'dart:convert';
import 'dart:io';

import 'package:chess_core/chess_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';

import 'engine/mobile_engine.dart';
import 'key_store.dart';

/// Everything Gambit needs on this device, with no PC and no Python: the database, the engine
/// (cache, Lichess cloud, then Stockfish), the job queue and the API the pages talk to.
///
/// On the desktop it also runs the server for paired phones and for the coding agents on this
/// PC (loopback only, unless the user allows phones).
class LocalBackend {
  LocalBackend._(this.dir, this.db, this.engine, this.jobs, this.api, this.pairing, this.keys, this.coach);

  final Directory dir;
  final GambitDb db;
  final EngineService engine;
  final JobQueue jobs;
  final GambitApi api;
  final PairingService? pairing;

  /// The coach's API keys (secure storage).
  final KeyStore keys;
  final GambitCoach coach;
  HubServer? _server;
  Set<String> _book = const {};

  static bool get isPhone => Platform.isAndroid || Platform.isIOS;

  /// The folder Stockfish (desktop) or the full net (phone) is downloaded into.
  Directory get engineDir => Directory('${dir.path}${Platform.pathSeparator}engines');

  /// A client the pages use; calls go straight to [api].
  HubClient client() => HubClient(baseUrl: 'http://local', client: InProcessClient(api));

  static Future<LocalBackend> open({Directory? folder}) async {
    final dir = folder ?? await getApplicationSupportDirectory();
    await dir.create(recursive: true);
    final sep = Platform.pathSeparator;
    final dbPath = '${dir.path}${sep}gambit.db';
    final fresh = !File(dbPath).existsSync();
    if (fresh && !isPhone) _migrateFromHub(dbPath);
    final db = GambitDb.open(dbPath);
    if (fresh && isPhone) db.saveSettings({'review_nodes': 300000, 'live_nodes': 300000, 'engine_hash_mb': 32});

    var version = '1.0.0';
    try {
      version = (await PackageInfo.fromPlatform()).version;
    } catch (_) {}
    final ua = (db.settings()['user_agent'] as String?)?.trim();
    final userAgent = ua != null && ua.isNotEmpty ? ua : 'Gambit/$version (+https://github.com/yabets4/gambit)';

    final engine = EngineService(db,
        cloud: CloudEvalClient(userAgent: userAgent), useCloud: db.settings()['use_cloud_eval'] != false);
    final pairing = isPhone ? null : PairingService(db);
    late final LocalBackend backend;
    final jobs = JobQueue(db, engine: engine, importer: GameImporter(userAgent: userAgent), book: () => backend._book);
    final explorer = ExplorerService(db, userAgent: userAgent);
    final keys = await KeyStore.open();
    final coach = GambitCoach(db,
        engine: engine,
        jobs: jobs,
        tools: CoachTools(db, engine: engine, jobs: jobs, explorer: explorer),
        apiKey: keys.key,
        // the coding agents run only on a PC, in sandboxes under the app's folder
        workDir: isPhone ? null : Directory('${dir.path}${sep}agents'));
    final api = GambitApi(db,
        engine: engine, jobs: jobs, explorer: explorer, coach: coach, pairing: pairing, lanAddresses: lanAddresses);
    backend = LocalBackend._(dir, db, engine, jobs, api, pairing, keys, coach);
    await backend._seedCourses();
    await backend.startEngine();
    backend._loadBook(); // in the background: grading treats moves as Book once it is loaded
    if (db.staleAnalysisIds(reviewVersion).isNotEmpty) jobs.enqueue('regrade');
    return backend;
  }

  /// (Re)start the local engine from the settings. Desktop: the configured or downloaded
  /// Stockfish, if any. Phone: the engine inside the app.
  Future<void> startEngine() async {
    await engine.local?.dispose();
    engine.local = null;
    final s = db.settings();
    final threads = (s['engine_threads'] as num?)?.toInt() ?? 2;
    final hash = (s['engine_hash_mb'] as num?)?.toInt() ?? 64;
    try {
      if (isPhone) {
        final net = File(fullNetPathIn(engineDir));
        engine.local = await MobileEngine.start(threads: threads, hashMb: hash, nnuePath: net.existsSync() ? net.path : null);
      } else {
        final path = stockfishPath;
        if (path != null) engine.local = UciProcess(path, threads: threads, hashMb: hash);
      }
    } catch (e) {
      debugPrint('engine did not start: $e');
    }
  }

  /// The Stockfish this desktop uses: the one chosen in Settings, else the downloaded one.
  String? get stockfishPath {
    final chosen = db.settings()['stockfish_path'] as String? ?? '';
    if (chosen.isNotEmpty && File(chosen).existsSync()) return chosen;
    final downloaded = stockfishPathIn(engineDir);
    return File(downloaded).existsSync() ? downloaded : null;
  }

  Future<void> _seedCourses([GambitDb? into]) async {
    try {
      const base = 'packages/chess_core/assets/courses';
      final manifest = await rootBundle.loadString('$base/courses.json');
      final texts = <String, String>{};
      for (final c in (jsonDecode(manifest) as List).cast<Map<String, dynamic>>()) {
        texts[c['file'] as String] = await rootBundle.loadString('$base/${c['file']}');
      }
      OpeningsService(into ?? db).seedCourses(coursesFromManifest(manifest, (f) => texts[f]!));
    } catch (e) {
      debugPrint('courses not loaded: $e');
    }
  }

  Future<void> _loadBook() async {
    try {
      final files = [
        for (final f in const ['a', 'b', 'c', 'd', 'e']) await rootBundle.loadString('packages/chess_core/assets/openings/$f.tsv'),
      ];
      _book = await compute(bookPositionsFromTsv, files);
      api.bookSize = _book.length;
    } catch (e) {
      debugPrint('opening book not loaded: $e');
    }
  }

  int get bookSize => _book.length;

  // ---------------- sample games ----------------

  GambitDb? _demoDb;

  /// A client over sample games (three classics, reviewed in advance) in memory. Nothing is
  /// saved; it works offline. Live analysis uses this device's engine when it has one.
  Future<HubClient> demoClient() async {
    _demoDb?.close();
    final db = _demoDb = GambitDb.memory();
    importBundle(db, jsonDecode(await rootBundle.loadString('packages/chess_core/assets/demo/demo.json')) as Map<String, dynamic>);
    final demoEngine = EngineService(db, local: engine.local, useCloud: false);
    final api = GambitApi(db, engine: demoEngine, jobs: JobQueue(db, engine: demoEngine, book: () => _book), bookSize: _book.length);
    await _seedCourses(db); // the built-in courses too, so Openings has something to train
    return HubClient(baseUrl: 'http://demo', client: InProcessClient(api));
  }

  void closeDemo() {
    _demoDb?.close();
    _demoDb = null;
  }

  // ---------------- server (desktop) ----------------

  /// Serve the API on port 8765: loopback only, or the whole network when [lan] (phones allowed).
  Future<void> startServer({required bool lan}) async {
    final p = pairing;
    if (p == null) return;
    _server ??= HubServer(api, p);
    try {
      await _server!.start(lan: lan);
    } on SocketException catch (e) {
      debugPrint('server not started: $e'); // e.g. an old hub still running on 8765
    }
  }

  Future<void> close() async {
    closeDemo();
    await _server?.stop();
    await jobs.dispose();
    await engine.dispose();
    db.close();
  }

  // ---------------- first run after the Python hub ----------------

  /// Bring over the old hub's database, settings and Stockfish, so nothing is lost.
  static void _migrateFromHub(String dbPath) {
    final hub = _findOldHub();
    if (hub == null) return;
    final sep = Platform.pathSeparator;
    final old = File('$hub${sep}data${sep}trainer.db');
    if (!old.existsSync()) return;
    old.copySync(dbPath);
    final db = GambitDb.open(dbPath);
    try {
      final settings = File('$hub${sep}data${sep}settings.json');
      if (settings.existsSync()) {
        final j = (jsonDecode(settings.readAsStringSync()) as Map).cast<String, Object?>();
        db.saveSettings({
          for (final k in defaultSettings.keys)
            if (j.containsKey(k) && k != 'coach_backend' && k != 'stockfish_path') k: j[k],
          'coach_backend': j['coach_backend'] == 'local' ? 'none' : (j['coach_backend'] ?? 'none'),
        });
      }
      final engines = Directory('$hub${sep}engines');
      if (engines.existsSync()) {
        for (final f in engines.listSync(recursive: true).whereType<File>()) {
          final name = f.uri.pathSegments.last.toLowerCase();
          if (name.startsWith('stockfish') && (!Platform.isWindows || name.endsWith('.exe'))) {
            db.saveSettings({'stockfish_path': f.path});
            break;
          }
        }
      }
    } finally {
      db.close();
    }
  }

  /// The old hub folder: `GAMBIT_HUB_DIR`, or `hub/` (or `archive/python-hub/hub/`) above the app.
  static String? _findOldHub() {
    final sep = Platform.pathSeparator;
    final env = Platform.environment['GAMBIT_HUB_DIR'];
    if (env != null && Directory(env).existsSync()) return env;
    for (final start in [File(Platform.resolvedExecutable).parent, Directory.current]) {
      Directory? d = start.absolute;
      for (var i = 0; i < 10 && d != null; i++) {
        for (final rel in ['hub', 'archive${sep}python-hub${sep}hub']) {
          if (File('${d.path}$sep$rel${sep}data${sep}trainer.db').existsSync()) return '${d.path}$sep$rel';
        }
        final parent = d.parent;
        d = parent.path == d.path ? null : parent;
      }
    }
    return null;
  }
}
