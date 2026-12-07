import 'dart:async';

import 'package:chess_core/chess_core.dart';
import 'package:chessground/chessground.dart';
import 'package:dartchess/dartchess.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_state.dart';
import 'review_page.dart';
import 'board_label.dart';
import 'theme.dart';

/// One Gambit conversation, shared by the desktop dock, the phone tab and the command palette.
///
/// Sending posts the message to the hub, which answers on its own worker. While a reply is
/// thinking the controller polls the conversation about once a second, so tool calls show up as
/// steps and the text grows as the agent writes.
class GambitController extends ChangeNotifier {
  GambitController(this._state);
  final AppState _state;

  String? conv;
  List<GambitMessage> messages = const [];
  bool sending = false;
  Object? error;

  /// Which page the user is on, sent with each message so Gambit knows the context.
  String page = 'Review';

  Timer? _poll;

  bool get thinking => messages.any((m) => m.thinking);
  bool get isEmpty => messages.isEmpty;

  Future<void> send(String text) async {
    final t = text.trim();
    if (t.isEmpty || sending) return;
    sending = true;
    error = null;
    // Show the message at once; the hub's copy replaces it on the first poll.
    messages = [
      ...messages,
      GambitMessage(id: -1, role: 'user', text: t, status: 'done', createdAt: DateTime.now()),
      GambitMessage(id: -2, role: 'gambit', text: '', status: 'thinking', createdAt: DateTime.now()),
    ];
    notifyListeners();
    try {
      final r = await _state.hub.gambitSend(t, conv: conv, context: {'page': page});
      conv = r.conv;
      await refresh();
    } catch (e) {
      error = e;
      messages = [for (final m in messages) if (m.id >= 0) m];
    } finally {
      sending = false;
      notifyListeners();
    }
  }

  Future<void> refresh() async {
    final c = conv;
    if (c == null) return;
    try {
      messages = await _state.hub.gambitMessages(c);
      error = null;
    } catch (e) {
      error = e;
    }
    _schedule();
    notifyListeners();
  }

  void _schedule() {
    _poll?.cancel();
    if (thinking) _poll = Timer(const Duration(milliseconds: 900), refresh);
  }

  Future<void> open(String c) async {
    conv = c;
    messages = const [];
    notifyListeners();
    await refresh();
  }

  void newChat() {
    _poll?.cancel();
    conv = null;
    messages = const [];
    error = null;
    notifyListeners();
  }

  Future<List<GambitConversation>> history() => _state.hub.gambitConversations();

  Future<void> delete(String c) async {
    await _state.hub.gambitDelete(c);
    if (c == conv) newChat();
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }
}

class GambitScope extends InheritedNotifier<GambitController> {
  const GambitScope({super.key, required GambitController controller, required super.child})
      : super(notifier: controller);

  static GambitController of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<GambitScope>()!.notifier!;
}

/// Gambit's mark: a white knight on the ember gradient.
class GambitMark extends StatelessWidget {
  const GambitMark({super.key, this.size = 32, this.glow = false});
  final double size;
  final bool glow;

  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(size * 0.24),
          boxShadow: glow
              ? [BoxShadow(color: Palette.accent.withValues(alpha: 0.35), blurRadius: size * 0.6, spreadRadius: -2)]
              : null,
        ),
        clipBehavior: Clip.antiAlias,
        // The app's own icon, so Gambit looks like part of the app.
        child: Image.asset('assets/icon/app_icon.png', fit: BoxFit.cover, filterQuality: FilterQuality.medium),
      );
}

/// The chat itself. [compact] is the desktop dock (narrow column); [onClose] adds a close button.
class GambitChat extends StatefulWidget {
  const GambitChat({super.key, this.onClose, this.showHeader = true});
  final VoidCallback? onClose;
  final bool showHeader;

  @override
  State<GambitChat> createState() => _GambitChatState();
}

class _GambitChatState extends State<GambitChat> {
  final _input = TextEditingController();
  final _scroll = ScrollController();
  late final _focus = FocusNode(onKeyEvent: _onKey);
  int _lastCount = 0;
  int _lastLength = 0;

  static const suggestions = [
    ('How did my last game go?', Icons.history_rounded),
    ("What's my biggest weakness right now?", Icons.psychology_alt_rounded),
    ('Which opening is costing me the most points?', Icons.account_tree_rounded),
    ("Build me a King's Gambit course for White", Icons.local_fire_department_rounded),
    ('Sync my new games and tell me what changed', Icons.sync_rounded),
  ];

  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    // Enter sends, Shift+Enter adds a line (desktop chat convention). Phones use the send button.
    if (e is KeyDownEvent &&
        e.logicalKey == LogicalKeyboardKey.enter &&
        !HardwareKeyboard.instance.isShiftPressed &&
        !touchDevice) {
      _send();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _send([String? text]) {
    final t = text ?? _input.text;
    if (t.trim().isEmpty) return;
    Haptics.tick();
    GambitScope.of(context).send(t);
    _input.clear();
  }

  void _followBottom(GambitController g) {
    final len = g.messages.isEmpty ? 0 : g.messages.last.text.length + g.messages.last.steps.length;
    if (g.messages.length == _lastCount && len == _lastLength) return;
    _lastCount = g.messages.length;
    _lastLength = len;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients) return;
      _scroll.animateTo(_scroll.position.maxScrollExtent,
          duration: const Duration(milliseconds: 260), curve: Curves.easeOutCubic);
    });
  }

  @override
  void dispose() {
    _input.dispose();
    _scroll.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final g = GambitScope.of(context);
    _followBottom(g);
    return Column(children: [
      if (widget.showHeader) _header(g),
      Expanded(
        child: g.isEmpty
            ? _empty()
            : Scrollbar(
                controller: _scroll,
                child: ListView.builder(
                  controller: _scroll,
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                  itemCount: g.messages.length,
                  itemBuilder: (_, i) => _MessageView(key: ValueKey(g.messages[i].id), message: g.messages[i]),
                ),
              ),
      ),
      if (g.error != null)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: ErrorCard(error: g.error!, compact: true, onRetry: g.refresh),
        ),
      _composer(g),
    ]);
  }

  Widget _header(GambitController g) => Container(
        padding: const EdgeInsets.fromLTRB(16, 10, 8, 10),
        decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: Palette.line, width: 0.5))),
        child: Row(children: [
          const GambitMark(size: 30),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              const Text('Gambit', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15, letterSpacing: -0.2)),
              Row(children: [
                Container(
                  width: 6,
                  height: 6,
                  decoration: BoxDecoration(
                    color: g.thinking ? Palette.brand : Palette.accent,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 6),
                Text(g.thinking ? 'Working…' : 'Coach · checks with Stockfish',
                    style: const TextStyle(color: Palette.muted, fontSize: 11.5)),
              ]),
            ]),
          ),
          IconButton(
            tooltip: 'Past chats',
            onPressed: () => _showHistory(g),
            icon: const Icon(Icons.history_rounded, size: 20, color: Palette.muted),
          ),
          IconButton(
            tooltip: 'New chat',
            onPressed: g.isEmpty ? null : g.newChat,
            icon: const Icon(Icons.edit_square, size: 19, color: Palette.muted),
          ),
          if (widget.onClose != null)
            IconButton(
              tooltip: 'Close (Ctrl+J)',
              onPressed: widget.onClose,
              icon: const Icon(Icons.close_rounded, size: 20, color: Palette.muted),
            ),
        ]),
      );

  Future<void> _showHistory(GambitController g) => showGambitHistory(context, g);

  Widget _empty() => LayoutBuilder(
        builder: (context, c) => SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 24, 20, 12),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: c.maxHeight - 36),
            child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              const Reveal(child: GambitMark(size: 64, glow: true)),
              const SizedBox(height: 18),
              const Reveal(
                index: 1,
                child: Text('What are we sharpening today?',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 21, fontWeight: FontWeight.w800, letterSpacing: -0.4)),
              ),
              const SizedBox(height: 8),
              const Reveal(
                index: 2,
                child: Text(
                    'I can read your games, reviews, openings and puzzles, check every idea with Stockfish, '
                    'and start syncs, reviews or new courses for you.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Palette.muted, height: 1.45, fontSize: 13.5)),
              ),
              const SizedBox(height: 22),
              for (var i = 0; i < suggestions.length; i++)
                Reveal(
                  index: 3 + i,
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: _Suggestion(
                      text: suggestions[i].$1,
                      icon: suggestions[i].$2,
                      onTap: () => _send(suggestions[i].$1),
                    ),
                  ),
                ),
            ]),
          ),
        ),
      );

  Widget _composer(GambitController g) {
    final bottom = MediaQuery.viewPaddingOf(context).bottom;
    return Container(
      padding: EdgeInsets.fromLTRB(12, 8, 12, 12 + (touchDevice ? 0 : bottom)),
      child: Container(
        decoration: BoxDecoration(
          color: Palette.panelHi,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: Palette.line, width: 0.5),
        ),
        padding: const EdgeInsets.fromLTRB(14, 4, 6, 4),
        child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Expanded(
            child: TextField(
              controller: _input,
              focusNode: _focus,
              minLines: 1,
              maxLines: 6,
              textInputAction: touchDevice ? TextInputAction.newline : TextInputAction.send,
              style: const TextStyle(fontSize: 14.5, height: 1.4),
              decoration: const InputDecoration(
                hintText: 'Ask Gambit anything…',
                filled: false,
                border: InputBorder.none,
                focusedBorder: InputBorder.none,
                contentPadding: EdgeInsets.symmetric(vertical: 12),
                isDense: true,
              ),
            ),
          ),
          const SizedBox(width: 6),
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: ListenableBuilder(
              listenable: _input,
              builder: (_, _) {
                final can = _input.text.trim().isNotEmpty && !g.sending;
                return AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    gradient: can ? Palette.brandGradient : null,
                    color: can ? null : Palette.panel,
                    shape: BoxShape.circle,
                  ),
                  child: IconButton(
                    padding: EdgeInsets.zero,
                    tooltip: 'Send (Enter)',
                    onPressed: can ? _send : null,
                    icon: Icon(Icons.arrow_upward_rounded, size: 20, color: can ? Colors.white : Palette.faint),
                  ),
                );
              },
            ),
          ),
        ]),
      ),
    );
  }
}

class _Suggestion extends StatefulWidget {
  const _Suggestion({required this.text, required this.icon, required this.onTap});
  final String text;
  final IconData icon;
  final VoidCallback onTap;

  @override
  State<_Suggestion> createState() => _SuggestionState();
}

class _SuggestionState extends State<_Suggestion> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) => MouseRegion(
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: Pressable(
          onTap: widget.onTap,
          scale: 0.98,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            constraints: const BoxConstraints(maxWidth: 440),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: _hover ? Palette.panelHi : Palette.panel,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: _hover ? Palette.brand.withValues(alpha: 0.5) : Palette.line, width: 0.5),
            ),
            child: Row(children: [
              Icon(widget.icon, size: 18, color: Palette.brandHi),
              const SizedBox(width: 12),
              Expanded(child: Text(widget.text, style: const TextStyle(fontSize: 13.5))),
              Icon(Icons.north_east_rounded, size: 15, color: _hover ? Palette.text : Palette.faint),
            ]),
          ),
        ),
      );
}

/// Past chats in a sheet; picking one opens it.
Future<void> showGambitHistory(BuildContext context, GambitController g) async {
  final picked = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    constraints: const BoxConstraints(maxWidth: 560),
    builder: (_) => _HistorySheet(controller: g),
  );
  if (picked != null) g.open(picked);
}

class _HistorySheet extends StatefulWidget {
  const _HistorySheet({required this.controller});
  final GambitController controller;

  @override
  State<_HistorySheet> createState() => _HistorySheetState();
}

class _HistorySheetState extends State<_HistorySheet> {
  late Future<List<GambitConversation>> _f = widget.controller.history();

  @override
  Widget build(BuildContext context) => SafeArea(
        child: SizedBox(
          height: MediaQuery.sizeOf(context).height * 0.6,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text('Past chats', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
            ),
            Expanded(
              child: FutureBuilder<List<GambitConversation>>(
                future: _f,
                builder: (context, snap) {
                  if (snap.hasError) return ErrorCard(error: snap.error!);
                  if (!snap.hasData) return const Center(child: CircularProgressIndicator());
                  final list = snap.data!;
                  if (list.isEmpty) {
                    return const Center(child: Text('No chats yet.', style: TextStyle(color: Palette.muted)));
                  }
                  return ListView(children: [
                    for (final c in list)
                      ListTile(
                        leading: const Icon(Icons.chat_bubble_outline_rounded, size: 20, color: Palette.muted),
                        title: Text(c.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                        subtitle: Text('${c.messages} messages', style: const TextStyle(color: Palette.muted, fontSize: 12)),
                        selected: c.conv == widget.controller.conv,
                        selectedColor: Palette.brandHi,
                        onTap: () => Navigator.of(context).pop(c.conv),
                        trailing: IconButton(
                          tooltip: 'Delete',
                          icon: const Icon(Icons.delete_outline_rounded, size: 20, color: Palette.faint),
                          onPressed: () async {
                            await widget.controller.delete(c.conv);
                            setState(() => _f = widget.controller.history());
                          },
                        ),
                      ),
                  ]);
                },
              ),
            ),
          ]),
        ),
      );
}

/// One message: the user's as a bubble on the right, Gambit's full width with its steps.
class _MessageView extends StatelessWidget {
  const _MessageView({super.key, required this.message});
  final GambitMessage message;

  @override
  Widget build(BuildContext context) {
    final m = message;
    if (m.fromUser) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 14, left: 40),
        child: Align(
          alignment: Alignment.centerRight,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: Palette.brandDim.withValues(alpha: 0.7),
              borderRadius: const BorderRadius.only(
                topLeft: Radius.circular(16),
                topRight: Radius.circular(16),
                bottomLeft: Radius.circular(16),
                bottomRight: Radius.circular(4),
              ),
              border: Border.all(color: Palette.brand.withValues(alpha: 0.25), width: 0.5),
            ),
            child: SelectableText(m.text, style: const TextStyle(fontSize: 14, height: 1.45)),
          ),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const GambitMark(size: 26),
        const SizedBox(width: 10),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (m.steps.isNotEmpty || m.thinking) _Steps(steps: m.steps, live: m.thinking),
            if (m.text.isNotEmpty) _Reply(text: m.text, failed: m.failed),
            if (m.thinking && m.text.isEmpty && m.steps.isEmpty) const _Dots(),
          ]),
        ),
      ]),
    );
  }
}

/// What Gambit looked up: a compact timeline. Collapses to one line once the reply is done.
class _Steps extends StatefulWidget {
  const _Steps({required this.steps, required this.live});
  final List<GambitStep> steps;
  final bool live;

  @override
  State<_Steps> createState() => _StepsState();
}

class _StepsState extends State<_Steps> {
  bool _open = false;

  static (IconData, Color) _look(GambitStep s) => switch (s.family) {
        _ when !s.allowed => (Icons.block_rounded, Palette.loss),
        'sf' => (Icons.memory_rounded, Palette.info),
        'gb' => (Icons.folder_open_rounded, Palette.gold),
        _ => (Icons.bolt_rounded, Palette.muted),
      };

  @override
  Widget build(BuildContext context) {
    final steps = widget.steps;
    final show = widget.live || _open;
    final sf = steps.where((s) => s.family == 'sf').length;
    final summary = [
      if (steps.length - sf > 0) '${steps.length - sf} lookup${steps.length - sf == 1 ? '' : 's'}',
      if (sf > 0) '$sf Stockfish check${sf == 1 ? '' : 's'}',
    ].join(' · ');
    return Padding(
      padding: const EdgeInsets.only(bottom: 8, top: 2),
      child: AnimatedSize(
        duration: const Duration(milliseconds: 200),
        alignment: Alignment.topLeft,
        curve: Curves.easeOutCubic,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (!widget.live && steps.isNotEmpty)
            InkWell(
              borderRadius: BorderRadius.circular(6),
              onTap: () => setState(() => _open = !_open),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  const Icon(Icons.verified_rounded, size: 14, color: Palette.accent),
                  const SizedBox(width: 6),
                  Text(summary, style: const TextStyle(color: Palette.muted, fontSize: 12)),
                  Icon(_open ? Icons.expand_less_rounded : Icons.expand_more_rounded, size: 16, color: Palette.faint),
                ]),
              ),
            ),
          if (show)
            for (var i = 0; i < steps.length; i++)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Tooltip(
                  message: steps[i].command,
                  waitDuration: const Duration(milliseconds: 500),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Icon(_look(steps[i]).$1, size: 14, color: _look(steps[i]).$2),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(steps[i].label,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              fontSize: 12.5,
                              color: widget.live && i == steps.length - 1 ? Palette.text : Palette.muted)),
                    ),
                  ]),
                ),
              ),
          if (widget.live) const Padding(padding: EdgeInsets.only(top: 4), child: _Dots()),
        ]),
      ),
    );
  }
}

/// "Thinking" pulse: three dots breathing in turn.
class _Dots extends StatefulWidget {
  const _Dots();

  @override
  State<_Dots> createState() => _DotsState();
}

class _DotsState extends State<_Dots> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1100))..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: _c,
        builder: (_, _) => Row(mainAxisSize: MainAxisSize.min, children: [
          for (var i = 0; i < 3; i++)
            Container(
              width: 6,
              height: 6,
              margin: const EdgeInsets.only(right: 4),
              decoration: BoxDecoration(
                color: Palette.brand.withValues(
                    alpha: 0.25 + 0.75 * (1 - ((_c.value * 3 - i) % 3).clamp(0, 1).toDouble()).abs()),
                shape: BoxShape.circle,
              ),
            ),
          const SizedBox(width: 6),
          const Text('Gambit is thinking', style: TextStyle(color: Palette.muted, fontSize: 12.5)),
        ]),
      );
}

/// A reply: text with light markdown, boards and game cards.
class _Reply extends StatelessWidget {
  const _Reply({required this.text, required this.failed});
  final String text;
  final bool failed;

  @override
  Widget build(BuildContext context) {
    final parts = parseGambitReply(text);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      for (final p in parts)
        switch (p) {
          GambitText(:final text) => _Markdown(text: text, color: failed ? Palette.loss : Palette.text),
          GambitBoard() => _BoardCard(board: p),
          GambitGame(:final gameId) => _GameCard(gameId: gameId),
        },
    ]);
  }
}

/// Paragraphs, bullet lists, **bold**, *italic* and `code`: what coach replies use.
class _Markdown extends StatelessWidget {
  const _Markdown({required this.text, required this.color});
  final String text;
  final Color color;

  static final _inline = RegExp(r'\*\*(.+?)\*\*|`([^`]+)`|(?<![\w*])[*_]([^*_\n]+)[*_](?![\w*])');

  List<InlineSpan> _spans(String s, TextStyle base) {
    final out = <InlineSpan>[];
    var at = 0;
    for (final m in _inline.allMatches(s)) {
      if (m.start > at) out.add(TextSpan(text: s.substring(at, m.start)));
      if (m.group(1) != null) {
        out.add(TextSpan(text: m.group(1), style: const TextStyle(fontWeight: FontWeight.w700, color: Colors.white)));
      } else if (m.group(2) != null) {
        out.add(TextSpan(
            text: m.group(2),
            style: const TextStyle(fontFamily: monoFont, fontSize: 13, color: Palette.brandHi, backgroundColor: Palette.panelHi)));
      } else {
        out.add(TextSpan(text: m.group(3), style: const TextStyle(fontStyle: FontStyle.italic)));
      }
      at = m.end;
    }
    if (at < s.length) out.add(TextSpan(text: s.substring(at)));
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final base = TextStyle(fontSize: 14, height: 1.55, color: color);
    final blocks = <Widget>[];
    for (final para in text.split(RegExp(r'\n\s*\n'))) {
      final lines = para.split('\n');
      for (final raw in lines) {
        final line = raw.trimRight();
        if (line.trim().isEmpty) continue;
        final bullet = RegExp(r'^\s*([-*•]|\d+[.)])\s+(.*)$').firstMatch(line);
        final heading = RegExp(r'^#{1,4}\s+(.*)$').firstMatch(line);
        if (heading != null) {
          blocks.add(Padding(
            padding: const EdgeInsets.only(top: 6, bottom: 4),
            child: Text(heading.group(1)!, style: base.copyWith(fontWeight: FontWeight.w800, fontSize: 15)),
          ));
        } else if (bullet != null) {
          final marker = bullet.group(1)!;
          blocks.add(Padding(
            padding: const EdgeInsets.only(bottom: 4, left: 2),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              SizedBox(
                width: 18,
                child: Text(RegExp(r'\d').hasMatch(marker) ? marker : '•',
                    style: base.copyWith(color: Palette.brandHi, fontWeight: FontWeight.w700)),
              ),
              Expanded(child: SelectableText.rich(TextSpan(style: base, children: _spans(bullet.group(2)!, base)))),
            ]),
          ));
        } else {
          blocks.add(Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: SelectableText.rich(TextSpan(style: base, children: _spans(line, base))),
          ));
        }
      }
      blocks.add(const SizedBox(height: 6));
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: blocks);
  }
}

class _BoardCard extends StatelessWidget {
  const _BoardCard({required this.board});
  final GambitBoard board;

  @override
  Widget build(BuildContext context) {
    Setup setup;
    try {
      setup = Setup.parseFen(board.fen);
    } catch (_) {
      return const SizedBox.shrink();
    }
    final shapes = <Shape>{
      for (var i = 0; i < board.arrows.length; i++)
        if (NormalMove.fromUci(board.arrows[i]) case final mv)
          Arrow(
            color: i == 0 ? const Color(0xCC81B64C) : const Color(0xCC4A90D9),
            orig: mv.from,
            dest: mv.to,
          ),
    };
    final settings = boardSettings;
    return LayoutBuilder(builder: (context, c) {
      final size = c.maxWidth.clamp(160.0, 300.0);
      return Padding(
        padding: const EdgeInsets.only(top: 4, bottom: 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(8),
              boxShadow: const [BoxShadow(color: Color(0x66000000), blurRadius: 18, offset: Offset(0, 8))],
            ),
            child: BoardLabel(fen: board.fen, child: StaticChessboard(
              size: size,
              orientation: setup.turn,
              fen: board.fen,
              shapes: shapes,
              settings: StaticChessboardSettings(
                colorScheme: settings.colorScheme,
                pieceAssets: settings.pieceAssets,
                borderRadius: const BorderRadius.all(Radius.circular(8)),
              ),
            )),
          ),
          const SizedBox(height: 6),
          Row(children: [
            Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(
                color: setup.turn == Side.white ? Colors.white : Colors.black,
                shape: BoxShape.circle,
                border: Border.all(color: Palette.faint, width: 0.5),
              ),
            ),
            const SizedBox(width: 6),
            Text('${setup.turn == Side.white ? 'White' : 'Black'} to move',
                style: const TextStyle(color: Palette.muted, fontSize: 11.5)),
            const SizedBox(width: 8),
            InkWell(
              borderRadius: BorderRadius.circular(4),
              onTap: () {
                Clipboard.setData(ClipboardData(text: board.fen));
                ScaffoldMessenger.maybeOf(context)
                  ?..hideCurrentSnackBar()
                  ..showSnackBar(const SnackBar(content: Text('FEN copied')));
              },
              child: const Padding(
                padding: EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                child: Text('Copy FEN', style: TextStyle(color: Palette.faint, fontSize: 11.5)),
              ),
            ),
          ]),
        ]),
      );
    });
  }
}

class _GameCard extends StatefulWidget {
  const _GameCard({required this.gameId});
  final String gameId;

  @override
  State<_GameCard> createState() => _GameCardState();
}

class _GameCardState extends State<_GameCard> {
  Future<GameDetail>? _f;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _f ??= AppScope.of(context).hub.game(widget.gameId);
  }

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 2, bottom: 12),
        child: FutureBuilder<GameDetail>(
          future: _f,
          builder: (context, snap) {
            final g = snap.data?.summary;
            final title = g == null ? 'Open game' : '${g.white} vs ${g.black}';
            final sub = g == null
                ? widget.gameId
                : [g.result, if (g.timeClass != null) g.timeClass!, if (g.opening != null) g.opening!].join(' · ');
            return Pressable(
              scale: 0.98,
              onTap: () => Navigator.of(context)
                  .push(MaterialPageRoute(builder: (_) => ReviewPage(gameId: widget.gameId))),
              child: Container(
                constraints: const BoxConstraints(maxWidth: 420),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Palette.panel,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: Palette.line, width: 0.5),
                ),
                child: Row(children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(color: Palette.brandDim, borderRadius: BorderRadius.circular(9)),
                    child: const Icon(Icons.insights_rounded, size: 19, color: Palette.brandHi),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(title, maxLines: 1, overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5)),
                      const SizedBox(height: 2),
                      Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: Palette.muted, fontSize: 12)),
                    ]),
                  ),
                  const Icon(Icons.chevron_right_rounded, color: Palette.faint),
                ]),
              ),
            );
          },
        ),
      );
}
