import 'dart:async';
import 'dart:math' as math;

import 'package:chess_core/chess_core.dart';
import 'package:chessground/chessground.dart';
import 'package:dartchess/dartchess.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../app_state.dart';
import 'puzzle_history_page.dart';
import 'review_page.dart';
import 'board_label.dart';
import 'theme.dart';

/// Puzzles built from your own blunders, mistakes and misses, spaced with FSRS on the hub.
class PuzzlesPage extends StatefulWidget {
  const PuzzlesPage({super.key, this.replay});

  /// Replay one finished puzzle for practice: nothing is sent to the schedule.
  final Puzzle? replay;

  @override
  State<PuzzlesPage> createState() => _PuzzlesPageState();
}

enum _Phase { scanning, solving, checking, solved, failed }

class _PuzzlesPageState extends State<PuzzlesPage> {
  Puzzle? _puzzle;
  PuzzleStats? _stats;
  String? _error;
  bool _loading = true;
  bool _started = false;

  late Position _start;
  late Position _pos;
  Move? _last;
  _Phase _phase = _Phase.solving;
  int _wrong = 0;
  bool _hint = false;
  bool _altMove = false; // solved with a different, nearly-as-good move
  bool _flashWrong = false;
  int _streak = 0;
  ChessboardController? _board;
  Timer? _timer;

  // Real Chess checkpoint: before solving, play every check and capture the opponent has.
  static const _cpPref = 'puzzleCheckpoint';
  bool _checkpointOn = false;
  Position? _opp; // the puzzle position with the opponent to move
  Map<String, NormalMove> _forcing = const {}; // from+to -> each opponent check or capture
  final Set<String> _found = {};
  CheckpointResult? _cp;
  bool _scanMiss = false; // last scan move was not a check or capture
  CheckpointStats? _cpStats;

  HubClient get _hub => AppScope.of(context).hub;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) {
      _started = true;
      unawaited(_loadCheckpointPref());
      final replay = widget.replay;
      if (replay != null) {
        _loading = false;
        _show(replay);
      } else {
        _next();
      }
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _board?.dispose();
    super.dispose();
  }

  Future<void> _next() async {
    _timer?.cancel();
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final r = await _hub.nextPuzzle(exclude: _puzzle?.id);
      if (!mounted) return;
      final p = r.puzzle;
      setState(() {
        _stats = r.stats;
        _puzzle = p;
        _loading = false;
      });
      if (p != null) _show(p);
    } catch (e) {
      if (mounted) setState(() { _error = '$e'; _loading = false; });
    }
  }

  Future<void> _loadCheckpointPref() async {
    final on = (await SharedPreferences.getInstance()).getBool(_cpPref) ?? false;
    if (!mounted || on == _checkpointOn) return;
    _setCheckpoint(on, save: false);
  }

  /// Turn the checkpoint on or off. Turning it on mid-puzzle starts a scan if nothing was tried yet.
  void _setCheckpoint(bool on, {bool save = true}) {
    if (save) unawaited(SharedPreferences.getInstance().then((p) => p.setBool(_cpPref, on)));
    setState(() => _checkpointOn = on);
    if (_puzzle == null) return;
    if (on && _phase == _Phase.solving && _wrong == 0 && !_hint && _last == null && _cp == null) {
      _startScan();
    } else if (!on && _phase == _Phase.scanning) {
      setState(() {
        _phase = _Phase.solving;
        _cp = null;
      });
      _refresh(animate: false);
    }
  }

  /// The opponent's checks and captures in the puzzle position, as if it were their move.
  /// Null when that position is impossible (the user is in check, so the opponent could take the king).
  (Position, Map<String, NormalMove>)? _opponentForcing() {
    final f = _start.fen.split(' ');
    if (f.length < 4) return null;
    f[1] = f[1] == 'w' ? 'b' : 'w';
    f[3] = '-';
    final Position opp;
    try {
      opp = Chess.fromSetup(Setup.parseFen(f.join(' ')));
    } catch (_) {
      return null;
    }
    final out = <String, NormalMove>{};
    for (final e in makeLegalMoves(opp, includeAlternateCastlingMoves: false).entries) {
      final piece = opp.board.pieceAt(e.key);
      if (piece == null) continue;
      for (final to in e.value) {
        if (piece.role == Role.king && (to.file - e.key.file).abs() > 1) continue; // castling
        final target = opp.board.pieceAt(to);
        final promo = piece.role == Role.pawn && (to.rank == Rank.first || to.rank == Rank.eighth);
        final mv = NormalMove(from: e.key, to: to, promotion: promo ? Role.queen : null);
        final capture = target != null && target.color != opp.turn;
        if (capture || opp.play(mv).isCheck) out[e.key.name + to.name] = mv;
      }
    }
    return (opp, out);
  }

  void _startScan() {
    final r = _opponentForcing();
    if (r == null) return; // no scan possible here: stay in solving
    setState(() {
      _opp = r.$1;
      _forcing = r.$2;
      _found.clear();
      _scanMiss = false;
      _phase = _Phase.scanning;
    });
    _refresh(animate: false);
    if (_cpStats == null) {
      _hub.checkpointStats().then((s) {
        if (mounted) setState(() => _cpStats = s);
      }, onError: (_) {});
    }
  }

  void _onScanMove(Move move) {
    if (move is! NormalMove) return;
    final key = move.from.name + move.to.name;
    if (_forcing.containsKey(key)) {
      if (_found.add(key)) Haptics.right();
      setState(() => _scanMiss = false);
    } else {
      Haptics.wrong();
      setState(() => _scanMiss = true);
    }
    _refresh(animate: false); // the scan never changes the position
    if (_found.length == _forcing.length && _forcing.isNotEmpty) _endScan();
  }

  void _endScan({bool skipped = false}) {
    setState(() {
      _cp = CheckpointResult(found: _found.length, total: _forcing.length, skipped: skipped);
      _phase = _Phase.solving;
      _scanMiss = false;
    });
    _refresh(animate: false);
  }

  String _scanSan(String key) {
    final mv = _forcing[key];
    final opp = _opp;
    if (mv == null || opp == null) return key;
    try {
      return opp.makeSan(mv).$2;
    } catch (_) {
      return key;
    }
  }

  void _show(Puzzle p) {
    _timer?.cancel();
    setState(() {
      _puzzle = p;
      _start = Chess.fromSetup(Setup.parseFen(p.fen));
      _pos = _start;
      _last = null;
      _phase = _Phase.solving;
      _wrong = 0;
      _hint = false;
      _altMove = false;
      _cp = null;
      _opp = null;
      _forcing = const {};
      _found.clear();
    });
    _board ??= ChessboardController(game: _gameData());
    _board!.updatePosition(_gameData(), animate: false, resetPremove: true);
    if (_checkpointOn) _startScan();
  }

  bool get _replaying => widget.replay != null;

  Future<void> _openHistory() async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const PuzzleHistoryPage()));
    if (mounted && !_replaying && _phase == _Phase.solving) unawaited(_refreshStats());
  }

  Future<void> _refreshStats() async {
    try {
      final r = await _hub.nextPuzzle(exclude: '');
      if (mounted) setState(() => _stats = r.stats);
    } catch (_) {}
  }

  Side get _side => _puzzle!.color == 'black' ? Side.black : Side.white;

  GameData _gameData() {
    final opp = _opp;
    if (_phase == _Phase.scanning && opp != null) {
      return GameData(
        fen: opp.fen,
        playerSide: opp.turn == Side.white ? PlayerSide.white : PlayerSide.black,
        sideToMove: opp.turn,
        validMoves: makeLegalMoves(opp),
        lastMove: null,
        kingSquareInCheck: null,
      );
    }
    final solving = _phase == _Phase.solving;
    return GameData(
      fen: _pos.fen,
      playerSide: solving ? (_side == Side.white ? PlayerSide.white : PlayerSide.black) : PlayerSide.none,
      sideToMove: _pos.turn,
      validMoves: solving ? makeLegalMoves(_pos) : const {},
      lastMove: _last,
      kingSquareInCheck: _pos.isCheck ? _pos.board.kingOf(_pos.turn) : null,
    );
  }

  void _refresh({bool animate = true}) => _board?.updatePosition(_gameData(), animate: animate);

  Future<void> _onMove(Move move, {bool? viaDragAndDrop}) async {
    if (_phase == _Phase.scanning) return _onScanMove(move);
    if (_phase != _Phase.solving) return;
    final p = _puzzle!;
    final uci = move.uci;
    if (uci == p.solutionUci) {
      _resolve(solved: true, move: move, animate: viaDragAndDrop != true);
      return;
    }
    // Not the stored answer: ask Stockfish if it is nearly as good before calling it wrong.
    setState(() => _phase = _Phase.checking);
    bool ok = false;
    try {
      ok = await _hub.checkPuzzleMove(p.id, uci);
    } catch (_) {}
    if (!mounted || _puzzle?.id != p.id) return;
    if (ok) {
      _altMove = true;
      _resolve(solved: true, move: move, animate: viaDragAndDrop != true);
      return;
    }
    Haptics.wrong();
    setState(() {
      _phase = _Phase.solving;
      _wrong++;
      if (_wrong >= 2) _hint = true;
      _flashWrong = true;
    });
    _refresh(animate: false); // snap the piece back
    Timer(const Duration(milliseconds: 600), () {
      if (mounted) setState(() => _flashWrong = false);
    });
  }

  /// Rating for FSRS: 3 first try, 2 needed a miss or the hint, 1 gave up.
  int get _rating => _phase == _Phase.failed ? 1 : (_wrong == 0 && !_hint ? 3 : 2);

  void _resolve({required bool solved, Move? move, bool animate = true}) {
    final p = _puzzle!;
    final shown = move ?? NormalMove.fromUci(p.solutionUci);
    if (solved) Haptics.success();
    setState(() {
      _phase = solved ? _Phase.solved : _Phase.failed;
      _pos = _pos.play(shown);
      _last = shown;
      _streak = solved && _wrong == 0 && !_hint ? _streak + 1 : 0;
    });
    _refresh(animate: animate);
    if (!_replaying) unawaited(_submit(p.id, _rating));
    // Play out the rest of Stockfish's line so the idea is visible (only when the main answer was played).
    if (!_altMove) _playLine(1);
  }

  void _playLine(int i) {
    final line = _puzzle!.lineSan;
    if (i >= math.min(line.length, 5)) return;
    _timer = Timer(const Duration(milliseconds: 650), () {
      if (!mounted) return;
      final mv = _pos.parseSan(line[i]);
      if (mv == null) return;
      setState(() {
        _pos = _pos.play(mv);
        _last = mv;
      });
      _refresh();
      _playLine(i + 1);
    });
  }

  Future<void> _submit(String id, int rating) async {
    try {
      final s = await _hub.submitPuzzle(id, rating, checkpoint: _cp);
      if (mounted) setState(() => _stats = s);
    } catch (e) {
      if (mounted) showError(context, e, doing: 'save the result');
    }
  }

  /// After solving with a different good move: replay the position with Stockfish's move and its line.
  void _showBest() {
    final p = _puzzle!;
    _timer?.cancel();
    final mv = NormalMove.fromUci(p.solutionUci);
    setState(() {
      _altMove = false;
      _pos = _start.play(mv);
      _last = mv;
    });
    _refresh(animate: false);
    _playLine(1);
  }

  void _showHint() {
    if (_phase != _Phase.solving) return;
    setState(() => _hint = true);
  }

  void _retry() {
    _timer?.cancel();
    setState(() {
      _pos = _start;
      _last = null;
      _phase = _Phase.solving;
      _altMove = false;
    });
    _refresh(animate: false);
  }

  // ---------------- UI ----------------

  @override
  Widget build(BuildContext context) {
    if (!_replaying) return _content();
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: const Text('Replay puzzle', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 17)),
      ),
      body: SafeArea(top: false, child: _content()),
    );
  }

  Widget _content() {
    if (_loading && _puzzle == null) return const Center(child: CircularProgressIndicator());
    if (_error != null && _puzzle == null) {
      return ErrorCard(error: _error!, onRetry: _next);
    }
    if (_puzzle == null) return _empty();
    return LayoutBuilder(builder: (context, c) {
      final wide = c.maxWidth >= 860;
      if (wide) {
        const panelW = 360.0;
        final size = math.min(c.maxHeight - 56, c.maxWidth - panelW - 80);
        return Padding(
          padding: const EdgeInsets.fromLTRB(28, 24, 28, 24),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            _boardWidget(size),
            const SizedBox(width: 24),
            SizedBox(
              width: panelW,
              height: size,
              child: Panel(
                padding: const EdgeInsets.all(18),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  _statsRow(),
                  const SizedBox(height: 16),
                  Expanded(child: SingleChildScrollView(child: _info())),
                  const SizedBox(height: 12),
                  _actions(),
                ]),
              ),
            ),
          ]),
        );
      }
      final size = math.max(200.0, math.min(c.maxWidth - 28, c.maxHeight * 0.52));
      return Column(children: [
        Padding(padding: const EdgeInsets.fromLTRB(14, 10, 14, 8), child: _statsRow()),
        Center(child: _boardWidget(size)),
        Expanded(
          child: ListView(padding: const EdgeInsets.fromLTRB(14, 12, 14, 12), children: [_info()]),
        ),
        DecoratedBox(
          decoration: const BoxDecoration(
            color: Palette.panel,
            border: Border(top: BorderSide(color: Palette.line, width: 0.5)),
          ),
          child: Padding(padding: const EdgeInsets.fromLTRB(12, 10, 12, 10), child: _actions()),
        ),
      ]);
    });
  }

  Widget _boardWidget(double size) {
    final p = _puzzle!;
    final shapes = <Shape>{};
    if (_phase == _Phase.scanning) {
      for (final k in _found) {
        final mv = _forcing[k]!;
        shapes.add(Arrow(color: const Color(0xAA4A90D9), orig: mv.from, dest: mv.to));
      }
    }
    // Right after the scan, until the first try: the checks and captures the user did not list.
    if (_phase == _Phase.solving && _cp != null && _wrong == 0 && _last == null) {
      for (final e in _forcing.entries) {
        if (!_found.contains(e.key)) {
          shapes.add(Arrow(color: const Color(0x99E05252), orig: e.value.from, dest: e.value.to));
        }
      }
    }
    if (_phase == _Phase.solving && _hint) {
      final mv = NormalMove.fromUci(p.solutionUci);
      shapes.add(Circle(color: const Color(0xCC81B64C), orig: mv.from));
    }
    if (_phase == _Phase.solved && _altMove) {
      final best = NormalMove.fromUci(p.solutionUci);
      shapes.add(Arrow(color: const Color(0x9981B64C), orig: best.from, dest: best.to));
    }
    final annotations = <Square, Annotation>{};
    if (_phase == _Phase.solved || _phase == _Phase.failed) {
      final first = _altMove ? _last : NormalMove.fromUci(p.solutionUci);
      if (first is NormalMove && _pos != _start) {
        annotations[first.to] = _phase == _Phase.solved
            ? const Annotation(symbol: '✓', color: Palette.accent)
            : const Annotation(symbol: '!', color: Palette.gold);
      }
    }
    return AnimatedContainer(
      duration: const Duration(milliseconds: 150),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(6),
        boxShadow: _flashWrong || _scanMiss ? [BoxShadow(color: Palette.loss.withValues(alpha: 0.7), blurRadius: 18)] : const [],
      ),
      child: BoardLabel(controller: _board!, child: Chessboard(
        size: size,
        controller: _board!,
        orientation: _side,
        onMove: _onMove,
        shapes: shapes,
        annotations: annotations,
        settings: boardSettings,
      )),
    );
  }

  Widget _statsRow() {
    final s = _stats;
    Widget chip(String v, String label, Color color) => Row(mainAxisSize: MainAxisSize.min, children: [
          Text(v, style: TextStyle(fontWeight: FontWeight.w800, color: color, fontFeatures: const [FontFeature.tabularFigures()])),
          const SizedBox(width: 4),
          Text(label, style: const TextStyle(color: Palette.muted, fontSize: 12.5)),
        ]);
    final chips = <Widget>[
      if (_replaying) chip('', 'Practice: not counted', Palette.muted),
      if (!_replaying && s != null) ...[
        if (s.due > 0) chip('${s.due}', 'due', Palette.gold),
        chip('${s.fresh}', 'new', Palette.text),
        chip('${s.solvedToday}', 'today', Palette.accent),
        if (_streak > 1) chip('$_streak', 'streak', Palette.accent),
      ],
    ];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      Row(children: [
        if (!_replaying)
          Expanded(
            child: ShellTitle.large(context) ??
                const Text('Puzzles', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, letterSpacing: -0.4)),
          )
        else
          const Spacer(),
        Tooltip(
          message: "Real Chess checkpoint: list the opponent's checks and captures before you solve",
          child: TextButton.icon(
            onPressed: () {
              Haptics.tick();
              _setCheckpoint(!_checkpointOn);
            },
            icon: Icon(_checkpointOn ? Icons.fact_check_rounded : Icons.fact_check_outlined, size: 18),
            label: Text(_checkpointOn ? 'Checkpoint on' : 'Checkpoint'),
            style: TextButton.styleFrom(foregroundColor: _checkpointOn ? Palette.accent : Palette.muted),
          ),
        ),
        if (!_replaying)
          TextButton.icon(
            onPressed: _openHistory,
            icon: const Icon(Icons.history_rounded, size: 18),
            label: const Text('Finished'),
          ),
      ]),
      if (chips.isNotEmpty) ...[
        const SizedBox(height: 2),
        Wrap(spacing: 14, runSpacing: 4, children: chips),
      ],
    ]);
  }

  Widget _info() {
    final p = _puzzle!;
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    final d = p.endTime;
    final where = [
      if (p.opponent != null) 'vs ${p.opponent}',
      if (d != null) '${months[d.month - 1]} ${d.day}',
    ].join(' · ');
    final (badge, badgeColor) = p.isNew ? ('NEW', Palette.gold) : ('REVIEW', Palette.accent);
    final move = '${(p.ply + 1) ~/ 2}${p.color == 'white' ? '.' : '...'}';
    final status = switch (_phase) {
      _Phase.scanning => (
          _scanMiss ? 'Not a check or capture. Keep looking.' : 'Checkpoint: play every check and capture your opponent has.',
          _scanMiss ? Palette.loss : Palette.text
        ),
      _Phase.solving => (
          _wrong == 0 ? '${p.color == 'white' ? 'White' : 'Black'} to move. Find the better move.' : 'Not that one. Try again.',
          _wrong == 0 ? Palette.text : Palette.loss
        ),
      _Phase.checking => ('Checking with Stockfish…', Palette.muted),
      _Phase.solved => (
          _altMove
              ? 'Good move. Stockfish slightly preferred another.'
              : (_wrong == 0 && !_hint ? 'Solved first try.' : 'Solved.'),
          Palette.accent
        ),
      _Phase.failed => ('The move was $move ${p.solutionSan}.', Palette.gold),
    };
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
          decoration: BoxDecoration(color: badgeColor.withValues(alpha: 0.16), borderRadius: BorderRadius.circular(4)),
          child: Text(badge, style: TextStyle(color: badgeColor, fontSize: 10.5, fontWeight: FontWeight.w800, letterSpacing: 0.6)),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(where, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Palette.muted, fontSize: 13)),
        ),
      ]),
      const SizedBox(height: 12),
      AnimatedSwitcher(
        duration: const Duration(milliseconds: 160),
        child: Text(status.$1,
            key: ValueKey(status.$1),
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: status.$2, height: 1.3)),
      ),
      if (_phase == _Phase.scanning) ..._scanInfo(),
      if (_phase != _Phase.scanning && _cp != null && !_cp!.skipped) ..._scanSummary(),
      if (_phase == _Phase.solved && _altMove) ...[
        const SizedBox(height: 10),
        Pressable(
          onTap: _showBest,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            decoration: BoxDecoration(
              color: Palette.accentDim.withValues(alpha: 0.22),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: Palette.accent, width: 1),
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              const Icon(Icons.play_arrow_rounded, size: 18, color: Palette.accent),
              const SizedBox(width: 6),
              Text("Show Stockfish's move: $move ${p.solutionSan}",
                  style: const TextStyle(fontWeight: FontWeight.w700)),
            ]),
          ),
        ),
      ],
      const SizedBox(height: 8),
      Text.rich(TextSpan(style: const TextStyle(color: Palette.muted, height: 1.4), children: [
        const TextSpan(text: 'In the game you played '),
        TextSpan(text: '$move ${p.playedSan ?? '?'}', style: const TextStyle(color: Palette.text, fontWeight: FontWeight.w700)),
        TextSpan(text: p.cls == null ? '.' : ', a ${p.cls}.'),
      ])),
      if (p.opening != null && p.opening != 'Undefined') ...[
        const SizedBox(height: 4),
        Text(p.opening!, style: const TextStyle(color: Palette.muted, fontSize: 12.5)),
      ],
      if ((_phase == _Phase.solved && !_altMove) || _phase == _Phase.failed) ...[
        const SizedBox(height: 14),
        const Text('STOCKFISH LINE', style: TextStyle(color: Palette.muted, fontSize: 10.5, fontWeight: FontWeight.w700, letterSpacing: 0.8)),
        const SizedBox(height: 4),
        Text(_lineText(p), style: const TextStyle(fontSize: 13.5, height: 1.4)),
      ],
    ]);
  }

  List<Widget> _scanInfo() {
    final s = _cpStats;
    String rate(CheckpointGroup g) => g.firstTry == null ? '-' : '${g.firstTry!.toStringAsFixed(0)}%';
    return [
      const SizedBox(height: 6),
      const Text(
        "Move the opponent's pieces: it is their turn for now, and the board resets after each try. "
        'Tap Done when you think you have them all.',
        style: TextStyle(color: Palette.muted, height: 1.4, fontSize: 13),
      ),
      const SizedBox(height: 10),
      Text('FOUND ${_found.length}',
          style: const TextStyle(color: Palette.muted, fontSize: 10.5, fontWeight: FontWeight.w700, letterSpacing: 0.8)),
      const SizedBox(height: 4),
      Wrap(spacing: 6, runSpacing: 6, children: [
        for (final k in _found)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(color: Palette.panelHi, borderRadius: BorderRadius.circular(6)),
            child: Text(_scanSan(k), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
          ),
      ]),
      if (s != null && (s.full.answers + s.partial.answers) > 0) ...[
        const SizedBox(height: 12),
        Text(
          'Solved first try: full scan ${rate(s.full)} · partial ${rate(s.partial)} · no checkpoint ${rate(s.off)}',
          style: const TextStyle(color: Palette.muted, fontSize: 12),
        ),
      ],
    ];
  }

  List<Widget> _scanSummary() {
    final cp = _cp!;
    final missed = [for (final k in _forcing.keys) if (!_found.contains(k)) _scanSan(k)];
    final all = cp.found >= cp.total;
    return [
      const SizedBox(height: 8),
      Text(
        cp.total == 0
            ? 'Checkpoint: the opponent had no checks or captures.'
            : all
                ? 'Checkpoint: you found all ${cp.total} checks and captures.'
                : 'Checkpoint: ${cp.found} of ${cp.total}. Missed: ${missed.join(', ')}.',
        style: TextStyle(color: all ? Palette.accent : Palette.gold, fontSize: 13, height: 1.35),
      ),
    ];
  }

  String _lineText(Puzzle p) {
    final out = <String>[];
    var ply = p.ply;
    for (final (i, san) in p.lineSan.take(6).indexed) {
      final white = ply.isOdd;
      if (white) {
        out.add('${(ply + 1) ~/ 2}. $san');
      } else {
        out.add(i == 0 ? '${(ply + 1) ~/ 2}... $san' : san);
      }
      ply++;
    }
    return out.join(' ');
  }

  Widget _actions() {
    final p = _puzzle!;
    final done = _phase == _Phase.solved || _phase == _Phase.failed;
    final openGame = IconButton(
      tooltip: 'Open the game',
      icon: const Icon(Icons.open_in_new_rounded, size: 20),
      onPressed: () => Navigator.of(context)
          .push(MaterialPageRoute(builder: (_) => ReviewPage(gameId: p.gameId, initialPly: p.ply - 1))),
    );
    if (done) {
      return Row(children: [
        openGame,
        TextButton(onPressed: _retry, child: const Text('Retry')),
        const Spacer(),
        Pressable(
          child: _replaying
              ? FilledButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Done'))
              : FilledButton.icon(
                  onPressed: _loading ? null : _next,
                  icon: const Icon(Icons.arrow_forward_rounded, size: 18),
                  label: const Text('Next'),
                ),
        ),
      ]);
    }
    if (_phase == _Phase.scanning) {
      return Row(children: [
        openGame,
        TextButton(onPressed: () => _endScan(skipped: true), child: const Text('Skip')),
        const Spacer(),
        Pressable(
          child: FilledButton.icon(
            onPressed: _endScan,
            icon: const Icon(Icons.check_rounded, size: 18),
            label: const Text('Done'),
          ),
        ),
      ]);
    }
    return Row(children: [
      openGame,
      TextButton(onPressed: _phase == _Phase.solving && !_hint ? _showHint : null, child: const Text('Hint')),
      const Spacer(),
      OutlinedButton(
        onPressed: _phase == _Phase.solving ? () => _resolve(solved: false) : null,
        child: const Text('Show answer'),
      ),
    ]);
  }

  Widget _empty() {
    final s = _stats;
    final none = s == null || s.total == 0;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(none ? Icons.extension_rounded : Icons.check_circle_rounded, size: 44,
              color: none ? Palette.muted : Palette.accent),
          const SizedBox(height: 12),
          Text(none ? 'No puzzles yet' : 'All caught up',
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
          const SizedBox(height: 6),
          Text(
            none
                ? 'Review games with Stockfish. Every blunder, mistake and miss you made becomes a puzzle here.'
                : 'No puzzle is due. ${s.learned} learned so far. Come back tomorrow.',
            textAlign: TextAlign.center,
            style: const TextStyle(color: Palette.muted, height: 1.4),
          ),
          const SizedBox(height: 14),
          Wrap(spacing: 10, runSpacing: 8, alignment: WrapAlignment.center, children: [
            OutlinedButton(onPressed: _next, child: const Text('Check again')),
            if (!none)
              FilledButton.tonalIcon(
                onPressed: _openHistory,
                icon: const Icon(Icons.history_rounded, size: 18),
                label: const Text('Replay finished'),
              ),
          ]),
        ]),
      ),
    );
  }
}
