// The phone with its PC out of reach: saved data shows calmly, never a raw exception.
// Set PHONE_PREVIEW_DIR to also write PNG renders there.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:chess_core/chess_core.dart';
import 'package:chess_trainer/app_state.dart';
import 'package:chess_trainer/ui/home_shell.dart';
import 'package:chess_trainer/ui/review_page.dart';
import 'package:chess_trainer/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fonts.dart';

const _gameId = 'chesscom:100000000001';   // a game in fixtures/games.json
final _preview = Platform.environment['PHONE_PREVIEW_DIR'];

class _Hub {
  bool online = true;

  HubClient client(OfflineStore store) => HubClient(
        baseUrl: 'http://hub',
        offline: store,
        client: MockClient((req) async {
          if (!online) {
            throw http.ClientException('SocketException: Connection refused (OS Error: Connection refused, errno = 111)');
          }
          final p = req.url.path;
          if (p == '/api/jobs') return http.Response('[]', 200);
          if (p == '/api/puzzles/all') return http.Response('{"puzzles":[]}', 200);
          if (p == '/api/games/openings') return http.Response('{"openings":[]}', 200);
          final name = switch (p) {
            '/api/status' => 'status',
            '/api/games' => 'games',
            '/api/openings' => 'openings',
            '/api/insights' => 'insights',
            '/api/explorer' => 'explorer',
            _ when p.startsWith('/api/games/') => 'game',
            _ when p.startsWith('/api/openings/repertoires/') => 'repertoire',
            _ => null,
          };
          if (name == null) return http.Response('{"detail":"not found"}', 404);
          return http.Response.bytes(File('test/fixtures/$name.json').readAsBytesSync(), 200,
              headers: {'content-type': 'application/json; charset=utf-8'});
        }),
      );
}

Future<void> _settle(WidgetTester t) async {
  for (var i = 0; i < 8; i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
    await t.pump(const Duration(milliseconds: 150));
  }
}

Future<void> _shot(WidgetTester t, String name) async {
  if (_preview == null) return;
  await t.runAsync(() async {
    for (final e in find.byType(Image).evaluate()) {
      await precacheImage((e.widget as Image).image, e);
    }
  });
  await t.pump(const Duration(milliseconds: 300));
  final b = t.renderObject<RenderRepaintBoundary>(find.byType(RepaintBoundary).first);
  await t.runAsync(() async {
    final png = await (await b.toImage()).toByteData(format: ui.ImageByteFormat.png);
    File('$_preview/$name.png').writeAsBytesSync(png!.buffer.asUint8List());
  });
}

/// No screen may show the raw exception text.
void _noRawErrors() {
  expect(find.textContaining('SocketException'), findsNothing);
  expect(find.textContaining('ClientException'), findsNothing);
}

void main() {
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await loadTestFonts();
  });

  testWidgets('offline phone shows saved data with a quiet note', (t) async {
    t.view.physicalSize = const Size(400, 860);
    t.view.devicePixelRatio = 1;
    t.view.padding = const FakeViewPadding(top: 24);
    addTearDown(t.view.reset);

    final hub = _Hub();
    final store = OfflineStore(MemoryStore());
    final client = hub.client(store);
    await t.runAsync(client.pull);             // last time the phone saw the PC
    hub.online = false;
    final state = await AppState.withClient(client, store: store);

    await t.pumpWidget(AppScope(
      state: state,
      child: MaterialApp(debugShowCheckedModeBanner: false, theme: buildTheme(), home: const HomeShell()),
    ));
    await _settle(t);
    await _shot(t, 'offline_review');

    expect(find.textContaining('Offline', findRichText: true), findsOneWidget);
    expect(find.text('Rival_One'), findsOneWidget, reason: 'saved games still show');
    expect(find.text("Can't reach your PC"), findsNothing);
    expect(find.text('Stockfish'), findsNothing, reason: 'stale engine status is hidden offline');
    _noRawErrors();

    for (final tab in ['Openings', 'Progress']) {
      await t.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text(tab)));
      await _settle(t);
      await _shot(t, 'offline_${tab.toLowerCase()}');
      expect(find.text("Can't reach your PC"), findsNothing, reason: '$tab has saved data');
      expect(find.text('Not on this phone yet'), findsNothing, reason: '$tab has saved data');
      _noRawErrors();
    }

    // A saved review opens; the live explorer explains itself instead of printing the exception.
    await t.pumpWidget(AppScope(
      state: state,
      child: MaterialApp(debugShowCheckedModeBanner: false, theme: buildTheme(), home: const ReviewPage(gameId: _gameId)),
    ));
    await _settle(t);
    await _shot(t, 'offline_game');
    expect(find.text("Can't reach your PC"), findsNothing);
    _noRawErrors();
  });

  testWidgets('friendly errors never show the exception', (t) async {
    final e = http.ClientException('SocketException: Connection refused');
    expect(friendlyError(e), "Your PC isn't reachable right now.");
    expect(friendlyError(e, doing: 'save the note'), "Couldn't save the note: your PC isn't reachable.");
    expect(friendlyError(HubException(404, 'game not found'), doing: 'open it'), "Couldn't open it: game not found.");
  });

  testWidgets('large title collapses into the bar (renders frames when previewing)', (t) async {
    t.view.physicalSize = const Size(400, 860);
    t.view.devicePixelRatio = 1;
    t.view.padding = const FakeViewPadding(top: 24);
    addTearDown(t.view.reset);
    final hub = _Hub();
    final store = OfflineStore(MemoryStore());
    final state = await AppState.withClient(hub.client(store));
    await t.pumpWidget(AppScope(
      state: state,
      child: MaterialApp(debugShowCheckedModeBanner: false, theme: buildTheme(), home: const HomeShell()),
    ));
    await _settle(t);
    final list = find.byType(Scrollable).first;
    for (final step in [0, 20, 30, 36, 120]) {
      if (step > 0) {
        final now = t.state<ScrollableState>(list).position.pixels;
        t.state<ScrollableState>(list).position.jumpTo(step.toDouble());
        expect(now <= step, isTrue);
        await t.pump();
        await t.pump(const Duration(milliseconds: 200));   // let the quick fade finish
      }
      await _shot(t, 'collapse_$step');
    }
    expect(t.widget<AppBar>(find.byType(AppBar)).backgroundColor!.toARGB32(), Palette.panel.toARGB32());
  });
}
