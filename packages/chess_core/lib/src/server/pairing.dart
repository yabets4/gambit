/// Phone pairing and per-device tokens. Port of the device half of `hub/hub/security.py`.
///
/// The PC shows a 6-digit code (valid 10 minutes); the phone sends it once and gets its own
/// token. Only the token's SHA-256 is stored, so a copied database does not leak tokens, and the
/// PC can revoke each device.
library;

import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';

import '../store.dart';
import 'api_error.dart';

const pairCodeSeconds = 600;

String _hash(String token) => sha256.convert(utf8.encode(token)).toString();

/// Constant-time string compare.
bool _same(String a, String b) {
  if (a.length != b.length) return false;
  var d = 0;
  for (var i = 0; i < a.length; i++) {
    d |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
  }
  return d == 0;
}

/// Wrong codes are counted per client address, so one device guessing cannot lock out the real
/// phone. A global cap still ends the code if many addresses guess.
class PairLimiter {
  static const perClient = 5, global = 30;
  final _byClient = <String, int>{};
  var _total = 0;

  void reset() {
    _byClient.clear();
    _total = 0;
  }

  bool blocked(String client) => (_byClient[client] ?? 0) >= perClient;

  /// Record a wrong code. True when the code must be thrown away (global cap reached).
  bool fail(String client) {
    _byClient[client] = (_byClient[client] ?? 0) + 1;
    return ++_total >= global;
  }
}

class PairingService {
  PairingService(this.db, {Random? random}) : _rand = random ?? Random.secure();

  final GambitDb db;
  final Random _rand;
  final limiter = PairLimiter();
  String? _code;
  DateTime _expires = DateTime.fromMillisecondsSinceEpoch(0);

  String _hex(int bytes) => [for (var i = 0; i < bytes; i++) _rand.nextInt(256).toRadixString(16).padLeft(2, '0')].join();

  /// Start pairing: a new code, valid [pairCodeSeconds].
  String start() {
    _code = _rand.nextInt(1000000).toString().padLeft(6, '0');
    _expires = DateTime.now().add(const Duration(seconds: pairCodeSeconds));
    limiter.reset();
    return _code!;
  }

  /// Trade the code for a device token. Throws [ApiError] (410 no code, 429 blocked, 401 wrong).
  String claim(String code, {String? name, required String client}) {
    final current = _code;
    if (current == null || DateTime.now().isAfter(_expires)) {
      throw ApiError(410, 'no active pairing code; start pairing on the PC');
    }
    if (limiter.blocked(client)) {
      throw ApiError(429, 'too many wrong codes from this device; start pairing again on the PC');
    }
    if (!_same(code.trim(), current)) {
      if (limiter.fail(client)) _code = null;
      throw ApiError(401, 'wrong code');
    }
    _code = null;
    return issueToken(name ?? 'Phone');
  }

  String issueToken(String name) {
    final bytes = List<int>.generate(24, (_) => _rand.nextInt(256));
    final token = base64Url.encode(bytes).replaceAll('=', '');
    final n = name.trim().isEmpty ? 'Device' : name.trim();
    db.run('INSERT INTO devices (id, name, hash, created, last_seen) VALUES (?, ?, ?, ?, NULL)',
        [_hex(6), n.length > 60 ? n.substring(0, 60) : n, _hash(token), nowSeconds()]);
    return token;
  }

  /// True for a token of a paired device; updates its last-seen time (at most once a minute).
  bool check(String? token) {
    if (token == null || token.isEmpty) return false;
    final h = _hash(token);
    for (final d in db.select('SELECT id, hash, last_seen FROM devices')) {
      if (_same(d['hash'] as String, h)) {
        final now = nowSeconds();
        final seen = d['last_seen'] as int?;
        if (seen == null || now - seen > 60) db.run('UPDATE devices SET last_seen = ? WHERE id = ?', [now, d['id']]);
        return true;
      }
    }
    return false;
  }

  List<DbRow> devices() => db.select('SELECT id, name, created, last_seen FROM devices ORDER BY created');

  bool revoke(String id) => db.run('DELETE FROM devices WHERE id = ?', [id]) > 0;
}
