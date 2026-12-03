import 'package:flutter/material.dart';

import 'theme.dart';

/// Building blocks for pages on the desktop, sized like native Windows controls: a pinned
/// toolbar instead of a big web-style headline, 30 px buttons, segmented filters, table rows.

/// A page's toolbar: title (and optional status) on the left, commands on the right.
/// Sits at the top of the page canvas with a hairline under it; content scrolls below.
class PageToolbar extends StatelessWidget {
  const PageToolbar({super.key, required this.title, this.status = const [], this.actions = const [], this.bottom});
  final String title;
  final List<Widget> status;
  final List<Widget> actions;

  /// A second row (filters, tabs) that belongs to the toolbar.
  final Widget? bottom;

  @override
  Widget build(BuildContext context) => Container(
        decoration: const BoxDecoration(
          color: Palette.bg,
          border: Border(bottom: BorderSide(color: Palette.line, width: 0.5)),
        ),
        padding: EdgeInsets.fromLTRB(20, 0, 14, bottom == null ? 0 : 10),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SizedBox(
            height: 52,
            child: Row(children: [
              Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700, letterSpacing: -0.2)),
              if (status.isNotEmpty) ...[
                const SizedBox(width: 16),
                Container(width: 1, height: 16, color: Palette.line),
                const SizedBox(width: 16),
                for (var i = 0; i < status.length; i++) ...[if (i > 0) const SizedBox(width: 14), status[i]],
              ],
              const Spacer(),
              for (var i = 0; i < actions.length; i++) ...[if (i > 0) const SizedBox(width: 6), actions[i]],
            ]),
          ),
          if (bottom != null) bottom!,
        ]),
      );
}

/// Small coloured dot + label, for status in a toolbar.
class StatusDot extends StatelessWidget {
  const StatusDot({super.key, required this.ok, required this.label});
  final bool ok;
  final String label;

  @override
  Widget build(BuildContext context) => Tooltip(
        message: ok ? '$label is ready' : '$label is not available',
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(color: ok ? Palette.accent : Palette.gold, shape: BoxShape.circle),
          ),
          const SizedBox(width: 6),
          Text(ok ? label : '$label off', style: const TextStyle(color: Palette.muted, fontSize: 12.5)),
        ]),
      );
}

/// A toolbar command: 30 px tall, icon + label, quiet until hovered. [primary] fills it green.
class ToolbarButton extends StatefulWidget {
  const ToolbarButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.iconColor,
    this.primary = false,
    this.tooltip,
  });
  final String label;
  final IconData? icon;
  final Color? iconColor;
  final VoidCallback? onPressed;
  final bool primary;
  final String? tooltip;

  @override
  State<ToolbarButton> createState() => _ToolbarButtonState();
}

class _ToolbarButtonState extends State<ToolbarButton> {
  bool _hover = false, _down = false;

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onPressed != null;
    final primary = widget.primary;
    final bg = primary
        ? (_down ? Palette.accentDim : (_hover ? const Color(0xFF8FC25A) : Palette.accent))
        : (_down ? Palette.panelHi : (_hover ? Palette.panel : Colors.transparent));
    final fg = !enabled ? Palette.faint : (primary ? Colors.white : Palette.text);
    final button = MouseRegion(
      cursor: enabled ? SystemMouseCursors.click : MouseCursor.defer,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = _down = false),
      child: GestureDetector(
        onTapDown: enabled ? (_) => setState(() => _down = true) : null,
        onTapUp: enabled ? (_) => setState(() => _down = false) : null,
        onTapCancel: () => setState(() => _down = false),
        onTap: widget.onPressed,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 90),
          height: 30,
          padding: EdgeInsets.symmetric(horizontal: widget.label.isEmpty ? 7 : 11),
          decoration: BoxDecoration(
            color: enabled ? bg : Colors.transparent,
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: primary || _hover ? Colors.transparent : Palette.line, width: 0.5),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            if (widget.icon != null)
              Icon(widget.icon, size: 16, color: enabled ? (widget.iconColor ?? fg) : Palette.faint),
            if (widget.icon != null && widget.label.isNotEmpty) const SizedBox(width: 7),
            if (widget.label.isNotEmpty)
              Text(widget.label, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: fg)),
          ]),
        ),
      ),
    );
    return widget.tooltip == null
        ? button
        : Tooltip(message: widget.tooltip!, waitDuration: const Duration(milliseconds: 500), child: button);
  }
}

/// Windows-style segmented control: one rounded box, the chosen segment raised.
class Segmented<T> extends StatelessWidget {
  const Segmented({super.key, required this.options, required this.value, required this.onChanged});
  final List<(T, String, IconData?)> options;
  final T value;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) => Container(
        height: 30,
        padding: const EdgeInsets.all(2),
        decoration: BoxDecoration(
          color: Palette.base,
          borderRadius: BorderRadius.circular(7),
          border: Border.all(color: Palette.line, width: 0.5),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          for (final o in options)
            _Segment(
              label: o.$2,
              icon: o.$3,
              selected: o.$1 == value,
              onTap: () => onChanged(o.$1),
            ),
        ]),
      );
}

class _Segment extends StatefulWidget {
  const _Segment({required this.label, required this.selected, required this.onTap, this.icon});
  final String label;
  final IconData? icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_Segment> createState() => _SegmentState();
}

class _SegmentState extends State<_Segment> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final sel = widget.selected;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          padding: const EdgeInsets.symmetric(horizontal: 10),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: sel ? Palette.panelHi : (_hover ? Palette.panel : Colors.transparent),
            borderRadius: BorderRadius.circular(5),
            boxShadow: sel ? const [BoxShadow(color: Color(0x40000000), blurRadius: 2, offset: Offset(0, 1))] : null,
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            if (widget.icon != null) ...[
              Icon(widget.icon, size: 14, color: sel ? Palette.accent : Palette.muted),
              const SizedBox(width: 5),
            ],
            Text(widget.label,
                style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: sel ? FontWeight.w600 : FontWeight.w500,
                    color: sel ? Palette.text : Palette.muted)),
          ]),
        ),
      ),
    );
  }
}

/// A row of numbers in one strip with dividers, instead of a grid of big cards.
class StatStrip extends StatelessWidget {
  const StatStrip({super.key, required this.items, this.trailing});
  final List<StatItem> items;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(vertical: 12),
        decoration: BoxDecoration(
          color: Palette.panel,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: const Color(0x0FFFFFFF)),
        ),
        child: IntrinsicHeight(
          child: Row(children: [
            for (var i = 0; i < items.length; i++) ...[
              if (i > 0) const VerticalDivider(width: 1, thickness: 0.5, color: Palette.line),
              Expanded(flex: items[i].flex, child: items[i]),
            ],
            if (trailing != null) ...[
              const VerticalDivider(width: 1, thickness: 0.5, color: Palette.line),
              trailing!,
            ],
          ]),
        ),
      );
}

class StatItem extends StatelessWidget {
  const StatItem({super.key, required this.label, required this.value, this.sub, this.color, this.flex = 1, this.extra});
  final String label, value;
  final String? sub;
  final Color? color;
  final int flex;
  final Widget? extra;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.center, children: [
          Text(label, style: const TextStyle(color: Palette.muted, fontSize: 11.5, fontWeight: FontWeight.w600)),
          const SizedBox(height: 3),
          Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
            Text(value,
                style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700, color: color, letterSpacing: -0.3)),
            if (sub != null) ...[
              const SizedBox(width: 8),
              Flexible(
                child: Text(sub!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Palette.muted, fontSize: 12)),
              ),
            ],
          ]),
          if (extra != null) ...[const SizedBox(height: 8), extra!],
        ]),
      );
}

/// Header for a table of rows (column titles, muted, small caps feel).
class TableHeader extends StatelessWidget {
  const TableHeader({super.key, required this.cells});
  final List<(String, int)> cells; // (title, flex); flex 0 = fixed 40 px

  @override
  Widget build(BuildContext context) => Container(
        height: 32,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: Palette.line, width: 0.5))),
        child: Row(children: [
          for (final c in cells)
            c.$2 == 0
                ? SizedBox(width: 40, child: Text(c.$1, style: _style))
                : Expanded(flex: c.$2, child: Text(c.$1, style: _style)),
        ]),
      );

  static const _style = TextStyle(color: Palette.muted, fontSize: 11.5, fontWeight: FontWeight.w600);
}
