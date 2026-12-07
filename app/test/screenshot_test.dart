// Renders real screens to PNG so the UI can be checked without a display.
//   flutter test test/screenshot_test.dart --update-goldens
// Output: test/goldens/*.png. Fixtures: test/fixtures/*.json (captured from the hub).
@Tags(['screenshots'])
library;

import 'dart:io';

import 'package:chess_core/chess_core.dart';
import 'package:chess_trainer/app_state.dart';
import 'package:chess_trainer/ui/connect_page.dart';
import 'package:chess_trainer/ui/welcome_page.dart';
import 'package:chess_trainer/ui/home_shell.dart';
import 'package:chess_trainer/ui/insights_page.dart';
import 'package:chess_trainer/ui/openings_page.dart';
import 'package:chess_trainer/ui/repertoire_page.dart';
import 'package:chess_trainer/ui/settings_page.dart';
import 'package:chess_trainer/ui/trainer_page.dart';
import 'package:chess_trainer/ui/review_page.dart';
import 'package:chess_trainer/ui/theme.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fonts.dart' show flutterRoot;

Future<void> _loadFonts() async {
  Future<void> family(String name, List<String> files) async {
    final loader = FontLoader(name);
    for (final f in files) {
      final bytes = File(f).readAsBytesSync();
      loader.addFont(Future.value(ByteData.view(bytes.buffer)));
    }
    await loader.load();
  }

  await family('Segoe UI', [
    'C:/Windows/Fonts/segoeui.ttf',
    'C:/Windows/Fonts/seguisb.ttf',
    'C:/Windows/Fonts/segoeuib.ttf',
    'C:/Windows/Fonts/seguibl.ttf',
  ]);
  await family('Segoe UI Symbol', ['C:/Windows/Fonts/seguisym.ttf']);
  await family('Consolas', ['C:/Windows/Fonts/consola.ttf']);
  await family('MaterialIcons', ['${flutterRoot()}/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf']);
}

HubClient _client() => HubClient(
      baseUrl: 'http://hub',
      client: MockClient((req) async {
        final p = req.url.path;
        if (p == '/api/jobs') return http.Response('[]', 200);
        if (p == '/api/gambit/send') return http.Response('{"conv":"x","user_id":1,"reply_id":2}', 200);
        if (p == '/api/gambit/conversations') return http.Response('{"conversations":[]}', 200);
        final name = switch (p) {
          '/api/status' => 'status',
          '/api/games' => 'games',
          _ when p.startsWith('/api/games/') => 'game',
          '/api/openings' => 'openings',
          '/api/explorer' => 'explorer',
          '/api/insights' => 'insights',
          _ when p.startsWith('/api/gambit/conversations/') => 'gambit',
          '/api/openings/next' => 'train_learn',
          _ when p.endsWith('/coverage') => 'coverage',
          _ when p.startsWith('/api/openings/repertoires/') => 'repertoire',
          _ => null,
        };
        if (name == null) return http.Response('{"detail":"not found"}', 404);
        return http.Response.bytes(File('test/fixtures/$name.json').readAsBytesSync(), 200,
            headers: {'content-type': 'application/json; charset=utf-8'});
      }),
    );

Future<void> _shot(WidgetTester tester, Widget home, String name, Size size,
    {Future<void> Function(WidgetTester)? after, double textScale = 1}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  final state = await AppState.withClient(_client());
  await tester.pumpWidget(AppScope(
    state: state,
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: buildTheme(),
      home: home,
      builder: textScale == 1
          ? null
          : (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)), child: child!),
    ),
  ));
  // Let HTTP futures and image decoding finish.
  for (var i = 0; i < 6; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 150)));
    await tester.pump(const Duration(milliseconds: 100));
  }
  await tester.runAsync(() async {
    for (final e in find.byType(Image).evaluate()) {
      final img = e.widget as Image;
      await precacheImage(img.image, e);
    }
  });
  await tester.pump(const Duration(milliseconds: 500));
  if (after != null) {
    await after(tester);
    await _settle(tester);
  }
  await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/$name.png'));
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 150)));
    await tester.pump(const Duration(milliseconds: 150));
  }
  await tester.runAsync(() async {
    for (final e in find.byType(Image).evaluate()) {
      await precacheImage((e.widget as Image).image, e);
    }
  });
  await tester.pump(const Duration(milliseconds: 600));
}

Future<void> _settleShot(WidgetTester tester, String name) async {
  await _settle(tester);
  await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/$name.png'));
}

/// A test of the Windows app: mouse-sized controls and desktop behaviour.
void testDesktop(String name, Future<void> Function(WidgetTester) body) => testWidgets(name, (t) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      try {
        await body(t);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

void main() {
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await _loadFonts();
  });

  testDesktop('games desktop', (t) => _shot(t, const HomeShell(), 'games_desktop', const Size(1360, 860)));
  testWidgets('games phone', (t) => _shot(t, const HomeShell(), 'games_phone', const Size(400, 860)));
  testDesktop('review desktop', (t) async {
    await _shot(t, const ReviewPage(gameId: 'x'), 'review_start_desktop', const Size(1360, 860));
    // Step into the game to a notable move.
    for (var i = 0; i < 12; i++) {
      await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    }
    for (var i = 0; i < 4; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await t.pump(const Duration(milliseconds: 300));
    }
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/review_move_desktop.png'));
  });
  testWidgets('review phone', (t) => _shot(t, const ReviewPage(gameId: 'x'), 'review_phone', const Size(400, 860)));
  testWidgets('connect phone', (t) => _shot(t, const ConnectPage(), 'connect_phone', const Size(400, 860)));
  testWidgets('welcome phone', (t) => _shot(t, const WelcomePage(), 'welcome_phone', const Size(400, 860)));
  // 200% text: nothing may overflow or clip
  testWidgets('welcome phone 200%', (t) => _shot(t, const WelcomePage(), 'welcome_phone_200', const Size(400, 860), textScale: 2));
  testWidgets('review phone 200%', (t) => _shot(t, const ReviewPage(gameId: 'x'), 'review_phone_200', const Size(400, 860), textScale: 2));
  testDesktop('welcome desktop', (t) => _shot(t, const WelcomePage(), 'welcome_desktop', const Size(1360, 860)));
  testDesktop('openings desktop', (t) => _shot(t, const Scaffold(body: OpeningsPage()), 'openings_desktop', const Size(1360, 860)));
  testWidgets('openings phone', (t) => _shot(t, const Scaffold(body: OpeningsPage()), 'openings_phone', const Size(400, 860)));
  testDesktop('repertoire lessons', (t) => _shot(t, const RepertoirePage(repId: 1), 'repertoire_lessons', const Size(1360, 860)));
  testDesktop('repertoire tree', (t) => _shot(t, const RepertoirePage(repId: 1, initialTab: 1), 'repertoire_tree', const Size(1360, 860)));
  testDesktop('repertoire coverage', (t) => _shot(t, const RepertoirePage(repId: 1, initialTab: 2), 'repertoire_coverage', const Size(1360, 860)));
  testDesktop('trainer learn', (t) async {
    await _shot(t, const TrainerPage(mode: 'learn'), 'trainer_learn_start', const Size(1360, 860));
    for (var i = 0; i < 9; i++) {
      await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    }
    for (var i = 0; i < 4; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await t.pump(const Duration(milliseconds: 300));
    }
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/trainer_learn_watch.png'));
  });
  testWidgets('settings phone', (t) => _shot(t, const Scaffold(body: SafeArea(child: SettingsPage())), 'settings_phone', const Size(400, 860)));
  testWidgets('repertoire lessons phone', (t) => _shot(t, const RepertoirePage(repId: 1), 'repertoire_lessons_phone', const Size(400, 860)));
  testWidgets('repertoire tree phone', (t) => _shot(t, const RepertoirePage(repId: 1, initialTab: 1), 'repertoire_tree_phone', const Size(400, 860)));
  testWidgets('repertoire coverage phone', (t) => _shot(t, const RepertoirePage(repId: 1, initialTab: 2), 'repertoire_coverage_phone', const Size(400, 860)));
  testDesktop('insights desktop', (t) => _shot(t, const Scaffold(body: InsightsPage()), 'insights_desktop', const Size(1360, 860)));
  testWidgets('insights phone', (t) => _shot(t, const Scaffold(body: InsightsPage()), 'insights_phone', const Size(400, 860)));
  testDesktop('gambit desktop', (t) async {
    await _shot(t, const HomeShell(), 'gambit_desktop_empty', const Size(1440, 900), after: (t) async {
      await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await t.sendKeyEvent(LogicalKeyboardKey.keyJ);
      await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    });
    await t.tap(find.text('How did my last game go?'));
    await _settleShot(t, 'gambit_desktop');
  });
  testWidgets('gambit phone', (t) async {
    await _shot(t, const HomeShell(), 'gambit_phone_empty', const Size(400, 860),
        after: (t) async => t.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text('Gambit'))));
    await t.tap(find.text('How did my last game go?'));
    await _settleShot(t, 'gambit_phone');
  });
  for (final (i, name) in const [(2, 'openings'), (3, 'puzzles'), (4, 'progress'), (5, 'analysis'), (6, 'settings')]) {
    testDesktop('shell $name desktop', (t) => _shot(t, const HomeShell(), 'shell_${name}_desktop', const Size(1440, 900),
        after: (t) async {
          await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
          await t.sendKeyEvent(LogicalKeyboardKey(LogicalKeyboardKey.digit1.keyId + i - 1));
          await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        }));
  }
  testWidgets('trainer phone',(t) => _shot(t, const TrainerPage(mode: 'learn'), 'trainer_phone', const Size(400, 860)));
}
