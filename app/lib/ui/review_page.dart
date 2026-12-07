import 'dart:async';
import 'dart:math' as math;

import 'package:chess_core/chess_core.dart';
import 'package:chessground/chessground.dart';
import 'package:dartchess/dartchess.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_state.dart';
import 'eval_graph.dart';
import 'board_label.dart';
import 'theme.dart';

/// Game Review for one game: board on the left, coach panel on the right.
class ReviewPage extends StatefulWidget {
  const ReviewPage({super.key, required this.gameId, this.initialPly});
  final String gameId;
  /// Open on this move (1-based ply) instead of the start.
  final int? initialPly;

  @override
  State<ReviewPage> createState() => _ReviewPageState();
}

class _ReviewPageState extends State<ReviewPage> {
  GameDetail? _detail;
  List<Position> _positions = const [];
  int _ply = 0;
  String? _error;
  HubJob? _job;
  Timer? _poll;
  ChessboardController? _board;
  Side _orientation = Side.white;
  final Map<int, Explanation> _explanations = {};
  int? _explaining;
  final _focus = FocusNode();
  final _listController = ScrollController();
  bool _stripMode = false; // phone layout uses a horizontal move strip

  // Your own line ("what if?"): moves played on the board from game ply [_varBase].
  int _varBase = 0;
  final List<String> _varSans = [];
  final List<Position> _varPositions = [];
  LiveEval? _live;
  bool _liveLoading = false;
  int _liveReq = 0;

  bool get _inVar => _varSans.isNotEmpty;
  Position get _shown => _inVar ? _varPositions.last : _positions[_ply];

  HubClient get _hub => AppScope.of(context).hub;
  GameAnalysis? get _analysis => _detail?.analysis;
  String? get _userColor => _detail?.summary.userColor;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_detail == null && _error == null) _load();
  }

  @override
  void dispose() {
    _poll?.cancel();
    _board?.dispose();
    _focus.dispose();
    _listController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final d = await _hub.game(widget.gameId);
      final a = d.analysis;
      if (!mounted) return;
      setState(() {
        _detail = d;
        _orientation = d.summary.userColor == 'black' ? Side.black : Side.white;
        if (a != null) {
          _positions = replayPositions(a.startFen, a.moves.map((m) => m.uci));
          _ply = (widget.initialPly ?? 0).clamp(0, _positions.length - 1);
          _board ??= ChessboardController(game: _gameData());
          _board!.updatePosition(_gameData(), animate: false);
        }
      });
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  Future<void> _startReview() async {
    try {
      final id = await _hub.analyze(widget.gameId);
      setState(() => _job = HubJob(id: id, kind: 'analyze', gameId: widget.gameId, status: 'queued', progress: 0, message: null));
      _poll = Timer.periodic(const Duration(seconds: 1), (_) async {
        final jobs = await _hub.jobs(limit: 50);
        final j = jobs.firstWhere((x) => x.id == id, orElse: () => _job!);
        if (!mounted) return;
        setState(() => _job = j);
        if (!j.active) {
          _poll?.cancel();
          if (j.status == 'done') await _load();
        }
      });
    } catch (e) {
      if (mounted) showError(context, e, doing: 'check the review');
    }
  }

  GameData _gameData() {
    final pos = _shown;
    Move? last;
    if (_inVar) {
      final before = _varPositions.length > 1 ? _varPositions[_varPositions.length - 2] : _positions[_varBase];
      last = before.parseSan(_varSans.last);
    } else if (_ply > 0) {
      last = Move.parse(_analysis!.moves[_ply - 1].uci);
    }
    return GameData(
      fen: pos.fen,
      // Any move can be played: the game move steps forward, anything else starts your own line.
      playerSide: pos.isGameOver ? PlayerSide.none : PlayerSide.both,
      sideToMove: pos.turn,
      validMoves: pos.isGameOver ? const {} : makeLegalMoves(pos),
      lastMove: last,
      kingSquareInCheck: pos.isCheck ? pos.board.kingOf(pos.turn) : null,
    );
  }

  void _go(int ply) {
    if (_analysis == null) return;
    final wasVar = _inVar;
    final p = ply.clamp(0, _positions.length - 1);
    if (p == _ply && !wasVar) return;
    final step = (p - _ply).abs();
    setState(() {
      _clearVar();
      _ply = p;
    });
    _board?.updatePosition(_gameData(), animate: step == 1 && !wasVar);
    _scrollToCurrent();
  }

  // ---------------- your own line ----------------

  void _clearVar() {
    _varSans.clear();
    _varPositions.clear();
    _live = null;
    _liveLoading = false;
    _liveReq++;
  }

  void _onBoardMove(Move move, {bool? viaDragAndDrop}) {
    final a = _analysis;
    if (a == null) return;
    // The game's own next move just steps forward in the game.
    if (!_inVar && _ply < a.moves.length && move.uci == a.moves[_ply].uci) {
      _go(_ply + 1);
      return;
    }
    _playVar(move, animate: viaDragAndDrop != true);
  }

  void _playVar(Move move, {bool animate = true}) {
    final pos = _shown;
    if (!pos.isLegal(move)) return;
    final (next, san) = pos.makeSan(move);
    setState(() {
      if (!_inVar) _varBase = _ply;
      _varSans.add(san);
      _varPositions.add(next);
    });
    _board?.updatePosition(_gameData(), animate: animate);
    _fetchLive();
  }

  void _varBack() {
    if (!_inVar) return;
    setState(() {
      _varSans.removeLast();
      _varPositions.removeLast();
      if (!_inVar) _clearVar();
    });
    _board?.updatePosition(_gameData(), animate: false);
    if (_inVar) _fetchLive();
  }

  /// Cut the line back to [count] moves (tap a move in the line).
  void _varTruncate(int count) {
    if (count >= _varSans.length) return;
    setState(() {
      _varSans.removeRange(count, _varSans.length);
      _varPositions.removeRange(count, _varPositions.length);
      if (!_inVar) _clearVar();
    });
    _board?.updatePosition(_gameData(), animate: false);
    if (_inVar) _fetchLive();
  }

  void _playBest() {
    final best = _live?.lines.firstOrNull;
    if (best == null) return;
    _playVar(Move.parse(best.uci)!);
  }

  void _backToGame() => _go(_varBase);

  Future<void> _fetchLive() async {
    final id = ++_liveReq;
    final fen = _shown.fen;
    setState(() => _liveLoading = true);
    try {
      final e = await _hub.liveEval(fen);
      if (id == _liveReq && mounted) setState(() => _live = e);
    } catch (e) {
      if (id == _liveReq && mounted) {
        showError(context, e, doing: 'run live analysis');
      }
    } finally {
      if (id == _liveReq && mounted) setState(() => _liveLoading = false);
    }
  }

  /// Eval bar fill and label. A forced mate fills the bar for the side that mates.
  static ({double chance, String label}) _bar(int cp, int? mate) {
    if (mate != null) {
      final whiteWins = mate > 0 || (mate == 0 && cp > 0);
      return (chance: whiteWins ? 1.0 : 0.0, label: mate == 0 ? '#' : 'M${mate.abs()}');
    }
    return (chance: whiteWinChance(cp), label: (cp.abs() / 100).toStringAsFixed(1));
  }

  static String _fmtEval(int cp, int? mate) {
    if (mate != null) return mate == 0 ? '#' : (mate > 0 ? '+M$mate' : '-M${-mate}');
    return '${cp >= 0 ? '+' : ''}${(cp / 100).toStringAsFixed(2)}';
  }

  /// Jump to the user's next/previous inaccuracy, mistake, miss or blunder.
  void _jumpError(int dir) {
    final a = _analysis;
    if (a == null) return;
    final mine = a.moves.where((m) => m.cls.isError && (_userColor == null || m.color == _userColor));
    final target = dir > 0
        ? mine.where((m) => m.ply > _ply).firstOrNull
        : mine.where((m) => m.ply < _ply).lastOrNull;
    if (target != null) _go(target.ply);
  }

  void _scrollToCurrent() {
    if (!_listController.hasClients || _ply == 0) return;
    if (_stripMode) {
      final pos = _listController.position;
      final target = ((_ply - 1) * _stripCell - pos.viewportDimension / 2 + _stripCell / 2 + 8)
          .clamp(0.0, pos.maxScrollExtent);
      _listController.animateTo(target, duration: const Duration(milliseconds: 200), curve: Curves.easeOut);
      return;
    }
    final row = (_ply - 1) ~/ 2;
    final target = (row * 34.0 - 100).clamp(0.0, _listController.position.maxScrollExtent);
    _listController.animateTo(target, duration: const Duration(milliseconds: 150), curve: Curves.easeOut);
  }

  Future<void> _explain(int ply) async {
    setState(() => _explaining = ply);
    try {
      final e = await _hub.explain(widget.gameId, ply);
      if (mounted) setState(() => _explanations[ply] = e);
    } catch (e) {
      if (mounted) showError(context, e, doing: 'explain this move');
    } finally {
      if (mounted) setState(() => _explaining = null);
    }
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    if (e is! KeyDownEvent && e is! KeyRepeatEvent) return KeyEventResult.ignored;
    final k = e.logicalKey;
    if (_inVar && k == LogicalKeyboardKey.arrowRight) {
      _playBest();
    } else if (_inVar && k == LogicalKeyboardKey.arrowLeft) {
      _varBack();
    } else if (_inVar && k == LogicalKeyboardKey.escape) {
      _backToGame();
    } else if (k == LogicalKeyboardKey.arrowRight) {
      _go(_ply + 1);
    } else if (k == LogicalKeyboardKey.arrowLeft) {
      _go(_ply - 1);
    } else if (k == LogicalKeyboardKey.home || k == LogicalKeyboardKey.arrowUp) {
      _go(0);
    } else if (k == LogicalKeyboardKey.end || k == LogicalKeyboardKey.arrowDown) {
      _go(_positions.length - 1);
    } else if (k == LogicalKeyboardKey.keyF) {
      setState(() => _orientation = _orientation.opposite);
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: Text(_detail == null ? 'Game Review' : _title(_detail!.summary),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 17)),
        actions: [
          if (_detail?.summary.url != null)
            Padding(
              padding: const EdgeInsets.only(left: 10, right: 12),
              child: Center(
                child: Text(_detail!.summary.siteLabel, style: const TextStyle(color: Palette.muted)),
              ),
            ),
        ],
      ),
      body: _body(),
    );
  }

  static String _title(GameSummary s) => '${s.white} vs ${s.black}  ·  ${s.result}';

  Widget _body() {
    if (_error != null) return ErrorCard(error: _error!, onRetry: _load);
    final d = _detail;
    if (d == null) return const Center(child: CircularProgressIndicator());
    final a = d.analysis;
    if (a == null) return _notReviewed();

    return Focus(
      focusNode: _focus,
      autofocus: true,
      onKeyEvent: _onKey,
      child: LayoutBuilder(builder: (context, c) {
        final wide = c.maxWidth >= 980;
        _stripMode = false;
        if (wide) {
          const panelW = 400.0;
          final boardSize = math.min(c.maxHeight - 2 * 52 - 32, c.maxWidth - panelW - 24 - 48 - 20);
          return Padding(
            padding: const EdgeInsets.fromLTRB(24, 8, 24, 16),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              _boardArea(a, boardSize),
              const SizedBox(width: 24),
              SizedBox(width: panelW, height: c.maxHeight - 24, child: _panel(a)),
            ]),
          );
        }
        // Phone: board and move strip pinned on top, details scroll in the middle,
        // transport controls pinned at the bottom so Next/Previous are always reachable.
        _stripMode = true;
        final current = _ply > 0 ? a.moves[_ply - 1] : null;
        final boardSize = math.max(180.0, math.min(c.maxWidth - 24 - 22, c.maxHeight * 0.44));
        return Column(children: [
          const SizedBox(height: 4),
          Center(child: _boardArea(a, boardSize)),
          _moveStrip(a),
          Expanded(
            child: ListView(padding: const EdgeInsets.fromLTRB(12, 4, 12, 12), children: [
              Panel(
                child: _inVar
                    ? _variationCard(a)
                    : current == null
                        ? _Summary(detail: _detail!, analysis: a)
                        : _coachCard(current),
              ),
              const SizedBox(height: 10),
              ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: EvalGraph(analysis: a, ply: _ply, onSelect: _go, height: 72),
              ),
            ]),
          ),
          DecoratedBox(
            decoration: const BoxDecoration(
              color: Palette.panelHi,
              border: Border(top: BorderSide(color: Palette.line, width: 0.5)),
            ),
            child: SafeArea(top: false, child: _controls(a)),
          ),
        ]);
      }),
    );
  }

  static const _stripCell = 68.0;

  /// Phone move list: one horizontal row that keeps the current move centred.
  Widget _moveStrip(GameAnalysis a) {
    // fixed-width cells (the strip scrolls to the current move by index): text grows only so far here;
    // the board label and the move list read every move out at any size
    return MediaQuery.withClampedTextScaling(maxScaleFactor: 1.3, child: SizedBox(
      height: 46,
      child: ListView.builder(
        controller: _listController,
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        itemExtent: _stripCell,
        itemCount: a.moves.length,
        itemBuilder: (_, i) {
          final m = a.moves[i];
          final selected = m.ply == _ply;
          final notable = !(m.cls == MoveClass.good || m.cls == MoveClass.excellent || m.cls == MoveClass.best);
          return Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2),
            child: InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: () => _go(m.ply),
              child: Container(
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: selected ? const Color(0xFF4B4844) : Palette.panel,
                  borderRadius: BorderRadius.circular(8),
                  border: selected ? Border.all(color: Palette.accent, width: 1.5) : null,
                ),
                child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                  if (m.isWhite)
                    Text('${(m.ply + 1) ~/ 2}.', style: const TextStyle(color: Palette.muted, fontSize: 10)),
                  if (m.isWhite) const SizedBox(width: 2),
                  Flexible(
                    child: Text(m.san,
                        maxLines: 1,
                        overflow: TextOverflow.fade,
                        softWrap: false,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: notable && m.cls != MoveClass.book ? Color(m.cls.argb) : Palette.text,
                        )),
                  ),
                ]),
              ),
            ),
          );
        },
      ),
    ));
  }

  // ---------------- not reviewed yet ----------------

  Widget _notReviewed() {
    final j = _job;
    final running = j != null && j.active;
    return Center(
      child: Panel(
        padding: const EdgeInsets.all(32),
        child: SizedBox(
          width: 360,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            SizedBox(
              width: 96,
              height: 96,
              child: Stack(alignment: Alignment.center, children: [
                SizedBox.expand(
                  child: CircularProgressIndicator(
                    value: running ? (j.status == 'running' ? j.progress : null) : 0,
                    strokeWidth: 6,
                    backgroundColor: Palette.panelHi,
                  ),
                ),
                running
                    ? Text('${((j.progress) * 100).round()}%', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800))
                    : const Icon(Icons.insights_rounded, size: 40, color: Palette.accent),
              ]),
            ),
            const SizedBox(height: 20),
            Text(running ? 'Stockfish is reviewing…' : 'Review this game',
                style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
            const SizedBox(height: 8),
            Text(
              running
                  ? 'Every position is checked with 3 candidate lines.'
                  : 'Find your brilliant moves, best moves, mistakes and blunders.',
              textAlign: TextAlign.center,
              style: const TextStyle(color: Palette.muted, height: 1.4),
            ),
            const SizedBox(height: 24),
            if (!running)
              SizedBox(
                width: double.infinity,
                child: FilledButton(onPressed: _startReview, child: const Text('Start Review', style: TextStyle(fontSize: 16))),
              ),
            if (j != null && j.status == 'error') ...[
              const SizedBox(height: 12),
              Text('Error: ${j.message}', style: const TextStyle(color: Palette.loss)),
            ],
          ]),
        ),
      ),
    );
  }

  // ---------------- board ----------------

  Widget _boardArea(GameAnalysis a, double size) {
    final s = _detail!.summary;
    final current = _ply > 0 && !_inVar ? a.moves[_ply - 1] : null;
    final shapes = <Shape>{};
    final annotations = <Square, Annotation>{};
    if (_inVar) {
      final best = _live?.lines.firstOrNull;
      final m = best == null ? null : Move.parse(best.uci);
      if (m is NormalMove) shapes.add(Arrow(color: const Color(0xCC4A90D9), orig: m.from, dest: m.to));
    }
    if (current != null) {
      final played = Move.parse(current.uci);
      if (played is NormalMove) {
        annotations[played.to] = Annotation(symbol: current.cls.symbol, color: Color(current.cls.argb));
      }
      final best = current.bestUci == null ? null : Move.parse(current.bestUci!);
      if (best is NormalMove && current.bestUci != current.uci && current.cls != MoveClass.book) {
        shapes.add(Arrow(color: const Color(0xCC81B64C), orig: best.from, dest: best.to));
      }
    }
    final live = _live;
    final bar = _inVar
        ? (live == null ? null : _bar(live.whiteCp, live.whiteMate))
        : _ply == 0
            ? _bar(20, null)
            : _bar(a.whiteCps[_ply - 1], a.mateAfter(_ply));
    final whiteChance = bar?.chance ?? 0.5;
    final whiteBottom = _orientation == Side.white;
    final top = whiteBottom
        ? _PlayerBar(name: s.black, elo: s.blackElo, white: false, accuracy: a.accBlack)
        : _PlayerBar(name: s.white, elo: s.whiteElo, white: true, accuracy: a.accWhite);
    final bottom = whiteBottom
        ? _PlayerBar(name: s.white, elo: s.whiteElo, white: true, accuracy: a.accWhite)
        : _PlayerBar(name: s.black, elo: s.blackElo, white: false, accuracy: a.accBlack);

    return SizedBox(
      width: size + 22,
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        SizedBox(height: 44, child: top),
        const SizedBox(height: 8),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: EvalBar(whiteChance: whiteChance, flipped: !whiteBottom, height: size, label: bar?.label ?? '…'),
          ),
          const SizedBox(width: 6),
          BoardLabel(
              controller: _board!,
              note: current == null
                  ? null
                  : 'Move ${(current.ply + 1) ~/ 2}: ${describeSan(current.san)}, ${current.cls.label}.'
                      '${current.bestSan != null && current.cls.isError ? ' Best was ${describeSan(current.bestSan!)}.' : ''}',
              child: Chessboard(
            size: size,
            controller: _board!,
            orientation: _orientation,
            shapes: shapes,
            annotations: annotations,
            settings: boardSettings,
            onMove: _onBoardMove,
          )),
        ]),
        const SizedBox(height: 8),
        SizedBox(height: 44, child: bottom),
      ]),
    );
  }


  // ---------------- right panel ----------------

  Widget _panel(GameAnalysis a) {
    final current = _ply > 0 ? a.moves[_ply - 1] : null;
    return Container(
      decoration: BoxDecoration(color: Palette.panel, borderRadius: BorderRadius.circular(12)),
      clipBehavior: Clip.antiAlias,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Container(
          color: Palette.panelHi,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Row(children: [
            const Icon(Icons.insights_rounded, color: Palette.accent, size: 22),
            const SizedBox(width: 10),
            const Text('Game Review', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
            const Spacer(),
            Text(a.engine.replaceAll('Stockfish ', 'SF '), style: const TextStyle(color: Palette.muted, fontSize: 12)),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 14, 14, 10),
          child: _inVar
              ? _variationCard(a)
              : current == null
                  ? _Summary(detail: _detail!, analysis: a)
                  : _coachCard(current),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: EvalGraph(analysis: a, ply: _ply, onSelect: _go),
          ),
        ),
        const SizedBox(height: 10),
        Expanded(child: _moveList(a)),
        _controls(a),
      ]),
    );
  }

  Widget _variationCard(GameAnalysis a) {
    final live = _live;
    final startPly = _varBase + 1;
    String label(int i) {
      final ply = startPly + i;
      final white = ply.isOdd;
      final n = (ply + 1) ~/ 2;
      return white ? '$n. ${_varSans[i]}' : (i == 0 ? '$n... ${_varSans[i]}' : _varSans[i]);
    }

    final from = _varBase == 0 ? 'the start' : 'move ${a.moves[_varBase - 1].isWhite ? '${(_varBase + 1) ~/ 2}.' : '${(_varBase + 1) ~/ 2}...'} ${a.moves[_varBase - 1].san}';
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        const Icon(Icons.alt_route_rounded, color: Color(0xFF4A90D9)),
        const SizedBox(width: 8),
        Expanded(
          child: Text('Your line after $from',
              maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
        ),
        if (_liveLoading)
          const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
        else if (live != null)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: (live.whiteMate ?? 0) > 0 || (live.whiteMate == null && live.whiteCp >= 0)
                  ? const Color(0xFFEDEDED)
                  : const Color(0xFF111110),
              borderRadius: BorderRadius.circular(4),
            ),
            child: Text(_fmtEval(live.whiteCp, live.whiteMate),
                style: TextStyle(
                  fontWeight: FontWeight.w800,
                  fontSize: 13,
                  color: (live.whiteMate ?? 0) > 0 || (live.whiteMate == null && live.whiteCp >= 0)
                      ? const Color(0xFF262522)
                      : Palette.text,
                )),
          ),
      ]),
      const SizedBox(height: 10),
      Wrap(spacing: 4, runSpacing: 4, children: [
        for (var i = 0; i < _varSans.length; i++)
          InkWell(
            borderRadius: BorderRadius.circular(5),
            onTap: () => _varTruncate(i + 1),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
              decoration: BoxDecoration(
                color: i == _varSans.length - 1 ? const Color(0xFF4B4844) : Palette.panelHi,
                borderRadius: BorderRadius.circular(5),
              ),
              child: Text(label(i), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
            ),
          ),
      ]),
      const SizedBox(height: 12),
      if (live?.gameOver != null)
        Text('Game over: ${live!.gameOver}', style: const TextStyle(fontWeight: FontWeight.w700))
      else if (live != null) ...[
        const Text('Stockfish here', style: TextStyle(color: Palette.muted, fontSize: 12, fontWeight: FontWeight.w600)),
        const SizedBox(height: 4),
        for (final l in live.lines)
          InkWell(
            borderRadius: BorderRadius.circular(5),
            onTap: () => _playVar(Move.parse(l.uci)!),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(children: [
                SizedBox(
                  width: 58,
                  child: Text(_fmtEval(l.whiteCp, l.whiteMate),
                      style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12)),
                ),
                Expanded(
                  child: Text(l.pvSan.take(8).join('  '),
                      maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13)),
                ),
              ]),
            ),
          ),
      ],
      const SizedBox(height: 10),
      Wrap(spacing: 8, runSpacing: 8, children: [
        OutlinedButton.icon(onPressed: _varBack, icon: const Icon(Icons.undo_rounded, size: 18), label: const Text('Undo')),
        OutlinedButton.icon(
          onPressed: live?.lines.isNotEmpty == true ? _playBest : null,
          icon: const Icon(Icons.smart_toy_rounded, size: 18),
          label: const Text('Engine reply'),
        ),
        FilledButton.tonalIcon(
            onPressed: _backToGame, icon: const Icon(Icons.keyboard_return_rounded, size: 18), label: const Text('Back to game')),
      ]),
      const SizedBox(height: 6),
      Text(
          touchDevice
              ? 'Play any move on the board to keep going, or use the buttons above.'
              : 'Play any move on the board to keep going. → plays the engine move, ← undoes, Esc returns.',
          style: TextStyle(color: Palette.muted, fontSize: 11)),
    ]);
  }

  Widget _coachCard(ReviewedMove m) {
    final exp = _explanations[m.ply];
    final color = Color(m.cls.argb);
    final showBest = m.bestSan != null && m.bestUci != m.uci && m.cls != MoveClass.book && m.cls != MoveClass.forced;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        ClassBadge(cls: m.cls, size: 32),
        const SizedBox(width: 10),
        Expanded(
          child: RichText(
            text: TextSpan(style: const TextStyle(fontSize: 17, fontFamily: 'Segoe UI'), children: [
              TextSpan(text: m.san, style: const TextStyle(fontWeight: FontWeight.w800, color: Palette.text)),
              TextSpan(text: ' is ${_article(m.cls)} ', style: const TextStyle(color: Palette.text)),
              TextSpan(text: m.cls.label.toLowerCase(), style: TextStyle(fontWeight: FontWeight.w800, color: color)),
            ]),
          ),
        ),
        _EvalChip(epMover: m.epPlayed, moverWhite: m.isWhite),
      ]),
      if (showBest) ...[
        const SizedBox(height: 10),
        Row(children: [
          const ClassBadge(cls: MoveClass.best, size: 22),
          const SizedBox(width: 8),
          Text('${m.bestSan} ', style: const TextStyle(fontWeight: FontWeight.w800)),
          const Text('is best', style: TextStyle(color: Palette.muted)),
          const SizedBox(width: 8),
          _EvalChip(epMover: m.epBest, moverWhite: m.isWhite, small: true),
        ]),
        const SizedBox(height: 6),
        Text(m.bestPv.take(7).join('  '),
            style: const TextStyle(color: Palette.muted, fontSize: 13), maxLines: 1, overflow: TextOverflow.ellipsis),
      ],
      const SizedBox(height: 10),
      if (exp == null)
        SizedBox(
          height: 38,
          child: OutlinedButton.icon(
            style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 14)),
            onPressed: _explaining == null ? () => _explain(m.ply) : null,
            icon: _explaining == m.ply
                ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.school_rounded, size: 18),
            label: Text(_explaining == m.ply ? 'Thinking…' : 'Explain'),
          ),
        )
      else
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: Palette.panelHi, borderRadius: BorderRadius.circular(8)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(exp.coach ?? exp.template, style: const TextStyle(height: 1.45)),
            if (exp.coach != null) ...[
              const SizedBox(height: 8),
              Text(exp.template, style: const TextStyle(color: Palette.muted, fontSize: 12, height: 1.4)),
            ],
            const SizedBox(height: 6),
            Text(
              switch (exp.backend) {
                'agy' => 'Written by Antigravity, checked with Stockfish',
                'opencode' => 'Written by OpenCode, checked with Stockfish',
                _ => exp.agentError != null ? 'Offline coach (agent failed: ${exp.agentError})' : 'Offline coach',
              },
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Palette.muted, fontSize: 11, fontStyle: FontStyle.italic),
            ),
          ]),
        ),
    ]);
  }

  Widget _moveList(GameAnalysis a) {
    final rows = (a.moves.length + 1) ~/ 2;
    return Container(
      color: const Color(0xFF211F1D),
      child: ListView.builder(
        controller: _listController,
        padding: const EdgeInsets.symmetric(vertical: 4),
        itemCount: rows,
        itemExtent: 34,
        itemBuilder: (context, r) {
          final w = a.moves[r * 2];
          final b = r * 2 + 1 < a.moves.length ? a.moves[r * 2 + 1] : null;
          return Container(
            color: r.isOdd ? const Color(0xFF252321) : null,
            child: Row(children: [
              SizedBox(
                width: 44,
                child: Text('${r + 1}.', textAlign: TextAlign.center, style: const TextStyle(color: Palette.muted)),
              ),
              Expanded(child: _moveCell(w)),
              Expanded(child: b == null ? const SizedBox() : _moveCell(b)),
            ]),
          );
        },
      ),
    );
  }

  Widget _moveCell(ReviewedMove m) {
    final selected = m.ply == _ply;
    final notable = !(m.cls == MoveClass.good || m.cls == MoveClass.excellent || m.cls == MoveClass.best);
    return Align(
      alignment: Alignment.centerLeft,
      child: InkWell(
        borderRadius: BorderRadius.circular(4),
        onTap: () => _go(m.ply),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            color: selected ? const Color(0xFF4B4844) : null,
            borderRadius: BorderRadius.circular(4),
            border: selected ? const Border(bottom: BorderSide(color: Palette.accent, width: 2)) : null,
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            if (notable) ...[ClassBadge(cls: m.cls, size: 16), const SizedBox(width: 5)],
            Text(m.san,
                style: TextStyle(
                  fontWeight: FontWeight.w700,
                  color: notable && m.cls != MoveClass.book ? Color(m.cls.argb) : Palette.text,
                )),
          ]),
        ),
      ),
    );
  }

  Widget _controls(GameAnalysis a) {
    Widget btn(IconData icon, VoidCallback onTap, String tip) => Expanded(
          child: Tooltip(
            message: tip,
            child: InkWell(
              onTap: onTap,
              child: SizedBox(height: 48, child: Icon(icon, size: 26, color: Palette.text)),
            ),
          ),
        );
    return Container(
      color: Palette.panelHi,
      child: Row(children: [
        btn(Icons.swap_vert_rounded, () => setState(() => _orientation = _orientation.opposite), 'Flip board (F)'),
        btn(Icons.first_page_rounded, () => _go(0), 'Start'),
        btn(Icons.report_outlined, () => _jumpError(-1), 'Previous mistake'),
        btn(Icons.chevron_left_rounded, () => _inVar ? _varBack() : _go(_ply - 1), 'Previous (←)'),
        btn(Icons.chevron_right_rounded, () => _inVar ? _playBest() : _go(_ply + 1), 'Next (→)'),
        btn(Icons.report_rounded, () => _jumpError(1), 'Next mistake'),
        btn(Icons.last_page_rounded, () => _go(a.moves.length), 'End'),
      ]),
    );
  }

  static String _article(MoveClass c) => (c == MoveClass.excellent || c == MoveClass.inaccuracy) ? 'an' : 'a';
}

// ---------------- small widgets ----------------

class ClassBadge extends StatelessWidget {
  const ClassBadge({super.key, required this.cls, this.size = 24});
  final MoveClass cls;
  final double size;

  static IconData? _icon(MoveClass c) => switch (c) {
        MoveClass.best => Icons.star_rounded,
        MoveClass.excellent => Icons.thumb_up_rounded,
        MoveClass.good => Icons.check_rounded,
        MoveClass.book => Icons.menu_book_rounded,
        MoveClass.forced => Icons.arrow_forward_rounded,
        MoveClass.miss => Icons.close_rounded,
        _ => null,
      };

  @override
  Widget build(BuildContext context) {
    final icon = _icon(cls);
    return Tooltip(
      message: cls.label,
      child: Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: Color(cls.argb),
          shape: BoxShape.circle,
          boxShadow: const [BoxShadow(color: Color(0x55000000), blurRadius: 2, offset: Offset(0, 1))],
        ),
        child: icon != null
            ? Icon(icon, size: size * 0.66, color: Colors.white)
            : Text(cls.symbol,
                style: TextStyle(color: Colors.white, fontSize: size * 0.48, fontWeight: FontWeight.w900, height: 1)),
      ),
    );
  }
}

class _EvalChip extends StatelessWidget {
  const _EvalChip({required this.epMover, required this.moverWhite, this.small = false});
  final double epMover;
  final bool moverWhite;
  final bool small;

  @override
  Widget build(BuildContext context) {
    final ep = moverWhite ? epMover : 1 - epMover;
    String text;
    if (ep >= 0.97) {
      text = '+M';
    } else if (ep <= 0.03) {
      text = '-M';
    } else {
      final v = -math.log(1 / ep - 1) / 0.00368208 / 100;
      text = '${v >= 0 ? '+' : ''}${v.toStringAsFixed(2)}';
    }
    final whiteAhead = ep >= 0.5;
    return Container(
      padding: EdgeInsets.symmetric(horizontal: small ? 6 : 8, vertical: small ? 2 : 4),
      decoration: BoxDecoration(
        color: whiteAhead ? const Color(0xFFEDEDED) : const Color(0xFF111111),
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: Palette.line),
      ),
      child: Text(text,
          style: TextStyle(
            fontWeight: FontWeight.w800,
            fontSize: small ? 12 : 14,
            color: whiteAhead ? const Color(0xFF222222) : const Color(0xFFEDEDED),
          )),
    );
  }
}

class _PlayerBar extends StatelessWidget {
  const _PlayerBar({required this.name, required this.elo, required this.white, required this.accuracy});
  final String name;
  final int? elo;
  final bool white;
  final double? accuracy;

  @override
  Widget build(BuildContext context) {
    return Row(children: [
      Container(
        width: 36,
        height: 36,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: white ? const Color(0xFFE8E6E3) : const Color(0xFF161514),
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: Palette.line),
        ),
        child: Text(name.isEmpty ? '?' : name[0].toUpperCase(),
            style: TextStyle(fontWeight: FontWeight.w900, color: white ? const Color(0xFF222222) : Palette.text)),
      ),
      const SizedBox(width: 10),
      Expanded(
        child: Text.rich(
          TextSpan(children: [
            TextSpan(text: name, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
            if (elo != null) TextSpan(text: '  ($elo)', style: const TextStyle(color: Palette.muted)),
          ]),
          overflow: TextOverflow.ellipsis,
        ),
      ),
      if (accuracy != null)
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(color: Palette.accuracy(accuracy!).withValues(alpha: 0.18), borderRadius: BorderRadius.circular(6)),
          child: Text('${accuracy!.toStringAsFixed(1)}%',
              style: TextStyle(fontWeight: FontWeight.w800, color: Palette.accuracy(accuracy!))),
        ),
    ]);
  }
}

class _Summary extends StatelessWidget {
  const _Summary({required this.detail, required this.analysis});
  final GameDetail detail;
  final GameAnalysis analysis;

  static const _shown = [
    MoveClass.brilliant, MoveClass.great, MoveClass.best, MoveClass.excellent, MoveClass.good, MoveClass.book,
    MoveClass.inaccuracy, MoveClass.mistake, MoveClass.miss, MoveClass.blunder,
  ];

  @override
  Widget build(BuildContext context) {
    final s = detail.summary;
    Widget accBox(double? v, bool white) => Expanded(
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 10),
            decoration: BoxDecoration(
              color: white ? const Color(0xFFEDEDED) : const Color(0xFF151413),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Column(children: [
              Text(v == null ? '–' : v.toStringAsFixed(1),
                  style: TextStyle(
                    fontSize: 24,
                    fontWeight: FontWeight.w900,
                    color: white ? const Color(0xFF222222) : Palette.text,
                  )),
              Text(white ? s.white : s.black,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, color: white ? const Color(0xFF555555) : Palette.muted)),
            ]),
          ),
        );

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const Text('ACCURACY', style: TextStyle(color: Palette.muted, fontSize: 11, fontWeight: FontWeight.w700, letterSpacing: 1)),
      const SizedBox(height: 8),
      Row(children: [accBox(analysis.accWhite, true), const SizedBox(width: 10), accBox(analysis.accBlack, false)]),
      if (s.siteAccWhite != null || s.siteAccBlack != null) ...[
        const SizedBox(height: 6),
        Text(
          '${s.siteLabel}: ${s.siteAccWhite?.toStringAsFixed(1) ?? '–'}  /  ${s.siteAccBlack?.toStringAsFixed(1) ?? '–'}',
          textAlign: TextAlign.center,
          style: const TextStyle(color: Palette.muted, fontSize: 12),
        ),
      ],
      const SizedBox(height: 12),
      for (final c in _shown)
        if ((analysis.counts['white']?[c] ?? 0) + (analysis.counts['black']?[c] ?? 0) > 0)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Row(children: [
              SizedBox(
                width: 40,
                child: Text('${analysis.counts['white']?[c] ?? 0}',
                    textAlign: TextAlign.center, style: TextStyle(fontWeight: FontWeight.w800, color: Color(c.argb))),
              ),
              Expanded(
                child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                  ClassBadge(cls: c, size: 20),
                  const SizedBox(width: 8),
                  Text(c.label, style: const TextStyle(fontWeight: FontWeight.w600)),
                ]),
              ),
              SizedBox(
                width: 40,
                child: Text('${analysis.counts['black']?[c] ?? 0}',
                    textAlign: TextAlign.center, style: TextStyle(fontWeight: FontWeight.w800, color: Color(c.argb))),
              ),
            ]),
          ),
      if (!analysis.bookLoaded)
        const Padding(
          padding: EdgeInsets.only(top: 6),
          child: Text('Opening book missing: book moves graded as normal.',
              textAlign: TextAlign.center, style: TextStyle(color: Palette.muted, fontSize: 12)),
        ),
      const SizedBox(height: 8),
      Text(touchDevice ? 'Use the arrows below to step through the game' : 'Press → to step through the game',
          textAlign: TextAlign.center, style: TextStyle(color: Palette.muted, fontSize: 12)),
    ]);
  }
}
