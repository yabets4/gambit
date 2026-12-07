import 'dart:math' as math;

import 'package:chess_core/chess_core.dart';
import 'package:chessground/chessground.dart';
import 'package:dartchess/dartchess.dart';
import 'package:flutter/material.dart';

import '../app_state.dart';
import 'openings_page.dart' show JobProgressDialog;
import 'board_label.dart';
import 'theme.dart';

/// Coach's read of your reviewed games: summary, strengths, weaknesses, a training plan and
/// positions to learn from. Written by the agent (agy or OpenCode), every claim checked with Stockfish.
class InsightsPage extends StatefulWidget {
  const InsightsPage({super.key});

  @override
  State<InsightsPage> createState() => _InsightsPageState();
}

const _easeOut = Cubic(0.23, 1, 0.32, 1);

class _InsightsPageState extends State<InsightsPage> {
  Insights? _data;
  bool _loaded = false;
  String? _error;
  final _openPlan = <int>{0}; // plan steps whose detail is shown; the first starts open
  bool _showWeak = true; // phone: weaknesses first, they are what to act on
  final _posCtrl = PageController(viewportFraction: 0.9);
  int _posPage = 0;

  HubClient get _hub => AppScope.of(context).hub;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_loaded && _error == null) _load();
  }

  @override
  void dispose() {
    _posCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final d = await _hub.insights();
      if (mounted) {
        setState(() {
          _data = d;
          _loaded = true;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  Future<void> _refresh() async {
    final int jobId;
    try {
      jobId = await _hub.refreshInsights();
    } catch (e) {
      if (mounted) showError(context, e, doing: 'ask the coach');
      return;
    }
    if (!mounted) return;
    final job = await showDialog<HubJob>(
      context: context,
      barrierDismissible: false,
      builder: (_) => JobProgressDialog(hub: _hub, jobId: jobId, title: 'Coach is studying your games'),
    );
    if (job != null && job.status != 'done' && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Insights failed: ${job.message ?? job.status}')));
    }
    await _load();
  }

  // ---------------- layout ----------------

  @override
  Widget build(BuildContext context) {
    if (_error != null) {
      return ErrorCard(error: _error!, onRetry: _load);
    }
    if (!_loaded) return const Center(child: CircularProgressIndicator());
    final d = _data;
    return LayoutBuilder(builder: (context, c) {
      final phone = c.maxWidth < 600;
      final wide = c.maxWidth >= 900;
      final pad = phone ? 14.0 : 28.0;
      final inner = math.min(c.maxWidth - 2 * pad, 1040.0);
      var i = 0;
      Widget rev(Widget w) => Reveal(index: i++, child: w);
      return RefreshIndicator(
        color: Palette.accent,
        backgroundColor: Palette.panelHi,
        onRefresh: _load,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: EdgeInsets.fromLTRB(pad, phone ? 12 : 28, pad, 32),
          children: [
            Center(
              child: SizedBox(
                width: inner,
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  rev(_header(d, phone)),
                  SizedBox(height: phone ? 14 : 20),
                  if (d == null)
                    rev(_empty())
                  else ...[
                    rev(_hero(d, phone)),
                    const SizedBox(height: 12),
                    rev(_summary(d)),
                    SizedBox(height: phone ? 22 : 28),
                    rev(_traits(d, wide)),
                    SizedBox(height: phone ? 22 : 28),
                    if (d.plan.isNotEmpty) ...[rev(_plan(d)), SizedBox(height: phone ? 22 : 28)],
                    if (d.positions.isNotEmpty) ...[
                      rev(_positions(d, phone, inner)),
                      SizedBox(height: phone ? 22 : 28),
                    ],
                    if (d.openings.isNotEmpty) rev(_openings(d, phone)),
                  ],
                ]),
              ),
            ),
          ],
        ),
      );
    });
  }

  Widget _header(Insights? d, bool phone) {
    String? meta;
    if (d != null) {
      final by = switch (d.backend) { 'agy' => 'Antigravity', 'opencode' => 'OpenCode', _ => d.backend };
      meta = 'Coach read of ${d.reviewedGames} games · ${by.isEmpty ? '' : '$by · '}${_ago(d.createdAt)}';
    }
    return Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          ShellTitle.large(context) ??
              Text('Progress',
                  style: TextStyle(fontSize: phone ? 22 : 28, fontWeight: FontWeight.w800, letterSpacing: -0.5)),
          if (meta != null) ...[
            const SizedBox(height: 2),
            Text(meta, maxLines: 1, overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Palette.muted, fontSize: 12.5)),
          ],
        ]),
      ),
      const SizedBox(width: 10),
      Pressable(
        child: phone
            ? IconButton.filledTonal(
                tooltip: d == null ? 'Write insights' : 'Ask the coach again',
                onPressed: _refresh,
                icon: const Icon(Icons.auto_awesome_rounded, size: 20),
              )
            : FilledButton.tonalIcon(
                onPressed: _refresh,
                icon: const Icon(Icons.auto_awesome_rounded, size: 18),
                label: Text(d == null ? 'Write insights' : 'Refresh'),
              ),
      ),
    ]);
  }

  Widget _empty() => _Card(
        padding: const EdgeInsets.fromLTRB(20, 28, 20, 24),
        child: Column(children: [
          Container(
            width: 56,
            height: 56,
            decoration: BoxDecoration(color: Palette.accentDim.withValues(alpha: 0.3), shape: BoxShape.circle),
            child: const Icon(Icons.auto_awesome_rounded, color: Palette.accent, size: 26),
          ),
          const SizedBox(height: 14),
          const Text('No insights yet', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
          const SizedBox(height: 6),
          const Text(
            'The coach reads your reviewed games, checks its ideas with Stockfish, and writes what you do well, '
            'what costs you points and what to train this week.',
            textAlign: TextAlign.center,
            style: TextStyle(color: Palette.muted, height: 1.45),
          ),
          const SizedBox(height: 16),
          Pressable(
            child: FilledButton.icon(
              onPressed: _refresh,
              icon: const Icon(Icons.auto_awesome_rounded, size: 18),
              label: const Text('Write insights'),
            ),
          ),
        ]),
      );

  // ---------------- hero: accuracy ring + where points leak ----------------

  Widget _hero(Insights d, bool phone) {
    final acc = d.avgAccuracy;
    final ring = _AccuracyRing(value: acc, size: phone ? 104 : 128);
    final phases = d.errorsByPhase.entries.toList()..sort((a, b) => _phaseOrder(a.key).compareTo(_phaseOrder(b.key)));
    final maxErr = phases.fold<int>(1, (m, e) => math.max(m, e.value));
    final worst = phases.isEmpty ? null : (phases.toList()..sort((a, b) => b.value.compareTo(a.value))).first;
    final leak = Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      const Text('WHERE POINTS LEAK',
          style: TextStyle(color: Palette.muted, fontSize: 10.5, fontWeight: FontWeight.w700, letterSpacing: 0.8)),
      const SizedBox(height: 10),
      if (phases.isEmpty) const Text('No mistakes counted yet.', style: TextStyle(color: Palette.muted)),
      for (final e in phases)
        Padding(
          padding: const EdgeInsets.only(bottom: 9),
          child: Row(children: [
            SizedBox(
              width: phone ? 84 : 100,
              child: Text(_cap(e.key),
                  style: TextStyle(
                      fontSize: 13,
                      fontWeight: e == worst ? FontWeight.w700 : FontWeight.w500,
                      color: e == worst ? Palette.text : Palette.muted)),
            ),
            Expanded(child: _Bar(frac: e.value / maxErr, color: e == worst ? Palette.loss : const Color(0xFF8A5A4F))),
            SizedBox(
              width: 34,
              child: Text('${e.value}',
                  textAlign: TextAlign.right,
                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, fontFeatures: [FontFeature.tabularFigures()])),
            ),
          ]),
        ),
    ]);
    final ringBlock = Column(mainAxisSize: MainAxisSize.min, children: [
      ring,
      const SizedBox(height: 8),
      Text('${d.reviewedGames} games reviewed', style: const TextStyle(color: Palette.muted, fontSize: 12)),
    ]);
    return _Card(
      padding: EdgeInsets.all(phone ? 16 : 22),
      child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
        ringBlock,
        SizedBox(width: phone ? 18 : 32),
        Expanded(child: leak),
      ]),
    );
  }

  Widget _summary(Insights d) => _Card(
        padding: EdgeInsets.zero,
        child: IntrinsicHeight(
          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Container(width: 3, color: Palette.accent),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 14, 16, 14),
                child: Text(d.summary, style: const TextStyle(height: 1.5, fontSize: 15)),
              ),
            ),
          ]),
        ),
      );

  // ---------------- strengths / weaknesses ----------------

  Widget _traits(Insights d, bool wide) {
    if (wide) {
      return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(child: _traitList(d.strengths, good: true, title: true)),
        const SizedBox(width: 14),
        Expanded(child: _traitList(d.weaknesses, good: false, title: true)),
      ]);
    }
    // Narrow: one list at a time behind a two-way switch, instead of two long stacked cards.
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _Segmented(
        left: 'To fix  ${d.weaknesses.length}',
        right: 'Strengths  ${d.strengths.length}',
        leftSelected: _showWeak,
        onChanged: (left) => setState(() => _showWeak = left),
      ),
      const SizedBox(height: 10),
      AnimatedSwitcher(
        duration: const Duration(milliseconds: 180),
        switchInCurve: _easeOut,
        transitionBuilder: (child, a) => FadeTransition(opacity: a, child: child),
        child: KeyedSubtree(
          key: ValueKey(_showWeak),
          child: _showWeak ? _traitList(d.weaknesses, good: false) : _traitList(d.strengths, good: true),
        ),
      ),
    ]);
  }

  Widget _traitList(List<String> items, {required bool good, bool title = false}) {
    final color = good ? Palette.win : Palette.loss;
    return _Card(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 6),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (title)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: _SectionTitle(good ? 'Strengths' : 'To fix', icon: good ? Icons.trending_up_rounded : Icons.trending_down_rounded, color: color, inline: true),
          ),
        if (items.isEmpty)
          const Padding(padding: EdgeInsets.only(bottom: 8), child: Text('Nothing yet.', style: TextStyle(color: Palette.muted))),
        for (final (i, s) in items.indexed) ...[
          if (i > 0) const Divider(height: 1, thickness: 0.5, color: Palette.line),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Container(
                margin: const EdgeInsets.only(top: 1),
                width: 20,
                height: 20,
                decoration: BoxDecoration(color: color.withValues(alpha: 0.15), shape: BoxShape.circle),
                child: Icon(good ? Icons.check_rounded : Icons.priority_high_rounded, size: 13, color: color),
              ),
              const SizedBox(width: 10),
              Expanded(child: Text(s, style: const TextStyle(height: 1.42, fontSize: 14))),
            ]),
          ),
        ],
      ]),
    );
  }

  // ---------------- weekly plan: numbered steps, tap to expand ----------------

  Widget _plan(Insights d) {
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const _SectionTitle('This week', icon: Icons.flag_rounded, color: Palette.gold),
      _Card(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Column(children: [
          for (final (i, p) in d.plan.indexed) ...[
            if (i > 0) const Divider(height: 1, thickness: 0.5, indent: 52, color: Palette.line),
            _planStep(i, p),
          ],
        ]),
      ),
    ]);
  }

  Widget _planStep(int i, InsightPlan p) {
    final open = _openPlan.contains(i);
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () => setState(() => open ? _openPlan.remove(i) : _openPlan.add(i)),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Container(
              width: 26,
              height: 26,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: open ? Palette.gold.withValues(alpha: 0.2) : Palette.panelHi,
                shape: BoxShape.circle,
              ),
              child: Text('${i + 1}',
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: open ? Palette.gold : Palette.text)),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Padding(
                  padding: const EdgeInsets.only(top: 3),
                  child: Text(p.title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5)),
                ),
                AnimatedSize(
                  duration: const Duration(milliseconds: 220),
                  curve: _easeOut,
                  alignment: Alignment.topLeft,
                  child: open
                      ? Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Text(p.detail, style: const TextStyle(color: Palette.muted, height: 1.45)),
                        )
                      : const SizedBox(width: double.infinity),
                ),
              ]),
            ),
            const SizedBox(width: 6),
            AnimatedRotation(
              turns: open ? 0.5 : 0,
              duration: const Duration(milliseconds: 200),
              curve: _easeOut,
              child: const Icon(Icons.expand_more_rounded, color: Palette.muted, size: 20),
            ),
          ]),
        ),
      ),
    );
  }

  // ---------------- positions: carousel on phone, grid on PC ----------------

  Widget _positions(Insights d, bool phone, double width) {
    final title = Row(children: [
      const Expanded(child: _SectionTitle('Positions to learn from', icon: Icons.lightbulb_rounded, color: Palette.accent)),
      if (phone && d.positions.length > 1)
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Text('${_posPage + 1} / ${d.positions.length}',
              style: const TextStyle(color: Palette.muted, fontSize: 12.5, fontFeatures: [FontFeature.tabularFigures()])),
        ),
    ]);
    if (phone) {
      final cardW = width * 0.9 - 8;
      final board = cardW - 24;
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        title,
        SizedBox(
          height: board + 24 + 110,
          child: OverflowBox(
            maxWidth: width + 28, // let the carousel reach the screen edges
            child: PageView.builder(
              controller: _posCtrl,
              padEnds: false,
              itemCount: d.positions.length,
              onPageChanged: (i) => setState(() => _posPage = i),
              itemBuilder: (_, i) => Padding(
                padding: EdgeInsets.only(left: i == 0 ? 14 : 4, right: 4),
                child: _positionCard(d.positions[i], board, vertical: true),
              ),
            ),
          ),
        ),
        if (d.positions.length > 1) ...[
          const SizedBox(height: 10),
          Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            for (var i = 0; i < d.positions.length; i++)
              AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                curve: _easeOut,
                margin: const EdgeInsets.symmetric(horizontal: 3),
                width: i == _posPage ? 16 : 6,
                height: 6,
                decoration: BoxDecoration(
                  color: i == _posPage ? Palette.accent : Palette.line,
                  borderRadius: BorderRadius.circular(3),
                ),
              ),
          ]),
        ],
      ]);
    }
    final colW = (width - 14) / 2;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      title,
      Wrap(spacing: 14, runSpacing: 14, children: [
        for (final p in d.positions) SizedBox(width: colW, child: _positionCard(p, math.min(220, colW * 0.45), vertical: false)),
      ]),
    ]);
  }

  Widget _positionCard(InsightPosition p, double board, {required bool vertical}) {
    Side side = Side.white;
    try {
      side = Setup.parseFen(p.fen).turn;
    } catch (_) {}
    final boardW = BoardLabel(fen: p.fen, child: StaticChessboard(
      size: board,
      orientation: side,
      fen: p.fen,
      settings: StaticChessboardSettings(
        colorScheme: boardSettings.colorScheme,
        pieceAssets: boardSettings.pieceAssets,
        borderRadius: const BorderRadius.all(Radius.circular(6)),
      ),
    ));
    final toMove = Row(mainAxisSize: MainAxisSize.min, children: [
      Container(
        width: 10,
        height: 10,
        decoration: BoxDecoration(
          color: side == Side.white ? Palette.text : const Color(0xFF111111),
          borderRadius: BorderRadius.circular(2),
          border: Border.all(color: Palette.line),
        ),
      ),
      const SizedBox(width: 6),
      Text('${side == Side.white ? 'White' : 'Black'} to move',
          style: const TextStyle(color: Palette.muted, fontSize: 12, fontWeight: FontWeight.w600)),
    ]);
    final lesson = Text(p.lesson, style: const TextStyle(height: 1.45, fontSize: 13.5));
    return _Card(
      padding: const EdgeInsets.all(12),
      child: vertical
          ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              boardW,
              const SizedBox(height: 10),
              toMove,
              const SizedBox(height: 6),
              Expanded(child: SingleChildScrollView(child: lesson)),
            ])
          : Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              boardW,
              const SizedBox(width: 14),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  toMove,
                  const SizedBox(height: 8),
                  lesson,
                ]),
              ),
            ]),
    );
  }

  // ---------------- openings ----------------

  Widget _openings(Insights d, bool phone) {
    final rows = [...d.openings]..sort((a, b) => b.games.compareTo(a.games));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const _SectionTitle('Your openings', icon: Icons.account_tree_rounded, color: Palette.muted),
      _Card(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
        child: Column(children: [
          for (final (i, o) in rows.indexed) ...[
            if (i > 0) const Divider(height: 1, thickness: 0.5, color: Palette.line),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 11),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Row(children: [
                  Expanded(
                    child: Text(o.name, maxLines: 1, overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14)),
                  ),
                  const SizedBox(width: 10),
                  Text('${o.score}%',
                      style: TextStyle(
                          fontWeight: FontWeight.w800,
                          color: _scoreColor(o.score.toDouble()),
                          fontFeatures: const [FontFeature.tabularFigures()])),
                ]),
                const SizedBox(height: 6),
                Row(children: [
                  Expanded(child: _Bar(frac: o.score / 100, color: _scoreColor(o.score.toDouble()), height: 5)),
                  const SizedBox(width: 12),
                  Text('${o.games} games${o.accuracy == null ? '' : ' · acc ${o.accuracy!.toStringAsFixed(0)}'}',
                      style: const TextStyle(color: Palette.muted, fontSize: 12, fontFeatures: [FontFeature.tabularFigures()])),
                ]),
              ]),
            ),
          ],
        ]),
      ),
    ]);
  }

  // ---------------- helpers ----------------

  static int _phaseOrder(String p) => switch (p) { 'opening' => 0, 'middlegame' => 1, 'endgame' => 2, _ => 3 };
  static String _cap(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);
  static Color _scoreColor(double s) => s >= 55 ? Palette.win : (s >= 47 ? Palette.gold : Palette.loss);

  static String _ago(DateTime t) {
    final d = DateTime.now().difference(t);
    if (d.inMinutes < 60) return 'just now';
    if (d.inHours < 24) return '${d.inHours}h ago';
    if (d.inDays < 7) return '${d.inDays}d ago';
    return '${t.year}-${t.month.toString().padLeft(2, '0')}-${t.day.toString().padLeft(2, '0')}';
  }
}

// ---------------- small pieces ----------------

class _Card extends StatelessWidget {
  const _Card({required this.child, this.padding = const EdgeInsets.all(14)});
  final Widget child;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) => Container(
        width: double.infinity,
        padding: padding,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: Palette.panel,
          borderRadius: BorderRadius.circular(14),
          border: const Border(top: BorderSide(color: Color(0x0FFFFFFF))),
        ),
        child: child,
      );
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text, {required this.icon, required this.color, this.inline = false});
  final String text;
  final IconData icon;
  final Color color;
  final bool inline;

  @override
  Widget build(BuildContext context) => Padding(
        padding: EdgeInsets.only(bottom: inline ? 0 : 10, left: inline ? 0 : 2),
        child: Row(children: [
          Icon(icon, color: color, size: 18),
          const SizedBox(width: 8),
          Flexible(
            child: Text(text, overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800, letterSpacing: -0.2)),
          ),
        ]),
      );
}

/// Bar that grows from 0 on mount and retargets smoothly.
class _Bar extends StatelessWidget {
  const _Bar({required this.frac, required this.color, this.height = 8});
  final double frac;
  final Color color;
  final double height;

  @override
  Widget build(BuildContext context) => ClipRRect(
        borderRadius: BorderRadius.circular(height / 2),
        child: TweenAnimationBuilder<double>(
          tween: Tween(begin: 0, end: frac.clamp(0, 1).toDouble()),
          duration: reduceMotion(context) ? Duration.zero : const Duration(milliseconds: 420),
          curve: _easeOut,
          builder: (_, v, _) => LinearProgressIndicator(value: v, minHeight: height, color: color, backgroundColor: Palette.panelHi),
        ),
      );
}

/// Two-option switch with a sliding thumb.
class _Segmented extends StatelessWidget {
  const _Segmented({required this.left, required this.right, required this.leftSelected, required this.onChanged});
  final String left, right;
  final bool leftSelected;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    Widget label(String t, bool sel, bool isLeft) => Expanded(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => onChanged(isLeft),
            child: Center(
              child: AnimatedDefaultTextStyle(
                duration: const Duration(milliseconds: 160),
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: sel ? FontWeight.w700 : FontWeight.w500,
                  color: sel ? Palette.text : Palette.muted,
                ),
                child: Text(t),
              ),
            ),
          ),
        );
    return Container(
      height: 40,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(color: Palette.panel, borderRadius: BorderRadius.circular(11)),
      child: Stack(children: [
        AnimatedAlign(
          alignment: leftSelected ? Alignment.centerLeft : Alignment.centerRight,
          duration: const Duration(milliseconds: 220),
          curve: _easeOut,
          child: FractionallySizedBox(
            widthFactor: 0.5,
            heightFactor: 1,
            child: Container(
              decoration: BoxDecoration(color: Palette.panelHi, borderRadius: BorderRadius.circular(8)),
            ),
          ),
        ),
        Row(children: [label(left, leftSelected, true), label(right, !leftSelected, false)]),
      ]),
    );
  }
}

/// Accuracy as a ring that fills on first show.
class _AccuracyRing extends StatelessWidget {
  const _AccuracyRing({required this.value, required this.size});
  final double? value;
  final double size;

  @override
  Widget build(BuildContext context) {
    final v = value;
    final color = v == null ? Palette.muted : Palette.accuracy(v);
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: (v ?? 0) / 100),
      duration: reduceMotion(context) ? Duration.zero : const Duration(milliseconds: 700),
      curve: _easeOut,
      builder: (_, t, _) => SizedBox(
        width: size,
        height: size,
        child: CustomPaint(
          painter: _RingPainter(frac: t, color: color, stroke: size * 0.085),
          child: Center(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Text(v == null ? '–' : (t * 100).toStringAsFixed(1),
                  style: TextStyle(
                      fontSize: size * 0.24,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.5,
                      color: color,
                      fontFeatures: const [FontFeature.tabularFigures()])),
              Text('accuracy', style: TextStyle(fontSize: size * 0.1, color: Palette.muted)),
            ]),
          ),
        ),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  _RingPainter({required this.frac, required this.color, required this.stroke});
  final double frac, stroke;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset(stroke / 2, stroke / 2) & Size(size.width - stroke, size.height - stroke);
    final base = Paint()
      ..color = Palette.panelHi
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke;
    final arc = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = stroke;
    canvas.drawArc(rect, 0, math.pi * 2, false, base);
    if (frac > 0) canvas.drawArc(rect, -math.pi / 2, math.pi * 2 * frac, false, arc);
  }

  @override
  bool shouldRepaint(_RingPainter old) => old.frac != frac || old.color != color;
}
