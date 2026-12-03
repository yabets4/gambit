import 'package:chess_core/chess_core.dart';
import 'package:flutter/material.dart';

import 'theme.dart';

/// Opening explorer for one position: what masters (or Lichess players) played, with results.
/// Tapping a move plays it on the board.
class ExplorerPanel extends StatefulWidget {
  const ExplorerPanel({super.key, required this.hub, required this.fen, required this.onPlay, this.prepared = const {}});

  final HubClient hub;
  final String fen;
  final void Function(String san) onPlay;

  /// Moves already in the repertoire here (marked with a tick).
  final Set<String> prepared;

  @override
  State<ExplorerPanel> createState() => _ExplorerPanelState();
}

class _ExplorerPanelState extends State<ExplorerPanel> {
  String _source = 'masters';
  ExplorerResult? _data;
  String? _error;
  bool _loading = false;
  int _req = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(ExplorerPanel old) {
    super.didUpdateWidget(old);
    if (old.fen != widget.fen) _load();
  }

  Future<void> _load() async {
    final id = ++_req;
    setState(() {
      _loading = true;
      _error = null;
    });
    // Short pause so stepping quickly through a line does not fire a request per move.
    await Future<void>.delayed(const Duration(milliseconds: 250));
    if (id != _req || !mounted) return;
    try {
      final d = await widget.hub.explorer(widget.fen, source: _source);
      if (id == _req && mounted) setState(() => _data = d);
    } catch (e) {
      if (id == _req && mounted) {
        setState(() => _error = isConnectionError(e)
            ? 'The explorer needs your PC. It comes back when the PC is reachable.'
            : friendlyError(e));
      }
    } finally {
      if (id == _req && mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = _data;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        const Icon(Icons.travel_explore_rounded, size: 18, color: Palette.muted),
        const SizedBox(width: 6),
        const Expanded(child: Text('Explorer', style: TextStyle(fontWeight: FontWeight.w800))),
        if (_loading) const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
        const SizedBox(width: 8),
        SegmentedButton<String>(
          showSelectedIcon: false,
          style: const ButtonStyle(visualDensity: VisualDensity.compact),
          segments: const [
            ButtonSegment(value: 'masters', label: Text('Masters', style: TextStyle(fontSize: 12))),
            ButtonSegment(value: 'lichess', label: Text('Lichess', style: TextStyle(fontSize: 12))),
          ],
          selected: {_source},
          onSelectionChanged: (s) {
            setState(() => _source = s.first);
            _load();
          },
        ),
      ]),
      const SizedBox(height: 6),
      if (_error != null)
        Text(_error!, style: const TextStyle(color: Palette.muted, fontSize: 12))
      else if (d != null) ...[
        Text(
          '${_fmt(d.games)} games${d.opening != null ? ' · ${d.opening}' : ''}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(color: Palette.muted, fontSize: 12),
        ),
        const SizedBox(height: 6),
        if (d.moves.isEmpty) const Text('No games reached this position.', style: TextStyle(color: Palette.muted, fontSize: 12)),
        for (final m in d.moves) _row(m, d.games),
      ],
    ]);
  }

  Widget _row(ExplorerMove m, int total) {
    final share = total == 0 ? 0 : 100 * m.games / total;
    return InkWell(
      onTap: () => widget.onPlay(m.san),
      borderRadius: BorderRadius.circular(6),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
        child: Row(children: [
          SizedBox(
            width: 62,
            child: Row(children: [
              Text(m.san, style: const TextStyle(fontWeight: FontWeight.w700)),
              if (widget.prepared.contains(m.san))
                const Padding(padding: EdgeInsets.only(left: 3), child: Icon(Icons.check_rounded, size: 13, color: Palette.accent)),
            ]),
          ),
          SizedBox(width: 40, child: Text('${share.toStringAsFixed(0)}%', style: const TextStyle(color: Palette.muted, fontSize: 12))),
          SizedBox(width: 52, child: Text(_fmt(m.games), style: const TextStyle(color: Palette.muted, fontSize: 12))),
          Expanded(child: _ResultBar(white: m.white, draws: m.draws, black: m.black)),
        ]),
      ),
    );
  }

  static String _fmt(int n) => n >= 1000000
      ? '${(n / 1000000).toStringAsFixed(1)}M'
      : n >= 1000
          ? '${(n / 1000).toStringAsFixed(n >= 10000 ? 0 : 1)}k'
          : '$n';
}

/// White / draw / black share as one bar, with the percentages written on it.
class _ResultBar extends StatelessWidget {
  const _ResultBar({required this.white, required this.draws, required this.black});
  final int white, draws, black;

  @override
  Widget build(BuildContext context) {
    final n = white + draws + black;
    if (n == 0) return const SizedBox.shrink();
    Widget part(int v, Color bg, Color fg) {
      final pct = 100 * v / n;
      return Expanded(
        flex: v == 0 ? 0 : (pct * 10).round().clamp(1, 1000),
        child: Container(
          height: 16,
          color: bg,
          alignment: Alignment.center,
          child: pct >= 14 ? Text('${pct.round()}', style: TextStyle(fontSize: 10, color: fg, fontWeight: FontWeight.w700)) : null,
        ),
      );
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular(3),
      child: Row(children: [
        part(white, const Color(0xFFEDEBE8), const Color(0xFF262522)),
        part(draws, const Color(0xFF77736C), Palette.text),
        part(black, const Color(0xFF111110), Palette.text),
      ]),
    );
  }
}
