import 'dart:io';

import 'package:flutter/services.dart';

/// Real fonts for widget tests, so text measures as it does in the app. The default test font
/// (Ahem) draws every glyph as a wide box and makes labels overflow that fit on a device.
/// Windows: the app's Segoe UI. Elsewhere: Flutter's bundled Roboto under the same name.
Future<void> loadTestFonts() async {
  Future<void> family(String name, List<String> files) async {
    final existing = files.where((f) => File(f).existsSync()).toList();
    if (existing.isEmpty) return;
    final loader = FontLoader(name);
    for (final f in existing) {
      loader.addFont(Future.value(ByteData.view(File(f).readAsBytesSync().buffer)));
    }
    await loader.load();
  }

  final bundled = '${flutterRoot()}/bin/cache/artifacts/material_fonts';
  if (Platform.isWindows) {
    await family('Segoe UI', [
      'C:/Windows/Fonts/segoeui.ttf',
      'C:/Windows/Fonts/seguisb.ttf',
      'C:/Windows/Fonts/segoeuib.ttf',
      'C:/Windows/Fonts/seguibl.ttf',
    ]);
  } else {
    await family('Segoe UI', [
      for (final w in ['Regular', 'Medium', 'Bold', 'Black', 'Italic']) '$bundled/Roboto-$w.ttf',
    ]);
  }
  await family('MaterialIcons', ['$bundled/MaterialIcons-Regular.otf']);
}

/// The Flutter SDK folder: `FLUTTER_ROOT` if set, else found from the running test binary
/// (`<sdk>/bin/cache/artifacts/engine/<platform>/flutter_tester`).
String flutterRoot() {
  final env = Platform.environment['FLUTTER_ROOT'];
  if (env != null && env.isNotEmpty) return env.replaceAll(r'\', '/');
  Directory? d = File(Platform.resolvedExecutable).parent;
  for (var i = 0; i < 8 && d != null; i++) {
    if (Directory('${d.path}/bin/cache/artifacts').existsSync()) return d.path.replaceAll(r'\', '/');
    final parent = d.parent;
    d = parent.path == d.path ? null : parent;
  }
  throw StateError('Flutter SDK not found: set FLUTTER_ROOT to the SDK folder.');
}
