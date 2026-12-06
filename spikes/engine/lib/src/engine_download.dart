import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

class ConsentRequired implements Exception {
  @override
  String toString() => 'ConsentRequired: user has not approved this download';
}

class HashMismatch implements Exception {
  HashMismatch(this.expected, this.actual);
  final String expected, actual;
  @override
  String toString() => 'HashMismatch expected=$expected actual=$actual';
}

/// What to fetch. Fill in real URLs and pinned hashes before shipping:
/// the official Stockfish release asset + its hash, recorded in the repo.
class EngineAsset {
  const EngineAsset({required this.url, required this.sha256, required this.fileName, this.sizeBytes});
  final Uri url;
  final String sha256; // lowercase hex
  final String fileName;
  final int? sizeBytes; // shown in the consent dialog
}

/// Stub: consent-gated download with SHA-256 check. [consented] must come from
/// an explicit user action (dialog showing url + size). Writes to a temp file,
/// verifies, then renames, so a bad file never sits at the final path.
/// Archive extraction (zip/tar) is not implemented in the stub.
Future<File> downloadEngine(
  EngineAsset asset,
  Directory dir, {
  required bool consented,
  http.Client? client,
}) async {
  if (!consented) throw ConsentRequired();
  final c = client ?? http.Client();
  try {
    final req = http.Request('GET', asset.url);
    final res = await c.send(req);
    if (res.statusCode != 200) throw HttpException('HTTP ${res.statusCode}', uri: asset.url);
    await dir.create(recursive: true);
    final tmp = File('${dir.path}/${asset.fileName}.part');
    final sink = tmp.openWrite();
    await res.stream.pipe(sink);
    final actual = (await sha256.bind(tmp.openRead()).first).toString();
    if (actual != asset.sha256.toLowerCase()) {
      await tmp.delete();
      throw HashMismatch(asset.sha256, actual);
    }
    return await tmp.rename('${dir.path}/${asset.fileName}');
  } finally {
    if (client == null) c.close();
  }
}
