import 'dart:async';
import 'dart:math' as math;

import 'package:chess_core/chess_core.dart';
import 'package:chessground/chessground.dart';
import 'package:dartchess/dartchess.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_state.dart';
import 'board_label.dart';
import 'theme.dart';

enum _Phase { watch, play, done }

/// Learn a new line (watch it with comments, then play it) or drill due lines from memory.
///
/// The hub chooses the line and schedules the cards; this screen only checks moves.
class TrainerPage extends StatefulWidget {
  const TrainerPage({super.key, this.mode = 'auto', this.repId, this.leafId, this.initial});

  /// auto | review | learn
  final String mode;
  final int? repId;
  final int? leafId;

  /// For screenshot tests: start with this item instead of asking the hub.
  final TrainItem? initial;

  @override
  State<TrainerPage> createState() => _TrainerPageState();
}

class _TrainerPageState extends State<TrainerPage> {
  TrainItem? _item;
  bool _loading = true;
  bool _finished = false; // nothing left to train
  String? _error;

  _Phase _phase = _Phase.play;
  List<Position> _positions = const [];
  int _idx = 0; // moves played on the board
  int _wrong = 0; // wrong tries on the current move
  bool _hint = false;
  bool _flashWrong = false;
  final Map<int, int> _ratings = {}; // node id -> rating
  int _linesDone = 0;

  ChessboardController? _board;
  Timer? _timer;
  final _focus = FocusNode();

  HubClient get _hub => AppScope.of(context).hub;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_item == null && _error == null && !_finished && _loading) {
      if (widget.initial != null) {
        _start(widget.initial!);
      } else {
        _fetch(first: true);
      }
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _board?.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _fetch({bool first = false}) async {
    setState(() => _loading = true);
    try {
      final leaf = first ? widget.leafId : null;
      final mode = !first && widget.leafId != null ? 'auto' : widget.mode;
      final item = await _hub.nextTrain(mode: mode, repId: widget.repId, leafId: leaf);
      if (!mounted) return;
      if (item == null) {
        setState(() {
          _loading = false;
          _finished = true;
        });
      } else {
        _start(item);
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = '$e';
        });
      }
    }
  }

  void _start(TrainItem item) {
    Position pos = Chess.initial;
    final positions = <Position>[pos];
    for (final m in item.moves) {
      final mv = pos.parseSan(m.san);
      if (mv == null) break;
      pos = pos.play(mv);
      positions.add(pos);
    }
    setState(() {
      _item = item;
      _loading = false;
      _finished = false;
      _positions = positions;
      _idx = 0;
      _wrong = 0;
      _hint = false;
      _ratings.clear();
      _phase = item.learning ? _Phase.watch : _Phase.play;
    });
    _board ??= ChessboardController(game: _gameData());
    _board!.updatePosition(_gameData(), animate: false, resetPremove: true);
    if (_phase == _Phase.play) _autoPlay();
  }

  // ---------------- board state ----------------

  Side get _userSide => _item!.white ? Side.white : Side.black;

  bool get _userTurn =>
      _phase == _Phase.play && _idx < _item!.moves.length && _item!.moves[_idx].user;

  GameData _gameData() {
    final pos = _positions[_idx];
    final last = _idx > 0 ? _moveAt(_idx - 1) : null;
    return GameData(
      fen: pos.fen,
      playerSide: _userTurn ? (_userSide == Side.white ? PlayerSide.white : PlayerSide.black) : PlayerSide.none,
      sideToMove: pos.turn,
      validMoves: _userTurn ? makeLegalMoves(pos) : const {},
      lastMove: last,
      kingSquareInCheck: pos.isCheck ? pos.board.kingOf(pos.turn) : null,
    );
  }

  Move? _moveAt(int i) => _positions[i].parseSan(_item!.moves[i].san);

  void _refresh({bool animate = true}) => _board?.updatePosition(_gameData(), animate: animate);

  /// Play the opponent's moves until it is the user's turn or the line ends.
  void _autoPlay() {
    _timer?.cancel();
    final item = _item!;
    if (_idx >= item.moves.length) {
      _finish();
      return;
    }
    if (!item.moves[_idx].user) {
      _timer = Timer(const Duration(milliseconds: 450), () {
        if (!mounted) return;
        setState(() => _idx++);
        _refresh();
        _autoPlay();
      });
    } else {
      _refresh();
    }
  }

  void _onMove(Move move, {bool? viaDragAndDrop}) {
    if (!_userTurn) return;
    final pos = _positions[_idx];
    final expected = _item!.moves[_idx];
    String played;
    try {
      played = pos.makeSan(move).$2;
    } catch (_) {
      return;
    }
    String strip(String s) => s.replaceAll(RegExp(r'[+#!?]'), '');
    if (strip(played) == strip(expected.san)) {
      _ratings.putIfAbsent(expected.nodeId, () => _hint ? 2 : 3);
      Haptics.right();
      setState(() {
        _idx++;
        _wrong = 0;
        _hint = false;
      });
      _refresh(animate: viaDragAndDrop != true);
      _autoPlay();
    } else {
      Haptics.wrong();
      setState(() {
        _wrong++;
        _ratings[expected.nodeId] = 1;
        if (_wrong >= 2) _hint = true;
        _flashWrong = true;
      });
      _refresh(animate: false); // snap the piece back
      Timer(const Duration(milliseconds: 700), () {
        if (mounted) setState(() => _flashWrong = false);
      });
    }
  }

  void _showHint() {
    if (!_userTurn) return;
    setState(() {
      _hint = true;
      final id = _item!.moves[_idx].nodeId;
      _ratings[id] = math.min(_ratings[id] ?? 3, 2);
    });
  }

  Future<void> _finish() async {
    final item = _item!;
    setState(() => _phase = _Phase.done);
    _refresh();
    final results = <({int nodeId, int rating})>[];
    for (final m in item.moves.where((m) => m.user)) {
      final r = _ratings[m.nodeId] ?? 3;
      if (item.learning || m.due || r < 3) results.add((nodeId: m.nodeId, rating: r));
    }
    _linesDone++;
    if (widget.initial != null) return;
    try {
      await _hub.submitTrain(item.repId, item.mode, results);
    } catch (e) {
      if (mounted) showError(context, e, doing: 'save your answers');
    }
  }

  // ---------------- watch phase (learning) ----------------

  void _watchStep(int dir) {
    if (_phase != _Phase.watch) return;
    final n = (_idx + dir).clamp(0, _item!.moves.length);
    if (n == _idx) return;
    setState(() => _idx = n);
    _refresh(animate: dir.abs() == 1);
  }

  void _startPlaying() {
    setState(() {
      _phase = _Phase.play;
      _idx = 0;
      _wrong = 0;
      _hint = false;
      _ratings.clear();
    });
    _refresh(animate: false);
    _autoPlay();
  }

  void _again() {
    final item = _item!;
    _start(TrainItem(
      mode: item.mode == 'learn' ? 'review' : item.mode,
      repId: item.repId,
      repName: item.repName,
      color: item.color,
      chapter: item.chapter,
      chapterIntro: item.chapterIntro,
      leafId: item.leafId,
      name: item.name,
      moves: item.moves,
    ));
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    if (e is! KeyDownEvent) return KeyEventResult.ignored;
    final k = e.logicalKey;
    if (_phase == _Phase.watch && k == LogicalKeyboardKey.arrowRight) {
      _idx >= _item!.moves.length ? _startPlaying() : _watchStep(1);
    } else if (_phase == _Phase.watch && k == LogicalKeyboardKey.arrowLeft) {
      _watchStep(-1);
    } else if (k == LogicalKeyboardKey.keyH) {
      _showHint();
    } else if (_phase == _Phase.done && (k == LogicalKeyboardKey.enter || k == LogicalKeyboardKey.space)) {
      _fetch();
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  // ---------------- UI ----------------

  @override
  Widget build(BuildContext context) {
    final item = _item;
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: Text(
          item == null ? 'Opening trainer' : (item.learning ? 'Learn · ${item.repName}' : 'Review · ${item.repName}'),
          style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 17),
        ),
        actions: [
          if (_linesDone > 0)
            Padding(
              padding: const EdgeInsets.only(right: 16),
              child: Center(
                child: Text('$_linesDone line${_linesDone == 1 ? '' : 's'} done',
                    style: const TextStyle(color: Palette.muted)),
              ),
            ),
        ],
      ),
      body: _body(),
    );
  }

  Widget _body() {
    if (_error != null) return ErrorCard(error: _error!, onRetry: _fetch);
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_finished || _item == null) return _allDone();
    return Focus(
      focusNode: _focus,
      autofocus: true,
      onKeyEvent: _onKey,
      child: LayoutBuilder(builder: (context, c) {
        final wide = c.maxWidth >= 900;
        if (wide) {
          const panelW = 380.0;
          final size = math.min(c.maxHeight - 40, c.maxWidth - panelW - 72);
          return Padding(
            padding: const EdgeInsets.fromLTRB(24, 8, 24, 16),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              _boardWidget(size),
              const SizedBox(width: 24),
              SizedBox(width: panelW, height: c.maxHeight - 24, child: _panel()),
            ]),
          );
        }
        // Phone: board pinned on top, lesson text scrolls, actions pinned at the bottom.
        final item = _item!;
        final size = math.max(180.0, math.min(c.maxWidth - 24, c.maxHeight * 0.46));
        return Column(children: [
          Padding(padding: const EdgeInsets.fromLTRB(12, 4, 12, 0), child: Center(child: _boardWidget(size))),
          Expanded(
            child: ListView(padding: const EdgeInsets.fromLTRB(12, 12, 12, 12), children: [
              Panel(
                padding: const EdgeInsets.all(16),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  _header(item),
                  const SizedBox(height: 10),
                  _progressDots(item),
                  const SizedBox(height: 12),
                  _coachBox(item),
                  const SizedBox(height: 12),
                  _moveStrip(item),
                ]),
              ),
            ]),
          ),
          DecoratedBox(
            decoration: const BoxDecoration(
              color: Palette.panel,
              border: Border(top: BorderSide(color: Palette.line, width: 0.5)),
            ),
            child: SafeArea(top: false, child: Padding(padding: const EdgeInsets.fromLTRB(12, 10, 12, 10), child: _actions(item))),
          ),
        ]);
      }),
    );
  }

  Widget _boardWidget(double size) {
    final shapes = <Shape>{};
    final annotations = <Square, Annotation>{};
    final item = _item!;
    if (_userTurn && _hint) {
      final mv = _moveAt(_idx);
      if (mv is NormalMove) shapes.add(Arrow(color: const Color(0xCC81B64C), orig: mv.from, dest: mv.to));
    }
    if (_phase == _Phase.watch && _idx < item.moves.length && item.moves[_idx].user) {
      // While watching, show the move you will have to remember next.
      final mv = _moveAt(_idx);
      if (mv is NormalMove) shapes.add(Arrow(color: const Color(0x9981B64C), orig: mv.from, dest: mv.to));
    }
    if (_idx > 0 && _phase != _Phase.watch) {
      final prev = item.moves[_idx - 1];
      final mv = _moveAt(_idx - 1);
      if (prev.user && mv is NormalMove) {
        final r = _ratings[prev.nodeId] ?? 3;
        annotations[mv.to] = Annotation(
          symbol: r >= 3 ? '✓' : (r == 2 ? '?' : '✗'),
          color: r >= 3 ? Palette.accent : (r == 2 ? Palette.gold : Palette.loss),
        );
      }
    }
    return AnimatedContainer(
      duration: const Duration(milliseconds: 150),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(6),
        boxShadow: _flashWrong ? [BoxShadow(color: Palette.loss.withValues(alpha: 0.7), blurRadius: 18)] : const [],
      ),
      child: BoardLabel(controller: _board!, child: Chessboard(
        size: size,
        controller: _board!,
        orientation: _userSide,
        onMove: _onMove,
        shapes: shapes,
        annotations: annotations,
        settings: boardSettings,
      )),
    );
  }

  Widget _panel({bool compact = false}) {
    final item = _item!;
    final content = Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: compact ? MainAxisSize.min : MainAxisSize.max, children: [
      _header(item),
      const SizedBox(height: 12),
      _progressDots(item),
      const SizedBox(height: 14),
      if (compact) _coachBox(item) else Expanded(child: SingleChildScrollView(child: _coachBox(item))),
      const SizedBox(height: 12),
      _moveStrip(item),
      const SizedBox(height: 12),
      _actions(item),
    ]);
    return Panel(padding: const EdgeInsets.all(18), child: content);
  }

  Widget _header(TrainItem item) {
    final badge = item.learning ? ('NEW LINE', Palette.gold) : ('REVIEW', Palette.accent);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          decoration: BoxDecoration(color: badge.$2.withValues(alpha: 0.18), borderRadius: BorderRadius.circular(4)),
          child: Text(badge.$1, style: TextStyle(color: badge.$2, fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: 0.6)),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(item.chapter, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Palette.muted, fontSize: 13)),
        ),
      ]),
      const SizedBox(height: 8),
      Text(item.name, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800, height: 1.2)),
    ]);
  }

  Widget _progressDots(TrainItem item) {
    final users = [for (var i = 0; i < item.moves.length; i++) if (item.moves[i].user) i];
    return Wrap(spacing: 5, runSpacing: 5, children: [
      for (final i in users)
        Container(
          width: 14,
          height: 14,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: i >= _idx || _phase == _Phase.watch
                ? (i == _idx && _phase == _Phase.play ? Palette.text : Palette.panelHi)
                : switch (_ratings[item.moves[i].nodeId] ?? 3) {
                    >= 3 => Palette.accent,
                    2 => Palette.gold,
                    _ => Palette.loss,
                  },
            border: Border.all(color: Palette.line),
          ),
        ),
    ]);
  }

  Widget _coachBox(TrainItem item) {
    final children = <Widget>[];
    if (_phase == _Phase.watch) {
      if (_idx == 0) {
        children.add(_note(Icons.school_rounded, item.chapterIntro ?? 'Watch the line move by move, then play it yourself.'));
        children.add(const SizedBox(height: 8));
        children.add(Text(
            touchDevice
                ? 'Tap Next to step through. Green arrows show the moves you will play.'
                : 'Press → or Next to step through. Green arrows show the moves you will play.',
            style: TextStyle(color: Palette.muted, fontSize: 13, height: 1.4)));
      } else {
        final m = item.moves[_idx - 1];
        children.add(_moveHeadline(m));
        if (m.comment != null) children.add(_comment(m.comment!));
        if (_idx >= item.moves.length) {
          children.add(const SizedBox(height: 10));
          children.add(_note(Icons.sports_esports_rounded, 'End of the line. Now play it from memory.'));
        }
      }
    } else if (_phase == _Phase.play) {
      if (_idx > 0) {
        final m = item.moves[_idx - 1];
        children.add(_moveHeadline(m));
        if (m.comment != null) children.add(_comment(m.comment!));
        children.add(const SizedBox(height: 12));
      }
      if (_userTurn) {
        final txt = _wrong == 0
            ? 'Your move. What does the repertoire play here?'
            : (_hint ? 'Play the move shown by the arrow.' : 'Not that one. Try again.');
        children.add(_note(_wrong == 0 ? Icons.help_outline_rounded : Icons.close_rounded, txt,
            color: _wrong == 0 ? Palette.text : Palette.loss));
      }
    } else {
      final users = item.moves.where((m) => m.user).toList();
      final right = users.where((m) => (_ratings[m.nodeId] ?? 3) >= 3).length;
      final missed = users.where((m) => (_ratings[m.nodeId] ?? 3) < 3).toList();
      children.add(Row(children: [
        Icon(missed.isEmpty ? Icons.emoji_events_rounded : Icons.replay_rounded,
            color: missed.isEmpty ? Palette.gold : Palette.muted, size: 32),
        const SizedBox(width: 12),
        Expanded(
          child: Text(missed.isEmpty ? 'Perfect line!' : 'Line complete',
              style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
        ),
      ]));
      children.add(const SizedBox(height: 8));
      children.add(Text('$right of ${users.length} moves right first time.',
          style: const TextStyle(color: Palette.muted, fontSize: 15)));
      if (missed.isNotEmpty) {
        children.add(const SizedBox(height: 12));
        children.add(const Text('Coming back soon:', style: TextStyle(fontWeight: FontWeight.w700)));
        for (final m in missed) {
          children.add(Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text('${m.number} ${m.san}${m.comment != null ? ' — ${m.comment}' : ''}',
                style: const TextStyle(fontSize: 14, height: 1.35)),
          ));
        }
      } else if (item.learning) {
        children.add(const SizedBox(height: 8));
        children.add(const Text('Learned. It will come back for review in a few days.',
            style: TextStyle(fontSize: 14, height: 1.35)));
      }
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: children);
  }

  Widget _moveHeadline(TrainMove m) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Row(children: [
          Text('${m.number} ${m.san}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
          const SizedBox(width: 8),
          Text(m.user ? 'your move' : 'opponent', style: const TextStyle(color: Palette.muted, fontSize: 13)),
        ]),
      );

  Widget _comment(String text) => Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: Palette.panelHi, borderRadius: BorderRadius.circular(8)),
        child: Text(text, style: const TextStyle(fontSize: 15, height: 1.45)),
      );

  Widget _note(IconData icon, String text, {Color color = Palette.text}) => Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 20, color: color == Palette.text ? Palette.accent : color),
          const SizedBox(width: 10),
          Expanded(child: Text(text, style: TextStyle(fontSize: 15, height: 1.4, color: color))),
        ],
      );

  Widget _moveStrip(TrainItem item) {
    final shown = _phase == _Phase.done || _phase == _Phase.watch ? item.moves.length : _idx;
    final spans = <InlineSpan>[];
    for (var i = 0; i < item.moves.length; i++) {
      final m = item.moves[i];
      final visible = i < shown;
      final current = _phase == _Phase.watch && i == _idx - 1;
      if (m.ply.isOdd) spans.add(TextSpan(text: '${(m.ply + 1) ~/ 2}. ', style: const TextStyle(color: Palette.muted)));
      spans.add(TextSpan(
        text: visible ? m.san : '…',
        style: TextStyle(
          fontWeight: m.user ? FontWeight.w700 : FontWeight.w400,
          color: current ? Palette.accent : (visible ? Palette.text : Palette.muted),
          backgroundColor: current ? Palette.accentDim.withValues(alpha: 0.4) : null,
        ),
      ));
      spans.add(const TextSpan(text: ' '));
    }
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(color: Palette.bg, borderRadius: BorderRadius.circular(8)),
      child: Text.rich(TextSpan(children: spans), style: const TextStyle(fontSize: 14, height: 1.6)),
    );
  }

  Widget _actions(TrainItem item) {
    switch (_phase) {
      case _Phase.watch:
        final atEnd = _idx >= item.moves.length;
        return Row(children: [
          IconButton.filledTonal(
                tooltip: 'Previous move',
            onPressed: _idx > 0 ? () => _watchStep(-1) : null,
            icon: const Icon(Icons.chevron_left_rounded),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: FilledButton.icon(
              onPressed: atEnd ? _startPlaying : () => _watchStep(1),
              icon: Icon(atEnd ? Icons.play_arrow_rounded : Icons.chevron_right_rounded),
              label: Text(atEnd ? 'Play it from memory' : 'Next'),
            ),
          ),
          const SizedBox(width: 8),
          TextButton(onPressed: _startPlaying, child: const Text('Skip')),
        ]);
      case _Phase.play:
        return Row(children: [
          Expanded(
            child: OutlinedButton.icon(
              onPressed: _userTurn && !_hint ? _showHint : null,
              icon: const Icon(Icons.lightbulb_outline_rounded),
              label: const Text('Hint'),
            ),
          ),
          if (item.learning) ...[
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () {
                  setState(() {
                    _phase = _Phase.watch;
                    _idx = 0;
                  });
                  _refresh(animate: false);
                },
                icon: const Icon(Icons.visibility_outlined),
                label: const Text('Watch again'),
              ),
            ),
          ],
        ]);
      case _Phase.done:
        return Row(children: [
          Expanded(
            child: OutlinedButton.icon(onPressed: _again, icon: const Icon(Icons.replay_rounded), label: const Text('Again')),
          ),
          const SizedBox(width: 8),
          Expanded(
            flex: 2,
            child: FilledButton.icon(
              onPressed: _fetch,
              icon: const Icon(Icons.arrow_forward_rounded),
              label: const Text('Next line'),
            ),
          ),
        ]);
    }
  }

  Widget _allDone() => Center(
        child: Panel(
          padding: const EdgeInsets.all(32),
          child: SizedBox(
            width: 340,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              const Icon(Icons.check_circle_rounded, size: 56, color: Palette.accent),
              const SizedBox(height: 16),
              Text(_linesDone > 0 ? 'Session complete' : 'Nothing to train',
                  style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
              const SizedBox(height: 8),
              Text(
                widget.mode == 'review'
                    ? 'No more lines due. Learn a new line or come back later.'
                    : 'You have learned every line here. Reviews will show up when they are due.',
                textAlign: TextAlign.center,
                style: const TextStyle(color: Palette.muted, height: 1.4),
              ),
              const SizedBox(height: 20),
              FilledButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Back to openings')),
            ]),
          ),
        ),
      );
}
