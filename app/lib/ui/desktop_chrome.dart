import 'dart:async';

import 'package:chess_core/chess_core.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:window_manager/window_manager.dart';

import '../app_state.dart';
import 'gambit_chat.dart';
import 'theme.dart';

/// True in the Windows build, where the app draws its own title bar.
bool get ownTitleBar => !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;

/// The window's title bar: app mark and page, the command search, Gambit, window buttons.
/// Drag anywhere empty to move the window; double-click to maximise.
class TitleBar extends StatelessWidget {
  const TitleBar({
    super.key,
    required this.page,
    required this.gambitOpen,
    required this.onSearch,
    required this.onGambit,
    required this.onToggleNav,
  });
  final String page;
  final bool gambitOpen;
  final VoidCallback onSearch, onGambit, onToggleNav;

  static const height = 44.0;

  @override
  Widget build(BuildContext context) {
    final bar = SizedBox(
      height: height,
      child: Row(children: [
        const SizedBox(width: 6),
        _IconBtn(icon: Icons.menu_rounded, tooltip: 'Navigation (Ctrl+B)', onTap: onToggleNav),
        const SizedBox(width: 6),
        const GambitMark(size: 22),
        const SizedBox(width: 10),
        const Text('Gambit', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5, letterSpacing: -0.1)),
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 8),
          child: Icon(Icons.chevron_right_rounded, size: 16, color: Palette.faint),
        ),
        // Expanded, not Flexible: any unused flex space would land after the close button.
        Expanded(
          child: Text(page,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Palette.muted, fontSize: 13)),
        ),
        const SizedBox(width: 16),
        _SearchPill(onTap: onSearch),
        const Spacer(),
        const SizedBox(width: 16),
        _GambitButton(open: gambitOpen, onTap: onGambit),
        const SizedBox(width: 8),
        if (ownTitleBar) const _CaptionButtons() else const SizedBox(width: 8),
      ]),
    );
    return ownTitleBar ? DragToMoveArea(child: bar) : bar;
  }
}

class _IconBtn extends StatefulWidget {
  const _IconBtn({required this.icon, required this.tooltip, required this.onTap});
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  State<_IconBtn> createState() => _IconBtnState();
}

class _IconBtnState extends State<_IconBtn> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) => Tooltip(
        message: widget.tooltip,
        waitDuration: const Duration(milliseconds: 600),
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          onEnter: (_) => setState(() => _hover = true),
          onExit: (_) => setState(() => _hover = false),
          child: GestureDetector(
            onTap: widget.onTap,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 120),
              width: 34,
              height: 30,
              decoration: BoxDecoration(
                color: _hover ? const Color(0x14FFFFFF) : Colors.transparent,
                borderRadius: BorderRadius.circular(6),
              ),
              child: Icon(widget.icon, size: 18, color: Palette.muted),
            ),
          ),
        ),
      );
}

class _SearchPill extends StatefulWidget {
  const _SearchPill({required this.onTap});
  final VoidCallback onTap;

  @override
  State<_SearchPill> createState() => _SearchPillState();
}

class _SearchPillState extends State<_SearchPill> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) => MouseRegion(
        cursor: SystemMouseCursors.text,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            width: 440,
            height: 30,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              color: _hover ? Palette.panelHi : Palette.panel,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: _hover ? Palette.faint : Palette.line, width: 0.5),
            ),
            child: Row(children: const [
              Icon(Icons.search_rounded, size: 16, color: Palette.faint),
              SizedBox(width: 8),
              Expanded(
                child: Text('Jump to a page, run a command, or ask Gambit',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: Palette.faint, fontSize: 12.5)),
              ),
              KeyCap('Ctrl K'),
            ]),
          ),
        ),
      );
}

/// A keyboard key, drawn like the shortcut hints in desktop apps.
class KeyCap extends StatelessWidget {
  const KeyCap(this.label, {super.key});
  final String label;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
        decoration: BoxDecoration(
          color: Palette.base,
          borderRadius: BorderRadius.circular(4),
          border: Border.all(color: Palette.line, width: 0.5),
        ),
        child: Text(label, style: const TextStyle(fontFamily: monoFont, fontSize: 10.5, color: Palette.muted)),
      );
}

class _GambitButton extends StatefulWidget {
  const _GambitButton({required this.open, required this.onTap});
  final bool open;
  final VoidCallback onTap;

  @override
  State<_GambitButton> createState() => _GambitButtonState();
}

class _GambitButtonState extends State<_GambitButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) => Tooltip(
        message: 'Gambit (Ctrl+J)',
        waitDuration: const Duration(milliseconds: 600),
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          onEnter: (_) => setState(() => _hover = true),
          onExit: (_) => setState(() => _hover = false),
          child: GestureDetector(
            onTap: widget.onTap,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 160),
              height: 30,
              padding: const EdgeInsets.only(left: 4, right: 12),
              decoration: BoxDecoration(
                color: widget.open
                    ? Palette.brandDim
                    : (_hover ? const Color(0x14FFFFFF) : Colors.transparent),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                    color: widget.open ? Palette.brand.withValues(alpha: 0.5) : Palette.line, width: 0.5),
              ),
              child: const Row(mainAxisSize: MainAxisSize.min, children: [
                GambitMark(size: 22),
                SizedBox(width: 8),
                Text('Ask Gambit', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5)),
              ]),
            ),
          ),
        ),
      );
}

/// Minimise, maximise/restore and close, sized and coloured like Windows 11's own.
class _CaptionButtons extends StatefulWidget {
  const _CaptionButtons();

  @override
  State<_CaptionButtons> createState() => _CaptionButtonsState();
}

class _CaptionButtonsState extends State<_CaptionButtons> with WindowListener {
  bool _max = false;

  @override
  void initState() {
    super.initState();
    windowManager.addListener(this);
    windowManager.isMaximized().then((v) {
      if (mounted) setState(() => _max = v);
    }, onError: (_) {}); // no window plugin (tests)
  }

  @override
  void dispose() {
    windowManager.removeListener(this);
    super.dispose();
  }

  @override
  void onWindowMaximize() => setState(() => _max = true);
  @override
  void onWindowUnmaximize() => setState(() => _max = false);

  @override
  Widget build(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, children: [
        _Caption(glyph: _Glyph.minimize, onTap: windowManager.minimize),
        _Caption(
          glyph: _max ? _Glyph.restore : _Glyph.maximize,
          onTap: () => _max ? windowManager.unmaximize() : windowManager.maximize(),
        ),
        _Caption(glyph: _Glyph.close, onTap: windowManager.close, danger: true),
      ]);
}

enum _Glyph { minimize, maximize, restore, close }

/// A caption button exactly like Windows' own: 46 px wide, full bar height, 10 px hairline glyph.
class _Caption extends StatefulWidget {
  const _Caption({required this.glyph, required this.onTap, this.danger = false});
  final _Glyph glyph;
  final VoidCallback onTap;
  final bool danger;

  @override
  State<_Caption> createState() => _CaptionState();
}

class _CaptionState extends State<_Caption> {
  bool _hover = false, _down = false;

  @override
  Widget build(BuildContext context) {
    final Color bg;
    if (widget.danger) {
      bg = _down ? const Color(0xFFF1707A) : (_hover ? const Color(0xFFE81123) : Colors.transparent);
    } else {
      bg = _down ? const Color(0x1FFFFFFF) : (_hover ? const Color(0x14FFFFFF) : Colors.transparent);
    }
    final fg = (_hover || _down) && widget.danger ? Colors.white : Palette.text;
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = _down = false),
      child: GestureDetector(
        onTapDown: (_) => setState(() => _down = true),
        onTapCancel: () => setState(() => _down = false),
        onTapUp: (_) => setState(() => _down = false),
        onTap: widget.onTap,
        child: Container(
          width: 46,
          height: TitleBar.height,
          color: bg,
          alignment: Alignment.center,
          child: CustomPaint(size: const Size(10, 10), painter: _GlyphPainter(widget.glyph, fg)),
        ),
      ),
    );
  }
}

class _GlyphPainter extends CustomPainter {
  _GlyphPainter(this.glyph, this.color);
  final _Glyph glyph;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = color
      ..strokeWidth = 1
      ..style = PaintingStyle.stroke
      ..isAntiAlias = glyph == _Glyph.close;
    final w = size.width, h = size.height;
    switch (glyph) {
      case _Glyph.minimize:
        canvas.drawLine(Offset(0, h / 2 + 0.5), Offset(w, h / 2 + 0.5), p);
      case _Glyph.maximize:
        canvas.drawRect(Rect.fromLTWH(0.5, 0.5, w - 1, h - 1), p);
      case _Glyph.restore:
        canvas.drawRect(Rect.fromLTWH(0.5, 2.5, w - 3, h - 3), p);
        canvas.drawPath(
            Path()
              ..moveTo(2.5, 2.5)
              ..lineTo(2.5, 0.5)
              ..lineTo(w - 0.5, 0.5)
              ..lineTo(w - 0.5, h - 2.5)
              ..lineTo(w - 2.5, h - 2.5),
            p);
      case _Glyph.close:
        canvas.drawLine(Offset.zero, Offset(w, h), p);
        canvas.drawLine(Offset(w, 0), Offset(0, h), p);
    }
  }

  @override
  bool shouldRepaint(_GlyphPainter old) => old.glyph != glyph || old.color != color;
}

/// Bottom status bar: hub, engine, games, and whatever the hub is working on right now.
class StatusBar extends StatefulWidget {
  const StatusBar({super.key});

  static const height = 26.0;

  @override
  State<StatusBar> createState() => _StatusBarState();
}

class _StatusBarState extends State<StatusBar> {
  HubStatus? _status;
  bool _online = true;
  List<HubJob> _active = const [];
  Timer? _slow, _fast;

  @override
  void initState() {
    super.initState();
    _loadStatus();
    _loadJobs();
    _slow = Timer.periodic(const Duration(seconds: 20), (_) => _loadStatus());
    _fast = Timer.periodic(const Duration(seconds: 4), (_) => _loadJobs());
  }

  @override
  void dispose() {
    _slow?.cancel();
    _fast?.cancel();
    super.dispose();
  }

  Future<void> _loadStatus() async {
    try {
      final s = await AppScope.of(context).hub.status();
      if (mounted) setState(() { _status = s; _online = true; });
    } catch (_) {
      if (mounted) setState(() => _online = false);
    }
  }

  Future<void> _loadJobs() async {
    try {
      final j = await AppScope.of(context).hub.jobs(limit: 15);
      if (mounted) setState(() { _active = j.where((x) => x.active).toList(); _online = true; });
    } catch (_) {
      if (mounted) setState(() => _online = false);
    }
  }

  static String _jobWords(HubJob j) => switch (j.kind) {
        'analyze' => 'Reviewing a game',
        'sync' => 'Syncing games',
        'build_course' => 'Building a course',
        'fill_gap' => 'Filling a repertoire gap',
        'insights' => 'Studying your games',
        'game_insight' => 'Reading a game',
        'regrade' => 'Re-grading reviews',
        _ => j.kind,
      };

  @override
  Widget build(BuildContext context) {
    final s = _status;
    final job = _active.isEmpty ? null : _active.first;
    const style = TextStyle(color: Palette.muted, fontSize: 11.5);
    Widget item(IconData icon, String text, {Color? color}) => Padding(
          padding: const EdgeInsets.only(right: 18),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon, size: 13, color: color ?? Palette.faint),
            const SizedBox(width: 6),
            Text(text, style: style),
          ]),
        );
    return Container(
      height: StatusBar.height,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Row(children: [
        item(Icons.circle, _online ? 'Hub connected' : 'Hub offline',
            color: _online ? Palette.accent : Palette.loss),
        if (s != null) ...[
          item(Icons.memory_rounded, s.engineAvailable ? 'Stockfish ready' : 'No engine',
              color: s.engineAvailable ? Palette.info : Palette.loss),
          item(Icons.storage_rounded, '${s.games} games'),
        ],
        if (job != null)
          Row(mainAxisSize: MainAxisSize.min, children: [
            const SizedBox(width: 10, height: 10, child: CircularProgressIndicator(strokeWidth: 1.6)),
            const SizedBox(width: 8),
            Text(
                '${_jobWords(job)}${job.progress > 0 && job.progress < 1 ? ' ${(job.progress * 100).round()}%' : ''}'
                '${_active.length > 1 ? '  +${_active.length - 1} queued' : ''}',
                style: style.copyWith(color: Palette.text)),
          ]),
        const Spacer(),
        const Text('Ctrl K  commands     Ctrl J  Gambit     Ctrl 1–6  pages', style: TextStyle(color: Palette.faint, fontSize: 11)),
      ]),
    );
  }
}

/// One entry in the command palette.
class PaletteCommand {
  const PaletteCommand(this.title, this.icon, this.run, {this.hint, this.keys});
  final String title;
  final IconData icon;
  final VoidCallback run;
  final String? hint;
  final String? keys;
}

/// Ctrl+K: type to filter commands; anything typed can also go straight to Gambit.
Future<void> showCommandPalette(BuildContext context,
    {required List<PaletteCommand> commands, required void Function(String) askGambit}) {
  return showGeneralDialog(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Close',
    barrierColor: const Color(0x99000000),
    transitionDuration: const Duration(milliseconds: 160),
    transitionBuilder: (_, a, _, child) => FadeTransition(
      opacity: CurvedAnimation(parent: a, curve: Curves.easeOut),
      child: ScaleTransition(
        scale: Tween(begin: 0.98, end: 1.0).animate(CurvedAnimation(parent: a, curve: Curves.easeOutCubic)),
        alignment: Alignment.topCenter,
        child: child,
      ),
    ),
    pageBuilder: (ctx, _, _) => _CommandPalette(commands: commands, askGambit: askGambit),
  );
}

class _CommandPalette extends StatefulWidget {
  const _CommandPalette({required this.commands, required this.askGambit});
  final List<PaletteCommand> commands;
  final void Function(String) askGambit;

  @override
  State<_CommandPalette> createState() => _CommandPaletteState();
}

class _CommandPaletteState extends State<_CommandPalette> {
  final _q = TextEditingController();
  int _sel = 0;

  List<PaletteCommand> get _items {
    final q = _q.text.trim().toLowerCase();
    final hits = [for (final c in widget.commands) if (q.isEmpty || c.title.toLowerCase().contains(q)) c];
    if (q.isEmpty) return hits;
    final text = _q.text.trim();
    final ask = PaletteCommand('Ask Gambit: "$text"', Icons.auto_awesome_rounded, () => widget.askGambit(text),
        hint: 'Enter');
    return hits.isEmpty ? [ask] : [...hits, ask];
  }

  void _run(PaletteCommand c) {
    Navigator.of(context).pop();
    c.run();
  }

  KeyEventResult _key(FocusNode _, KeyEvent e) {
    if (e is! KeyDownEvent && e is! KeyRepeatEvent) return KeyEventResult.ignored;
    final n = _items.length;
    if (e.logicalKey == LogicalKeyboardKey.arrowDown) {
      setState(() => _sel = (_sel + 1) % n);
      return KeyEventResult.handled;
    }
    if (e.logicalKey == LogicalKeyboardKey.arrowUp) {
      setState(() => _sel = (_sel - 1 + n) % n);
      return KeyEventResult.handled;
    }
    if (e.logicalKey == LogicalKeyboardKey.enter && n > 0) {
      _run(_items[_sel.clamp(0, n - 1)]);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final items = _items;
    final sel = items.isEmpty ? 0 : _sel.clamp(0, items.length - 1);
    return Align(
      alignment: const Alignment(0, -0.6),
      child: Material(
        color: Colors.transparent,
        child: Container(
          width: 600,
          constraints: const BoxConstraints(maxHeight: 460),
          decoration: BoxDecoration(
            color: Palette.panel,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: Palette.line),
            boxShadow: const [BoxShadow(color: Color(0xAA000000), blurRadius: 40, offset: Offset(0, 20))],
          ),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Focus(
              onKeyEvent: _key,
              child: TextField(
                controller: _q,
                autofocus: true,
                onChanged: (_) => setState(() => _sel = 0),
                style: const TextStyle(fontSize: 15),
                decoration: const InputDecoration(
                  hintText: 'Type a command or a question for Gambit…',
                  prefixIcon: Icon(Icons.search_rounded, color: Palette.muted),
                  filled: false,
                  border: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  contentPadding: EdgeInsets.symmetric(vertical: 18),
                ),
              ),
            ),
            const Divider(height: 1, color: Palette.line),
            Flexible(
              child: ListView.builder(
                shrinkWrap: true,
                padding: const EdgeInsets.all(6),
                itemCount: items.length,
                itemBuilder: (_, i) {
                  final c = items[i];
                  final on = i == sel;
                  return MouseRegion(
                    onHover: (_) {
                      if (_sel != i) setState(() => _sel = i);
                    },
                    child: GestureDetector(
                      onTap: () => _run(c),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        decoration: BoxDecoration(
                          color: on ? Palette.panelHi : Colors.transparent,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Row(children: [
                          Icon(c.icon, size: 18, color: on ? Palette.brandHi : Palette.muted),
                          const SizedBox(width: 12),
                          Expanded(child: Text(c.title, maxLines: 1, overflow: TextOverflow.ellipsis)),
                          if (c.keys != null) KeyCap(c.keys!),
                          if (on && c.keys == null) const KeyCap('Enter'),
                        ]),
                      ),
                    ),
                  );
                },
              ),
            ),
          ]),
        ),
      ),
    );
  }
}
