import 'package:engine_spike/src/cloud_eval.dart';
import 'package:engine_spike/src/desktop_uci.dart';
import 'package:engine_spike/src/position_eval.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  test('collector keeps deepest pv per slot, handles mate', () {
    final c = EvalCollector('f');
    for (final l in [
      'info depth 10 seldepth 12 multipv 1 score cp 25 nodes 1000 nps 500000 pv e2e4 e7e5',
      'info depth 10 multipv 2 score cp 20 nodes 1000 nps 500000 pv d2d4 d7d5',
      'info depth 11 multipv 1 score cp 30 lowerbound nodes 1 pv a2a3',
      'info depth 12 multipv 1 score cp 31 nodes 2000 nps 600000 pv e2e4 c7c5',
      'info depth 12 multipv 3 score mate 3 nodes 2000 pv h5f7',
      'info string NNUE evaluation',
    ]) {
      c.feed(l);
    }
    expect(c.feed('bestmove e2e4 ponder c7c5'), isTrue);
    final r = c.result()!;
    expect(r.pvs.length, 3);
    expect(r.top.cp, 31);
    expect(r.top.nps, 600000);
    expect(r.pvs[2].mate, 3);
  });

  test('fen validation', () {
    expect(isValidFen('rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1'), isTrue);
    expect(isValidFen('bad fen'), isFalse);
    expect(isValidFen('8/8/8/8/8/8/8/8 w - - 0 1'), isFalse);
  });

  test('cloud: 404 miss, UA, 429 backoff then success, serial', () async {
    final seen = <String>[];
    var n = 0;
    final slept = <Duration>[];
    final cl = CloudEvalClient(
      version: '1.0.0',
      repoUrl: 'https://example.com/g',
      sleep: (d) async => slept.add(d),
      client: MockClient((req) async {
        seen.add(req.headers['User-Agent']!);
        expect(req.url.queryParameters['multiPv'], '3');
        n++;
        if (n == 1) return http.Response('{"error":"Not found"}', 404);
        if (n == 2) return http.Response('', 429);
        return http.Response(
            '{"fen":"x","knodes":5000,"depth":40,"pvs":[{"moves":"e2e4 e7e5","cp":18},{"moves":"d2d4","mate":2}]}',
            200);
      }),
    );
    expect(await cl.fetch('a'), isNull);
    final r = await cl.fetch('b');
    expect(r!.source, 'cloud');
    expect(r.pvs[1].mate, 2);
    expect(slept.single.inSeconds, greaterThan(50));
    expect(seen.toSet(), {'Gambit/1.0.0 (+https://example.com/g)'});
  });
}
