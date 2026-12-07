/// Consent-gated Stockfish download for the desktop app.
///
/// The official release archive is fetched from GitHub, checked against a SHA-256 pinned here,
/// and only then unpacked into the app's data folder. A file that fails the check never reaches
/// its final path. The app must ask the user first and pass `consented: true`.
library;

import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import '../importers.dart' show defaultUserAgent;

class ConsentRequired implements Exception {
  @override
  String toString() => 'the download needs your permission first';
}

class HashMismatch implements Exception {
  HashMismatch(this.expected, this.actual);
  final String expected, actual;
  @override
  String toString() => 'the downloaded file is not the official release (SHA-256 $actual, expected $expected)';
}

class EngineAsset {
  const EngineAsset({required this.version, required this.url, required this.sha256, required this.sizeBytes});
  final String version;
  final Uri url;
  final String sha256; // lowercase hex
  final int sizeBytes; // shown in the consent dialog

  String get fileName => url.pathSegments.last;
}

const stockfishVersion = 'sf_19';
const _base = 'https://github.com/official-stockfish/Stockfish/releases/download/$stockfishVersion';

/// Official Stockfish 19 builds ("universal": the binary picks the best code path for the CPU).
final stockfishAssets = <String, EngineAsset>{
  'windows-x64': EngineAsset(
      version: stockfishVersion,
      url: Uri.parse('$_base/stockfish-windows-x86-64-universal.zip'),
      sha256: '3c8bf1f9ea66a09350a40df4f632288285ac206d99f33ab5842c408fc30b48a7',
      sizeBytes: 81431614),
  'windows-arm64': EngineAsset(
      version: stockfishVersion,
      url: Uri.parse('$_base/stockfish-windows-arm64-universal.zip'),
      sha256: '8372ad3f0d7276deb2c70f801f541ec7db463219fc6d9c7592864e542aa4f401',
      sizeBytes: 80190536),
  'linux-x64': EngineAsset(
      version: stockfishVersion,
      url: Uri.parse('$_base/stockfish-linux-x86-64-universal.tar.gz'),
      sha256: '9defc0d4e55d49c65a6d042f3e571a39fcea499ade6dbe741b53b8c65e03611f',
      sizeBytes: 81388977),
  'linux-arm64': EngineAsset(
      version: stockfishVersion,
      url: Uri.parse('$_base/stockfish-linux-arm64-universal.tar.gz'),
      sha256: 'fe26cfd1d9db4c8af3d21e24d9ff34cacb31c1f940085a7583da11796f2bac01',
      sizeBytes: 80181250),
};

/// The asset for this computer, or null (macOS, unknown CPU).
EngineAsset? stockfishAssetForHost() {
  final arm = (Platform.environment['PROCESSOR_ARCHITECTURE'] ?? '').toUpperCase().contains('ARM') ||
      Platform.version.contains('arm64');
  if (Platform.isWindows) return stockfishAssets[arm ? 'windows-arm64' : 'windows-x64'];
  if (Platform.isLinux) return stockfishAssets[arm ? 'linux-arm64' : 'linux-x64'];
  return null;
}

/// Path the engine is installed at inside [dir].
String stockfishPathIn(Directory dir) => '${dir.path}${Platform.pathSeparator}stockfish${Platform.isWindows ? '.exe' : ''}';

/// Download, verify and unpack Stockfish into [dir]. Returns the executable.
Future<File> downloadStockfish(
  EngineAsset asset,
  Directory dir, {
  required bool consented,
  http.Client? client,
  void Function(int received, int total)? progress,
}) async {
  if (!consented) throw ConsentRequired();
  final c = client ?? http.Client();
  await dir.create(recursive: true);
  final tmp = File('${dir.path}${Platform.pathSeparator}${asset.fileName}.part');
  try {
    final res = await c.send(http.Request('GET', asset.url)..headers['User-Agent'] = defaultUserAgent);
    if (res.statusCode != 200) throw HttpException('HTTP ${res.statusCode}', uri: asset.url);
    final total = res.contentLength ?? asset.sizeBytes;
    final sink = tmp.openWrite();
    var got = 0;
    await for (final chunk in res.stream) {
      sink.add(chunk);
      got += chunk.length;
      progress?.call(got, total);
    }
    await sink.close();
    final actual = (await sha256.bind(tmp.openRead()).first).toString();
    if (actual != asset.sha256) throw HashMismatch(asset.sha256, actual);
    return await _unpack(tmp, asset.fileName, dir);
  } finally {
    if (await tmp.exists()) await tmp.delete();
    if (client == null) c.close();
  }
}

Future<File> _unpack(File archiveFile, String name, Directory dir) async {
  final bytes = await archiveFile.readAsBytes();
  final archive = name.endsWith('.zip')
      ? ZipDecoder().decodeBytes(bytes)
      : TarDecoder().decodeBytes(GZipDecoder().decodeBytes(bytes));
  ArchiveFile? best;
  for (final f in archive) {
    final base = f.name.split('/').last;
    final isExe = Platform.isWindows ? base.endsWith('.exe') : !base.contains('.');
    if (f.isFile && base.startsWith('stockfish') && isExe && (best == null || f.size > best.size)) best = f;
  }
  if (best == null) throw const FormatException('no Stockfish program found in the download');
  final out = File(stockfishPathIn(dir));
  await out.writeAsBytes(best.readBytes()!, flush: true);
  if (!Platform.isWindows) await Process.run('chmod', ['+x', out.path]);
  return out;
}

// ---------------- the full network for the phone engine ----------------

/// The full-size net matching the phone's Stockfish (multistockfish 0.7: SF 19). Nets are named
/// after the start of their SHA-256, so the name itself is the fingerprint we check.
const fullNetName = 'nn-1a298aa575a0.nnue';
final fullNetUrl = Uri.parse('https://tests.stockfishchess.org/api/nn/$fullNetName');

/// Where the full net is kept inside [dir].
String fullNetPathIn(Directory dir) => '${dir.path}${Platform.pathSeparator}$fullNetName';

/// Size of the full net in bytes (a HEAD request), or null if it cannot be found out.
Future<int?> fullNetSize({http.Client? client}) async {
  final c = client ?? http.Client();
  try {
    final r = await c.head(fullNetUrl, headers: {'User-Agent': defaultUserAgent}).timeout(const Duration(seconds: 10));
    return r.statusCode == 200 ? r.contentLength : null;
  } catch (_) {
    return null;
  } finally {
    if (client == null) c.close();
  }
}

/// Download and verify the full net into [dir]. Returns the file.
Future<File> downloadFullNet(Directory dir, {required bool consented, http.Client? client, void Function(int received, int total)? progress}) async {
  if (!consented) throw ConsentRequired();
  final c = client ?? http.Client();
  await dir.create(recursive: true);
  final out = File(fullNetPathIn(dir));
  final tmp = File('${out.path}.part');
  try {
    final res = await c.send(http.Request('GET', fullNetUrl)..headers['User-Agent'] = defaultUserAgent);
    if (res.statusCode != 200) throw HttpException('HTTP ${res.statusCode}', uri: fullNetUrl);
    final total = res.contentLength ?? 0;
    final sink = tmp.openWrite();
    var got = 0;
    await for (final chunk in res.stream) {
      sink.add(chunk);
      got += chunk.length;
      progress?.call(got, total);
    }
    await sink.close();
    final actual = (await sha256.bind(tmp.openRead()).first).toString();
    final expected = fullNetName.substring(3, 15);
    if (!actual.startsWith(expected)) throw HashMismatch('$expected…', actual);
    return await tmp.rename(out.path);
  } finally {
    if (await tmp.exists()) await tmp.delete();
    if (client == null) c.close();
  }
}
