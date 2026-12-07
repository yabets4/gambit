import 'dart:math' as math;

import 'package:chess_core/chess_core.dart';
import 'package:chessground/chessground.dart';
import 'package:dartchess/dartchess.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_state.dart';
import 'explorer_panel.dart';
import 'openings_page.dart' show JobProgressDialog, ProgressBar;
import 'board_label.dart';
import 'theme.dart';
import 'trainer_page.dart';

/// One repertoire: lesson path, move tree (browse and edit), and how it held up in your games.
class RepertoirePage extends StatefulWidget {
  const RepertoirePage({super.key, required this.repId, this.initialTab = 0});
  final int repId;
  final int initialTab;

  @override
  State<RepertoirePage> createState() => _RepertoirePageState();
}

class _RepertoirePageState extends State<RepertoirePage> with SingleTickerProviderStateMixin {
  RepertoireDetail? _detail;
  Coverage? _coverage;
  bool _coverageLoading = false;
  String? _error;
  late final TabController _tabs = TabController(length: 3, vsync: this, initialIndex: widget.initialTab);
  final _treeKey = GlobalKey<_TreeTabState>();

  HubClient get _hub => AppScope.of(context).hub;

  @override
  void initState() {
    super.initState();
    _tabs.addListener(() {
      if (_tabs.index == 2 && _coverage == null && !_coverageLoading) _loadCoverage();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_detail == null && _error == null) {
      _load();
      if (widget.initialTab == 2) _loadCoverage();
    }
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final d = await _hub.repertoire(widget.repId);
      if (mounted) setState(() => _detail = d);
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  Future<void> _loadCoverage() async {
    setState(() => _coverageLoading = true);
    try {
      final c = await _hub.coverage(widget.repId);
      if (mounted) setState(() => _coverage = c);
    } catch (e) {
      if (mounted) showError(context, e, doing: 'load coverage');
    } finally {
      if (mounted) setState(() => _coverageLoading = false);
    }
  }

  Future<void> _train(String mode, {int? leafId}) async {
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => TrainerPage(mode: mode, repId: widget.repId, leafId: leafId),
    ));
    _load();
  }

  Future<void> _askCoach(List<String> sans) async {
    final int jobId;
    try {
      jobId = await _hub.agentFill(widget.repId, sans);
    } catch (e) {
      if (mounted) showError(context, e, doing: 'ask the coach');
      return;
    }
    if (!mounted) return;
    final job = await showDialog<HubJob>(
      context: context,
      barrierDismissible: false,
      builder: (_) => JobProgressDialog(hub: _hub, jobId: jobId, title: 'Coach is answering ${sans.isEmpty ? '' : sans.last}'),
    );
    if (!mounted || job == null) return;
    final ok = (job.message ?? '').startsWith('rep:');
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(ok ? 'Coach ${job.message!.split('— ').last}' : 'Coach could not answer: ${job.message ?? job.status}'),
    ));
    if (ok) {
      await _load();
      await _loadCoverage();
    }
  }

  void _showInTree(List<String> sans) {
    _tabs.animateTo(1);
    WidgetsBinding.instance.addPostFrameCallback((_) => _treeKey.currentState?.goTo(sans));
  }

  Future<void> _menu(String action) async {
    final rep = _detail!.repertoire;
    switch (action) {
      case 'toggle':
        await _hub.updateRepertoire(rep.id, enabled: !rep.enabled);
      case 'import':
        final pgn = await _askText(context, 'Import PGN', 'Paste PGN. Every game and variation is merged as lines.');
        if (pgn == null || pgn.trim().isEmpty) return;
        try {
          final n = await _hub.importPgn(rep.id, pgn);
          _snack('Imported $n game${n == 1 ? '' : 's'}');
        } catch (e) {
          if (mounted) showError(context, e, doing: 'import the PGN');
        }
      case 'rename':
        final name = await _askText(context, 'Rename', 'New name', initial: rep.name, lines: 1);
        if (name == null || name.trim().isEmpty) return;
        await _hub.updateRepertoire(rep.id, name: name.trim());
      case 'reset':
        if (!await _confirm('Reset progress?', 'All learned lines in "${rep.name}" go back to new. The moves stay.')) return;
        await _hub.resetRepertoire(rep.id);
      case 'delete':
        if (!await _confirm('Delete repertoire?', '"${rep.name}" and its progress will be removed for good.')) return;
        await _hub.deleteRepertoire(rep.id);
        if (mounted) Navigator.of(context).pop();
        return;
    }
    _load();
  }

  void _snack(String s) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s)));

  Future<bool> _confirm(String title, String text) async =>
      await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          backgroundColor: Palette.panel,
          title: Text(title),
          content: Text(text),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Yes')),
          ],
        ),
      ) ??
      false;

  @override
  Widget build(BuildContext context) {
    final d = _detail;
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: Text(d?.repertoire.name ?? 'Repertoire', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 17)),
        actions: [
          if (d != null)
            PopupMenuButton<String>(
              color: Palette.panelHi,
              onSelected: _menu,
              itemBuilder: (_) => [
                PopupMenuItem(value: 'toggle', child: Text(d.repertoire.enabled ? 'Pause (skip in reviews)' : 'Resume')),
                const PopupMenuItem(value: 'import', child: Text('Import PGN…')),
                const PopupMenuItem(value: 'rename', child: Text('Rename…')),
                const PopupMenuItem(value: 'reset', child: Text('Reset progress')),
                if (!d.repertoire.builtin) const PopupMenuItem(value: 'delete', child: Text('Delete')),
              ],
            ),
        ],
        bottom: TabBar(
          controller: _tabs,
          isScrollable: true,
          tabAlignment: TabAlignment.start,
          indicatorColor: Palette.accent,
          labelColor: Palette.text,
          unselectedLabelColor: Palette.muted,
          labelStyle: const TextStyle(fontWeight: FontWeight.w700, fontFamily: 'Segoe UI'),
          tabs: const [Tab(text: 'Lessons'), Tab(text: 'Move tree'), Tab(text: 'Your games')],
        ),
      ),
      body: _error != null
          ? ErrorCard(error: _error!, onRetry: _load)
          : d == null
              ? const Center(child: CircularProgressIndicator())
              : TabBarView(controller: _tabs, physics: const NeverScrollableScrollPhysics(), children: [
                  _LessonsTab(detail: d, onTrain: _train),
                  _TreeTab(key: _treeKey, detail: d, onChanged: _load),
                  _CoverageTab(
                    coverage: _coverage,
                    loading: _coverageLoading,
                    color: d.repertoire.color,
                    onShow: _showInTree,
                    onAskCoach: _askCoach,
                    onRefresh: _loadCoverage,
                  ),
                ]),
    );
  }
}

Future<String?> _askText(BuildContext context, String title, String hint, {String? initial, int lines = 8}) {
  final ctl = TextEditingController(text: initial);
  return showDialog<String>(
    context: context,
    builder: (c) => AlertDialog(
      backgroundColor: Palette.panel,
      title: Text(title),
      content: SizedBox(
        width: 480,
        child: TextField(
          controller: ctl,
          autofocus: true,
          minLines: lines,
          maxLines: lines == 1 ? 1 : lines + 4,
          decoration: InputDecoration(hintText: hint),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(c, ctl.text), child: const Text('OK')),
      ],
    ),
  );
}

// ---------------- Lessons ----------------

class _LessonsTab extends StatelessWidget {
  const _LessonsTab({required this.detail, required this.onTrain});
  final RepertoireDetail detail;
  final Future<void> Function(String mode, {int? leafId}) onTrain;

  @override
  Widget build(BuildContext context) {
    final r = detail.repertoire;
    return ListView(padding: const EdgeInsets.all(16), children: [
      Panel(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(r.description, style: const TextStyle(color: Palette.muted, height: 1.4)),
          const SizedBox(height: 14),
          ProgressBar(learned: r.learnedFraction, mature: r.matureFraction, height: 10),
          const SizedBox(height: 8),
          Text('${r.learnedLines} of ${r.lines} lines learned · ${r.matureLines} mastered (3+ weeks memory) · '
              '${r.moves} of your moves',
              style: const TextStyle(fontSize: 12, color: Palette.muted)),
          const SizedBox(height: 14),
          Wrap(spacing: 10, runSpacing: 10, children: [
            FilledButton.icon(
              onPressed: r.due > 0 ? () => onTrain('review') : null,
              icon: const Icon(Icons.replay_rounded),
              label: Text(r.due > 0 ? 'Review ${r.due} due' : 'Nothing due'),
            ),
            OutlinedButton.icon(
              onPressed: r.learnedLines < r.lines ? () => onTrain('learn') : null,
              icon: const Icon(Icons.school_rounded),
              label: const Text('Learn next line'),
            ),
          ]),
        ]),
      ),
      const SizedBox(height: 16),
      for (var i = 0; i < detail.chapters.length; i++) ...[
        _ChapterCard(index: i + 1, chapter: detail.chapters[i], onTrain: onTrain),
        const SizedBox(height: 12),
      ],
    ]);
  }
}

class _ChapterCard extends StatelessWidget {
  const _ChapterCard({required this.index, required this.chapter, required this.onTrain});
  final int index;
  final RepChapter chapter;
  final Future<void> Function(String mode, {int? leafId}) onTrain;

  @override
  Widget build(BuildContext context) {
    final done = chapter.learned == chapter.lines.length;
    return Panel(
      padding: EdgeInsets.zero,
      child: Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        // Own Material so the tile's ink is not hidden by the Panel's coloured box.
        child: Material(
          type: MaterialType.transparency,
          child: ExpansionTile(
          initiallyExpanded: !done && chapter.learned > 0,
          tilePadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          leading: Container(
            width: 32,
            height: 32,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: done ? Palette.accent : Palette.panelHi,
              borderRadius: BorderRadius.circular(16),
            ),
            child: done
                ? const Icon(Icons.check_rounded, size: 18, color: Colors.white)
                : Text('$index', style: const TextStyle(fontWeight: FontWeight.w800)),
          ),
          title: Text(chapter.title, style: const TextStyle(fontWeight: FontWeight.w800)),
          subtitle: Text('${chapter.learned}/${chapter.lines.length} lines',
              style: const TextStyle(color: Palette.muted, fontSize: 12)),
          childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          children: [
            if (chapter.intro != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
                child: Text(chapter.intro!, style: const TextStyle(color: Palette.muted, height: 1.4, fontSize: 13)),
              ),
            for (final l in chapter.lines) _LineRow(line: l, onTap: () => onTrain(l.learned ? 'review' : 'learn', leafId: l.leafId)),
          ],
          ),
        ),
      ),
    );
  }
}

class _LineRow extends StatelessWidget {
  const _LineRow({required this.line, required this.onTap});
  final RepLine line;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final (icon, color) = line.mature
        ? (Icons.workspace_premium_rounded, Palette.gold)
        : line.learned
            ? (Icons.check_circle_rounded, Palette.accent)
            : (Icons.radio_button_unchecked_rounded, Palette.muted);
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
        child: Row(children: [
          Icon(icon, color: color, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(line.name, style: const TextStyle(fontWeight: FontWeight.w600)),
              const SizedBox(height: 2),
              Text(line.moves,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Palette.muted, fontSize: 12)),
            ]),
          ),
          if (line.due > 0)
            Container(
              margin: const EdgeInsets.only(left: 8),
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
              decoration: BoxDecoration(color: Palette.accentDim, borderRadius: BorderRadius.circular(10)),
              child: Text('${line.due} due', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700)),
            ),
          const SizedBox(width: 6),
          Icon(line.learned ? Icons.replay_rounded : Icons.play_arrow_rounded, color: Palette.muted, size: 20),
        ]),
      ),
    );
  }
}

// ---------------- Move tree (browse + edit) ----------------

class _TreeTab extends StatefulWidget {
  const _TreeTab({super.key, required this.detail, required this.onChanged});
  final RepertoireDetail detail;
  final Future<void> Function() onChanged;

  @override
  State<_TreeTab> createState() => _TreeTabState();
}

class _TreeTabState extends State<_TreeTab> {
  final List<String> _sans = []; // current path from the start
  ChessboardController? _board;

  HubClient get _hub => AppScope.of(context).hub;
  RepertoireDetail get _d => widget.detail;
  Side get _side => _d.repertoire.white ? Side.white : Side.black;

  @override
  void dispose() {
    _board?.dispose();
    super.dispose();
  }

  /// Positions along the path and the tree node for each move (null once off the repertoire).
  ({List<Position> positions, List<RepNode?> nodes}) _walk() {
    final kids = _d.children;
    Position pos = Chess.initial;
    final positions = <Position>[pos];
    final nodes = <RepNode?>[];
    int? parent = 0;
    for (final san in _sans) {
      final mv = pos.parseSan(san);
      if (mv == null) break;
      RepNode? node;
      if (parent != null) {
        for (final n in kids[parent] ?? const <RepNode>[]) {
          if (n.san == san) node = n;
        }
      }
      nodes.add(node);
      parent = node?.id;
      pos = pos.play(mv);
      positions.add(pos);
    }
    return (positions: positions, nodes: nodes);
  }

  void goTo(List<String> sans) {
    setState(() {
      _sans
        ..clear()
        ..addAll(sans);
    });
    _sync();
  }

  void _sync({bool animate = false}) {
    final w = _walk();
    _board?.updatePosition(_data(w.positions.last), animate: animate);
  }

  GameData _data(Position pos) {
    Move? last;
    if (_sans.isNotEmpty) {
      final w = _walk();
      last = w.positions[w.positions.length - 2].parseSan(_sans.last);
    }
    return GameData(
      fen: pos.fen,
      playerSide: PlayerSide.both,
      sideToMove: pos.turn,
      validMoves: makeLegalMoves(pos),
      lastMove: last,
      kingSquareInCheck: pos.isCheck ? pos.board.kingOf(pos.turn) : null,
    );
  }

  void _onMove(Move move, {bool? viaDragAndDrop}) {
    final pos = _walk().positions.last;
    final san = pos.makeSan(move).$2;
    setState(() => _sans.add(san));
    _sync(animate: viaDragAndDrop != true);
  }

  void _play(String san) {
    setState(() => _sans.add(san));
    _sync(animate: true);
  }

  void _back([int n = 1]) {
    if (_sans.isEmpty) return;
    setState(() => _sans.removeRange(math.max(0, _sans.length - n), _sans.length));
    _sync();
  }

  Future<void> _saveLine() async {
    try {
      await _hub.addLine(_d.repertoire.id, List.of(_sans));
      await widget.onChanged();
      if (mounted) setState(() {});
    } catch (e) {
      if (mounted) showError(context, e, doing: 'save the line');
    }
  }

  Future<void> _delete(RepNode node) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        backgroundColor: Palette.panel,
        title: Text('Delete ${node.number} ${node.san}?'),
        content: const Text('This move and every line after it will be removed.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Delete')),
        ],
      ),
    );
    if (ok != true) return;
    await _hub.deleteNode(_d.repertoire.id, node.id);
    _back();
    await widget.onChanged();
  }

  Future<void> _editComment(RepNode node) async {
    final t = await _askText(context, 'Note for ${node.number} ${node.san}', 'Why this move? What is the idea?',
        initial: node.comment, lines: 4);
    if (t == null) return;
    await _hub.setComment(_d.repertoire.id, node.id, t);
    await widget.onChanged();
  }

  @override
  Widget build(BuildContext context) {
    final w = _walk();
    final pos = w.positions.last;
    _board ??= ChessboardController(game: _data(pos));
    final current = w.nodes.isEmpty ? null : w.nodes.last;
    final offBook = w.nodes.any((n) => n == null);
    final parentId = w.nodes.isEmpty ? 0 : current?.id;
    final children = parentId == null ? const <RepNode>[] : (_d.children[parentId] ?? const <RepNode>[]);
    final userToMove = (pos.turn == Side.white) == _d.repertoire.white;

    final info = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _pathStrip(w.nodes),
      const SizedBox(height: 12),
      if (current != null) ...[
        Row(children: [
          Expanded(
            child: Text('${current.number} ${current.san}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
          ),
          IconButton(tooltip: 'Edit note', onPressed: () => _editComment(current), icon: const Icon(Icons.edit_note_rounded)),
          IconButton(tooltip: 'Delete from here', onPressed: () => _delete(current), icon: const Icon(Icons.delete_outline_rounded)),
        ]),
        if (current.comment != null)
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: Palette.panelHi, borderRadius: BorderRadius.circular(8)),
            child: Text(current.comment!, style: const TextStyle(height: 1.45)),
          ),
        if (current.card != null) ...[
          const SizedBox(height: 8),
          Text(_cardText(current.card!), style: const TextStyle(color: Palette.muted, fontSize: 12)),
        ],
        const SizedBox(height: 14),
      ],
      if (offBook)
        Panel(
          color: Palette.panelHi,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Not in your repertoire yet', style: TextStyle(fontWeight: FontWeight.w800)),
            const SizedBox(height: 6),
            Text(
              userToMove
                  ? 'Play your answer on the board too, then save the line.'
                  : 'Save it now, or keep playing to add more moves first.',
              style: const TextStyle(color: Palette.muted, fontSize: 13, height: 1.4),
            ),
            const SizedBox(height: 10),
            FilledButton.icon(onPressed: _saveLine, icon: const Icon(Icons.add_rounded), label: const Text('Save this line')),
          ]),
        )
      else ...[
        Text(
          children.isEmpty
              ? 'End of the line. Play a move on the board to extend it.'
              : (userToMove ? 'Your move here' : 'Opponent replies you have prepared'),
          style: const TextStyle(color: Palette.muted, fontSize: 13, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 8),
        for (final c in children) _childTile(c),
        if (children.isNotEmpty && !userToMove) ...[
          const SizedBox(height: 6),
          const Text('Play another reply on the board to prepare for it.',
              style: TextStyle(color: Palette.muted, fontSize: 12)),
        ],
      ],
      const SizedBox(height: 18),
      ExplorerPanel(
        hub: _hub,
        fen: pos.fen,
        onPlay: _play,
        prepared: {for (final c in children) c.san},
      ),
    ]);

    final controls = Row(mainAxisAlignment: MainAxisAlignment.center, children: [
      IconButton(tooltip: 'Start', onPressed: _sans.isEmpty ? null : () => goTo(const []), icon: const Icon(Icons.first_page_rounded)),
      IconButton(tooltip: 'Back', onPressed: _sans.isEmpty ? null : _back, icon: const Icon(Icons.chevron_left_rounded)),
      IconButton(
        tooltip: 'Forward',
        onPressed: children.length == 1 ? () => _play(children.first.san) : null,
        icon: const Icon(Icons.chevron_right_rounded),
      ),
    ]);

    // Arrow keys step through the tree like the buttons; Home goes back to the start.
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.arrowLeft): () {
          if (_sans.isNotEmpty) _back();
        },
        const SingleActivator(LogicalKeyboardKey.arrowRight): () {
          if (children.length == 1) _play(children.first.san);
        },
        const SingleActivator(LogicalKeyboardKey.home): () {
          if (_sans.isNotEmpty) goTo(const []);
        },
      },
      child: Focus(autofocus: true, child: LayoutBuilder(builder: (context, c) {
      if (c.maxWidth >= 900) {
        final size = math.min(c.maxHeight - 100, c.maxWidth - 420 - 72);
        return Padding(
          padding: const EdgeInsets.all(20),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Column(children: [
              BoardLabel(controller: _board!, child: Chessboard(size: size, controller: _board!, orientation: _side, onMove: _onMove, settings: boardSettings)),
              controls,
            ]),
            const SizedBox(width: 24),
            Expanded(child: Panel(child: SingleChildScrollView(child: info))),
          ]),
        );
      }
      return ListView(padding: const EdgeInsets.all(12), children: [
        BoardLabel(controller: _board!, child: Chessboard(size: c.maxWidth - 24, controller: _board!, orientation: _side, onMove: _onMove, settings: boardSettings)),
        controls,
        Panel(child: info),
      ]);
    })),
    );
  }

  String _cardText(RepCard card) {
    final now = DateTime.now();
    final diff = card.due.difference(now);
    final when = diff.isNegative
        ? 'due now'
        : diff.inDays >= 1
            ? 'next review in ${diff.inDays} day${diff.inDays == 1 ? '' : 's'}'
            : 'next review in ${math.max(1, diff.inHours)} h';
    return 'Learned · $when · memory ${card.stability.toStringAsFixed(1)} days · ${card.lapses} lapses';
  }

  Widget _pathStrip(List<RepNode?> nodes) {
    if (_sans.isEmpty) {
      return const Text('Starting position. Click a move below or play one on the board.',
          style: TextStyle(color: Palette.muted));
    }
    return Wrap(spacing: 2, runSpacing: 4, children: [
      for (var i = 0; i < _sans.length; i++)
        InkWell(
          borderRadius: BorderRadius.circular(4),
          onTap: () => goTo(_sans.sublist(0, i + 1)),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
            child: Text(
              '${i.isEven ? '${i ~/ 2 + 1}.' : ''}${_sans[i]}',
              style: TextStyle(
                fontWeight: i == _sans.length - 1 ? FontWeight.w800 : FontWeight.w500,
                fontStyle: nodes.length > i && nodes[i] == null ? FontStyle.italic : FontStyle.normal,
                color: nodes.length > i && nodes[i] == null
                    ? Palette.gold
                    : (i == _sans.length - 1 ? Palette.accent : Palette.text),
              ),
            ),
          ),
        ),
    ]);
  }

  Widget _childTile(RepNode n) {
    final kids = _d.children[n.id]?.length ?? 0;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Material(
        color: Palette.panelHi,
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: () => _play(n.san),
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Row(children: [
              SizedBox(
                width: 76,
                child: Text('${n.number} ${n.san}', style: const TextStyle(fontWeight: FontWeight.w800)),
              ),
              Expanded(
                child: Text(n.title ?? n.comment ?? '',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Palette.muted, fontSize: 13)),
              ),
              if (n.user && n.card != null) const Icon(Icons.check_circle_rounded, size: 16, color: Palette.accent),
              if (kids > 1)
                Padding(
                  padding: const EdgeInsets.only(left: 6),
                  child: Text('$kids', style: const TextStyle(color: Palette.muted, fontSize: 12)),
                ),
              const Icon(Icons.chevron_right_rounded, color: Palette.muted, size: 18),
            ]),
          ),
        ),
      ),
    );
  }
}

// ---------------- Coverage vs own games ----------------

class _CoverageTab extends StatelessWidget {
  const _CoverageTab({
    required this.coverage,
    required this.loading,
    required this.color,
    required this.onShow,
    required this.onAskCoach,
    required this.onRefresh,
  });
  final Coverage? coverage;
  final bool loading;
  final String color;
  final void Function(List<String> sans) onShow;
  final void Function(List<String> sans) onAskCoach;
  final Future<void> Function() onRefresh;

  @override
  Widget build(BuildContext context) {
    final c = coverage;
    if (c == null) return const Center(child: CircularProgressIndicator());
    return RefreshIndicator(
      onRefresh: onRefresh,
      child: ListView(padding: const EdgeInsets.all(16), children: [
        Wrap(spacing: 10, runSpacing: 10, children: [
          _tile('${c.inBook}', 'of your ${c.games} games with $color (all sites) reached this repertoire'),
          _tile(c.avgDepth.toStringAsFixed(1), 'moves in book on average (plies)'),
          _tile(c.scoreInBook == null ? '–' : '${c.scoreInBook}%', 'your score when you stayed in book'),
          _tile(c.scoreAfterDeviation == null ? '–' : '${c.scoreAfterDeviation}%', 'your score after forgetting a move',
              color: Palette.loss),
        ]),
        const SizedBox(height: 22),
        _section(Icons.psychology_alt_rounded, Palette.loss, 'You forgot your line',
            'You left your own repertoire here. Drill these first.'),
        if (c.deviations.isEmpty) _empty('No slips found. Nice.'),
        for (final d in c.deviations)
          _itemRow(
            d,
            '${d.playedNumber} ${d.played} instead of ${d.expected.join(' / ')}',
            onTap: () => onShow(d.sans),
          ),
        const SizedBox(height: 22),
        _section(Icons.help_center_rounded, Palette.gold, 'Not covered yet',
            'Your opponents played these and your repertoire has no answer. Tap to add one, or ask the coach.'),
        if (c.gaps.isEmpty) _empty('Every reply your opponents chose is covered.'),
        for (final g in c.gaps)
          _itemRow(g, 'Opponent played ${g.playedNumber} ${g.played}',
              onTap: () => onShow([...g.sans, g.played]), onAsk: () => onAskCoach([...g.sans, g.played])),
      ]),
    );
  }

  Widget _tile(String value, String label, {Color color = Palette.text}) => Container(
        width: 170,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(color: Palette.panel, borderRadius: BorderRadius.circular(10)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(value, style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800, color: color)),
          const SizedBox(height: 4),
          Text(label, style: const TextStyle(fontSize: 12, color: Palette.muted, height: 1.3)),
        ]),
      );

  Widget _section(IconData icon, Color color, String title, String text) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, color: color),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
              Text(text, style: const TextStyle(color: Palette.muted, fontSize: 13)),
            ]),
          ),
        ]),
      );

  Widget _empty(String text) => Padding(
        padding: const EdgeInsets.only(left: 34, bottom: 6),
        child: Text(text, style: const TextStyle(color: Palette.muted)),
      );

  Widget _itemRow(CoverageItem it, String headline, {required VoidCallback onTap, VoidCallback? onAsk}) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Material(
          color: Palette.panel,
          borderRadius: BorderRadius.circular(8),
          child: InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(headline, style: const TextStyle(fontWeight: FontWeight.w700)),
                    const SizedBox(height: 3),
                    Text(it.moves.isEmpty ? 'From the first move' : 'After ${it.moves}',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Palette.muted, fontSize: 12)),
                  ]),
                ),
                const SizedBox(width: 10),
                Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                  Text('${it.count} game${it.count == 1 ? '' : 's'}', style: const TextStyle(fontWeight: FontWeight.w700)),
                  Text('${it.score}% score',
                      style: TextStyle(fontSize: 12, color: it.score >= 50 ? Palette.win : Palette.loss)),
                ]),
                if (onAsk != null)
                  IconButton(
                    tooltip: 'Ask the coach for an answer (checked with Stockfish)',
                    onPressed: onAsk,
                    icon: const Icon(Icons.auto_awesome_rounded, color: Palette.gold, size: 20),
                  )
                else
                  const SizedBox(width: 4),
                const Icon(Icons.chevron_right_rounded, color: Palette.muted),
              ]),
            ),
          ),
        ),
      );
}
