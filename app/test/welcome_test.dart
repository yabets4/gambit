// The first-run wizard against a fake backend: import, review, then the app takes over.
import 'dart:convert';
import 'dart:io';

import 'package:chess_core/chess_core.dart';
import 'package:chess_trainer/app_state.dart';
import 'package:chess_trainer/ui/theme.dart';
import 'package:chess_trainer/ui/welcome_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> _settle(WidgetTester t) async {
  for (var i = 0; i < 12; i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
    await t.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('import, review fails without an engine, the app explains and moves on', (t) async {
    final saved = <String, dynamic>{};
    final hub = HubClient(
      baseUrl: 'http://hub',
      client: MockClient((req) async {
        final p = req.url.path;
        Object? out;
        if (p == '/api/settings' && req.method == 'PUT') {
          saved.addAll(jsonDecode(req.body) as Map<String, dynamic>);
          out = saved;
        } else if (p == '/api/sync') {
          out = {'job_id': 1};
        } else if (p == '/api/games/lichess%3Ag1/analyze' || p == '/api/games/lichess:g1/analyze') {
          out = {'job_id': 2};
        } else if (p == '/api/jobs') {
          out = [
            {'id': 2, 'kind': 'analyze', 'status': 'error', 'progress': 0, 'message': 'no engine'},
            {'id': 1, 'kind': 'sync', 'status': 'done', 'progress': 1, 'message': '12 new games'},
          ];
        } else if (p == '/api/games') {
          final games = jsonDecode(File('test/fixtures/games.json').readAsStringSync()) as Map<String, dynamic>;
          final first = Map<String, dynamic>.from((games['games'] as List).first as Map)..['id'] = 'lichess:g1';
          out = {...games, 'games': [first]};
        }
        return out == null ? http.Response('{"detail":"not found"}', 404) : http.Response(jsonEncode(out), 200);
      }),
    );
    final state = await AppState.withClient(hub);
    await t.pumpWidget(AppScope(
      state: state,
      child: MaterialApp(theme: buildTheme(), home: const Scaffold(body: WelcomePage())),
    ));

    await t.tap(find.text('Import my games'));
    await t.pump();
    expect(find.text('Enter a chess.com or Lichess username.'), findsOneWidget);

    await t.enterText(find.widgetWithText(TextField, 'Lichess username'), 'magnus');
    await t.tap(find.text('Import my games'));
    await _settle(t);
    expect(saved['lichess_username'], 'magnus');
    expect(saved['chesscom_username'], '');
    expect((await SharedPreferences.getInstance()).getBool('onboarded'), isTrue);
    expect(find.textContaining('Your games are in.'), findsOneWidget);
  });
}
