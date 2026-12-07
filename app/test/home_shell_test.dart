// Phone shell behaviour against a mock hub. Runs on any OS (no Windows fonts needed).
import 'dart:io';

import 'package:chess_core/chess_core.dart';
import 'package:chess_trainer/app_state.dart';
import 'package:chess_trainer/ui/home_shell.dart';
import 'package:chess_trainer/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fonts.dart';

class _Hub {
  final hits = <String, int>{};

  HubClient client() => HubClient(
        baseUrl: 'http://hub',
        client: MockClient((req) async {
          final p = req.url.path;
          hits[p] = (hits[p] ?? 0) + 1;
          if (p == '/api/jobs') return http.Response('[]', 200);
          final name = switch (p) {
            '/api/status' => 'status',
            '/api/games' => 'games',
            '/api/openings' => 'openings',
            '/api/insights' => 'insights',
            _ => null,
          };
          if (name == null) return http.Response('{"detail":"not found"}', 404);
          return http.Response.bytes(File('test/fixtures/$name.json').readAsBytesSync(), 200,
              headers: {'content-type': 'application/json; charset=utf-8'});
        }),
      );
}

Future<void> _settle(WidgetTester t) async {
  for (var i = 0; i < 4; i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
    await t.pump(const Duration(milliseconds: 150));
  }
}

Future<_Hub> _open(WidgetTester t, Size size) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1.0;
  addTearDown(t.view.reset);
  final hub = _Hub();
  final state = await AppState.withClient(hub.client());
  await t.pumpWidget(AppScope(
    state: state,
    child: MaterialApp(debugShowCheckedModeBanner: false, theme: buildTheme(), home: const HomeShell()),
  ));
  await _settle(t);
  return hub;
}

void main() {
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await loadTestFonts();
  });

  testWidgets('phone bar has five labelled tabs; Settings is behind the gear', (t) async {
    await _open(t, const Size(400, 860));
    final bar = t.widget<NavigationBar>(find.byType(NavigationBar));
    expect(bar.destinations.length, 5);
    expect(bar.labelBehavior, NavigationDestinationLabelBehavior.alwaysShow);
    expect(find.descendant(of: find.byType(NavigationBar), matching: find.text('Settings')), findsNothing);

    await t.tap(find.byTooltip('Settings'));
    await _settle(t);
    expect(find.text("Saved on this device. A paired phone uses its PC's settings."), findsOneWidget);
  });

  testWidgets('a tab keeps its data and scroll position when you come back', (t) async {
    final hub = await _open(t, const Size(400, 860));
    expect(hub.hits['/api/games'], 1);

    final list = find.byType(Scrollable).first;
    await t.drag(list, const Offset(0, -600));
    await _settle(t);
    final offset = t.state<ScrollableState>(list).position.pixels;
    expect(offset, greaterThan(0));

    await t.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text('Openings')));
    await _settle(t);
    await t.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text('Review')));
    await _settle(t);

    expect(hub.hits['/api/games'], 1, reason: 'coming back must not reload the list');
    expect(t.state<ScrollableState>(find.byType(Scrollable).first).position.pixels, offset);
  });

  testWidgets('phone header: large title collapses into the bar on scroll', (t) async {
    await _open(t, const Size(400, 860));
    final bar = find.byType(AppBar);
    final barTitle = find.descendant(of: bar, matching: find.text('Game Review'));
    final large = find.descendant(of: find.byType(LargeTitle), matching: find.text('Game Review'));
    double barOpacity() => t.widget<AnimatedOpacity>(find.ancestor(of: barTitle, matching: find.byType(AnimatedOpacity)).first).opacity;
    int barColor() => t.widget<AppBar>(bar).backgroundColor!.toARGB32();

    // At the top: the page shows the large title, the bar is flat with its title hidden.
    expect(large, findsOneWidget);
    expect(find.text('Games'), findsNothing, reason: 'the old page title is gone');
    expect(barOpacity(), 0);
    expect(barColor(), Palette.bg.toARGB32());
    expect(find.descendant(of: bar, matching: find.byTooltip('Sacrifice journal')), findsOneWidget);

    // Scrolled past the large title: the small title is in the bar, which has lifted.
    await t.drag(find.byType(Scrollable).first, const Offset(0, -400));
    await _settle(t);
    expect(barOpacity(), 1);
    expect(barColor(), Palette.panel.toARGB32());

    // Openings is at its top: collapsed state resets. Back on Review it is still collapsed.
    await t.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text('Openings')));
    await _settle(t);
    expect(find.descendant(of: find.byType(LargeTitle), matching: find.text('Openings')), findsOneWidget);
    expect(barColor(), Palette.bg.toARGB32());
    await t.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text('Review')));
    await _settle(t);
    expect(barColor(), Palette.panel.toARGB32());
  });

  testWidgets('desktop sidebar still lists Settings', (t) async {
    await _open(t, const Size(1360, 860));
    expect(find.text('Settings'), findsWidgets);
    expect(find.byType(NavigationBar), findsNothing);
  });
}
