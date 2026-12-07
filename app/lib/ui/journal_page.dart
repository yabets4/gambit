import 'package:chess_core/chess_core.dart';
import 'package:chessground/chessground.dart';
import 'package:dartchess/dartchess.dart';
import 'package:flutter/material.dart';

import '../app_state.dart';
import 'review_page.dart';
import 'board_label.dart';
import 'theme.dart';

/// Sacrifice journal and Brilliant archive: every sacrifice and Brilliant move you played, with
/// the engine's verdict next to your own note on why you went for it. Star a move to keep it in
/// the archive even if a later re-grade stops calling it a sacrifice.
class JournalPage extends StatefulWidget {
  const JournalPage({super.key});

  @override
  State<JournalPage> createState() => _JournalPageState();
}

class _JournalPageState extends State<JournalPage> {
  Journal? _journal;
  String? _error;
  JournalFilter _filter = JournalFilter.all;
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) {
      _started = true;
      _load();
    }
  }

  Future<void> _load() async {
    try {
      final j = await AppScope.of(context).hub.journal();
      if (mounted) setState(() { _journal = j; _error = null; });
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  List<JournalEntry> get _shown {
    final all = _journal?.entries ?? const <JournalEntry>[];
    return switch (_filter) {
      JournalFilter.all => all,
      JournalFilter.brilliant => all.where((e) => e.kind == JournalKind.brilliant).toList(),
      JournalFilter.sacrifice => all.where((e) => e.kind == JournalKind.sacrifice).toList(),
      JournalFilter.starred => all.where((e) => e.starred).toList(),
    };
  }

  /// Counts from the entries in hand, so a star toggled here shows at once.
  int _count(JournalFilter f) {
    final all = _journal?.entries ?? const <JournalEntry>[];
    return switch (f) {
      JournalFilter.all => all.length,
      JournalFilter.brilliant => all.where((e) => e.kind == JournalKind.brilliant).length,
      JournalFilter.sacrifice => all.where((e) => e.kind == JournalKind.sacrifice).length,
      JournalFilter.starred => all.where((e) => e.starred).length,
    };
  }

  Future<void> _save(JournalEntry e, {String? note, bool? starred}) async {
    final before = (note: e.note, starred: e.starred);
    setState(() {
      if (note != null) e.note = note;
      if (starred != null) e.starred = starred;
    });
    try {
      final saved = await AppScope.of(context).hub.saveJournal(e.gameId, e.ply, note: note, starred: starred);
      if (mounted) setState(() { e.note = saved.note; e.starred = saved.starred; });
    } catch (err) {
      if (!mounted) return;
      setState(() { e.note = before.note; e.starred = before.starred; });
      showError(context, err, doing: starred != null && note == null ? 'save the star' : 'save the note');
    }
  }

  Future<void> _editNote(JournalEntry e) async {
    // Phones get a sheet that rises with the keyboard; desktop keeps a dialog.
    final text = touchDevice
        ? await showModalBottomSheet<String>(
            context: context,
            isScrollControlled: true,
            useSafeArea: true,
            showDragHandle: true,
            backgroundColor: Palette.panel,
            builder: (_) => _NoteSheet(entry: e),
          )
        : await showDialog<String>(context: context, builder: (_) => _NoteDialog(entry: e));
    if (text != null && text != e.note) await _save(e, note: text);
  }

  @override
  Widget build(BuildContext context) {
    final journal = _journal;
    final shown = _shown;
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: const Text('Sacrifice journal', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 17)),
      ),
      body: SafeArea(
        top: false,
        child: _error != null
            ? ErrorCard(error: _error!, onRetry: _load)
            : journal == null
                ? const Center(child: CircularProgressIndicator())
                : RefreshIndicator(
                    onRefresh: _load,
                    child: ListView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: const EdgeInsets.fromLTRB(14, 8, 14, 24),
                      children: [
                        Center(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 820),
                            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                              const Text(
                                'Your sacrifices and Brilliant moves, with the engine\'s verdict next to your '
                                'reasons. Star one to keep it in the archive.',
                                style: TextStyle(color: Palette.muted, fontSize: 13.5, height: 1.4),
                              ),
                              const SizedBox(height: 12),
                              _filters(),
                              const SizedBox(height: 12),
                              if (shown.isEmpty)
                                Padding(
                                  padding: const EdgeInsets.only(top: 48),
                                  child: Text(
                                    journal.entries.isEmpty
                                        ? 'No sacrifices yet. Review some games and every piece or pawn '
                                            'you give up for the attack shows up here.'
                                        : 'Nothing in this filter.',
                                    textAlign: TextAlign.center,
                                    style: const TextStyle(color: Palette.muted, height: 1.4),
                                  ),
                                )
                              else
                                for (final e in shown)
                                  Padding(
                                    key: ValueKey('${e.gameId}:${e.ply}'),
                                    padding: const EdgeInsets.only(bottom: 10),
                                    child: _EntryCard(
                                      entry: e,
                                      onStar: () {
                                        Haptics.tick();
                                        _save(e, starred: !e.starred);
                                      },
                                      onNote: () => _editNote(e),
                                    ),
                                  ),
                            ]),
                          ),
                        ),
                      ],
                    ),
                  ),
      ),
    );
  }

  Widget _filters() {
    Widget pill(JournalFilter f, String label) {
      final sel = _filter == f;
      return Pressable(
        scale: 0.96,
        onTap: () {
          if (_filter != f) Haptics.tick();
          setState(() => _filter = f);
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            color: sel ? Palette.panelHi : Palette.panel,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: sel ? Palette.accent : Palette.line, width: sel ? 1 : 0.5),
          ),
          child: Text('$label  ${_count(f)}',
              style: TextStyle(fontWeight: sel ? FontWeight.w700 : FontWeight.w500, color: sel ? Palette.text : Palette.muted)),
        ),
      );
    }

    return Wrap(spacing: 8, runSpacing: 8, children: [
      pill(JournalFilter.all, 'All'),
      pill(JournalFilter.brilliant, 'Brilliant'),
      pill(JournalFilter.sacrifice, 'Sacrifices'),
      pill(JournalFilter.starred, 'Starred'),
    ]);
  }
}

class _EntryCard extends StatelessWidget {
  const _EntryCard({required this.entry, required this.onStar, required this.onNote});
  final JournalEntry entry;
  final VoidCallback onStar, onNote;

  static const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

  /// One plain sentence on what the engine thought of the sacrifice.
  String _verdict(JournalEntry e) {
    final what = e.sacrifice > 0 ? 'Gave up ${e.sacrificeLabel}' : 'Played';
    final loss = e.epLoss ?? 0;
    final tail = switch (e.cls) {
      MoveClass.brilliant => 'and the engine calls it Brilliant.',
      MoveClass.great || MoveClass.best => 'and the engine agrees: it was the best move.',
      MoveClass.excellent || MoveClass.good => 'and the engine finds it sound.',
      _ => 'but the engine calls it a ${e.cls.label.toLowerCase()} '
          '(${(loss * 100).toStringAsFixed(0)}% of the expected score lost).',
    };
    return '$what $tail';
  }

  @override
  Widget build(BuildContext context) {
    final e = entry;
    final color = Color(e.cls.argb);
    final side = e.color == 'white' ? Side.white : Side.black;
    final played = Move.parse(e.uci);
    final best = !e.sound && e.bestPvSan.isNotEmpty ? _bestMove(e) : null;
    final shapes = <Shape>{
      if (played is NormalMove) Arrow(color: color.withValues(alpha: 0.85), orig: played.from, dest: played.to),
      if (best is NormalMove) Arrow(color: const Color(0xCC4A90D9), orig: best.from, dest: best.to),
    };
    final when = e.endTime == null ? null : '${_months[e.endTime!.month - 1]} ${e.endTime!.day}, ${e.endTime!.year}';
    final outcome = switch (e.outcome) { 'win' => 'won', 'loss' => 'lost', 'draw' => 'drew', _ => null };
    final meta = [
      if (e.opponent != null) 'vs ${e.opponent}${e.opponentElo == null ? '' : ' (${e.opponentElo})'}',
      ?outcome,
      ?when,
    ].join(' · ');

    final text = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
          decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(6)),
          child: Text(e.cls.symbol,
              style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 13)),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(e.moveLabel,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, letterSpacing: -0.3)),
        ),
        IconButton(
          tooltip: e.starred ? 'Remove from archive' : 'Keep in archive',
          onPressed: onStar,
          icon: Icon(e.starred ? Icons.star_rounded : Icons.star_outline_rounded,
              color: e.starred ? Palette.gold : Palette.muted),
        ),
      ]),
      if (meta.isNotEmpty) Text(meta, style: const TextStyle(color: Palette.muted, fontSize: 12.5)),
      if (e.opening != null && e.opening!.isNotEmpty)
        Text(e.opening!,
            maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Palette.muted, fontSize: 12.5)),
      const SizedBox(height: 10),
      Text(_verdict(e), style: const TextStyle(height: 1.4)),
      if (e.replyPvSan.isNotEmpty) ...[
        const SizedBox(height: 4),
        Text('Engine line after it: ${e.replyPvSan.take(6).join(' ')}',
            style: const TextStyle(color: Palette.muted, fontSize: 12.5)),
      ],
      if (!e.sound && e.bestSan != null && e.bestSan != e.san) ...[
        const SizedBox(height: 2),
        Text('Engine preferred ${e.bestPvSan.take(6).join(' ')}',
            style: const TextStyle(color: Palette.muted, fontSize: 12.5)),
      ],
      const SizedBox(height: 10),
      _NoteBox(note: e.note, onTap: onNote),
    ]);

    return LayoutBuilder(builder: (context, c) {
      final narrow = c.maxWidth < 560;
      final boardSize = narrow ? (c.maxWidth - 24).clamp(0.0, 360.0) : 200.0;
      final board = Pressable(
        scale: 0.99,
        onTap: () => Navigator.of(context)
            .push(MaterialPageRoute(builder: (_) => ReviewPage(gameId: e.gameId, initialPly: e.ply))),
        child: Tooltip(
          message: 'Open in the review',
          child: BoardLabel(fen: e.fenBefore, child: StaticChessboard(
            size: boardSize,
            orientation: side,
            fen: e.fenBefore,
            shapes: shapes,
            settings: StaticChessboardSettings(
              colorScheme: boardSettings.colorScheme,
              pieceAssets: boardSettings.pieceAssets,
              borderRadius: const BorderRadius.all(Radius.circular(4)),
            ),
          )),
        ),
      );
      return Panel(
        padding: const EdgeInsets.all(12),
        child: narrow
            ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                text,
                const SizedBox(height: 10),
                Center(child: board),
              ])
            : Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                board,
                const SizedBox(width: 14),
                Expanded(child: text),
              ]),
      );
    });
  }

  /// The engine's preferred move as a board move, from the position before yours.
  Move? _bestMove(JournalEntry e) {
    try {
      final pos = Chess.fromSetup(Setup.parseFen(e.fenBefore));
      return pos.parseSan(e.bestPvSan.first);
    } catch (_) {
      return null;
    }
  }
}

class _NoteBox extends StatelessWidget {
  const _NoteBox({required this.note, required this.onTap});
  final String note;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final empty = note.trim().isEmpty;
    return Pressable(
      scale: 0.99,
      onTap: onTap,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
        decoration: BoxDecoration(
          color: Palette.panelHi,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: Palette.line, width: 0.5),
        ),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(empty ? Icons.edit_note_rounded : Icons.format_quote_rounded, size: 18, color: Palette.muted),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              empty ? 'Why did you go for it? Add a note' : note,
              style: TextStyle(
                color: empty ? Palette.muted : Palette.text,
                fontStyle: empty ? FontStyle.normal : FontStyle.italic,
                height: 1.4,
              ),
            ),
          ),
        ]),
      ),
    );
  }
}

class _NoteDialog extends StatefulWidget {
  const _NoteDialog({required this.entry});
  final JournalEntry entry;

  @override
  State<_NoteDialog> createState() => _NoteDialogState();
}

class _NoteDialogState extends State<_NoteDialog> {
  late final _text = TextEditingController(text: widget.entry.note);

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('Why ${widget.entry.moveLabel}?'),
      content: SizedBox(
        width: 460,
        child: TextField(
          controller: _text,
          autofocus: true,
          minLines: 3,
          maxLines: 8,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(
            hintText: 'What did you see? What were you hoping for?',
            border: OutlineInputBorder(),
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(context, _text.text.trim()), child: const Text('Save')),
      ],
    );
  }
}

class _NoteSheet extends StatefulWidget {
  const _NoteSheet({required this.entry});
  final JournalEntry entry;

  @override
  State<_NoteSheet> createState() => _NoteSheetState();
}

class _NoteSheetState extends State<_NoteSheet> {
  late final _text = TextEditingController(text: widget.entry.note);

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      // Lift the sheet above the keyboard.
      padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.viewInsetsOf(context).bottom),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('Why ${widget.entry.moveLabel}?',
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, letterSpacing: -0.3)),
        const SizedBox(height: 12),
        TextField(
          controller: _text,
          autofocus: true,
          minLines: 3,
          maxLines: 6,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(hintText: 'What did you see? What were you hoping for?'),
        ),
        const SizedBox(height: 12),
        FilledButton(onPressed: () => Navigator.pop(context, _text.text.trim()), child: const Text('Save note')),
      ]),
    );
  }
}
