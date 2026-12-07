import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_state.dart';
import 'deep_analysis_page.dart';
import 'desktop_chrome.dart';
import 'desktop_ui.dart';
import 'gambit_chat.dart';
import 'games_page.dart';
import 'insights_page.dart';
import 'journal_page.dart';
import 'openings_page.dart';
import 'puzzles_page.dart';
import 'settings_page.dart';
import 'welcome_page.dart' show DemoStrip;
import 'theme.dart';

/// Two shells around the same pages.
///
/// Desktop (wide): a real Windows app window. Own title bar with the command search and Gambit,
/// a collapsible navigation pane on the window layer, pages on a raised canvas, Gambit docked on
/// the right, a status bar at the bottom, and keyboard shortcuts for everything.
///
/// Phone (narrow): a native-feeling app. Bottom tab bar with Gambit in the middle, collapsing
/// large titles, haptics, and Deep analysis / journal / Settings in the top bar.
class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _Dest {
  const _Dest(this.label, this.icon, this.builder, {String? short, String? title, IconData? selectedIcon})
      : short = short ?? label,
        title = title ?? label,
        selectedIcon = selectedIcon ?? icon;
  final String label;

  /// Label in the phone bottom bar, where five tabs share ~360px.
  final String short;

  /// Title in the phone's top bar and the desktop title bar.
  final String title;
  final IconData icon, selectedIcon;
  final WidgetBuilder builder;
}

const _gambitTab = 'Gambit';

class _HomeShellState extends State<HomeShell> {
  String _current = 'Review';

  /// Tabs opened so far. Each keeps its state (scroll position, loaded data) while hidden,
  /// like a native tab bar; a tab is first built when it is first opened.
  final _opened = <String>{'Review'};

  /// How far each tab's content has scrolled, so the phone's top bar can collapse the large
  /// title into a small one. Kept per tab.
  final _offsets = <String, double>{};

  bool _navOpen = true;
  bool _dockOpen = false;
  GambitController? _gambit;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _gambit ??= GambitController(AppScope.of(context));
  }

  @override
  void dispose() {
    _gambit?.dispose();
    super.dispose();
  }

  bool _onScroll(String label, ScrollNotification n) {
    if (n.depth != 0 || n.metrics.axis != Axis.vertical) return false;
    final offset = (n.metrics.pixels - n.metrics.minScrollExtent).clamp(0.0, 200.0);
    final old = _offsets[label] ?? 0;
    if (offset != old && (offset < 80 || old < 80)) setState(() => _offsets[label] = offset);
    return false;
  }

  static final _desktop = <_Dest>[
    _Dest('Review', Icons.insights_outlined, (_) => const GamesPage(),
        title: 'Game Review', selectedIcon: Icons.insights_rounded),
    _Dest('Openings', Icons.account_tree_outlined, (_) => const OpeningsPage(), selectedIcon: Icons.account_tree_rounded),
    _Dest('Puzzles', Icons.extension_outlined, (_) => const PuzzlesPage(), selectedIcon: Icons.extension_rounded),
    _Dest('Progress', Icons.show_chart_rounded, (_) => const InsightsPage()),
    _Dest('Deep analysis', Icons.analytics_outlined, (_) => const DeepAnalysisPage(),
        short: 'Analysis', selectedIcon: Icons.analytics_rounded),
    _Dest('Settings', Icons.tune_rounded, (_) => const SettingsPage()),
  ];

  /// Phone: five tabs, Gambit in the thumb's sweet spot. Deep analysis (PC-heavy) and Settings
  /// live in the top bar.
  static final _phone = <_Dest>[
    _desktop[0],
    _desktop[1],
    _Dest(_gambitTab, Icons.auto_awesome_outlined, (_) => const GambitChat(showHeader: false),
        selectedIcon: Icons.auto_awesome_rounded),
    _desktop[2],
    _desktop[3],
  ];

  void _select(String label) {
    if (label == _current) return;
    HapticFeedback.selectionClick();
    setState(() {
      _current = label;
      _opened.add(label);
    });
    _gambit?.page = label;
  }

  void _toggleDock() => setState(() => _dockOpen = !_dockOpen);

  void _askGambit(String text) {
    final wide = MediaQuery.sizeOf(context).width >= 760;
    if (wide) {
      setState(() => _dockOpen = true);
    } else {
      _select(_gambitTab);
    }
    _gambit?.send(text);
  }

  Future<void> _sync() async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      await AppScope.of(context).hub.sync();
      messenger.showSnackBar(const SnackBar(content: Text('Syncing new games from chess.com and Lichess…')));
    } catch (e) {
      if (mounted) showError(context, e, doing: 'start the sync');
    }
  }

  Future<void> _reviewRecent() async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      final n = await AppScope.of(context).hub.analyzeRecent(limit: 10);
      messenger.showSnackBar(SnackBar(content: Text('Queued $n games for a Stockfish review.')));
    } catch (e) {
      if (mounted) showError(context, e, doing: 'queue the reviews');
    }
  }

  void _openJournal() => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const JournalPage()));

  void _openPalette() {
    showCommandPalette(context, askGambit: _askGambit, commands: [
      for (var i = 0; i < _desktop.length; i++)
        PaletteCommand('Go to ${_desktop[i].title}', _desktop[i].icon, () => _select(_desktop[i].label),
            keys: 'Ctrl ${i + 1}'),
      PaletteCommand(_dockOpen ? 'Close Gambit' : 'Open Gambit', Icons.auto_awesome_rounded, _toggleDock, keys: 'Ctrl J'),
      PaletteCommand('New chat with Gambit', Icons.edit_square, () {
        _gambit?.newChat();
        setState(() => _dockOpen = true);
      }),
      PaletteCommand('Sync new games', Icons.sync_rounded, _sync, keys: 'F5'),
      PaletteCommand('Review my 10 latest games with Stockfish', Icons.memory_rounded, _reviewRecent),
      PaletteCommand('Open the sacrifice journal', Icons.local_fire_department_rounded, _openJournal),
      PaletteCommand(_navOpen ? 'Collapse navigation' : 'Expand navigation', Icons.menu_open_rounded,
          () => setState(() => _navOpen = !_navOpen),
          keys: 'Ctrl B'),
    ]);
  }

  Widget _body(List<_Dest> dests, {required bool wideLayout}) {
    final still = reduceMotion(context);
    return Stack(fit: StackFit.expand, children: [
      for (final d in dests)
        if (_opened.contains(d.label))
          _TabSlot(
            key: ValueKey(d.label),
            active: d.label == _current,
            still: still,
            child: NotificationListener<ScrollNotification>(
              onNotification: (n) => _onScroll(d.label, n),
              child: wideLayout
                  ? (d.label == 'Review'
                      ? d.builder(context)
                      : Column(children: [
                          PageToolbar(title: d.title),
                          Expanded(child: ShellTitle(title: d.title, desktop: true, child: d.builder(context))),
                        ]))
                  : (d.label == _gambitTab ? d.builder(context) : ShellTitle(title: d.title, child: d.builder(context))),
            ),
          ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 760;
    final dests = wide ? _desktop : _phone;
    var index = dests.indexWhere((d) => d.label == _current);
    if (index < 0) {
      // A tab the other layout does not have (Settings on the phone, Gambit on the desktop,
      // where it is a dock instead): fall back sensibly.
      if (wide && _current == _gambitTab) _dockOpen = true;
      index = 0;
      _current = dests.first.label;
      _opened.add(_current);
    }
    final body = _body(dests, wideLayout: wide);
    return GambitScope(
      controller: _gambit!,
      child: wide ? _desktopShell(dests, index, body) : _phoneShell(dests, index, body),
    );
  }

  // ---------------- desktop ----------------

  Widget _desktopShell(List<_Dest> dests, int index, Widget body) {
    final width = MediaQuery.sizeOf(context).width;
    // Narrow windows: the dock would squeeze the page, so the pane collapses to icons.
    final navOpen = _navOpen && !(width < 1180 && _dockOpen);
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyK, control: true): _openPalette,
        const SingleActivator(LogicalKeyboardKey.keyJ, control: true): _toggleDock,
        const SingleActivator(LogicalKeyboardKey.keyB, control: true): () => setState(() => _navOpen = !_navOpen),
        const SingleActivator(LogicalKeyboardKey.comma, control: true): () => _select('Settings'),
        const SingleActivator(LogicalKeyboardKey.f5): _sync,
        for (var i = 0; i < dests.length && i < 9; i++)
          SingleActivator(LogicalKeyboardKey(LogicalKeyboardKey.digit1.keyId + i), control: true): () =>
              _select(dests[i].label),
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          backgroundColor: Palette.base,
          body: Column(children: [
            TitleBar(
              page: dests[index].title,
              gambitOpen: _dockOpen,
              onSearch: _openPalette,
              onGambit: _toggleDock,
              onToggleNav: () => setState(() => _navOpen = !_navOpen),
            ),
            Expanded(
              child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                _NavPane(
                  open: navOpen,
                  dests: dests,
                  index: index,
                  onSelect: (i) => _select(dests[i].label),
                  onJournal: _openJournal,
                ),
                Expanded(
                  child: _Canvas(child: Column(children: [const DemoStrip(), const _SyncStrip(), Expanded(child: body)])),
                ),
                _Dock(open: _dockOpen, child: GambitChat(onClose: _toggleDock)),
              ]),
            ),
            const StatusBar(),
          ]),
        ),
      ),
    );
  }

  // ---------------- phone ----------------

  Widget _phoneShell(List<_Dest> dests, int index, Widget body) {
    final onGambit = dests[index].label == _gambitTab;
    return Scaffold(
      appBar: _PhoneHeader(
        title: dests[index].title,
        // Gambit has no large title (a chat starts at the bottom): its bar always shows the name.
        offset: onGambit ? 999 : (_offsets[_current] ?? 0),
        gambit: onGambit,
      ),
      body: SafeArea(
        top: false,
        bottom: false,
        child: Column(children: [const DemoStrip(), const _SyncStrip(), Expanded(child: body)]),
      ),
      bottomNavigationBar: _PhoneTabBar(
        dests: dests,
        index: index,
        onSelect: (i) => _select(dests[i].label),
      ),
    );
  }
}

/// The raised surface pages sit on: one step lighter than the window, hairline edge, rounded
/// top-left corner where it meets the title bar and navigation (the Windows 11 layering).
class _Canvas extends StatelessWidget {
  const _Canvas({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
        decoration: const BoxDecoration(
          color: Palette.bg,
          borderRadius: BorderRadius.only(topLeft: Radius.circular(10), topRight: Radius.circular(10),
              bottomLeft: Radius.circular(10), bottomRight: Radius.circular(10)),
          border: Border.fromBorderSide(BorderSide(color: Color(0x12FFFFFF))),
        ),
        margin: const EdgeInsets.only(right: 8),
        clipBehavior: Clip.antiAlias,
        child: child,
      );
}

/// Gambit's dock on the right. Slides open; the chat keeps its state while closed.
class _Dock extends StatelessWidget {
  const _Dock({required this.open, required this.child});
  final bool open;
  final Widget child;

  static const width = 420.0;

  @override
  Widget build(BuildContext context) {
    final still = reduceMotion(context);
    return TweenAnimationBuilder<double>(
      tween: Tween(end: open ? 1 : 0),
      duration: Duration(milliseconds: still ? 0 : 260),
      curve: Curves.easeOutCubic,
      child: Container(
        width: width,
        decoration: BoxDecoration(
          color: Palette.bg,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: const Color(0x12FFFFFF)),
        ),
        clipBehavior: Clip.antiAlias,
        child: child,
      ),
      builder: (context, t, child) => SizedBox(
        width: (width + 8) * t,
        child: t == 0
            ? null
            : ClipRect(
                child: OverflowBox(
                  alignment: Alignment.centerLeft,
                  minWidth: width + 8,
                  maxWidth: width + 8,
                  child: Opacity(
                    opacity: t.clamp(0, 1),
                    child: Padding(padding: const EdgeInsets.only(right: 8), child: child),
                  ),
                ),
              ),
      ),
    );
  }
}

/// Navigation pane on the window layer: full labels when open, icons when collapsed.
/// The selected page gets an ember pill on its left edge, as in Windows 11's NavigationView.
class _NavPane extends StatelessWidget {
  const _NavPane({
    required this.open,
    required this.dests,
    required this.index,
    required this.onSelect,
    required this.onJournal,
  });
  final bool open;
  final List<_Dest> dests;
  final int index;
  final ValueChanged<int> onSelect;
  final VoidCallback onJournal;

  @override
  Widget build(BuildContext context) {
    final main = [for (var i = 0; i < dests.length; i++) if (dests[i].label != 'Settings') i];
    final settings = dests.indexWhere((d) => d.label == 'Settings');
    return AnimatedContainer(
      duration: Duration(milliseconds: reduceMotion(context) ? 0 : 200),
      curve: Curves.easeOutCubic,
      width: open ? 220 : 60,
      padding: const EdgeInsets.fromLTRB(8, 4, 8, 10),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (final i in main)
          _NavItem(
            icon: i == index ? dests[i].selectedIcon : dests[i].icon,
            label: dests[i].label,
            keys: 'Ctrl+${i + 1}',
            selected: i == index,
            open: open,
            onTap: () => onSelect(i),
          ),
        const Spacer(),
        _NavItem(
          icon: Icons.local_fire_department_rounded,
          iconColor: Palette.gold,
          label: 'Sacrifice journal',
          selected: false,
          open: open,
          onTap: onJournal,
        ),
        if (settings >= 0)
          _NavItem(
            icon: dests[settings].icon,
            label: 'Settings',
            keys: 'Ctrl+,',
            selected: settings == index,
            open: open,
            onTap: () => onSelect(settings),
          ),
      ]),
    );
  }
}

class _NavItem extends StatefulWidget {
  const _NavItem({
    required this.icon,
    required this.label,
    required this.selected,
    required this.open,
    required this.onTap,
    this.keys,
    this.iconColor,
  });
  final IconData icon;
  final String label;
  final String? keys;
  final bool selected, open;
  final VoidCallback onTap;
  final Color? iconColor;

  @override
  State<_NavItem> createState() => _NavItemState();
}

class _NavItemState extends State<_NavItem> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final sel = widget.selected;
    final item = MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          height: 38,
          margin: const EdgeInsets.only(bottom: 2),
          decoration: BoxDecoration(
            color: sel ? const Color(0x14FFFFFF) : (_hover ? const Color(0x0AFFFFFF) : Colors.transparent),
            borderRadius: BorderRadius.circular(7),
          ),
          child: Stack(children: [
            AnimatedPositioned(
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeOutBack,
              left: 0,
              top: sel ? 11 : 19,
              bottom: sel ? 11 : 19,
              child: Container(
                width: 3,
                decoration: BoxDecoration(color: Palette.brand, borderRadius: BorderRadius.circular(2)),
              ),
            ),
            Positioned.fill(
              child: Row(children: [
                const SizedBox(width: 12),
                Icon(widget.icon, size: 19, color: widget.iconColor ?? (sel ? Palette.text : Palette.muted)),
                if (widget.open) ...[
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(widget.label,
                        maxLines: 1,
                        overflow: TextOverflow.clip,
                        softWrap: false,
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: sel ? FontWeight.w600 : FontWeight.w400,
                          color: sel ? Palette.text : Palette.muted,
                        )),
                  ),
                ],
              ]),
            ),
          ]),
        ),
      ),
    );
    return Tooltip(
      message: widget.keys == null ? widget.label : '${widget.label}  (${widget.keys})',
      waitDuration: Duration(milliseconds: widget.open ? 900 : 300),
      preferBelow: false,
      child: item,
    );
  }
}

/// Phone bottom bar: Material 3, Gambit drawn as its ember mark in the middle.
class _PhoneTabBar extends StatelessWidget {
  const _PhoneTabBar({required this.dests, required this.index, required this.onSelect});
  final List<_Dest> dests;
  final int index;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) => DecoratedBox(
        decoration: const BoxDecoration(
          color: Palette.panel,
          border: Border(top: BorderSide(color: Palette.line, width: 0.5)),
        ),
        child: NavigationBarTheme(
          data: NavigationBarThemeData(
            labelTextStyle: WidgetStateProperty.resolveWith((states) => TextStyle(
                  fontSize: 11.5,
                  fontWeight: states.contains(WidgetState.selected) ? FontWeight.w700 : FontWeight.w500,
                  color: states.contains(WidgetState.selected) ? Palette.text : Palette.muted,
                )),
            iconTheme: WidgetStateProperty.resolveWith((states) => IconThemeData(
                  size: 24,
                  color: states.contains(WidgetState.selected) ? Palette.brandHi : Palette.muted,
                )),
          ),
          child: NavigationBar(
            height: 66,
            backgroundColor: Palette.panel,
            indicatorColor: Palette.brandDim.withValues(alpha: 0.8),
            indicatorShape: const StadiumBorder(),
            surfaceTintColor: Colors.transparent,
            elevation: 0,
            labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
            selectedIndex: index,
            onDestinationSelected: onSelect,
            destinations: [
              for (final d in dests)
                d.label == _gambitTab
                    ? NavigationDestination(
                        icon: const GambitMark(size: 28),
                        selectedIcon: const GambitMark(size: 28, glow: true),
                        label: d.short,
                        tooltip: 'Gambit',
                      )
                    : NavigationDestination(
                        icon: Icon(d.icon),
                        selectedIcon: Icon(d.selectedIcon),
                        label: d.short,
                        tooltip: d.label,
                      ),
            ],
          ),
        ),
      );
}

/// Pinned top bar on the phone. At the top of a page the bar is flat and empty: the page shows
/// its own large title. As that title scrolls under the bar, the bar fades in the same title,
/// small, and lifts to the panel colour with a hairline: the collapsing large title of native apps.
class _PhoneHeader extends StatelessWidget implements PreferredSizeWidget {
  const _PhoneHeader({required this.title, required this.offset, this.gambit = false});
  final String title;
  final double offset;
  final bool gambit;

  @override
  Size get preferredSize => const Size.fromHeight(56);

  @override
  Widget build(BuildContext context) {
    final collapsed = offset >= LargeTitle.height * 0.8;
    const fade = Duration(milliseconds: 160);
    final g = gambit ? GambitScope.of(context) : null;
    return AppBar(
      toolbarHeight: 56,
      backgroundColor: collapsed ? Palette.panel : Palette.bg,
      shape: Border(bottom: BorderSide(color: collapsed ? Palette.line : Colors.transparent, width: 0.5)),
      automaticallyImplyLeading: false,
      centerTitle: false,
      titleSpacing: 14,
      title: AnimatedOpacity(
        opacity: collapsed ? 1 : 0,
        duration: fade,
        curve: Curves.easeOut,
        child: AnimatedSlide(
          offset: collapsed ? Offset.zero : const Offset(0, 0.25),
          duration: fade,
          curve: Curves.easeOutCubic,
          child: gambit
              ? Row(children: [
                  const GambitMark(size: 26),
                  const SizedBox(width: 10),
                  Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                    const Text('Gambit', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, letterSpacing: -0.2)),
                    Text(g!.thinking ? 'Working…' : 'Your coach',
                        style: const TextStyle(fontSize: 11.5, color: Palette.muted)),
                  ]),
                ])
              : Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700, letterSpacing: -0.2)),
        ),
      ),
      actions: gambit
          ? [
              IconButton(
                tooltip: 'Past chats',
                onPressed: () => showGambitHistory(context, g!),
                icon: const Icon(Icons.history_rounded, color: Palette.muted),
              ),
              IconButton(
                tooltip: 'New chat',
                onPressed: g!.isEmpty ? null : g.newChat,
                icon: const Icon(Icons.edit_square, color: Palette.muted),
              ),
              const SizedBox(width: 4),
            ]
          : [
              IconButton(
                tooltip: 'Deep analysis',
                onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => Scaffold(
                          appBar: AppBar(title: const Text('Deep analysis')),
                          body: const DeepAnalysisPage(),
                        ))),
                icon: const Icon(Icons.analytics_rounded, color: Palette.muted),
              ),
              IconButton(
                tooltip: 'Sacrifice journal',
                onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const JournalPage())),
                icon: const Icon(Icons.local_fire_department_rounded, color: Palette.gold),
              ),
              IconButton(
                tooltip: 'Settings',
                onPressed: () => openSettings(context),
                icon: const Icon(Icons.settings_rounded, color: Palette.muted),
              ),
              const SizedBox(width: 4),
            ],
    );
  }
}

/// One tab, kept alive while hidden. The shown tab fades (and on motion-OK devices rises a
/// touch) in; hidden tabs stop painting, ticking and taking input, but keep their state.
class _TabSlot extends StatelessWidget {
  const _TabSlot({super.key, required this.active, required this.still, required this.child});
  final bool active, still;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final duration = Duration(milliseconds: still ? 120 : 220);
    return Offstage(
      offstage: !active,
      child: TickerMode(
        enabled: active,
        child: TweenAnimationBuilder<double>(
          tween: Tween(begin: 0, end: active ? 1 : 0),
          duration: duration,
          curve: Curves.easeOutCubic,
          builder: (context, t, child) => Opacity(
            opacity: t,
            child: still ? child : Transform.translate(offset: Offset(0, (1 - t) * 8), child: child),
          ),
          child: child,
        ),
      ),
    );
  }
}

/// Thin bar shown on the phone while the PC is unreachable or changes are still waiting to be sent.
class _SyncStrip extends StatelessWidget {
  const _SyncStrip();

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final pending = s.pendingChanges;
    final show = s.offlineEnabled && (s.isOffline || pending > 0);
    final changes = '$pending change${pending == 1 ? '' : 's'}';
    final (icon, title, detail) = s.isOffline
        ? (Icons.cloud_off_rounded, 'Offline', pending == 0 ? 'Showing what is saved on this phone' : '$changes saved here, sent when the PC is back')
        : (Icons.sync_rounded, 'Syncing', 'Sending $changes to your PC…');
    return AnimatedSize(
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      alignment: Alignment.topCenter,
      child: !show
          ? const SizedBox(width: double.infinity)
          : Padding(
              padding: const EdgeInsets.fromLTRB(14, 4, 14, 6),
              child: Material(
                color: Palette.panel,
                borderRadius: BorderRadius.circular(12),
                child: InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: () => s.syncNow(force: true),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 8, 6, 8),
                    child: Row(children: [
                      Icon(icon, size: 18, color: Palette.muted),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text.rich(
                          TextSpan(children: [
                            TextSpan(text: '$title  ', style: const TextStyle(fontWeight: FontWeight.w700, color: Palette.text)),
                            TextSpan(text: detail),
                          ]),
                          maxLines: 2,
                          style: const TextStyle(fontSize: 13, color: Palette.muted, height: 1.3),
                        ),
                      ),
                      if (s.isOffline)
                        TextButton(
                          onPressed: () => s.syncNow(force: true),
                          style: TextButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                          ),
                          child: const Text('Try again'),
                        ),
                    ]),
                  ),
                ),
              ),
            ),
    );
  }
}
