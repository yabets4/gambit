import 'dart:async';

import 'package:chess_core/chess_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'file_store.dart';
import 'local_backend.dart';

/// App-wide settings and the client the pages talk to.
///
/// Every device runs Gambit on its own ([LocalBackend]: database, engine, jobs). A phone can
/// also pair with the PC app: its data moves to the PC, and from then on it shows the PC's
/// games and analysis, keeps a copy on disk for offline use, and sends what it did when the PC is
/// reachable again. Unpairing brings the PC's data back to the phone.
class AppState extends ChangeNotifier with WidgetsBindingObserver {
  AppState._(this._prefs, this._hubUrl, this._token, [this._store, this.local])
    : _client = _makeClient(local, _hubUrl, _token, _store) {
    _listen();
  }

  static HubClient _makeClient(LocalBackend? local, String url, String token, OfflineStore? store) =>
      local != null && url.isEmpty ? local.client() : HubClient(baseUrl: url, token: token, offline: store);

  /// This device's own Gambit (null only in widget tests).
  final LocalBackend? local;

  static const hubPort = 8765;

  static bool get isPhone =>
      defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS;

  static Future<AppState> load() async {
    final prefs = await SharedPreferences.getInstance();
    // The desktop is always its own hub; a phone points at a PC only after pairing.
    var url = isPhone ? prefs.getString('hubUrl') ?? '' : '';
    if (!isPhone) await prefs.remove('hubUrl'); // an old build saved the Python hub's address
    OfflineStore? store;
    FileStore? files;
    if (isPhone) {
      files = await FileStore.open();
      store = OfflineStore(files);
      await store.load();
    }
    final local = await LocalBackend.open();
    if (!isPhone) await local.startServer(lan: prefs.getBool('allowPhones') ?? false);
    return AppState._(prefs, url, prefs.getString('hubToken') ?? '', store, local).._files = files;
  }

  /// For tests: a state backed by a given client. Pass the client's [OfflineStore] as [store] to
  /// behave like the phone (offline copy, sync strip).
  static Future<AppState> withClient(HubClient client, {OfflineStore? store}) async {
    final s = AppState._(await SharedPreferences.getInstance(), client.baseUrl, '', store);
    s._client = client;
    s._listen(); // follow this client's online/offline changes, not the one made above
    return s;
  }

  final SharedPreferences _prefs;
  final OfflineStore? _store;
  FileStore? _files;

  /// Bytes the offline copy takes on this phone (0 where there is none).
  Future<int> storageBytes() async => await _files?.sizeBytes() ?? 0;

  /// Delete the offline copy. Changes not yet sent to the PC are kept; the rest downloads again
  /// on the next sync.
  Future<void> clearStorage() async {
    await _store?.clearCache();
    notifyListeners();
  }

  String _hubUrl;
  String _token;
  HubClient _client;
  StreamSubscription<void>? _sub;
  Timer? _timer;

  // ---------------- offline sync (phone) ----------------

  /// True where the app keeps an offline copy of a PC's data (a paired phone).
  bool get offlineEnabled => _store != null && paired;
  bool get isOffline => _client.isOffline;

  /// Changes made offline that the PC has not received yet.
  int get pendingChanges => _client.pendingChanges;
  DateTime? get lastSync => _client.lastSync;

  void _listen() {
    _sub?.cancel();
    _sub = _client.changes.listen((_) => notifyListeners());
  }

  /// Start background syncing: now, every 20 s, and whenever the app returns to the foreground.
  /// Does nothing on the desktop, which talks to the hub on the same PC.
  void startSync() {
    if (_store == null || _timer != null || !paired) return;
    WidgetsBinding.instance.addObserver(this);
    _timer = Timer.periodic(const Duration(seconds: 20), (_) => syncNow());
    syncNow();
  }

  /// Check the hub, send queued changes, refresh saved data. Never throws.
  Future<void> syncNow({bool force = false}) async {
    if (_store == null || !paired) return;
    try {
      await _client.syncNow(force: force);
    } catch (_) {}
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) syncNow();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _sub?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    local?.close();
    super.dispose();
  }

  String get hubUrl => _hubUrl;
  String get token => _token;
  HubClient get hub => _client;

  /// Gambit always works: on its own, or through a paired PC.
  bool get connected => true;

  /// A phone that shows a PC's data.
  bool get paired => isPhone && _hubUrl.isNotEmpty && _hubUrl != 'http://local';

  /// The AI coding agents (agy, OpenCode) run only on a PC: here, or on the PC this phone is
  /// paired with.
  bool get agentsAvailable => !isPhone || paired;

  // ---------------- first run and sample games ----------------

  /// False until the first-run wizard finished (or the device already had games or a PC).
  bool get onboarded =>
      _prefs.getBool('onboarded') ??
      (paired || (local?.db.countGames() ?? 1) > 0 || '${local?.db.settings()['chesscom_username'] ?? ''}${local?.db.settings()['lichess_username'] ?? ''}'.isNotEmpty);

  Future<void> finishOnboarding() async {
    await _prefs.setBool('onboarded', true);
    notifyListeners();
  }

  /// True while the app shows sample games instead of the user's own.
  bool get demo => _demo;
  bool _demo = false;

  Future<void> startDemo() async {
    final mine = local;
    if (mine == null) return;
    _client = await mine.demoClient();
    _demo = true;
    _listen();
    notifyListeners();
  }

  /// Back to the user's own data (and to the wizard if it was never finished).
  void stopDemo() {
    if (!_demo) return;
    _demo = false;
    local?.closeDemo();
    _client = _makeClient(local, _hubUrl, _token, _store);
    _listen();
    notifyListeners();
  }

  /// Restart the engine after its settings changed (or Stockfish was downloaded).
  Future<void> reloadEngine() async {
    await local?.startEngine();
    notifyListeners();
  }

  /// Turn what the user typed ("192.168.1.5", "pc.tailnet:8765") into a hub URL.
  static String normalizeAddress(String input) {
    var a = input.trim();
    if (a.isEmpty) return a;
    if (!a.startsWith('http://') && !a.startsWith('https://')) a = 'http://$a';
    final uri = Uri.parse(a);
    return uri.hasPort ? '${uri.scheme}://${uri.host}:${uri.port}' : '${uri.scheme}://${uri.host}:$hubPort';
  }

  /// Pair with a PC: this phone's own data goes to the PC first, then the phone shows the PC's.
  /// Returns what moved (per kind), or null when there was nothing local to move.
  Future<Map<String, int>?> pairWith(String url, String token) async {
    Map<String, int>? moved;
    final mine = local;
    if (mine != null && !paired) {
      final bundle = await mine.client().exportBundle();
      final hasData =
          (bundle['games'] as List).isNotEmpty || (bundle['repertoires'] as List).any((r) => r['builtin'] != 1);
      if (hasData) moved = await HubClient(baseUrl: url, token: token).mergeBundle(bundle);
    }
    await setHub(url, token);
    return moved;
  }

  Future<void> setHub(String url, String token) async {
    final changedHub = url.trim() != _hubUrl;
    _hubUrl = url.trim();
    _token = token.trim();
    await _prefs.setString('hubUrl', _hubUrl);
    await _prefs.setString('hubToken', _token);
    // Saved data and queued changes belong to one hub; a different PC starts clean.
    if (changedHub) await _store?.clearAll();
    _client = _makeClient(local, _hubUrl, _token, _store);
    _listen();
    notifyListeners();
    startSync();
    syncNow(force: true);
  }

  // ---------------- phone access (desktop) ----------------

  /// Desktop: whether the hub also listens on the network so paired phones can connect.
  /// Off by default; then only this PC can reach it.
  bool get allowPhones => _prefs.getBool('allowPhones') ?? false;

  /// Bumped when the hub must restart with new options; HubGate watches it.
  int get hubRestarts => _hubRestarts;
  int _hubRestarts = 0;

  Future<void> setAllowPhones(bool value) async {
    if (value == allowPhones) return;
    await _prefs.setBool('allowPhones', value);
    await local?.startServer(lan: value);
    _hubRestarts++;
    notifyListeners();
  }

  /// Unpair from the PC. The PC's games, reviews and training come along when it is reachable,
  /// so the phone keeps working on its own.
  ///
  /// What the phone did while paired is sent to the PC first. If some of it cannot be sent (PC
  /// off), this throws [UnsentChanges] and stays paired, unless [force] drops those changes.
  Future<void> disconnect({bool force = false}) async {
    final mine = local;
    if (paired) {
      await syncNow(force: true);
      if (_client.pendingChanges > 0 && !force) throw UnsentChanges(_client.pendingChanges);
      if (mine != null) {
        try {
          importBundle(mine.db, await _client.exportBundle().timeout(const Duration(seconds: 60)));
        } catch (_) {
          // PC not reachable: the phone keeps what it had before pairing
        }
      }
    }
    _timer?.cancel();
    _timer = null;
    WidgetsBinding.instance.removeObserver(this);
    await _prefs.remove('hubUrl');
    await _prefs.remove('hubToken');
    _hubUrl = '';
    _token = '';
    await _store?.clearAll();
    _client = _makeClient(local, '', '', _store);
    _listen();
    notifyListeners();
  }
}

/// Unpairing now would lose what this phone did while the PC was out of reach.
class UnsentChanges implements Exception {
  UnsentChanges(this.count);
  final int count;
  String get message =>
      "Can't reach your PC. $count change${count == 1 ? '' : 's'} from this phone not sent yet: turn the PC on and try again.";
  @override
  String toString() => message;
}

class AppScope extends InheritedNotifier<AppState> {
  const AppScope({super.key, required AppState state, required super.child}) : super(notifier: state);

  static AppState of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<AppScope>()!.notifier!;
  static AppState? maybeOf(BuildContext context) => context.dependOnInheritedWidgetOfExactType<AppScope>()?.notifier;
}
