import 'package:chess_trainer/update_checker.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

http.Client _fake(int code, [String body = '']) => MockClient((_) async => http.Response(body, code));

void main() {
  test('compareVersions', () {
    expect(compareVersions('1.2.0', '1.1.9'), greaterThan(0));
    expect(compareVersions('1.0', '1.0.0'), 0);
    expect(compareVersions('1.0.0+3', '1.0.0'), 0);
    expect(compareVersions('0.9.10', '0.9.9'), greaterThan(0));
    expect(compareVersions('1.0.0-beta', '1.0.1'), lessThan(0));
  });

  test('newer release found, apk picked', () async {
    final c = UpdateChecker(client: _fake(200, '''{"tag_name":"v1.1.0","html_url":"https://github.com/x/y/releases/tag/v1.1.0","body":"notes",
      "assets":[{"name":"src.zip","browser_download_url":"z"},{"name":"app-arm64.APK","browser_download_url":"https://a/apk"}]}'''));
    final r = await c.check('1.0.0');
    expect(r.hasUpdate, isTrue);
    expect(r.latest!.version, '1.1.0');
    expect(r.latest!.assetUrl, 'https://a/apk');
  });

  test('windows and linux pick their own asset', () async {
    const body = '{"tag_name":"v2.0.0","assets":['
        '{"name":"Gambit-2.0.0.apk","browser_download_url":"u/apk"},'
        '{"name":"Gambit-2.0.0-windows.zip","browser_download_url":"u/win"},'
        '{"name":"Gambit-x86_64.AppImage","browser_download_url":"u/linux"}]}';
    for (final (os, want) in [('android', 'u/apk'), ('windows', 'u/win'), ('linux', 'u/linux')]) {
      final r = await UpdateChecker(client: _fake(200, body)).check('1.0.0', assetSuffixes: UpdateChecker.assetSuffixesFor(os));
      expect(r.latest!.assetUrl, want, reason: os);
    }
  });

  test('same version, 404, rate limit', () async {
    expect((await UpdateChecker(client: _fake(200, '{"tag_name":"v1.0.0"}')).check('1.0.0')).hasUpdate, isFalse);
    expect((await UpdateChecker(client: _fake(404)).check('1.0.0')).hasUpdate, isFalse);
    expect(UpdateChecker(client: _fake(403)).check('1.0.0'), throwsA(isA<UpdateCheckException>()));
  });
}
