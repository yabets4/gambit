import 'dart:async';

import 'package:chess_core/chess_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'file_store.dart';

/// App-wide settings and the hub client.
///
/// The PC runs the hub; the desktop app talks to it on localhost. The phone app pairs with the
/// hub once (address + 6-digit code), does no analysis, and keeps a copy of what it shows on disk:
/// without a connection it still opens saved games and trains openings, and it sends what it did
/// to the PC when the connection is back.
class AppState extends ChangeNotifier with WidgetsBindingObserver {
  AppState._(this._prefs, this._hubUrl, this._token, [this._store])
      : _client = HubClient(baseUrl: _hubUrl, token: _token, offline: _store) {
    _listen();
  }

  static const defaultDesktopHubUrl = 'http://127.0.0.1:8765';
  static const hubPort = 8765;

  static bool get isPhone =>
      defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS;

  static Future<AppState> load() async {
    final prefs = await SharedPreferences.getInstance();
    final url = prefs.getString('hubUrl') ?? (isPhone ? '' : defaultDesktopHubUrl);
    OfflineStore? store;
    FileStore? files;
    if (isPhone) {
      files = await FileStore.open();
      store = OfflineStore(files);
      await store.load();
    }
    return AppState._(prefs, url, prefs.getString('hubToken') ?? '', store).._files = files;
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

  /// True where the app keeps an offline copy (the phone).
  bool get offlineEnabled => _store != null;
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
    if (_store == null || _timer != null) return;
    WidgetsBinding.instance.addObserver(this);
    _timer = Timer.periodic(const Duration(seconds: 20), (_) => syncNow());
    syncNow();
  }

  /// Check the hub, send queued changes, refresh saved data. Never throws.
  Future<void> syncNow({bool force = false}) async {
    if (_store == null || !connected) return;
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
    super.dispose();
  }

  String get hubUrl => _hubUrl;
  String get token => _token;
  HubClient get hub => _client;

  /// False on a phone that has not been paired with the PC yet.
  bool get connected => _hubUrl.isNotEmpty;

  /// Turn what the user typed ("192.168.1.5", "pc.tailnet:8765") into a hub URL.
  static String normalizeAddress(String input) {
    var a = input.trim();
    if (a.isEmpty) return a;
    if (!a.startsWith('http://') && !a.startsWith('https://')) a = 'http://$a';
    final uri = Uri.parse(a);
    return uri.hasPort ? '${uri.scheme}://${uri.host}:${uri.port}' : '${uri.scheme}://${uri.host}:$hubPort';
  }

  Future<void> setHub(String url, String token) async {
    final changedHub = url.trim() != _hubUrl;
    _hubUrl = url.trim();
    _token = token.trim();
    await _prefs.setString('hubUrl', _hubUrl);
    await _prefs.setString('hubToken', _token);
    // Saved data and queued changes belong to one hub; a different PC starts clean.
    if (changedHub) await _store?.clearAll();
    _client = HubClient(baseUrl: _hubUrl, token: _token, offline: _store);
    _listen();
    notifyListeners();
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
    _hubRestarts++;
    notifyListeners();
  }

  Future<void> disconnect() async {
    await _prefs.remove('hubUrl');
    await _prefs.remove('hubToken');
    _hubUrl = isPhone ? '' : defaultDesktopHubUrl;
    _token = '';
    await _store?.clearAll();
    _client = HubClient(baseUrl: _hubUrl, offline: _store);
    _listen();
    notifyListeners();
  }
}

class AppScope extends InheritedNotifier<AppState> {
  const AppScope({super.key, required AppState state, required super.child}) : super(notifier: state);

  static AppState of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<AppScope>()!.notifier!;
  static AppState? maybeOf(BuildContext context) => context.dependOnInheritedWidgetOfExactType<AppScope>()?.notifier;
}
