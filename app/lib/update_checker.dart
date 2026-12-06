import 'dart:convert';

import 'package:http/http.dart' as http;

/// Newest GitHub release, as reported by the Releases API.
class ReleaseInfo {
  const ReleaseInfo({required this.version, required this.url, this.notes = '', this.assetUrl});

  /// Tag without a leading "v", e.g. `1.2.0`.
  final String version;

  /// Release page; opened in the browser so the user installs the APK themselves.
  final String url;
  final String notes;

  /// Direct link to the first release asset matching this platform, when there is one.
  final String? assetUrl;
}

class UpdateResult {
  const UpdateResult.upToDate(this.current) : latest = null;
  const UpdateResult.available(this.current, ReleaseInfo this.latest);

  final String current;
  final ReleaseInfo? latest;
  bool get hasUpdate => latest != null;
}

class UpdateCheckException implements Exception {
  UpdateCheckException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Checks `https://api.github.com/repos/<repo>/releases/latest` (public repo, no token).
/// Drafts and prereleases are never returned by that endpoint.
class UpdateChecker {
  UpdateChecker({this.repo = 'yabets4/gambit', http.Client? client}) : _http = client ?? http.Client();

  final String repo;
  final http.Client _http;

  String get releasesPage => 'https://github.com/$repo/releases';

  /// File suffixes of the installable asset for this OS, in order of preference.
  static List<String> assetSuffixesFor(String os) => switch (os) {
        'android' => const ['.apk'],
        'windows' => const ['.msix', '.msi', '-windows.zip', '.exe', '.zip'],
        'linux' => const ['.appimage', '.deb', '-linux.tar.gz', '.tar.gz'],
        _ => const [],
      };

  Future<UpdateResult> check(String currentVersion, {List<String> assetSuffixes = const ['.apk']}) async {
    final http.Response r;
    try {
      r = await _http.get(
        Uri.https('api.github.com', '/repos/$repo/releases/latest'),
        headers: {'Accept': 'application/vnd.github+json', 'User-Agent': 'Gambit/$currentVersion (+https://github.com/$repo)'},
      ).timeout(const Duration(seconds: 15));
    } catch (_) {
      throw UpdateCheckException('Could not reach GitHub. Check your connection.');
    }
    if (r.statusCode == 404) return UpdateResult.upToDate(currentVersion); // no release published yet
    if (r.statusCode == 403 || r.statusCode == 429) {
      throw UpdateCheckException('GitHub rate limit hit. Try again in a few minutes.');
    }
    if (r.statusCode != 200) throw UpdateCheckException('GitHub answered ${r.statusCode}.');
    final j = jsonDecode(r.body) as Map<String, dynamic>;
    final tag = (j['tag_name'] as String? ?? '').replaceFirst(RegExp(r'^[vV]'), '');
    if (tag.isEmpty) throw UpdateCheckException('Latest release has no version tag.');
    if (compareVersions(tag, currentVersion) <= 0) return UpdateResult.upToDate(currentVersion);
    final names = <(String, String)>[
      for (final a in (j['assets'] as List? ?? const []).cast<Map<String, dynamic>>())
        ((a['name'] as String? ?? '').toLowerCase(), a['browser_download_url'] as String? ?? ''),
    ];
    String? asset;
    for (final suffix in assetSuffixes) {
      for (final (name, url) in names) {
        if (url.isNotEmpty && name.endsWith(suffix)) {
          asset = url;
          break;
        }
      }
      if (asset != null) break;
    }
    return UpdateResult.available(
      currentVersion,
      ReleaseInfo(
        version: tag,
        url: j['html_url'] as String? ?? releasesPage,
        notes: (j['body'] as String? ?? '').trim(),
        assetUrl: asset,
      ),
    );
  }

  void close() => _http.close();
}

/// Compares dotted versions numerically; ignores a `+build` suffix and any `-pre` tail.
/// Returns <0, 0, >0 like [Comparable].
int compareVersions(String a, String b) {
  List<int> parse(String v) => v
      .split('+')
      .first
      .split('-')
      .first
      .split('.')
      .map((p) => int.tryParse(p) ?? 0)
      .toList();
  final x = parse(a), y = parse(b);
  for (var i = 0; i < (x.length > y.length ? x.length : y.length); i++) {
    final d = (i < x.length ? x[i] : 0) - (i < y.length ? y[i] : 0);
    if (d != 0) return d;
  }
  return 0;
}
