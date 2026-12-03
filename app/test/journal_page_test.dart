// Sacrifice journal page against a mock hub. Runs on any OS (no Windows fonts needed).
// Set JOURNAL_PREVIEW_DIR to also write desktop and phone renders there as PNG, e.g.
//   JOURNAL_PREVIEW_DIR=/tmp/shots flutter test test/journal_page_test.dart
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:chess_core/chess_core.dart';
import 'package:chess_trainer/app_state.dart';
import 'package:chess_trainer/ui/journal_page.dart';
import 'package:chess_trainer/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fonts.dart';

class _Hub {
  final puts = <({String path, Map<String, dynamic> body})>[];
  bool failWrites = false;

  HubClient client() => HubClient(
        baseUrl: 'http://hub',
        client: MockClient((req) async {
          final p = req.url.path;
          if (req.method == 'GET' && p == '/api/journal') {
            return http.Response.bytes(File('test/fixtures/journal.json').readAsBytesSync(), 200,
                headers: {'content-type': 'application/json; charset=utf-8'});
          }
          if (req.method == 'PUT' && p.startsWith('/api/journal/')) {
            if (failWrites) return http.Response('{"detail":"boom"}', 500);
            final body = jsonDecode(req.body) as Map<String, dynamic>;
            puts.add((path: p, body: body));
            return http.Response(
                jsonEncode({'note': body['note'] ?? 'kept note', 'starred': body['starred'] ?? false}), 200);
          }
          return http.Response('{"detail":"not found"}', 404);
        }),
      );
}

Future<void> _open(WidgetTester t, _Hub hub, {Size size = const Size(1200, 1400)}) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1.0;
  addTearDown(t.view.reset);
  final state = await AppState.withClient(hub.client());
  await t.pumpWidget(AppScope(
    state: state,
    child: MaterialApp(debugShowCheckedModeBanner: false, theme: buildTheme(), home: const JournalPage()),
  ));
  for (var i = 0; i < 4; i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await t.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _settle(WidgetTester t) async {
  for (var i = 0; i < 3; i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await t.pump(const Duration(milliseconds: 200));
  }
}

void main() {
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await loadTestFonts();
  });

  testWidgets('lists entries with verdicts and filters them', (t) async {
    await _open(t, _Hub());
    expect(find.text('4. Bxf7+'), findsOneWidget);
    expect(find.text('6. Nxf7'), findsOneWidget);
    expect(find.text('2. f4'), findsOneWidget);
    expect(find.textContaining('the engine calls it Brilliant'), findsOneWidget);
    expect(find.textContaining('the engine calls it a mistake (15%'), findsOneWidget);
    expect(find.textContaining('Engine preferred d4 exd4 O-O'), findsOneWidget);
    expect(find.text('The king had no defenders and my queen comes to h5 with check.'), findsOneWidget);

    await t.tap(find.text('Brilliant  1'));
    await _settle(t);
    expect(find.text('4. Bxf7+'), findsOneWidget);
    expect(find.text('6. Nxf7'), findsNothing);

    await t.tap(find.text('Sacrifices  2'));
    await _settle(t);
    expect(find.text('4. Bxf7+'), findsNothing);
    expect(find.text('2. f4'), findsOneWidget);
  });

  testWidgets('starring saves to the hub and updates the count', (t) async {
    final hub = _Hub();
    await _open(t, hub);
    expect(find.text('Starred  1'), findsOneWidget);
    await t.tap(find.byTooltip('Keep in archive').first);
    await _settle(t);
    expect(hub.puts.single.path, '/api/journal/lichess%3Ag2/11');
    expect(hub.puts.single.body, {'starred': true});
    expect(find.text('Starred  2'), findsOneWidget);
  });

  testWidgets('a failed save is rolled back and explained', (t) async {
    final hub = _Hub()..failWrites = true;
    await _open(t, hub);
    await t.tap(find.byTooltip('Keep in archive').first);
    await _settle(t);
    expect(find.text('Starred  1'), findsOneWidget);
    expect(find.text("Couldn't save the star: boom."), findsOneWidget);
  });

  testWidgets('writes a note', (t) async {
    final hub = _Hub();
    await _open(t, hub);
    await t.tap(find.text('Why did you go for it? Add a note').first);
    await _settle(t);
    await t.enterText(find.byType(TextField), '  Wanted the f-file open  ');
    await t.tap(find.text('Save note'));   // phones get a bottom sheet (tests run as Android)
    await _settle(t);
    expect(hub.puts.single.body, {'note': 'Wanted the f-file open'});
    expect(find.text('Wanted the f-file open'), findsOneWidget);
  });

  final previewDir = Platform.environment['JOURNAL_PREVIEW_DIR'];
  testWidgets('preview renders', skip: previewDir == null, (t) async {
    await t.runAsync(() async {
      final root = Platform.environment['FLUTTER_ROOT']!;
      final fonts = '$root/bin/cache/artifacts/material_fonts';
      Future<void> family(String name, List<String> files) async {
        final loader = FontLoader(name);
        for (final f in files) {
          loader.addFont(Future.value(ByteData.view(File(f).readAsBytesSync().buffer)));
        }
        await loader.load();
      }
      // Roboto stands in for Segoe UI so the preview is readable off Windows.
      await family('Segoe UI', ['$fonts/Roboto-Regular.ttf', '$fonts/Roboto-Medium.ttf', '$fonts/Roboto-Bold.ttf',
                                '$fonts/Roboto-Black.ttf', '$fonts/Roboto-Italic.ttf']);
      await family('MaterialIcons', ['$fonts/MaterialIcons-Regular.otf']);
    });
    for (final (name, size) in [('journal_desktop', const Size(1100, 1300)), ('journal_phone', const Size(400, 1500))]) {
      await _open(t, _Hub(), size: size);
      await t.runAsync(() async {
        for (final e in find.byType(Image).evaluate()) {
          await precacheImage((e.widget as Image).image, e);
        }
      });
      await t.pump(const Duration(milliseconds: 300));
      final boundary = t.renderObject<RenderRepaintBoundary>(find.byType(RepaintBoundary).first);
      await t.runAsync(() async {
        final img = await boundary.toImage();
        final png = await img.toByteData(format: ui.ImageByteFormat.png);
        File('$previewDir/$name.png').writeAsBytesSync(png!.buffer.asUint8List());
      });
    }
  });
}
