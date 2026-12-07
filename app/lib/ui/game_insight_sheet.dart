import 'package:chess_core/chess_core.dart';
import 'package:chessground/chessground.dart';
import 'package:dartchess/dartchess.dart';
import 'package:flutter/material.dart';

import '../app_state.dart';
import 'review_page.dart';
import 'board_label.dart';
import 'theme.dart';

/// AI insight on one game. The hub runs the Stockfish review first only if the game has none,
/// and returns a cached insight at once if one was already made.
Future<void> showGameInsight(BuildContext context, GameSummary game) => showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Palette.bg,
      showDragHandle: true,
      builder: (_) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.85,
        maxChildSize: 0.95,
        builder: (ctx, scroll) => _InsightBody(game: game, scroll: scroll),
      ),
    );

class _InsightBody extends StatefulWidget {
  const _InsightBody({required this.game, required this.scroll});
  final GameSummary game;
  final ScrollController scroll;

  @override
  State<_InsightBody> createState() => _InsightBodyState();
}

class _InsightBodyState extends State<_InsightBody> {
  Map<String, dynamic>? _data;
  String? _error;
  String _status = 'Starting…';
  double? _progress;
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) {
      _started = true;
      _load();
    }
  }

  Future<void> _load({bool refresh = false}) async {
    final hub = AppScope.of(context).hub;
    setState(() {
      _data = null;
      _error = null;
      _progress = null;
      _status = widget.game.analyzed ? 'Coach is reading the review…' : 'Stockfish is reviewing the game first…';
    });
    try {
      final res = await hub.makeGameInsight(widget.game.id, refresh: refresh);
      var data = res.insight;
      if (data == null && res.jobId != null) {
        final job = await hub.waitJob(res.jobId!, onUpdate: (j) {
          if (!mounted) return;
          setState(() {
            _status = j.message ?? _status;
            _progress = j.progress > 0 ? j.progress : null;
          });
        });
        if (job.status != 'done') throw job.message ?? 'Insight failed';
        data = await hub.gameInsight(widget.game.id);
      }
      if (mounted) setState(() => _data = data);
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final g = widget.game;
    final d = _data;
    return ListView(controller: widget.scroll, padding: const EdgeInsets.fromLTRB(18, 0, 18, 24), children: [
      Row(children: [
        const Icon(Icons.auto_awesome_rounded, color: Palette.accent),
        const SizedBox(width: 10),
        Expanded(
          child: Text('AI insight vs ${g.opponent}',
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800), overflow: TextOverflow.ellipsis),
        ),
        if (d != null)
          IconButton(tooltip: 'Ask again', icon: const Icon(Icons.refresh_rounded), onPressed: () => _load(refresh: true)),
      ]),
      const SizedBox(height: 16),
      if (_error != null)
        ErrorCard(error: _error!, compact: true, onRetry: _load)
      else if (d == null)
        Panel(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(_status, style: const TextStyle(color: Palette.muted)),
            const SizedBox(height: 12),
            LinearProgressIndicator(value: _progress, color: Palette.accent, backgroundColor: Palette.panelHi),
          ]),
        )
      else ..._result(d),
    ]);
  }

  List<Widget> _result(Map<String, dynamic> d) {
    List<String> strs(String k) => [for (final x in (d[k] as List? ?? const [])) '$x'];
    final turns = (d['turning_points'] as List? ?? const []).cast<Map<String, dynamic>>();
    Widget section(String title, List<Widget> kids) => Padding(
          padding: const EdgeInsets.only(top: 14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: const TextStyle(fontWeight: FontWeight.w700, color: Palette.muted, fontSize: 13)),
            const SizedBox(height: 6),
            ...kids,
          ]),
        );
    Widget bullet(String t) => Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('•  ', style: TextStyle(color: Palette.accent)),
            Expanded(child: Text(t, style: const TextStyle(height: 1.35))),
          ]),
        );
    return [
      if (d['summary'] != null) Panel(child: Text('${d['summary']}', style: const TextStyle(height: 1.4))),
      if (turns.isNotEmpty)
        section('Turning points', [
          for (final t in turns)
            Padding(padding: const EdgeInsets.only(bottom: 10), child: _turningPoint(t)),
        ]),
      if (strs('strengths').isNotEmpty) section('What went well', [for (final s in strs('strengths')) bullet(s)]),
      if (strs('improve').isNotEmpty) section('To improve', [for (final s in strs('improve')) bullet(s)]),
      if (d['takeaway'] != null)
        section('Takeaway', [Panel(color: Palette.panelHi, child: Text('${d['takeaway']}'))]),
    ];
  }

  /// Board at the moment, your move as a red arrow and the best move as a green one.
  /// Tap opens the full review on that move.
  Widget _turningPoint(Map<String, dynamic> t) {
    final fen = t['fen'] as String?;
    final shapes = <Shape>{};
    NormalMove? mv(Object? uci) => uci is String && uci.length >= 4 ? NormalMove.fromUci(uci) : null;
    final played = mv(t['uci']), best = mv(t['best_uci']);
    if (played != null) shapes.add(Arrow(color: const Color(0xCCE0533F), orig: played.from, dest: played.to));
    if (best != null && best != played) {
      shapes.add(Arrow(color: const Color(0xCC81B64C), orig: best.from, dest: best.to));
    }
    final side = t['color'] == 'black' ? Side.black : Side.white;
    final ply = t['ply'] is int ? t['ply'] as int : null;
    final text = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(_moveLabel(t), style: const TextStyle(fontWeight: FontWeight.w700, color: Palette.gold)),
      const SizedBox(height: 4),
      Wrap(spacing: 10, runSpacing: 4, children: [
        _legend(const Color(0xFFE0533F), 'You: ${t['san'] ?? '?'}${t['class'] != null ? ' (${t['class']})' : ''}'),
        if (t['best_san'] != null && t['best_san'] != t['san']) _legend(Palette.accent, 'Best: ${t['best_san']}'),
      ]),
      const SizedBox(height: 8),
      Text('${t['lesson'] ?? ''}', style: const TextStyle(height: 1.4)),
      if (ply != null) ...[
        const SizedBox(height: 6),
        const Text('Tap to open in the review', style: TextStyle(color: Palette.muted, fontSize: 11.5)),
      ],
    ]);
    return LayoutBuilder(builder: (context, c) {
      final narrow = c.maxWidth < 520;
      final boardSize = narrow ? c.maxWidth - 24 : 220.0;
      final board = fen == null
          ? const SizedBox.shrink()
          : BoardLabel(fen: fen, child: StaticChessboard(
              size: boardSize,
              orientation: side,
              fen: fen,
              shapes: shapes,
              settings: StaticChessboardSettings(
                colorScheme: boardSettings.colorScheme,
                pieceAssets: boardSettings.pieceAssets,
                borderRadius: const BorderRadius.all(Radius.circular(4)),
              ),
            ));
      return Pressable(
        scale: 0.99,
        onTap: ply == null
            ? null
            : () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => ReviewPage(gameId: widget.game.id, initialPly: ply))),
        child: Panel(
          padding: const EdgeInsets.all(12),
          child: narrow
              ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [board, const SizedBox(height: 10), text])
              : Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  board,
                  const SizedBox(width: 14),
                  Expanded(child: text),
                ]),
        ),
      );
    });
  }

  Widget _legend(Color color, String label) => Row(mainAxisSize: MainAxisSize.min, children: [
        Container(width: 10, height: 3, decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(2))),
        const SizedBox(width: 6),
        Text(label, style: const TextStyle(fontSize: 12.5, color: Palette.muted)),
      ]);

  String _moveLabel(Map<String, dynamic> t) {
    final ply = t['ply'];
    final san = t['san'] ?? '';
    if (ply is! int) return '$san';
    final n = (ply + 1) ~/ 2;
    return ply.isOdd ? '$n. $san' : '$n... $san';
  }
}
