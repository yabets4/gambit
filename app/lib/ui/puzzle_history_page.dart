import 'package:chess_core/chess_core.dart';
import 'package:flutter/material.dart';

import '../app_state.dart';
import 'puzzles_page.dart';
import 'theme.dart';

/// Every puzzle you have answered, newest first. Tap one to replay it (practice, not counted).
class PuzzleHistoryPage extends StatefulWidget {
  const PuzzleHistoryPage({super.key});

  @override
  State<PuzzleHistoryPage> createState() => _PuzzleHistoryPageState();
}

enum _Filter { all, missed, solved }

class _PuzzleHistoryPageState extends State<PuzzleHistoryPage> {
  List<Puzzle>? _done;
  String? _error;
  _Filter _filter = _Filter.all;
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
      final all = await AppScope.of(context).hub.allPuzzles();
      final done = all.where((p) => p.lastRating != null).toList()
        ..sort((a, b) => (b.lastTs ?? DateTime(0)).compareTo(a.lastTs ?? DateTime(0)));
      if (mounted) setState(() { _done = done; _error = null; });
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final done = _done;
    final shown = done == null
        ? const <Puzzle>[]
        : switch (_filter) {
            _Filter.all => done,
            _Filter.missed => done.where((p) => p.lastRating! < 3).toList(),
            _Filter.solved => done.where((p) => p.lastRating! >= 3).toList(),
          };
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: const Text('Finished puzzles', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 17)),
      ),
      body: SafeArea(
        top: false,
        child: _error != null
            ? ErrorCard(error: _error!, onRetry: _load)
            : done == null
                ? const Center(child: CircularProgressIndicator())
                : RefreshIndicator(
                    onRefresh: _load,
                    child: ListView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: const EdgeInsets.fromLTRB(14, 8, 14, 24),
                      children: [
                        Center(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 720),
                            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                              _filters(done),
                              const SizedBox(height: 12),
                              if (shown.isEmpty)
                                Padding(
                                  padding: const EdgeInsets.only(top: 48),
                                  child: Text(
                                    done.isEmpty ? 'Solve a puzzle and it shows up here.' : 'Nothing in this filter.',
                                    textAlign: TextAlign.center,
                                    style: const TextStyle(color: Palette.muted),
                                  ),
                                )
                              else
                                for (final p in shown)
                                  Padding(padding: const EdgeInsets.only(bottom: 6), child: _row(p)),
                            ]),
                          ),
                        ),
                      ],
                    ),
                  ),
      ),
    );
  }

  Widget _filters(List<Puzzle> done) {
    final missed = done.where((p) => p.lastRating! < 3).length;
    Widget pill(_Filter f, String label) {
      final sel = _filter == f;
      return Pressable(
        scale: 0.96,
        onTap: () => setState(() => _filter = f),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            color: sel ? Palette.panelHi : Palette.panel,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: sel ? Palette.accent : Palette.line, width: sel ? 1 : 0.5),
          ),
          child: Text(label,
              style: TextStyle(fontWeight: sel ? FontWeight.w700 : FontWeight.w500, color: sel ? Palette.text : Palette.muted)),
        ),
      );
    }

    return Wrap(spacing: 8, runSpacing: 8, children: [
      pill(_Filter.all, 'All  ${done.length}'),
      pill(_Filter.missed, 'Missed  $missed'),
      pill(_Filter.solved, 'Solved  ${done.length - missed}'),
    ]);
  }

  Widget _row(Puzzle p) {
    final r = p.lastRating!;
    final (icon, color, word) = switch (r) {
      >= 3 => (Icons.check_circle_rounded, Palette.accent, 'Solved'),
      2 => (Icons.adjust_rounded, Palette.gold, 'With help'),
      _ => (Icons.cancel_rounded, Palette.loss, 'Missed'),
    };
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    String day(DateTime d) => '${months[d.month - 1]} ${d.day}';
    final move = '${(p.ply + 1) ~/ 2}${p.color == 'white' ? '.' : '...'} ${p.solutionSan}';
    final due = p.due;
    final dueText = due == null
        ? null
        : (due.isBefore(DateTime.now()) ? 'due now' : 'next ${day(due)}');
    return Pressable(
      scale: 0.985,
      onTap: () async {
        await Navigator.of(context).push(MaterialPageRoute(builder: (_) => PuzzlesPage(replay: p)));
      },
      child: Container(
        constraints: const BoxConstraints(minHeight: 60),
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
        decoration: BoxDecoration(color: Palette.panel, borderRadius: BorderRadius.circular(12)),
        child: Row(children: [
          Icon(icon, color: color, size: 22),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(
                p.opponent == null ? word : '$word  ·  vs ${p.opponent}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5),
              ),
              const SizedBox(height: 3),
              Text(
                [
                  'Answer $move',
                  if (p.cls != null) 'was a ${p.cls}',
                ].join(' · '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Palette.muted, fontSize: 12.5),
              ),
            ]),
          ),
          const SizedBox(width: 10),
          Column(crossAxisAlignment: CrossAxisAlignment.end, mainAxisSize: MainAxisSize.min, children: [
            if (p.lastTs != null) Text(day(p.lastTs!), style: const TextStyle(color: Palette.muted, fontSize: 12)),
            if (dueText != null) ...[
              const SizedBox(height: 3),
              Text(dueText, style: TextStyle(color: dueText == 'due now' ? Palette.gold : Palette.muted, fontSize: 11)),
            ],
          ]),
          const SizedBox(width: 4),
          const Icon(Icons.chevron_right_rounded, color: Palette.muted, size: 20),
        ]),
      ),
    );
  }
}
