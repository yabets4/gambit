import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// The coach's API keys, in the system's secure storage (Keychain, Android Keystore, Windows
/// Credential Manager, libsecret). Never in the database, never synced to a PC, never logged.
class KeyStore {
  KeyStore._(this._storage, this._keys);

  final FlutterSecureStorage _storage;
  final Map<String, String> _keys;

  static const providers = ['openai', 'anthropic', 'gemini'];
  static String _name(String provider) => 'coach_key_$provider';

  static Future<KeyStore> open() async {
    const storage = FlutterSecureStorage();
    final keys = <String, String>{};
    for (final p in providers) {
      try {
        final v = await storage.read(key: _name(p));
        if (v != null && v.isNotEmpty) keys[p] = v;
      } catch (_) {
        // no secure storage on this system (e.g. Linux without a keyring): keys can't be saved
      }
    }
    return KeyStore._(storage, keys);
  }

  /// For tests: keys held in memory only.
  static KeyStore memory([Map<String, String> keys = const {}]) => KeyStore._(const FlutterSecureStorage(), {...keys});

  String? key(String provider) => _keys[provider];
  bool has(String provider) => (_keys[provider] ?? '').isNotEmpty;

  /// Save (or with an empty [value], remove) a key. Throws if the system has no secure storage.
  Future<void> setKey(String provider, String value) async {
    final v = value.trim();
    if (v.isEmpty) {
      _keys.remove(provider);
      await _storage.delete(key: _name(provider));
    } else {
      await _storage.write(key: _name(provider), value: v);
      _keys[provider] = v;
    }
  }
}
