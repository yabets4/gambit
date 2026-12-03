import 'dart:async';

import 'package:chess_core/chess_core.dart';
import 'package:flutter/material.dart';

import '../app_state.dart';
import 'game_insight_sheet.dart';
import 'journal_page.dart';
import 'review_page.dart';
import 'settings_page.dart';
import 'desktop_ui.dart';
import 'theme.dart';

class GamesPage extends StatefulWidget {
  const GamesPage({super.key});

  @override
  State<GamesPage> createState() => _GamesPageState();
}

class _GamesPageState extends State<GamesPage> {
  static const _pageSize = 40;
  final _games = <GameSummary>[];
  int _total = 0;
  GameStats? _stats;
  bool _loading = false;
  DateTime? _introUntil;
  String? _error;
  HubStatus? _status;
  List<HubJob> _activeJobs = const [];
  Timer? _poll;
  String? _site;
  String? _timeClass;
  String? _opening;
  List<({String name, int games})> _openings = const [];

  HubClient get _hub => AppScope.of(context).hub;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_games.isEmpty && !_loading && _error == null) _refresh();
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  Future<void> _refresh() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final status = await _hub.status();
      final page = await _hub.games(limit: _pageSize, site: _site, timeClass: _timeClass, opening: _opening);
      final openings = await _hub.gameOpenings().catchError((_) => _openings);
      if (!mounted) return;
      setState(() {
        _openings = openings;
        _status = status;
        _total = page.total;
        _stats = page.stats;
        _games
          ..clear()
          ..addAll(page.games);
      });
      await _checkJobs();
    } catch (e) {
      // Phone with saved games: a timeout is not worth a card, the list shown is the offline copy.
      final quiet = AppState.isPhone && isConnectionError(e) && _games.isNotEmpty;
      if (mounted && !quiet) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _loadMore() async {
    final page = await _hub.games(
      limit: _pageSize,
      offset: _games.length,
      site: _site,
      timeClass: _timeClass,
      opening: _opening,
    );
    setState(() => _games.addAll(page.games));
  }

  Future<void> _checkJobs() async {
    final List<HubJob> jobs;
    try {
      jobs = await _hub.jobs(limit: 50);
    } catch (e) {
      // Job progress lives on the PC only; while it is unreachable just show no running jobs.
      if (!isConnectionError(e)) rethrow;
      _poll?.cancel();
      _poll = null;
      if (mounted && _activeJobs.isNotEmpty) setState(() => _activeJobs = const []);
      return;
    }
    final active = jobs.where((j) => j.active).toList();
    final wasActive = _activeJobs.isNotEmpty;
    if (!mounted) return;
    // Tell the user when a coach course job ends, so a failure is never silent.
    for (final prev in _activeJobs.where((p) => p.kind == 'build_course' && !active.any((a) => a.id == p.id))) {
      final end = jobs.where((j) => j.id == prev.id).firstOrNull;
      if (end == null) continue;
      final name = end.gameId ?? 'course';
      final text = end.status == 'done'
          ? 'Course ready: $name. Find it on the Openings page.'
          : 'Course build failed: $name. ${end.message ?? end.status}';
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text), duration: const Duration(seconds: 8)));
    }
    setState(() => _activeJobs = active);
    if (active.isNotEmpty) {
      _poll ??= Timer.periodic(const Duration(seconds: 2), (_) => _checkJobs());
    } else {
      _poll?.cancel();
      _poll = null;
      if (wasActive) unawaited(_refresh());
    }
  }

  Future<void> _run(Future<void> Function() action) async {
    try {
      await action();
      await _checkJobs();
    } catch (e) {
      if (mounted) showError(context, e, doing: 'reach the PC');
    }
  }

  void _setFilter({String? site, String? timeClass, bool clearSite = false, bool clearTime = false}) {
    setState(() {
      if (clearSite || site != null) _site = site;
      if (clearTime || timeClass != null) _timeClass = timeClass;
    });
    _refresh();
  }

  /// Long-press menu on a game row.
  Future<void> _gameMenu(GameSummary g) async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Palette.panel,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.auto_awesome_rounded, color: Palette.accent),
              title: const Text('AI insight'),
              subtitle: Text(
                g.analyzed ? 'Coach reads the Stockfish review' : 'Stockfish reviews it first, then the coach reads it',
              ),
              onTap: () => Navigator.of(ctx).pop('insight'),
            ),
            ListTile(
              leading: const Icon(Icons.insights_rounded),
              title: const Text('Open review'),
              onTap: () => Navigator.of(ctx).pop('open'),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (!mounted || choice == null) return;
    if (choice == 'open') {
      await Navigator.of(context).push(MaterialPageRoute(builder: (_) => ReviewPage(gameId: g.id)));
    } else {
      await showGameInsight(context, g);
    }
    unawaited(_refresh());
  }

  Future<void> _pickOpening() async {
    final picked = await showDialog<String>(
      context: context,
      builder: (_) => _OpeningDialog(openings: _openings, current: _opening),
    );
    if (picked == null || !mounted) return;
    setState(() => _opening = picked.isEmpty ? null : picked); // '' = clear
    _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final phone = MediaQuery.sizeOf(context).width < 600;
    if (!phone) return _desktop();
    final pad = phone ? 14.0 : 28.0;
    final scroll = CustomScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      slivers: [
        SliverPadding(
          padding: EdgeInsets.fromLTRB(pad, phone ? 12 : 28, pad, 0),
          sliver: SliverList.list(
            children: [
              _header(phone),
              SizedBox(height: phone ? 14 : 20),
              if (_error != null) _errorPanel(),
              if (_stats != null) _StatsStrip(stats: _stats!, total: _total, compact: phone),
              if (_activeJobs.isNotEmpty) ...[const SizedBox(height: 12), _JobsBar(jobs: _activeJobs)],
              if (!phone) ...[const SizedBox(height: 20), _filters(), const SizedBox(height: 12)],
            ],
          ),
        ),
        // Phone: filters stay pinned under the status bar while the list scrolls beneath.
        if (phone)
          SliverPersistentHeader(
            pinned: true,
            delegate: _PinnedBar(
              height: 58,
              loading: _loading && _games.isNotEmpty,
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: pad, vertical: 10),
                child: _phoneFilters(),
              ),
            ),
          ),
        if (phone) const SliverToBoxAdapter(child: SizedBox(height: 4)),
        if (_loading && _games.isEmpty)
          const SliverFillRemaining(child: Center(child: CircularProgressIndicator()))
        else if (_games.isEmpty && _error == null)
          SliverFillRemaining(hasScrollBody: false, child: _emptyState())
        else
          SliverPadding(
            padding: EdgeInsets.fromLTRB(pad, 0, pad, phone ? 16 : 28),
            sliver: SliverList.separated(
              itemCount: _games.length + (_games.length < _total ? 1 : 0),
              separatorBuilder: (_, _) => const SizedBox(height: 6),
              itemBuilder: (context, i) {
                if (i == _games.length) {
                  return Center(
                    child: TextButton(
                      onPressed: _loadMore,
                      child: Text('Show more  ·  ${_total - _games.length} left'),
                    ),
                  );
                }
                final g = _games[i];
                // Intro stagger only for the first rows that appear; later builds (scroll, load more) stay still.
                _introUntil ??= DateTime.now().add(const Duration(milliseconds: 600));
                return Reveal(
                  index: i,
                  animate: i < 10 && DateTime.now().isBefore(_introUntil!),
                  child: _GameRow(
                    compact: phone,
                    game: g,
                    onTap: () async {
                      await Navigator.of(context).push(MaterialPageRoute(builder: (_) => ReviewPage(gameId: g.id)));
                      unawaited(_refresh());
                    },
                    onLongPress: () => _gameMenu(g),
                  ),
                );
              },
            ),
          ),
      ],
    );
    // Phone: pull down to re-sync the list (the same refresh the page runs on return from a review).
    return phone
        ? RefreshIndicator(color: Palette.accent, backgroundColor: Palette.panelHi, onRefresh: _refresh, child: scroll)
        : scroll;
  }

  // ---------------- desktop: toolbar, stat strip, table ----------------

  static const _cols = [
    ('', 0),
    ('Opponent', 5),
    ('Site', 2),
    ('Speed', 2),
    ('Opening', 6),
    ('Accuracy', 2),
    ('Date', 2),
  ];

  Widget _desktop() {
    final s = _status;
    final offline = AppScope.of(context).isOffline;
    final toolbar = PageToolbar(
      title: 'Game Review',
      status: [
        if (s != null) ...[
          StatusDot(ok: s.engineAvailable, label: 'Stockfish'),
          StatusDot(ok: s.llmRunning && s.llmModelInstalled, label: 'Coach'),
          StatusDot(ok: s.bookPositions > 0, label: 'Opening book'),
        ],
      ],
      actions: [
        ToolbarButton(
          label: 'Journal',
          icon: Icons.local_fire_department_rounded,
          iconColor: Palette.gold,
          onPressed: _openJournal,
          tooltip: 'Sacrifice journal',
        ),
        ToolbarButton(
          label: 'Review last 10',
          icon: Icons.bolt_rounded,
          onPressed: offline ? null : () => _run(() async => _hub.analyzeRecent(limit: 10)),
        ),
        ToolbarButton(
          label: 'Sync games',
          icon: Icons.sync_rounded,
          primary: true,
          tooltip: 'Download new games (F5)',
          onPressed: offline ? null : () => _run(() async => _hub.sync()),
        ),
      ],
      bottom: Row(
        children: [
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  Segmented<String?>(
                    value: _site,
                    options: const [
                      (null, 'All sites', null),
                      ('chesscom', 'chess.com', null),
                      ('lichess', 'Lichess', null),
                    ],
                    onChanged: (v) => v == null ? _setFilter(clearSite: true) : _setFilter(site: v),
                  ),
                  const SizedBox(width: 10),
                  Segmented<String?>(
                    value: _timeClass,
                    options: [
                      (null, 'All speeds', null),
                      for (final tc in const ['bullet', 'blitz', 'rapid', 'daily'])
                        (tc, tc[0].toUpperCase() + tc.substring(1), timeClassIcon(tc)),
                    ],
                    onChanged: (v) => v == null ? _setFilter(clearTime: true) : _setFilter(timeClass: v),
                  ),
                  const SizedBox(width: 10),
                  ToolbarButton(
                    label: _opening ?? 'All openings',
                    icon: Icons.account_tree_outlined,
                    iconColor: _opening != null ? Palette.accent : null,
                    onPressed: _pickOpening,
                  ),
                  if (_opening != null)
                    ToolbarButton(
                      label: '',
                      icon: Icons.close_rounded,
                      tooltip: 'Clear opening filter',
                      onPressed: () {
                        setState(() => _opening = null);
                        _refresh();
                      },
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 12),
          if (_total > 0) Text('$_total games', style: const TextStyle(color: Palette.muted, fontSize: 12)),
        ],
      ),
    );

    final list = CustomScrollView(
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
          sliver: SliverList.list(
            children: [
              if (_error != null) _errorPanel(),
              if (_stats != null) _desktopStats(_stats!),
              if (_activeJobs.isNotEmpty) ...[const SizedBox(height: 10), _JobsBar(jobs: _activeJobs)],
              const SizedBox(height: 16),
            ],
          ),
        ),
        if (_loading && _games.isEmpty)
          const SliverFillRemaining(child: Center(child: CircularProgressIndicator()))
        else if (_games.isEmpty && _error == null)
          SliverFillRemaining(hasScrollBody: false, child: _emptyState())
        else ...[
          SliverPersistentHeader(
            pinned: true,
            delegate: _PinnedBar(
              height: 32,
              loading: _loading && _games.isNotEmpty,
              child: const Padding(
                padding: EdgeInsets.symmetric(horizontal: 20),
                child: TableHeader(cells: _cols),
              ),
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
            sliver: SliverList.builder(
              itemCount: _games.length + (_games.length < _total ? 1 : 0),
              itemBuilder: (context, i) {
                if (i == _games.length) {
                  return Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: Center(
                      child: ToolbarButton(
                        label: 'Show more  ·  ${_total - _games.length} left',
                        icon: Icons.expand_more_rounded,
                        onPressed: _loadMore,
                      ),
                    ),
                  );
                }
                final g = _games[i];
                return _TableRow(
                  game: g,
                  onTap: () async {
                    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => ReviewPage(gameId: g.id)));
                    unawaited(_refresh());
                  },
                  onSecondary: () => _gameMenu(g),
                );
              },
            ),
          ),
        ],
      ],
    );
    return Column(
      children: [
        toolbar,
        Expanded(child: list),
      ],
    );
  }

  Widget _desktopStats(GameStats st) {
    final acc = st.avgAccuracy, siteAcc = st.avgSiteAccuracy;
    return StatStrip(
      items: [
        StatItem(
          label: 'Record',
          value: '${st.wins} – ${st.draws} – ${st.losses}',
          sub: 'W – D – L',
          flex: 2,
          extra: _RecordBar(stats: st),
        ),
        StatItem(label: 'Win rate', value: '${(st.winRate * 100).toStringAsFixed(0)}%', sub: '$_total games'),
        StatItem(
          label: 'Accuracy',
          value: acc == null ? '–' : acc.toStringAsFixed(1),
          color: acc == null ? null : Palette.accuracy(acc),
          sub: siteAcc == null ? 'your reviews' : 'site ${siteAcc.toStringAsFixed(1)}',
        ),
        StatItem(label: 'Reviewed', value: '${st.reviewed}', sub: 'of $_total'),
      ],
    );
  }

  Widget _emptyState() {
    final filtered = _site != null || _timeClass != null || _opening != null;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 40),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 64,
            height: 64,
            decoration: BoxDecoration(color: Palette.panel, borderRadius: BorderRadius.circular(18)),
            child: Icon(
              filtered ? Icons.filter_alt_off_rounded : Icons.sports_esports_rounded,
              size: 30,
              color: Palette.muted,
            ),
          ),
          const SizedBox(height: 16),
          Text(
            filtered ? 'No games match' : 'No games yet',
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, letterSpacing: -0.3),
          ),
          const SizedBox(height: 6),
          Text(
            filtered ? 'Try removing a filter.' : 'Tap Sync to pull your chess.com and Lichess games.',
            textAlign: TextAlign.center,
            style: const TextStyle(color: Palette.muted, height: 1.4),
          ),
          if (filtered) ...[
            const SizedBox(height: 16),
            OutlinedButton(
              onPressed: () {
                setState(() {
                  _site = null;
                  _timeClass = null;
                  _opening = null;
                });
                _refresh();
              },
              child: const Text('Clear filters'),
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _openJournal() => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const JournalPage()));

  Widget _header(bool phone) {
    final s = _status;
    if (phone) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (ShellTitle.above(context)) ...[
            ShellTitle.large(context)!,
            const SizedBox(height: 6),
            // The shell's top bar has the journal and Settings: keep the status here. Offline the
            // saved status is stale (and the strip above already says so): hide it.
            Row(
              children: [
                if (s != null && !AppScope.of(context).isOffline) ...[
                  _Dot(ok: s.engineAvailable, label: 'Stockfish'),
                  const SizedBox(width: 14),
                  _Dot(ok: s.llmRunning && s.llmModelInstalled, label: 'Coach'),
                  const SizedBox(width: 14),
                  _Dot(ok: s.bookPositions > 0, label: 'Opening book'),
                ],
              ],
            ),
          ] else
            Row(
              children: [
                const Expanded(
                  child: Text(
                    'Games',
                    style: TextStyle(fontSize: 26, fontWeight: FontWeight.w800, letterSpacing: -0.6),
                  ),
                ),
                if (s != null) ...[
                  _Dot(ok: s.engineAvailable, label: 'SF'),
                  const SizedBox(width: 10),
                  _Dot(ok: s.llmRunning && s.llmModelInstalled, label: 'Coach'),
                ],
                IconButton(
                  tooltip: 'Sacrifice journal',
                  onPressed: _openJournal,
                  icon: const Icon(Icons.local_fire_department_rounded, color: Palette.gold),
                ),
                IconButton(
                  tooltip: 'Settings',
                  onPressed: () => openSettings(context),
                  icon: const Icon(Icons.settings_rounded, color: Palette.muted),
                ),
              ],
            ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                flex: 3,
                child: FilledButton.icon(
                  onPressed: AppScope.of(context).isOffline ? null : () => _run(() async => _hub.sync()),
                  icon: const Icon(Icons.sync_rounded, size: 20),
                  label: const Text('Sync'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                flex: 4,
                child: OutlinedButton.icon(
                  onPressed: AppScope.of(context).isOffline
                      ? null
                      : () => _run(() async => _hub.analyzeRecent(limit: 10)),
                  icon: const Icon(Icons.bolt_rounded, size: 20),
                  label: const Text('Review last 10'),
                ),
              ),
            ],
          ),
        ],
      );
    }
    return Wrap(
      spacing: 12,
      runSpacing: 12,
      crossAxisAlignment: WrapCrossAlignment.center,
      alignment: WrapAlignment.spaceBetween,
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Game Review', style: TextStyle(fontSize: 28, fontWeight: FontWeight.w800, letterSpacing: -0.5)),
            const SizedBox(height: 4),
            Wrap(
              spacing: 14,
              children: [
                if (s != null) ...[
                  _Dot(ok: s.engineAvailable, label: 'Stockfish'),
                  _Dot(ok: s.llmRunning && s.llmModelInstalled, label: 'Coach'),
                  _Dot(ok: s.bookPositions > 0, label: 'Opening book'),
                ],
              ],
            ),
          ],
        ),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            OutlinedButton.icon(
              onPressed: _openJournal,
              icon: const Icon(Icons.local_fire_department_rounded, size: 20, color: Palette.gold),
              label: const Text('Sacrifice journal'),
            ),
            OutlinedButton.icon(
              onPressed: () => _run(() async => _hub.analyzeRecent(limit: 10)),
              icon: const Icon(Icons.bolt_rounded, size: 20),
              label: const Text('Review last 10'),
            ),
            FilledButton.icon(
              onPressed: () => _run(() async => _hub.sync()),
              icon: const Icon(Icons.sync_rounded, size: 20),
              label: const Text('Sync games'),
            ),
          ],
        ),
      ],
    );
  }

  Widget _errorPanel() => Padding(
    padding: const EdgeInsets.only(bottom: 16),
    child: ErrorCard(error: _error!, compact: true, onRetry: _refresh),
  );

  /// Phone: one swipeable row. Tapping a selected pill clears it.
  Widget _phoneFilters() {
    Widget gap() => const SizedBox(width: 8);
    return SizedBox(
      height: 38,
      child: ListView(
        scrollDirection: Axis.horizontal,
        clipBehavior: Clip.none,
        children: [
          _Pill(
            label: _opening ?? 'Opening',
            icon: Icons.account_tree_outlined,
            selected: _opening != null,
            onTap: _pickOpening,
          ),
          if (_opening != null) ...[
            gap(),
            _Pill(
              label: 'Clear',
              icon: Icons.close_rounded,
              selected: false,
              onTap: () {
                setState(() => _opening = null);
                _refresh();
              },
            ),
          ],
          gap(),
          _Pill(
            label: 'chess.com',
            selected: _site == 'chesscom',
            onTap: () => _site == 'chesscom' ? _setFilter(clearSite: true) : _setFilter(site: 'chesscom'),
          ),
          gap(),
          _Pill(
            label: 'Lichess',
            selected: _site == 'lichess',
            onTap: () => _site == 'lichess' ? _setFilter(clearSite: true) : _setFilter(site: 'lichess'),
          ),
          for (final tc in const ['bullet', 'blitz', 'rapid', 'daily']) ...[
            gap(),
            _Pill(
              label: tc[0].toUpperCase() + tc.substring(1),
              icon: timeClassIcon(tc),
              selected: _timeClass == tc,
              onTap: () => _timeClass == tc ? _setFilter(clearTime: true) : _setFilter(timeClass: tc),
            ),
          ],
        ],
      ),
    );
  }

  Widget _filters() {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        _Pill(label: 'All sites', selected: _site == null, onTap: () => _setFilter(clearSite: true)),
        _Pill(
          label: 'chess.com',
          selected: _site == 'chesscom',
          onTap: () => _setFilter(site: 'chesscom'),
        ),
        _Pill(
          label: 'Lichess',
          selected: _site == 'lichess',
          onTap: () => _setFilter(site: 'lichess'),
        ),
        const SizedBox(width: 16),
        _Pill(label: 'All speeds', selected: _timeClass == null, onTap: () => _setFilter(clearTime: true)),
        for (final tc in const ['bullet', 'blitz', 'rapid', 'daily'])
          _Pill(
            label: tc[0].toUpperCase() + tc.substring(1),
            icon: timeClassIcon(tc),
            selected: _timeClass == tc,
            onTap: () => _setFilter(timeClass: tc),
          ),
        const SizedBox(width: 16),
        _Pill(
          label: _opening ?? 'All openings',
          icon: Icons.account_tree_outlined,
          selected: _opening != null,
          onTap: _pickOpening,
        ),
        if (_opening != null)
          _Pill(
            label: 'Clear',
            icon: Icons.close_rounded,
            selected: false,
            onTap: () {
              setState(() => _opening = null);
              _refresh();
            },
          ),
      ],
    );
  }
}

IconData timeClassIcon(String? tc) => switch (tc) {
  'bullet' || 'ultraBullet' => Icons.flash_on_rounded,
  'blitz' => Icons.bolt_rounded,
  'rapid' => Icons.timer_outlined,
  'classical' => Icons.hourglass_bottom_rounded,
  'daily' || 'correspondence' => Icons.wb_sunny_outlined,
  _ => Icons.schedule,
};

class _Dot extends StatelessWidget {
  const _Dot({required this.ok, required this.label});
  final bool ok;
  final String label;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        width: 8,
        height: 8,
        decoration: BoxDecoration(color: ok ? Palette.accent : Palette.gold, shape: BoxShape.circle),
      ),
      const SizedBox(width: 6),
      Text(ok ? label : '$label off', style: const TextStyle(color: Palette.muted, fontSize: 13)),
    ],
  );
}

/// Fixed-height bar for a pinned sliver header; hairline + thin progress bar while reloading.
class _PinnedBar extends SliverPersistentHeaderDelegate {
  _PinnedBar({required this.height, required this.child, required this.loading});
  final double height;
  final Widget child;
  final bool loading;

  @override
  double get minExtent => height;
  @override
  double get maxExtent => height;

  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlapsContent) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Palette.bg,
        border: Border(bottom: BorderSide(color: overlapsContent ? Palette.line : Colors.transparent, width: 0.5)),
      ),
      child: Stack(
        children: [
          Positioned.fill(child: child),
          if (loading)
            const Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: LinearProgressIndicator(minHeight: 2, backgroundColor: Colors.transparent, color: Palette.accent),
            ),
        ],
      ),
    );
  }

  @override
  bool shouldRebuild(_PinnedBar old) => old.child != child || old.loading != loading || old.height != height;
}

/// Searchable list of opening families. Pops the chosen name, '' to clear, null on dismiss.
class _OpeningDialog extends StatefulWidget {
  const _OpeningDialog({required this.openings, required this.current});
  final List<({String name, int games})> openings;
  final String? current;

  @override
  State<_OpeningDialog> createState() => _OpeningDialogState();
}

class _OpeningDialogState extends State<_OpeningDialog> {
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final q = _q.trim().toLowerCase();
    final shown = [
      for (final o in widget.openings)
        if (q.isEmpty || o.name.toLowerCase().contains(q)) o,
    ];
    return Dialog(
      backgroundColor: Palette.panel,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420, maxHeight: 520),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Filter by opening',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, letterSpacing: -0.3),
              ),
              const SizedBox(height: 12),
              TextField(
                autofocus: true,
                onChanged: (v) => setState(() => _q = v),
                decoration: const InputDecoration(
                  hintText: 'Search openings',
                  prefixIcon: Icon(Icons.search_rounded),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 8),
              Flexible(
                child: shown.isEmpty
                    ? Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(
                          widget.openings.isEmpty ? 'No openings recorded yet. Sync your games first.' : 'No match.',
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: Palette.muted),
                        ),
                      )
                    : ListView.builder(
                        shrinkWrap: true,
                        itemCount: shown.length,
                        itemBuilder: (_, i) {
                          final o = shown[i];
                          final sel = o.name == widget.current;
                          return ListTile(
                            dense: true,
                            selected: sel,
                            selectedColor: Palette.accent,
                            title: Text(o.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                            trailing: Text('${o.games}', style: const TextStyle(color: Palette.muted)),
                            onTap: () => Navigator.of(context).pop(o.name),
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({required this.label, required this.selected, required this.onTap, this.icon});
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    // Colour eases over 160ms (retargets if tapped twice); press scales on pointer-down.
    return Pressable(
      onTap: onTap,
      scale: 0.96,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOut,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
        decoration: BoxDecoration(
          color: selected ? Palette.accentDim : Palette.panel,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 16, color: selected ? Colors.white : Palette.muted),
              const SizedBox(width: 6),
            ],
            Text(
              label,
              style: TextStyle(fontWeight: FontWeight.w600, color: selected ? Colors.white : Palette.muted),
            ),
          ],
        ),
      ),
    );
  }
}

class _StatsStrip extends StatelessWidget {
  const _StatsStrip({required this.stats, required this.total, this.compact = false});
  final GameStats stats;
  final int total;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final acc = stats.avgAccuracy;
    final siteAcc = stats.avgSiteAccuracy;
    if (compact) {
      // Phone: one panel, three numbers, record bar. Far less to scan than four tiles.
      Widget stat(String label, String value, {Color? color, String? sub}) => Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label.toUpperCase(),
              style: const TextStyle(
                color: Palette.muted,
                fontSize: 10,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.8,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              value,
              style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: color, letterSpacing: -0.4),
            ),
            if (sub != null) Text(sub, style: const TextStyle(color: Palette.muted, fontSize: 11)),
          ],
        ),
      );
      return Panel(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                stat('Win rate', '${(stats.winRate * 100).toStringAsFixed(0)}%', sub: '$total games'),
                stat(
                  'Accuracy',
                  acc == null ? '–' : acc.toStringAsFixed(1),
                  color: acc == null ? null : Palette.accuracy(acc),
                  sub: siteAcc == null ? 'your reviews' : 'site ${siteAcc.toStringAsFixed(1)}',
                ),
                stat('Reviewed', '${stats.reviewed}', sub: 'of $total'),
              ],
            ),
            const SizedBox(height: 12),
            _RecordBar(stats: stats),
            const SizedBox(height: 6),
            Text(
              '${stats.wins} wins · ${stats.draws} draws · ${stats.losses} losses',
              style: const TextStyle(color: Palette.muted, fontSize: 12),
            ),
          ],
        ),
      );
    }
    final tiles = <Widget>[
      _Tile(
        label: 'Record',
        value: '${stats.wins}  ·  ${stats.draws}  ·  ${stats.losses}',
        sub: 'wins · draws · losses',
        trailing: _RecordBar(stats: stats),
      ),
      _Tile(label: 'Win rate', value: '${(stats.winRate * 100).toStringAsFixed(0)}%', sub: '$total games'),
      _Tile(
        label: 'Accuracy',
        value: acc == null ? '–' : acc.toStringAsFixed(1),
        valueColor: acc == null ? null : Palette.accuracy(acc),
        sub: siteAcc == null ? 'from your reviews' : 'site average ${siteAcc.toStringAsFixed(1)}',
      ),
      _Tile(label: 'Reviewed', value: '${stats.reviewed}', sub: 'of $total games'),
    ];
    return LayoutBuilder(
      builder: (context, c) {
        if (c.maxWidth < 700) {
          return Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [for (final t in tiles) SizedBox(width: (c.maxWidth - 10) / 2, child: t)],
          );
        }
        return Row(
          children: [
            for (var i = 0; i < tiles.length; i++) ...[
              if (i > 0) const SizedBox(width: 10),
              Expanded(flex: i == 0 ? 2 : 1, child: tiles[i]),
            ],
          ],
        );
      },
    );
  }
}

class _Tile extends StatelessWidget {
  const _Tile({required this.label, required this.value, required this.sub, this.valueColor, this.trailing});
  final String label, value, sub;
  final Color? valueColor;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Panel(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label.toUpperCase(),
          style: const TextStyle(color: Palette.muted, fontSize: 11, fontWeight: FontWeight.w700, letterSpacing: 1),
        ),
        const SizedBox(height: 6),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(
            value,
            maxLines: 1,
            style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800, color: valueColor),
          ),
        ),
        const SizedBox(height: 2),
        Text(sub, style: const TextStyle(color: Palette.muted, fontSize: 12)),
        if (trailing != null) ...[const SizedBox(height: 10), trailing!],
      ],
    ),
  );
}

class _RecordBar extends StatelessWidget {
  const _RecordBar({required this.stats});
  final GameStats stats;

  @override
  Widget build(BuildContext context) {
    if (stats.played == 0) return const SizedBox();
    return ClipRRect(
      borderRadius: BorderRadius.circular(4),
      child: SizedBox(
        height: 6,
        child: Row(
          children: [
            Expanded(
              flex: stats.wins,
              child: Container(color: Palette.win),
            ),
            Expanded(
              flex: stats.draws,
              child: Container(color: Palette.draw),
            ),
            Expanded(
              flex: stats.losses,
              child: Container(color: Palette.loss),
            ),
          ],
        ),
      ),
    );
  }
}

class _JobsBar extends StatelessWidget {
  const _JobsBar({required this.jobs});
  final List<HubJob> jobs;

  @override
  Widget build(BuildContext context) {
    final running = jobs.firstWhere((j) => j.status == 'running', orElse: () => jobs.first);
    final reviews = jobs.where((j) => j.kind == 'analyze').length;
    final more = jobs.length > 1 ? '  ·  ${jobs.length} jobs' : '';
    final label = switch (running.kind) {
      'sync' => 'Syncing games  ·  ${running.message ?? 'starting'}',
      'analyze' => 'Reviewing with Stockfish  ·  $reviews in queue',
      'regrade' => 'Updating move grades to the new rules  ·  ${(running.progress * 100).round()}%$more',
      'build_course' =>
        'Coach is building a course${running.gameId != null ? ': ${running.gameId}' : ''}'
            '  ·  ${running.message ?? 'queued'}$more',
      'fill_gap' => 'Coach is answering a gap in your repertoire  ·  ${running.message ?? 'queued'}$more',
      'insights' => 'Coach is studying your games  ·  ${running.message ?? 'queued'}$more',
      'explain' => 'Coach is explaining a move$more',
      'game_insight' => 'Coach is reading a game  ·  ${running.message ?? 'queued'}$more',
      _ => '${running.kind}  ·  ${running.message ?? running.status}$more',
    };
    return Panel(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        children: [
          const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2.5)),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: const TextStyle(fontWeight: FontWeight.w600)),
                const SizedBox(height: 6),
                LinearProgressIndicator(
                  value: running.kind == 'analyze' ? running.progress : null,
                  borderRadius: BorderRadius.circular(4),
                  backgroundColor: Palette.panelHi,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _GameRow extends StatefulWidget {
  const _GameRow({required this.game, required this.onTap, this.onLongPress, this.compact = false});
  final GameSummary game;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final bool compact;

  @override
  State<_GameRow> createState() => _GameRowState();
}

class _GameRowState extends State<_GameRow> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final g = widget.game;
    final outcome = g.outcome;
    final color = switch (outcome) {
      'win' => Palette.win,
      'loss' => Palette.loss,
      _ => Palette.draw,
    };
    final acc = g.userAccuracy ?? g.userSiteAccuracy;
    final d = g.endTime;
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    final date = '${months[d.month - 1]} ${d.day}, ${d.year}';
    final userIsWhite = g.userColor != 'black';

    if (widget.compact) {
      // Phone row: result badge, opponent + one muted line, accuracy/date on the right.
      final shortDate = '${months[d.month - 1]} ${d.day}';
      final sub = [
        g.site == 'chesscom' ? 'chess.com' : 'lichess',
        if (g.timeClass != null) g.timeClass!,
        if (g.opening != null && g.opening != 'Undefined') g.opening!,
      ].join(' · ');
      return Pressable(
        onTap: widget.onTap,
        onLongPress: widget.onLongPress,
        scale: 0.985,
        child: Container(
          constraints: const BoxConstraints(minHeight: 64),
          padding: const EdgeInsets.fromLTRB(10, 10, 12, 10),
          decoration: BoxDecoration(color: Palette.panel, borderRadius: BorderRadius.circular(12)),
          child: Row(
            children: [
              Container(
                width: 36,
                height: 36,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(switch (outcome) {
                  'win' => 'W',
                  'loss' => 'L',
                  'draw' => '½',
                  _ => '?',
                }, style: TextStyle(color: color, fontWeight: FontWeight.w900, fontSize: 16)),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        _ColorSquare(white: !userIsWhite),
                        const SizedBox(width: 7),
                        Flexible(
                          child: Text(
                            g.opponent,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
                          ),
                        ),
                        if (g.opponentElo != null)
                          Text('  ${g.opponentElo}', style: const TextStyle(color: Palette.muted, fontSize: 13)),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      sub,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Palette.muted, fontSize: 12),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (acc != null)
                    _AccuracyPill(value: acc, estimated: g.userAccuracy == null)
                  else
                    const Icon(Icons.hourglass_empty_rounded, size: 16, color: Palette.muted),
                  const SizedBox(height: 4),
                  Text(shortDate, style: const TextStyle(color: Palette.muted, fontSize: 11)),
                ],
              ),
            ],
          ),
        ),
      );
    }

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: Pressable(
        onTap: widget.onTap,
        onLongPress: widget.onLongPress,
        scale: 0.992,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          decoration: BoxDecoration(
            color: _hover ? Palette.panelHi : Palette.panel,
            borderRadius: BorderRadius.circular(10),
          ),
          clipBehavior: Clip.antiAlias,
          child: IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(width: 4, color: color),
                const SizedBox(width: 14),
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  child: Container(
                    width: 38,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: color.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(switch (outcome) {
                      'win' => 'W',
                      'loss' => 'L',
                      'draw' => '½',
                      _ => '?',
                    }, style: TextStyle(color: color, fontWeight: FontWeight.w900, fontSize: 16)),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Row(
                          children: [
                            _ColorSquare(white: !userIsWhite),
                            const SizedBox(width: 8),
                            Flexible(
                              child: Text(
                                g.opponent,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
                              ),
                            ),
                            if (g.opponentElo != null) ...[
                              const SizedBox(width: 6),
                              Text('(${g.opponentElo})', style: const TextStyle(color: Palette.muted)),
                            ],
                          ],
                        ),
                        const SizedBox(height: 5),
                        Row(
                          children: [
                            _SiteTag(site: g.site),
                            const SizedBox(width: 8),
                            Icon(timeClassIcon(g.timeClass), size: 14, color: Palette.muted),
                            const SizedBox(width: 3),
                            Text(g.timeClass ?? '', style: const TextStyle(color: Palette.muted, fontSize: 12)),
                            if (g.opening != null) ...[
                              const Text('  ·  ', style: TextStyle(color: Palette.muted, fontSize: 12)),
                              Flexible(
                                child: Text(
                                  g.opening!,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(color: Palette.muted, fontSize: 12),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      if (acc != null)
                        _AccuracyPill(value: acc, estimated: g.userAccuracy == null)
                      else
                        const Text('Not reviewed', style: TextStyle(color: Palette.muted, fontSize: 12)),
                      const SizedBox(height: 6),
                      Text(date, style: const TextStyle(color: Palette.muted, fontSize: 12)),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                const Icon(Icons.chevron_right_rounded, color: Palette.muted),
                const SizedBox(width: 10),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// One game as a table row: 40 px, hover highlight, right-click for the menu.
class _TableRow extends StatefulWidget {
  const _TableRow({required this.game, required this.onTap, required this.onSecondary});
  final GameSummary game;
  final VoidCallback onTap, onSecondary;

  @override
  State<_TableRow> createState() => _TableRowState();
}

class _TableRowState extends State<_TableRow> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final g = widget.game;
    final outcome = g.outcome;
    final color = switch (outcome) {
      'win' => Palette.win,
      'loss' => Palette.loss,
      _ => Palette.draw,
    };
    final acc = g.userAccuracy ?? g.userSiteAccuracy;
    final d = g.endTime;
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    const muted = TextStyle(color: Palette.muted, fontSize: 12.5);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        onSecondaryTap: widget.onSecondary,
        onLongPress: widget.onSecondary,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 80),
          height: 40,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: _hover ? Palette.panel : Colors.transparent,
            borderRadius: BorderRadius.circular(6),
          ),
          child: Row(
            children: [
              SizedBox(
                width: 40,
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Container(
                    width: 24,
                    height: 22,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: color.withValues(alpha: 0.18),
                      borderRadius: BorderRadius.circular(5),
                    ),
                    child: Text(switch (outcome) {
                      'win' => 'W',
                      'loss' => 'L',
                      'draw' => '½',
                      _ => '?',
                    }, style: TextStyle(color: color, fontWeight: FontWeight.w800, fontSize: 12)),
                  ),
                ),
              ),
              Expanded(
                flex: 5,
                child: Row(
                  children: [
                    _ColorSquare(white: g.userColor == 'black'),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        g.opponent,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5),
                      ),
                    ),
                    if (g.opponentElo != null) Text('  ${g.opponentElo}', style: muted),
                  ],
                ),
              ),
              Expanded(
                flex: 2,
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: _SiteTag(site: g.site),
                ),
              ),
              Expanded(
                flex: 2,
                child: Row(
                  children: [
                    Icon(timeClassIcon(g.timeClass), size: 14, color: Palette.muted),
                    const SizedBox(width: 5),
                    Text(g.timeClass ?? '', style: muted),
                  ],
                ),
              ),
              Expanded(
                flex: 6,
                child: Padding(
                  padding: const EdgeInsets.only(right: 16),
                  child: Text(g.opening ?? "", maxLines: 1, overflow: TextOverflow.ellipsis, style: muted),
                ),
              ),
              Expanded(
                flex: 2,
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: acc != null
                      ? _AccuracyPill(value: acc, estimated: g.userAccuracy == null)
                      : const Text('—', style: TextStyle(color: Palette.faint)),
                ),
              ),
              Expanded(
                flex: 2,
                child: Text(
                  d.year == DateTime.now().year ? '${months[d.month - 1]} ${d.day}' : '${months[d.month - 1]} ${d.day}, ${d.year}',
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.fade,
                  style: muted,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ColorSquare extends StatelessWidget {
  const _ColorSquare({required this.white});
  final bool white;

  @override
  Widget build(BuildContext context) => Container(
    width: 12,
    height: 12,
    decoration: BoxDecoration(
      color: white ? const Color(0xFFF0F0F0) : const Color(0xFF111111),
      borderRadius: BorderRadius.circular(3),
      border: Border.all(color: Palette.line),
    ),
  );
}

class _SiteTag extends StatelessWidget {
  const _SiteTag({required this.site});
  final String site;

  @override
  Widget build(BuildContext context) {
    final cc = site == 'chesscom';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: cc ? const Color(0x3381B64C) : const Color(0x33FFFFFF),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        cc ? 'chess.com' : 'lichess',
        style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: cc ? Palette.accent : Palette.text),
      ),
    );
  }
}

class _AccuracyPill extends StatelessWidget {
  const _AccuracyPill({required this.value, required this.estimated});
  final double value;
  final bool estimated;

  @override
  Widget build(BuildContext context) {
    final c = Palette.accuracy(value);
    return Tooltip(
      message: estimated ? 'Accuracy from the site (not reviewed here yet)' : 'Accuracy from your review',
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        decoration: BoxDecoration(
          color: estimated ? Colors.transparent : c.withValues(alpha: 0.18),
          border: Border.all(color: c.withValues(alpha: estimated ? 0.6 : 0)),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Text(
          value.toStringAsFixed(1),
          style: TextStyle(color: c, fontWeight: FontWeight.w700, fontSize: 12.5),
        ),
      ),
    );
  }
}
