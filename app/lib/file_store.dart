import 'dart:convert';
import 'dart:io';

import 'package:chess_core/chess_core.dart';
import 'package:path_provider/path_provider.dart';

/// Offline cache on disk: one small file per key, in the app's private folder.
class FileStore implements KeyValueStore {
  FileStore._(this._dir);

  Directory _dir;

  static Future<FileStore> open() async {
    final base = await getApplicationSupportDirectory();
    final dir = Directory('${base.path}${Platform.pathSeparator}offline');
    await dir.create(recursive: true);
    return FileStore._(dir);
  }

  /// Two independent 32-bit FNV-1a hashes plus the key length: a fixed-size file name that two
  /// different keys will not share in practice.
  static String _name(String key) {
    var a = 0x811c9dc5, b = 0x01000193;
    for (final u in utf8.encode(key)) {
      a = ((a ^ u) * 0x01000193) & 0xffffffff;
      b = ((b ^ u) * 0x85ebca6b) & 0xffffffff;
    }
    return '${a.toRadixString(16).padLeft(8, '0')}${b.toRadixString(16).padLeft(8, '0')}${key.length.toRadixString(16)}.json';
  }

  File _file(String key) => File('${_dir.path}${Platform.pathSeparator}${_name(key)}');

  @override
  Future<String?> read(String key) async {
    final f = _file(key);
    try {
      return await f.exists() ? await f.readAsString() : null;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> write(String key, String value) async {
    final f = _file(key);
    final tmp = File('${f.path}.tmp');
    // Write beside the target and rename, so a crash never leaves a half-written file.
    await tmp.writeAsString(value, flush: true);
    await tmp.rename(f.path);
  }

  @override
  Future<void> delete(String key) async {
    final f = _file(key);
    if (await f.exists()) await f.delete();
  }

  /// Bytes used by the offline folder.
  Future<int> sizeBytes() async {
    var total = 0;
    if (!await _dir.exists()) return 0;
    await for (final e in _dir.list(recursive: true, followLinks: false)) {
      if (e is File) {
        try {
          total += await e.length();
        } catch (_) {}
      }
    }
    return total;
  }

  @override
  Future<void> clear() async {
    if (await _dir.exists()) await _dir.delete(recursive: true);
    _dir = await _dir.create(recursive: true);
  }
}
