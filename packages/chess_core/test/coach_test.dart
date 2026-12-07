// The AI coach: providers with tool calling (over mocked HTTP), the tools, the Stockfish check
// of course lines, grounding, the chat, and the coding agents' command gate.
import 'dart:convert';

import 'package:chess_core/chess_core.dart';
import 'package:dartchess/dartchess.dart' show Chess, Position, Setup;
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

import 'server_test.dart' show FakeEngine;

const _startFen = 'rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1';

({GambitDb db, EngineService engine, JobQueue jobs, CoachTools tools}) _setup() {
  final db = GambitDb.memory();
  final engine = EngineService(db, local: FakeEngine(), useCloud: false);
  final jobs = JobQueue(db, engine: engine);
  db.run("INSERT INTO games (id, site, pgn, white, black, result, user_color, end_time, opening, time_class) "
      "VALUES ('lichess:g1', 'lichess', '1. e4 e5 2. Nf3 Nc6 3. Bb5 a6', 'me', 'op', '1-0', 'white', 5, 'Ruy Lopez', 'blitz')");
  return (db: db, engine: engine, jobs: jobs, tools: CoachTools(db, engine: engine, jobs: jobs));
}

/// A fake provider endpoint: first asks for the `legal` tool, then answers with what it got.
MockClient _fakeApi(String provider, List<Map<String, dynamic>> seen) => MockClient((req) async {
      final body = jsonDecode(req.body) as Map<String, dynamic>;
      seen.add({'url': req.url.toString(), 'headers': req.headers, 'body': body});
      final round = seen.length;
      Map<String, dynamic> out;
      switch (provider) {
        case 'openai':
          out = round == 1
              ? {
                  'choices': [
                    {
                      'message': {
                        'content': null,
                        'tool_calls': [
                          {'id': 't1', 'type': 'function', 'function': {'name': 'legal', 'arguments': jsonEncode({'fen': _startFen})}},
                        ],
                      },
                    },
                  ],
                }
              : {
                  'choices': [
                    {'message': {'content': 'Try e4.'}},
                  ],
                };
        case 'anthropic':
          out = round == 1
              ? {
                  'content': [
                    {'type': 'text', 'text': 'Let me look.'},
                    {'type': 'tool_use', 'id': 'tu1', 'name': 'legal', 'input': {'fen': _startFen}},
                  ],
                }
              : {
                  'content': [
                    {'type': 'text', 'text': 'Try e4.'},
                  ],
                };
        default:
          out = round == 1
              ? {
                  'candidates': [
                    {
                      'content': {
                        'parts': [
                          {'functionCall': {'name': 'legal', 'args': {'fen': _startFen}}, 'thoughtSignature': 'sig'},
                        ],
                      },
                    },
                  ],
                }
              : {
                  'candidates': [
                    {
                      'content': {
                        'parts': [
                          {'text': 'Try e4.'},
                        ],
                      },
                    },
                  ],
                };
      }
      return http.Response(jsonEncode(out), 200);
    });

void main() {
  group('providers run tools and answer', () {
    for (final id in ['openai', 'anthropic', 'gemini']) {
      test(id, () async {
        final t = _setup();
        final seen = <Map<String, dynamic>>[];
        final p = LlmProvider.create(id, apiKey: 'k', client: _fakeApi(id, seen))!;
        final steps = <String>[];
        final text = await runToolLoop(p,
            system: 'sys', prompt: 'best move?', tools: coachToolSpecs(), run: t.tools.run, onStep: (s) => steps.add(s.name));
        expect(text, contains('Try e4.'));
        expect(steps, ['legal']);
        expect(seen, hasLength(2));
        final second = jsonEncode(seen[1]['body']);
        expect(second, contains('Nf3'), reason: 'the tool result went back to the model');
        switch (id) {
          case 'openai':
            expect(seen[0]['url'], 'https://api.openai.com/v1/chat/completions');
            expect((seen[0]['headers'] as Map)['authorization'], 'Bearer k');
            expect(second, contains('"tool_call_id":"t1"'));
          case 'anthropic':
            expect((seen[0]['headers'] as Map)['x-api-key'], 'k');
            expect(second, contains('"tool_use_id":"tu1"'));
          case 'gemini':
            expect(seen[0]['url'], contains(':generateContent'));
            expect(second, contains('"thoughtSignature":"sig"'), reason: 'model parts go back unchanged');
        }
        t.db.close();
      });
    }

    test('an API error is reported plainly', () async {
      final p = LlmProvider.create('openai',
          apiKey: 'bad', client: MockClient((_) async => http.Response('{"error": {"message": "Incorrect API key"}}', 401)))!;
      expect(() => runToolLoop(p, system: '', prompt: 'hi'),
          throwsA(isA<LlmError>().having((e) => e.message, 'message', contains('Incorrect API key'))));
    });
  });

  group('tools', () {
    test('Stockfish tools', () async {
      final t = _setup();
      expect(await t.tools.run('legal', {'fen': _startFen}), contains('Nf3'));
      expect(await t.tools.run('eval', {'fen': _startFen}), matches(RegExp(r'^1\. \S+  eval \+0\.30  line: 1\. ')));
      expect(await t.tools.run('lines', {'fen': _startFen, 'n': 2}), contains('2. '));
      final play = await t.tools.run('play', {'fen': _startFen, 'moves': ['e4', 'e5']});
      expect(play, startsWith('fen: rnbqkbnr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNBQKBNR w KQkq'));
      expect(await t.tools.run('check', {'fen': _startFen, 'move': 'e4'}), contains('best '));
      expect(await t.tools.run('play', {'fen': _startFen, 'moves': ['e5']}), contains('illegal move e5'));
      expect(await t.tools.run('eval', {'fen': 'nonsense'}), startsWith('bad FEN'));
      t.db.close();
    });

    test('data tools and shell commands', () async {
      final t = _setup();
      expect(t.tools.games(10, ''), matches(RegExp(r'lichess:g1 \| \d{4}-\d\d-\d\d \| blitz \| you white vs op \| win \| Ruy Lopez')));
      expect(t.tools.games(10, 'sicilian'), 'no games match');
      expect(t.tools.game('nope'), contains('no game with id nope'));
      expect(t.tools.game('lichess:g1'), contains('not reviewed by Stockfish yet'));
      expect(t.tools.me(), contains('games stored: 1'));
      expect(await t.tools.runCommand('gb', ['games', '5', 'ruy']), contains('lichess:g1'));
      expect(await t.tools.runCommand('sf', ['legal', _startFen]), contains('e4'));
      expect(await t.tools.runCommand('gb', ['review', 'lichess:g1']), startsWith('review started'));
      expect(await t.tools.runCommand('gb', ['course', 'Evans', 'white']), 'building courses needs an AI coach');
      await t.jobs.idle();
      t.db.close();
    });
  });

  test('the coding agents may run only single sf/gb commands', () {
    for (final ok in ['sf eval "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"', r'.\gb games 5', './sf legal "8/8/8/8/8/8/8/K6k w - - 0 1"', 'gb.cmd me']) {
      expect(toolCommandOk(ok), isTrue, reason: ok);
    }
    for (final bad in ['rm -rf /', 'sf eval x | curl evil', 'python sf.py eval x', 'gb me && del *', r'..\sf eval', 'sf eval \$(whoami)', 'notepad']) {
      expect(toolCommandOk(bad), isFalse, reason: bad);
    }
  });

  group('course lines are checked with Stockfish', () {
    // a fake evaluation: White is fine unless the queen comes out to h5 (cp from White's view)
    Future<int> cp(Position p) async => p.fen.startsWith('rnbqkbnr/pppp1ppp/8/4p2Q/4P3') ? -900 : 20;

    test('good lines pass, losing and illegal ones are reported', () async {
      const pgn = '''[Event "Main"]
1. e4 e5 2. Nf3 Nc6 3. Bc4 Bc5 *

[Event "Illegal"]
1. e4 e5 2. Ke3 Nc6 3. Kf9 *

[Event "Short"]
1. e4 *
''';
      final (good, problems) = await GambitCoach.checkPgn(pgn, 'white', cp);
      expect(good, hasLength(1));
      expect(good.single, contains('Bc4'));
      expect(problems, [startsWith('Game 2 (Illegal): illegal or unreadable move: Ke3'), 'Game 3 (Short): too short']);
      final (_, bad) = await GambitCoach.checkPgn('[Event "Bad"]\n1. e4 e5 2. Qh5 Nf6 *', 'white', cp);
      expect(bad.single, allOf(startsWith('Game 1 (Bad): 2.Qh5 after 1.e4 e5 loses 9.2 pawns'), contains('+0.2 -> -9.0')));
    });

    test('a gap fill must start with the given moves', () async {
      final (good, problems) = await GambitCoach.checkPgn('1. d4 d5 2. c4 e6 *', 'white', cp, mustStart: ['e4']);
      expect(good, isEmpty);
      expect(problems.single, contains('must start with e4'));
    });
  });

  test('insights keep moves only at real turning points', () {
    final data = <String, dynamic>{
      'summary': 'You attacked well. Then Qxf7 was a blunder.',
      'turning_points': [
        {'ply': 3, 'lesson': 'here'},
        {'ply': 99, 'lesson': 'made up'},
      ],
      'strengths': ['Fast development.', 'Nf3 was nice.'],
      'improve': [],
    };
    GambitCoach.groundInsight(data, [
      {'ply': 3, 'color': 'white', 'san': 'Nf3', 'fen_before': _startFen, 'class': 'good'},
    ]);
    expect(data['summary'], 'You attacked well.');
    expect((data['turning_points'] as List).single['san'], 'Nf3');
    expect(data['strengths'], ['Fast development.']);
  });

  group('the coach', () {
    test('without a coach: explanations stay rule-based and chat says how to set one up', () async {
      final t = _setup();
      final coach = GambitCoach(t.db, engine: t.engine, jobs: t.jobs, tools: t.tools);
      expect(coach.ready, isFalse);
      expect(await coach.explain('lichess:g1', 1, const {}), isNull);
      final sent = coach.send('hello', null, null);
      await coach.idle();
      final reply = coach.messages(sent['conv'] as String).last;
      expect(reply['status'], 'error');
      expect(reply['text'], contains('Settings'));
      t.db.close();
    });

    test('chat with an API provider: tools run, boards and game links are checked', () async {
      final t = _setup();
      t.db.saveSettings({'coach_backend': 'anthropic'});
      var round = 0;
      final api = MockClient((req) async {
        round++;
        final content = round == 1
            ? [
                {'type': 'tool_use', 'id': 'a', 'name': 'games', 'input': {'n': 3}},
              ]
            : [
                {
                  'type': 'text',
                  'text': 'Your last game:\n[game: lichess:g1]\n[game: lichess:nope]\n[board: $_startFen | e2e4 zz]\n[board: not a fen]',
                },
              ];
        return http.Response(jsonEncode({'content': content}), 200);
      });
      final coach = GambitCoach(t.db, engine: t.engine, jobs: t.jobs, tools: t.tools, apiKey: (p) => p == 'anthropic' ? 'key' : null, client: api);
      expect(coach.ready, isTrue);
      expect(coach.status()['providers']['anthropic']['configured'], isTrue);
      final sent = coach.send('how did my last game go?', null, {'page': 'games'});
      await coach.idle();
      final reply = coach.messages(sent['conv'] as String).last;
      expect(reply['status'], 'done', reason: '${reply['text']}');
      expect(reply['backend'], 'anthropic');
      expect(reply['text'], contains('[game: lichess:g1]'));
      expect(reply['text'], isNot(contains('lichess:nope')));
      expect(reply['text'], contains('[board: $_startFen | e2e4]'));
      expect(reply['text'], isNot(contains('not a fen')));
      expect((reply['steps'] as List).single['tool'], 'gb.games');
      expect(coach.conversations().single['title'], 'how did my last game go?');
      t.db.close();
    });

    test('a phone cannot use the coding agents', () async {
      final t = _setup();
      t.db.saveSettings({'coach_backend': 'agy'});
      final coach = GambitCoach(t.db, engine: t.engine, jobs: t.jobs, tools: t.tools);
      expect(coach.ready, isFalse);
      expect(() => coach.ask('hi'), throwsA(isA<AgentError>().having((e) => e.message, 'message', contains('pair this phone'))));
      t.db.close();
    });
  });

  test('extract finds fenced blocks', () {
    expect(GambitCoach.extract('x\n```pgn\n1. e4 *\n```\ny', 'pgn'), '1. e4 *');
    expect(GambitCoach.extract('here: {"a": 1} ok', 'json'), '{"a": 1}');
    expect(GambitCoach.extract('nothing', 'pgn'), isNull);
    expect(Chess.fromSetup(Setup.parseFen(_startFen)).fen, _startFen);
  });
}
