import 'package:chess_core/chess_core.dart';
import 'package:flutter/material.dart';

import '../app_state.dart';
import 'theme.dart';

/// Account metrics across all imported games: which openings work, where points leak, and trends.
class DeepAnalysisPage extends StatefulWidget {
  const DeepAnalysisPage({super.key});

  @override
  State<DeepAnalysisPage> createState() => _DeepAnalysisPageState();
}

enum _Sort { games, score, accuracy, trend }

class _DeepAnalysisPageState extends State<DeepAnalysisPage> {
  Metrics? _data;
  String? _error;
  bool _loading = false;
  bool _started = false;

  String? _site, _timeClass, _color;
  int? _sinceDays;
  int _minGames = 5;
  _Sort _sort = _Sort.games;
  bool _showWhite = true, _showBlack = true;

  /// Narrow screen: smaller type, tighter gaps, filters in one swipeable row.
  bool _phone = false;
  double get _gap => _phone ? 18 : 28;

  HubClient get _hub => AppScope.of(context).hub;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) {
      _started = true;
      _load();
    }
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final d = await _hub.metrics(
          site: _site, timeClass: _timeClass, color: _color, sinceDays: _sinceDays, minGames: _minGames);
      if (mounted) setState(() { _data = d; _error = null; _loading = false; });
    } catch (e) {
      if (mounted) setState(() { _error = '$e'; _loading = false; });
    }
  }

  void _filter(VoidCallback change) {
    setState(change);
    _load();
  }

  @override
  Widget build(BuildContext context) {
    if (_error != null && _data == null) {
      return ErrorCard(error: _error!, onRetry: _load);
    }
    final d = _data;
    if (d == null) return const Center(child: CircularProgressIndicator());
    return LayoutBuilder(builder: (context, c) {
      final wide = c.maxWidth >= 760;
      _phone = c.maxWidth < 600;
      final pad = wide ? 28.0 : 14.0;
      return RefreshIndicator(
        onRefresh: _load,
        child: ListView(padding: EdgeInsets.fromLTRB(pad, wide ? 24 : 12, pad, 40), children: [
          Reveal(
            child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
              Expanded(
                child: ShellTitle.large(context) ??
                    Text('Deep analysis',
                        style: TextStyle(fontSize: _phone ? 22 : 28, fontWeight: FontWeight.w800, letterSpacing: -0.5)),
              ),
              AnimatedOpacity(
                opacity: _loading ? 1 : 0,
                duration: const Duration(milliseconds: 150),
                child: const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
              ),
            ]),
          ),
          SizedBox(height: _phone ? 10 : 14),
          Reveal(index: 1, child: _filters(wide)),
          SizedBox(height: _phone ? 14 : 18),
          // Dim stale numbers while a filter reloads, so the change reads as one update.
          AnimatedOpacity(
            opacity: _loading ? 0.55 : 1,
            duration: const Duration(milliseconds: 150),
            curve: const Cubic(0.23, 1, 0.32, 1),
            child: d.total == null
                ? const Padding(
                    padding: EdgeInsets.only(top: 40),
                    child: Center(
                      child: Text('No games match these filters.', style: TextStyle(color: Palette.muted)),
                    ),
                  )
                : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Reveal(index: 2, child: _summary(d, wide)),
                    SizedBox(height: _gap),
                    Reveal(index: 3, child: _openingsSection(d, wide)),
                    SizedBox(height: _gap),
                    Reveal(index: 4, child: _twoUp(wide, _phases(d), _mistakes(d))),
                    SizedBox(height: _gap),
                    Reveal(
                      index: 5,
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        _heading(Icons.tune_rounded, 'By context'),
                        _twoUp(wide, _groupCard('Time control', d.byTimeClass), _groupCard('Color', d.byColor)),
                        const SizedBox(height: 14),
                        _groupCard('Platform', d.bySite),
                      ]),
                    ),
                    SizedBox(height: _gap),
                    Reveal(index: 6, child: _trends(d)),
                    SizedBox(height: _gap),
                    if (d.time != null && d.time!.games > 0) ...[
                      Reveal(index: 7, child: _timeSection(d.time!, wide)),
                      SizedBox(height: _gap),
                    ],
                    Reveal(index: 8, child: _gambits(d)),
                  ]),
          ),
        ]),
      );
    });
  }

  // ---------- filters ----------

  Widget _filters(bool wide) {
    Widget seg<T>(String label, List<(String, T?)> opts, T? value, void Function(T?) set) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(label.toUpperCase(),
                style: const TextStyle(color: Palette.muted, fontSize: 10, fontWeight: FontWeight.w700, letterSpacing: 0.8)),
            const SizedBox(height: 5),
            Container(
              padding: const EdgeInsets.all(3),
              decoration: BoxDecoration(color: Palette.bg, borderRadius: BorderRadius.circular(9)),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                for (final (text, v) in opts)
                  Pressable(
                    scale: 0.95,
                    onTap: () => _filter(() => set(v)),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 150),
                      curve: Curves.ease,
                      padding: EdgeInsets.symmetric(horizontal: _phone ? 9 : 11, vertical: 6),
                      decoration: BoxDecoration(
                        color: value == v ? Palette.panelHi : Colors.transparent,
                        borderRadius: BorderRadius.circular(7),
                      ),
                      child: AnimatedDefaultTextStyle(
                        duration: const Duration(milliseconds: 150),
                        style: TextStyle(
                          fontSize: _phone ? 12 : 12.5,
                          fontFamily: 'Segoe UI',
                          fontWeight: value == v ? FontWeight.w700 : FontWeight.w500,
                          color: value == v ? Palette.text : Palette.muted,
                        ),
                        child: Text(text),
                      ),
                    ),
                  ),
              ]),
            ),
          ],
        );
    final groups = <Widget>[
        seg<String>('Site', const [('All', null), ('Chess.com', 'chesscom'), ('Lichess', 'lichess')], _site,
            (v) => _site = v),
        seg<String>('Time', const [('All', null), ('Bullet', 'bullet'), ('Blitz', 'blitz'), ('Rapid', 'rapid')],
            _timeClass, (v) => _timeClass = v),
        seg<String>('Color', const [('Both', null), ('White', 'white'), ('Black', 'black')], _color,
            (v) => _color = v),
        seg<int>('Period', const [('All time', null), ('30d', 30), ('90d', 90), ('1y', 365)], _sinceDays,
            (v) => _sinceDays = v),
        seg<int>('Min games', const [('3', 3), ('5', 5), ('10', 10), ('20', 20)], _minGames,
            (v) => _minGames = v ?? 5),
    ];
    if (_phone) {
      // One swipeable row instead of five wrapped rows eating half the screen.
      return SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, spacing: 14, children: groups),
      );
    }
    return Panel(
      padding: EdgeInsets.symmetric(horizontal: wide ? 16 : 12, vertical: 12),
      child: Wrap(spacing: 20, runSpacing: 12, children: groups),
    );
  }

  // ---------- summary ----------

  Widget _summary(Metrics d, bool wide) {
    final t = d.total!;
    final hero = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Text('SCORE', style: TextStyle(color: Palette.muted, fontSize: 10, fontWeight: FontWeight.w700, letterSpacing: 0.8)),
      TweenAnimationBuilder<double>(
        tween: Tween(end: t.score),
        duration: const Duration(milliseconds: 280),
        curve: const Cubic(0.23, 1, 0.32, 1),
        builder: (_, v, __) => Text('${v.toStringAsFixed(1)}%',
            style: TextStyle(
                fontSize: _phone ? 34 : 44,
                height: 1.1,
                fontWeight: FontWeight.w800,
                letterSpacing: -1,
                fontFeatures: const [FontFeature.tabularFigures()],
                color: _scoreColor(t.score))),
      ),
      const SizedBox(height: 10),
      _wdlStrip(t, _phone ? 8 : 10),
      const SizedBox(height: 6),
      Text('${t.games} games · ${t.wins} won · ${t.draws} drawn · ${t.losses} lost',
          style: const TextStyle(color: Palette.muted, fontSize: 12)),
    ]);
    final stats = <Widget>[
      if (t.siteAccuracy != null)
        _stat(t.siteAccuracy!.toStringAsFixed(1), 'Site accuracy', Palette.accuracy(t.siteAccuracy!)),
      if (t.accuracy != null)
        _stat(t.accuracy!.toStringAsFixed(1), 'Review accuracy · ${t.reviewed} games', Palette.accuracy(t.accuracy!)),
      if (t.ep10 != null) _stat('${t.ep10!.toStringAsFixed(0)}%', 'Expected score at move 10', Palette.text),
    ];
    return Panel(
      padding: EdgeInsets.all(_phone ? 14 : 20),
      child: wide
          ? Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
              Expanded(flex: 5, child: hero),
              if (stats.isNotEmpty) ...[
                Container(width: 1, height: 96, margin: const EdgeInsets.symmetric(horizontal: 24), color: Palette.line),
                Expanded(flex: 6, child: Row(children: [for (final s in stats) Expanded(child: s)])),
              ],
            ])
          : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              hero,
              if (stats.isNotEmpty) ...[
                const Divider(height: 22, color: Palette.line),
                Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  for (final s in stats) Expanded(child: s),
                ]),
              ],
            ]),
    );
  }

  Widget _stat(String value, String label, Color color) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(value,
            style: TextStyle(
                fontSize: _phone ? 20 : 26,
                fontWeight: FontWeight.w800,
                fontFeatures: const [FontFeature.tabularFigures()],
                color: color)),
        const SizedBox(height: 2),
        Text(label, style: TextStyle(fontSize: _phone ? 11 : 12, color: Palette.muted)),
      ]);

  Widget _wdlStrip(MetricRow r, double h) => ClipRRect(
        borderRadius: BorderRadius.circular(h / 2),
        child: SizedBox(
          height: h,
          child: Row(spacing: 2, children: [
            if (r.wins > 0) Expanded(flex: r.wins, child: const ColoredBox(color: Palette.win)),
            if (r.draws > 0) Expanded(flex: r.draws, child: const ColoredBox(color: Palette.draw)),
            if (r.losses > 0) Expanded(flex: r.losses, child: const ColoredBox(color: Palette.loss)),
          ]),
        ),
      );

  // ---------- openings ----------

  Widget _openingsSection(Metrics d, bool wide) {
    var rows = [
      for (final r in d.openings)
        if ((r.color == 'white' && _showWhite) || (r.color == 'black' && _showBlack)) r,
    ];
    int cmp(MetricRow a, MetricRow b) => switch (_sort) {
          _Sort.games => b.games.compareTo(a.games),
          _Sort.score => b.score.compareTo(a.score),
          _Sort.accuracy => (b.accuracy ?? b.siteAccuracy ?? -1).compareTo(a.accuracy ?? a.siteAccuracy ?? -1),
          _Sort.trend => (b.trend ?? -999).compareTo(a.trend ?? -999),
        };
    rows = [...rows]..sort(cmp);
    final byScore = [...rows]..sort((a, b) => b.score.compareTo(a.score));
    final best = byScore.take(3).where((r) => r.score >= 50).toList();
    final worst = byScore.reversed.take(3).where((r) => r.score < 50 && !best.contains(r)).toList();

    Widget head(String label, _Sort s, double w) => SizedBox(
          width: w,
          child: Pressable(
            scale: 0.95,
            onTap: () => setState(() => _sort = s),
            child: Row(mainAxisAlignment: MainAxisAlignment.end, children: [
              AnimatedOpacity(
                opacity: _sort == s ? 1 : 0,
                duration: const Duration(milliseconds: 150),
                child: const Icon(Icons.arrow_downward_rounded, size: 11, color: Palette.accent),
              ),
              Text(label,
                  style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: _sort == s ? Palette.accent : Palette.muted)),
            ]),
          ),
        );

    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Expanded(child: _heading(Icons.account_tree_rounded, 'Openings', pad: false)),
        FilterChip(
          label: const Text('White', style: TextStyle(fontSize: 12)),
          selected: _showWhite,
          visualDensity: VisualDensity.compact,
          onSelected: (v) => setState(() => _showWhite = v),
        ),
        const SizedBox(width: 6),
        FilterChip(
          label: const Text('Black', style: TextStyle(fontSize: 12)),
          selected: _showBlack,
          visualDensity: VisualDensity.compact,
          onSelected: (v) => setState(() => _showBlack = v),
        ),
      ]),
      const SizedBox(height: 10),
      if (best.isNotEmpty || worst.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: _phone
              ? SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(spacing: 8, children: [
                    for (final r in best) _callout(r, Palette.win, 'Good at'),
                    for (final r in worst) _callout(r, Palette.loss, 'Struggling'),
                  ]),
                )
              : Wrap(spacing: 10, runSpacing: 10, children: [
                  for (final r in best) _callout(r, Palette.win, 'Good at'),
                  for (final r in worst) _callout(r, Palette.loss, 'Struggling'),
                ]),
        ),
      _card(rows.isEmpty
          ? Text('No opening has ${d.minGames}+ games with these filters.',
              style: const TextStyle(color: Palette.muted))
          : Column(children: [
              Row(children: [
                const Expanded(child: Text('Opening', style: TextStyle(fontSize: 12, color: Palette.muted))),
                head(_phone ? 'G' : 'Games', _Sort.games, _phone ? 34 : 54),
                if (wide) const SizedBox(width: 96, child: Text('W / D / L', textAlign: TextAlign.right, style: TextStyle(fontSize: 12, color: Palette.muted))),
                head('Score', _Sort.score, _phone ? 50 : 56),
                if (wide) head('Acc', _Sort.accuracy, 48),
                head('Trend', _Sort.trend, _phone ? 48 : 56),
              ]),
              const Divider(height: 16, color: Palette.line),
              for (final r in rows) _openingRow(r, wide),
            ])),
      const Padding(
        padding: EdgeInsets.only(top: 6),
        child: Text(
          'Trend: score of the recent half of games minus the earlier half. Accuracy is from reviewed games, '
          'else the site\'s own figure (shown dimmer).',
          style: TextStyle(color: Palette.muted, fontSize: 11),
        ),
      ),
    ]);
  }

  Widget _openingRow(MetricRow r, bool wide) => _HoverRow(child: _openingRowBody(r, wide));

  Widget _openingRowBody(MetricRow r, bool wide) {
    final acc = r.accuracy ?? r.siteAccuracy;
    final trend = r.trend;
    return Padding(
      padding: EdgeInsets.symmetric(vertical: _phone ? 6 : 7, horizontal: _phone ? 2 : 6),
      child: Row(children: [
        Icon(Icons.circle, size: 10, color: r.color == 'white' ? Palette.text : Palette.muted.withValues(alpha: 0.45)),
        const SizedBox(width: 8),
        Expanded(child: Text(r.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: _phone ? 13.5 : null))),
        SizedBox(width: _phone ? 34 : 54, child: Text('${r.games}', textAlign: TextAlign.right, style: const TextStyle(color: Palette.muted, fontSize: 13))),
        if (wide) SizedBox(width: 96, child: _wdlBar(r)),
        SizedBox(
            width: _phone ? 50 : 56,
            child: Text('${r.score.toStringAsFixed(0)}%',
                textAlign: TextAlign.right,
                style: TextStyle(fontWeight: FontWeight.w700, color: _scoreColor(r.score)))),
        if (wide)
          SizedBox(
              width: 48,
              child: Text(acc == null ? '–' : acc.toStringAsFixed(0),
                  textAlign: TextAlign.right,
                  style: TextStyle(
                      fontSize: 13,
                      color: acc == null
                          ? Palette.muted
                          : Palette.accuracy(acc).withValues(alpha: r.accuracy != null ? 1 : 0.55)))),
        SizedBox(
            width: _phone ? 48 : 56,
            child: Text(trend == null ? '–' : '${trend >= 0 ? '+' : ''}${trend.toStringAsFixed(0)}',
                textAlign: TextAlign.right,
                style: TextStyle(
                    fontSize: 13,
                    color: trend == null ? Palette.muted : (trend >= 0 ? Palette.win : Palette.loss)))),
      ]),
    );
  }

  Widget _wdlBar(MetricRow r) => Padding(padding: const EdgeInsets.only(left: 12), child: _wdlStrip(r, 8));

  Widget _callout(MetricRow r, Color color, String label) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        decoration: BoxDecoration(
          color: Palette.panel,
          borderRadius: BorderRadius.circular(10),
          border: Border(left: BorderSide(color: color, width: 3)),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label, style: TextStyle(fontSize: 11, color: color, fontWeight: FontWeight.w700)),
          Text('${r.name} (${r.color})', style: const TextStyle(fontWeight: FontWeight.w700)),
          Text('${r.score.toStringAsFixed(0)}% over ${r.games} games',
              style: const TextStyle(fontSize: 12, color: Palette.muted)),
        ]),
      );

  // ---------- phases and mistakes ----------

  Widget _phases(Metrics d) => _card(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Accuracy by phase', style: TextStyle(fontWeight: FontWeight.w800, fontSize: _phone ? 15 : 16)),
        Text('${d.mistakes.reviewed} reviewed games', style: const TextStyle(color: Palette.muted, fontSize: 12)),
        const SizedBox(height: 12),
        if (d.mistakes.reviewed == 0) const Text('Review some games first.', style: TextStyle(color: Palette.muted)),
        for (final p in d.phases)
          if (p.accuracy != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Expanded(child: Text(_cap(p.phase))),
                  Text(p.accuracy!.toStringAsFixed(1),
                      style: TextStyle(fontWeight: FontWeight.w800, color: Palette.accuracy(p.accuracy!))),
                ]),
                const SizedBox(height: 4),
                _bar(p.accuracy! / 100, Palette.accuracy(p.accuracy!)),
                const SizedBox(height: 2),
                Text('${p.bigErrorsPer100!.toStringAsFixed(1)} mistakes, blunders or misses per 100 moves',
                    style: const TextStyle(fontSize: 11, color: Palette.muted)),
              ]),
            ),
      ]));

  Widget _mistakes(Metrics d) {
    const rows = [
      ('blunder', 'Blunders', Palette.loss),
      ('mistake', 'Mistakes', Color(0xFFF2994A)),
      ('miss', 'Misses', Color(0xFFF2C14E)),
      ('inaccuracy', 'Inaccuracies', Palette.muted),
      ('great', 'Great moves', Palette.win),
      ('brilliant', 'Brilliant moves', Color(0xFF26C2A3)),
    ];
    final maxV = d.mistakes.perGame.values.fold<double>(0.1, (a, b) => b > a ? b : a);
    return _card(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('Per game', style: TextStyle(fontWeight: FontWeight.w800, fontSize: _phone ? 15 : 16)),
      const Text('Average count in reviewed games', style: TextStyle(color: Palette.muted, fontSize: 12)),
      const SizedBox(height: 12),
      for (final (key, label, color) in rows)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Row(children: [
            SizedBox(width: _phone ? 92 : 110, child: Text(label, style: const TextStyle(fontSize: 13))),
            Expanded(child: _bar((d.mistakes.perGame[key] ?? 0) / maxV, color)),
            SizedBox(
                width: 44,
                child: Text((d.mistakes.perGame[key] ?? 0).toStringAsFixed(2),
                    textAlign: TextAlign.right, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700))),
          ]),
        ),
    ]));
  }

  // ---------- contexts ----------

  Widget _groupCard(String title, List<MetricRow> rows) => _card(Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: TextStyle(fontWeight: FontWeight.w800, fontSize: _phone ? 15 : 16)),
          const SizedBox(height: 10),
          if (rows.isEmpty) const Text('No data.', style: TextStyle(color: Palette.muted)),
          for (final r in rows)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 5),
              child: Row(children: [
                Expanded(child: Text(_label(r.name))),
                Text('${r.games} games', style: const TextStyle(color: Palette.muted, fontSize: 12)),
                const SizedBox(width: 12),
                SizedBox(
                    width: 48,
                    child: Text('${r.score.toStringAsFixed(0)}%',
                        textAlign: TextAlign.right,
                        style: TextStyle(fontWeight: FontWeight.w700, color: _scoreColor(r.score)))),
              ]),
            ),
        ],
      ));

  // ---------- trends ----------

  Widget _trends(Metrics d) {
    final months = d.monthly.length > 12 ? d.monthly.sublist(d.monthly.length - 12) : d.monthly;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      _heading(Icons.show_chart_rounded, 'Trend by month'),
      _card(months.length < 2
          ? const Text('Needs at least two months of games.', style: TextStyle(color: Palette.muted))
          : Column(children: [
              SizedBox(
                height: _phone ? 110 : 130,
                child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                  for (final m in months)
                    Expanded(
                      child: Tooltip(
                        message: '${m.month}: ${m.score.toStringAsFixed(0)}% over ${m.games} games'
                            '${m.elo != null ? ', rating ~${m.elo}' : ''}',
                        child: Column(mainAxisAlignment: MainAxisAlignment.end, children: [
                          Text(m.score.toStringAsFixed(0), style: const TextStyle(fontSize: 10, color: Palette.muted)),
                          const SizedBox(height: 3),
                          Container(
                            height: (m.score / 100 * 90).clamp(2, 90).toDouble(),
                            margin: const EdgeInsets.symmetric(horizontal: 3),
                            decoration: BoxDecoration(
                                color: _scoreColor(m.score), borderRadius: BorderRadius.circular(3)),
                          ),
                        ]),
                      ),
                    ),
                ]),
              ),
              const SizedBox(height: 6),
              Row(children: [
                for (final m in months)
                  Expanded(
                    child: Column(children: [
                      Text(m.month!.substring(5), textAlign: TextAlign.center, style: const TextStyle(fontSize: 10, color: Palette.muted)),
                      Text(m.elo?.toString() ?? '', textAlign: TextAlign.center, style: const TextStyle(fontSize: 9, color: Palette.muted)),
                    ]),
                  ),
              ]),
              const SizedBox(height: 4),
              const Text('Bars: score % per month. Under each month: average rating.',
                  style: TextStyle(fontSize: 11, color: Palette.muted)),
            ])),
    ]);
  }

  // ---------- time pressure ----------

  Widget _timeSection(TimeMetrics t, bool wide) {
    final flagShare = t.losses == 0 ? 0.0 : 100 * t.flagLosses / t.losses;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      _heading(Icons.timer_outlined, 'Time pressure'),
      _twoUp(wide, _clockCard(t, flagShare), _pressureCard(t)),
      if (t.byTimeClass.length > 1) ...[
        const SizedBox(height: 14),
        _card(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('By time control', style: TextStyle(fontWeight: FontWeight.w800, fontSize: _phone ? 15 : 16)),
          const SizedBox(height: 10),
          Row(children: const [
            Expanded(child: SizedBox()),
            SizedBox(width: 64, child: Text('Flagged', textAlign: TextAlign.right, style: TextStyle(color: Palette.muted, fontSize: 11))),
            SizedBox(width: 74, child: Text('In trouble', textAlign: TextAlign.right, style: TextStyle(color: Palette.muted, fontSize: 11))),
            SizedBox(width: 74, child: Text('Left at 30', textAlign: TextAlign.right, style: TextStyle(color: Palette.muted, fontSize: 11))),
          ]),
          for (final r in t.byTimeClass)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 5),
              child: Row(children: [
                Expanded(child: Text('${_label(r.name)} · ${r.games}', overflow: TextOverflow.ellipsis)),
                SizedBox(
                    width: 64,
                    child: Text('${r.flagLosses}',
                        textAlign: TextAlign.right,
                        style: TextStyle(fontWeight: FontWeight.w700, color: r.flagLosses > 0 ? Palette.loss : Palette.text))),
                SizedBox(
                    width: 74,
                    child: Text('${r.troublePct.toStringAsFixed(0)}%',
                        textAlign: TextAlign.right, style: const TextStyle(fontWeight: FontWeight.w700))),
                SizedBox(
                    width: 74,
                    child: Text(r.left30 == null ? '–' : '${r.left30!.toStringAsFixed(0)}%',
                        textAlign: TextAlign.right, style: const TextStyle(fontWeight: FontWeight.w700))),
              ]),
            ),
          const SizedBox(height: 4),
          const Text('Flagged: losses on time. In trouble: games where your clock fell under 10%.',
              style: TextStyle(fontSize: 11, color: Palette.muted)),
        ])),
      ],
    ]);
  }

  Widget _clockCard(TimeMetrics t, double flagShare) {
    Color leftColor(double pct) => pct >= 40 ? Palette.win : (pct >= 20 ? Palette.gold : Palette.loss);
    return _card(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('Clock left', style: TextStyle(fontWeight: FontWeight.w800, fontSize: _phone ? 15 : 16)),
      Text('${t.games} timed games, share of the starting clock', style: const TextStyle(color: Palette.muted, fontSize: 12)),
      const SizedBox(height: 12),
      for (final e in t.leftAt.entries)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Row(children: [
            SizedBox(width: _phone ? 70 : 80, child: Text('Move ${e.key}', style: const TextStyle(fontSize: 13))),
            Expanded(child: _bar(e.value / 100, leftColor(e.value))),
            SizedBox(
                width: 44,
                child: Text('${e.value.toStringAsFixed(0)}%',
                    textAlign: TextAlign.right, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700))),
          ]),
        ),
      const Divider(height: 20, color: Palette.line),
      Row(children: [
        Expanded(child: _stat('${t.flagLosses}', 'losses on time', t.flagLosses > 0 ? Palette.loss : Palette.text)),
        Expanded(child: _stat('${flagShare.toStringAsFixed(0)}%', 'of all losses', Palette.text)),
        Expanded(child: _stat('${t.flagWins}', 'wins on time', Palette.win)),
      ]),
    ]));
  }

  Widget _pressureCard(TimeMetrics t) {
    final low = t.errors['low'], normal = t.errors['normal'], fast = t.errors['fast'], slow = t.errors['slow'];
    Widget rate(String label, ErrorRate? r) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(children: [
            Expanded(child: Text(label, style: const TextStyle(fontSize: 13))),
            Text('${r?.moves ?? 0} moves', style: const TextStyle(color: Palette.muted, fontSize: 12)),
            SizedBox(
                width: 56,
                child: Text(r?.per100 == null ? '–' : r!.per100!.toStringAsFixed(1),
                    textAlign: TextAlign.right, style: const TextStyle(fontWeight: FontWeight.w800))),
          ]),
        );
    return _card(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('Under pressure', style: TextStyle(fontWeight: FontWeight.w800, fontSize: _phone ? 15 : 16)),
      const Text('Score when your clock fell under 10%', style: TextStyle(color: Palette.muted, fontSize: 12)),
      const SizedBox(height: 10),
      Row(children: [
        if (t.troubleScore != null)
          Expanded(
              child: _stat('${t.troubleScore!.toStringAsFixed(0)}%', 'in trouble · ${t.troubleGames} games',
                  _scoreColor(t.troubleScore!))),
        if (t.calmScore != null)
          Expanded(
              child: _stat('${t.calmScore!.toStringAsFixed(0)}%', 'no trouble · ${t.calmGames} games',
                  _scoreColor(t.calmScore!))),
      ]),
      const Divider(height: 20, color: Palette.line),
      Text('Errors per 100 moves · ${t.reviewed} reviewed games',
          style: const TextStyle(color: Palette.muted, fontSize: 12)),
      const SizedBox(height: 4),
      if (t.reviewed == 0)
        const Text('Review some games to see errors by clock.', style: TextStyle(color: Palette.muted))
      else ...[
        rate('Clock under 10%', low),
        rate('Clock fine', normal),
        rate('Snap moves (under 2 s)', fast),
        rate('Thought moves', slow),
      ],
    ]));
  }

  // ---------- gambits ----------

  Widget _gambits(Metrics d) {
    final g = d.gambit, o = d.nonGambit;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      _heading(Icons.local_fire_department_rounded, 'Gambits'),
      _card(g == null
          ? const Text('No gambit games with these filters.', style: TextStyle(color: Palette.muted))
          : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Expanded(child: _versus('Gambit games', g)),
                if (o != null) Expanded(child: _versus('Everything else', o)),
              ]),
              if (d.gambitOpenings.isNotEmpty) ...[
                const Divider(height: 24, color: Palette.line),
                for (final r in d.gambitOpenings)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(children: [
                      Expanded(child: Text('${r.name} (${r.color})', overflow: TextOverflow.ellipsis)),
                      Text('${r.games} games', style: const TextStyle(color: Palette.muted, fontSize: 12)),
                      SizedBox(
                          width: 52,
                          child: Text('${r.score.toStringAsFixed(0)}%',
                              textAlign: TextAlign.right,
                              style: TextStyle(fontWeight: FontWeight.w700, color: _scoreColor(r.score)))),
                    ]),
                  ),
              ],
            ])),
    ]);
  }

  Widget _versus(String title, MetricRow r) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title, style: const TextStyle(color: Palette.muted, fontSize: 12)),
        Text('${r.score.toStringAsFixed(1)}%',
            style: TextStyle(fontSize: _phone ? 22 : 26, fontWeight: FontWeight.w800, color: _scoreColor(r.score))),
        Text('${r.games} games · ${r.wins}-${r.draws}-${r.losses}',
            style: const TextStyle(color: Palette.muted, fontSize: 12)),
        if (r.ep10 != null)
          Text('Move 10 expected score ${r.ep10!.toStringAsFixed(0)}%',
              style: const TextStyle(color: Palette.muted, fontSize: 12)),
      ]);

  // ---------- helpers ----------

  // (hover row lives at file end)

  Color _scoreColor(double s) => s >= 55 ? Palette.win : (s >= 47 ? Palette.gold : Palette.loss);

  String _cap(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

  String _label(String s) => switch (s) { 'chesscom' => 'Chess.com', 'lichess' => 'Lichess', _ => _cap(s) };

  /// Bar that grows from 0 on mount and retargets smoothly when a filter changes the value.
  Widget _bar(double frac, Color color) => ClipRRect(
        borderRadius: BorderRadius.circular(4),
        child: TweenAnimationBuilder<double>(
          tween: Tween(end: frac.clamp(0, 1).toDouble()),
          duration: reduceMotion(context) ? Duration.zero : const Duration(milliseconds: 280),
          curve: const Cubic(0.23, 1, 0.32, 1),
          builder: (_, v, __) => LinearProgressIndicator(
            value: v,
            minHeight: 8,
            color: color,
            backgroundColor: Palette.panelHi,
          ),
        ),
      );

  Widget _twoUp(bool wide, Widget a, Widget b) => wide
      ? Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: a),
          const SizedBox(width: 14),
          Expanded(child: b),
        ])
      : Column(children: [a, const SizedBox(height: 14), b]);

  Widget _card(Widget child) =>
      SizedBox(width: double.infinity, child: Panel(padding: EdgeInsets.all(_phone ? 12 : 16), child: child));

  Widget _heading(IconData icon, String title, {bool pad = true}) => Padding(
        padding: EdgeInsets.only(bottom: pad ? 10 : 0),
        child: Row(children: [
          Icon(icon, color: Palette.accent, size: _phone ? 18 : 20),
          const SizedBox(width: 8),
          Text(title, style: TextStyle(fontSize: _phone ? 15 : 17, fontWeight: FontWeight.w800)),
        ]),
      );
}

/// Table row with a hover wash. Desktop pointers only; touch never triggers it.
class _HoverRow extends StatefulWidget {
  const _HoverRow({required this.child});
  final Widget child;

  @override
  State<_HoverRow> createState() => _HoverRowState();
}

class _HoverRowState extends State<_HoverRow> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) => MouseRegion(
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          decoration: BoxDecoration(
            color: _hover ? Palette.panelHi : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
          ),
          child: widget.child,
        ),
      );
}
