import 'package:chess_core/chess_core.dart' show HubException, MoveClass;
import 'package:chessground/chessground.dart';
import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter/cupertino.dart' show CupertinoPageTransitionsBuilder;
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show HapticFeedback, SystemUiOverlayStyle;
import 'package:shared_preferences/shared_preferences.dart';

import '../app_state.dart';

/// One palette for the whole app: warm charcoal surfaces, green accent.
///
/// The desktop shell layers it like a native Windows app: [base] is the window itself (title bar,
/// navigation, status bar), [bg] the canvas pages sit on, [panel] / [panelHi] surfaces on it.
abstract final class Palette {
  static const base = Color(0xFF161513);
  static const bg = Color(0xFF1C1B19);
  static const panel = Color(0xFF262522);
  static const panelHi = Color(0xFF302E2B);
  static const hover = Color(0xFF2C2B28);
  static const line = Color(0xFF3B3935);
  static const text = Color(0xFFEDEBE8);
  static const muted = Color(0xFF9E9A93);
  static const faint = Color(0xFF77736C);
  static const accent = Color(0xFF81B64C);
  static const accentDim = Color(0xFF4F7330);
  static const win = Color(0xFF81B64C);
  static const loss = Color(0xFFE0533F);
  static const draw = Color(0xFF9E9A93);
  static const gold = Color(0xFFF2C14E);
  static const info = Color(0xFF4A90D9);

  // The app's own chrome and actions use the same green.
  static const brand = accent;
  static const brandHi = Color(0xFFA6C35A);
  static const brandDim = accentDim;

  /// Behind Gambit's mark.
  static const brandGradient = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [Color(0xFFA6C35A), Color(0xFF81B64C), Color(0xFF5E8A36)],
  );

  static Color accuracy(double v) {
    if (v >= 90) return const Color(0xFF81B64C);
    if (v >= 80) return const Color(0xFFA6C35A);
    if (v >= 70) return const Color(0xFFF2C14E);
    if (v >= 55) return const Color(0xFFF2994A);
    return const Color(0xFFE0533F);
  }
}

/// Mono numerals for clocks, evals and counters (Windows ships Consolas everywhere).
const monoFont = 'Consolas';

/// Phone or tablet: touch first, no keyboard to mention, haptics available.
bool get touchDevice =>
    defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS;

/// One plain sentence for an error, never a raw exception. [doing] names the action that failed
/// ("save the note"), so the message reads "Couldn't save the note: your PC isn't reachable."
String friendlyError(Object error, {String? doing}) {
  final String why;
  if (isConnectionError(error)) {
    why = "your PC isn't reachable";
  } else if (error is HubException) {
    why = error.message;
  } else {
    why = '$error'.replaceFirst(RegExp(r'^(Exception|Bad state|Hub error \d+):\s*'), '');
  }
  if (doing == null) {
    return isConnectionError(error) ? "Your PC isn't reachable right now." : why;
  }
  return "Couldn't $doing: $why${why.endsWith('.') ? '' : '.'}";
}

/// Show [friendlyError] as a floating snackbar, replacing any snackbar already showing.
void showError(BuildContext context, Object error, {String? doing}) {
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (messenger == null) return;
  final offline = isConnectionError(error);
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(
      content: Row(children: [
        Icon(offline ? Icons.wifi_off_rounded : Icons.error_outline_rounded,
            size: 18, color: offline ? Palette.gold : Palette.loss),
        const SizedBox(width: 10),
        Expanded(child: Text(friendlyError(error, doing: doing))),
      ]),
    ));
}

/// Put above each tab's page by the phone shell. The page then starts with a [LargeTitle] of
/// [title]; as it scrolls under the shell's top bar, the bar fades in the same title, small
/// (the collapsing large title of native apps). Pages check [ShellTitle.above].
class ShellTitle extends InheritedWidget {
  const ShellTitle({super.key, required this.title, required super.child, this.desktop = false});
  final String title;

  /// Desktop: the shell draws a toolbar with the title, so the page shows none of its own.
  final bool desktop;

  static ShellTitle? _of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<ShellTitle>();
  static bool above(BuildContext context) => _of(context)?.desktop == false;

  /// The page's large title under the shell, or null when the page draws its own (desktop).
  static Widget? large(BuildContext context) {
    final t = _of(context);
    if (t == null) return null;
    return t.desktop ? const SizedBox.shrink() : LargeTitle(t.title);
  }

  @override
  bool updateShouldNotify(ShellTitle oldWidget) => title != oldWidget.title || desktop != oldWidget.desktop;
}

/// Big page title at the top of a phone tab's content. [LargeTitle.height] is how far it scrolls
/// before the shell's small title takes over.
class LargeTitle extends StatelessWidget {
  const LargeTitle(this.text, {super.key});
  final String text;

  static const height = 44.0;

  @override
  Widget build(BuildContext context) => SizedBox(
        height: height,
        child: Align(
          alignment: Alignment.bottomLeft,
          child: Text(text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 32, fontWeight: FontWeight.w800, letterSpacing: -0.9, height: 1.1)),
        ),
      );
}

/// Small, consistent buzzes. No-ops on desktop.
abstract final class Haptics {
  /// Switching tabs, toggling a filter or a star.
  static void tick() => HapticFeedback.selectionClick();

  /// The right move in a drill or puzzle.
  static void right() => HapticFeedback.lightImpact();

  /// A puzzle solved.
  static void success() => HapticFeedback.mediumImpact();

  /// A wrong move: the piece snaps back.
  static void wrong() => HapticFeedback.heavyImpact();
}

/// Status and navigation bars drawn over the app (edge to edge): transparent, light icons.
const systemBars = SystemUiOverlayStyle(
  statusBarColor: Colors.transparent,
  statusBarIconBrightness: Brightness.light,
  statusBarBrightness: Brightness.dark,
  systemNavigationBarColor: Colors.transparent,
  systemNavigationBarDividerColor: Colors.transparent,
  systemNavigationBarIconBrightness: Brightness.light,
  systemNavigationBarContrastEnforced: false,
);

ThemeData buildTheme() {
  final android = defaultTargetPlatform == TargetPlatform.android;
  // Mouse and keyboard: controls sized like native Windows ones (32 px), not touch targets.
  final desk = !touchDevice;
  final btnPad = desk ? const EdgeInsets.symmetric(horizontal: 14, vertical: 10) : const EdgeInsets.symmetric(horizontal: 18, vertical: 14);
  final btnFont = desk ? 13.0 : 14.0;
  final btnRadius = desk ? 6.0 : 8.0;
  final scheme = ColorScheme.fromSeed(
    seedColor: Palette.brand,
    brightness: Brightness.dark,
  ).copyWith(
    primary: Palette.brand,
    onPrimary: Colors.white,
    secondary: Palette.accent,
    surface: Palette.panel,
    onSurface: Palette.text,
    surfaceContainerHighest: Palette.panelHi,
    outline: Palette.line,
  );
  final base = ThemeData(colorScheme: scheme, useMaterial3: true, brightness: Brightness.dark);
  return base.copyWith(
    scaffoldBackgroundColor: Palette.bg,
    dividerColor: Palette.line,
    textTheme: base.textTheme.apply(bodyColor: Palette.text, displayColor: Palette.text, fontFamily: 'Segoe UI'),
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: Palette.brand,
      selectionColor: Palette.brand.withValues(alpha: 0.35),
      selectionHandleColor: Palette.brand,
    ),
    scrollbarTheme: ScrollbarThemeData(
      thickness: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.hovered) ? 8 : 4),
      thumbColor: WidgetStateProperty.all(const Color(0x55FFFFFF)),
      radius: const Radius.circular(8),
      crossAxisMargin: 2,
    ),
    progressIndicatorTheme: const ProgressIndicatorThemeData(color: Palette.brand, linearTrackColor: Palette.panelHi),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? Colors.white : Palette.muted),
      trackColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? Palette.brand : Palette.panelHi),
      trackOutlineColor: WidgetStateProperty.all(Colors.transparent),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: Palette.panel,
      selectedColor: Palette.brandDim,
      side: const BorderSide(color: Palette.line, width: 0.5),
      labelStyle: const TextStyle(color: Palette.text, fontSize: 13, fontFamily: 'Segoe UI'),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: Palette.panel,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: Palette.line, width: 0.5),
      ),
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: Palette.panel,
      surfaceTintColor: Colors.transparent,
      dragHandleColor: Palette.faint,
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: Palette.panelHi,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: const BorderSide(color: Palette.line, width: 0.5),
      ),
    ),
    // Each platform moves the way its own apps do: Android follows the system back gesture
    // (the page shrinks as you swipe, Android 14+), iOS slides with an edge swipe back.
    pageTransitionsTheme: const PageTransitionsTheme(builders: {
      TargetPlatform.windows: CupertinoPageTransitionsBuilder(),
      TargetPlatform.android: PredictiveBackPageTransitionsBuilder(),
      TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
    }),
    // Android expects a ripple under the finger; desktop and iOS keep the press-scale only.
    splashFactory: android ? InkSparkle.splashFactory : NoSplash.splashFactory,
    appBarTheme: const AppBarTheme(
      backgroundColor: Palette.bg,
      elevation: 0,
      scrolledUnderElevation: 0,
      systemOverlayStyle: systemBars,
    ),
    cardTheme: const CardThemeData(color: Palette.panel, elevation: 0, margin: EdgeInsets.zero),
    visualDensity: desk ? VisualDensity.compact : VisualDensity.standard,
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: Palette.accent,
        textStyle: TextStyle(fontWeight: FontWeight.w600, fontSize: btnFont, fontFamily: 'Segoe UI'),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(btnRadius)),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: Palette.brand,
        foregroundColor: Colors.white,
        textStyle: TextStyle(fontWeight: FontWeight.w700, fontSize: btnFont, fontFamily: 'Segoe UI'),
        padding: btnPad,
        visualDensity: desk ? VisualDensity.compact : null,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(btnRadius)),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: Palette.text,
        textStyle: TextStyle(fontWeight: FontWeight.w600, fontSize: btnFont, fontFamily: 'Segoe UI'),
        side: const BorderSide(color: Palette.line),
        padding: btnPad,
        visualDensity: desk ? VisualDensity.compact : null,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(btnRadius)),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: Palette.panelHi,
      hintStyle: const TextStyle(color: Palette.faint),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide.none),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: const BorderSide(color: Palette.brand, width: 1.2),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: Palette.panelHi,
      contentTextStyle: const TextStyle(color: Palette.text, fontSize: 14, height: 1.35, fontFamily: 'Segoe UI'),
      actionTextColor: Palette.brandHi,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: Palette.line, width: 0.5),
      ),
      elevation: 0,
    ),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(color: Palette.panelHi, borderRadius: BorderRadius.circular(6)),
      textStyle: const TextStyle(color: Palette.text),
    ),
  );
}

ChessboardColorScheme _solid(Color light, Color dark, Color lastMove) => ChessboardColorScheme(
      lightSquare: light,
      darkSquare: dark,
      background: SolidColorChessboardBackground(lightSquare: light, darkSquare: dark),
      whiteCoordBackground: SolidColorChessboardBackground(lightSquare: light, darkSquare: dark, coordinates: true),
      blackCoordBackground: SolidColorChessboardBackground(
          lightSquare: light, darkSquare: dark, coordinates: true, orientation: Side.black),
      lastMove: HighlightDetails(solidColor: lastMove),
      selected: const HighlightDetails(solidColor: Color.fromRGBO(216, 85, 0, 0.3)),
      validMoves: const Color(0x33000000),
      validPremoves: const Color(0x40203085),
    );

/// Board colours offered in Settings. Green is the original.
final boardThemes = <String, ChessboardColorScheme>{
  'Green': ChessboardColorScheme.green,
  'Slate': _solid(const Color(0xFFE9E4D8), const Color(0xFF7D8DA6), const Color(0x66FFD27A)),
  'Walnut': ChessboardColorScheme.brown,
  'Ice': ChessboardColorScheme.blue2,
  'Marble': ChessboardColorScheme.grey,
  'Maple': ChessboardColorScheme.wood,
};

/// Piece sets offered in Settings: the clean, readable ones.
const pieceSets = <String, PieceSet>{
  'California': PieceSet.california,
  'Classic': PieceSet.cburnett,
  'Maestro': PieceSet.maestro,
  'Cardinal': PieceSet.cardinal,
  'Fresca': PieceSet.fresca,
  'Merida': PieceSet.merida,
  'Alpha': PieceSet.alpha,
  'Staunty': PieceSet.staunty,
};

/// The board look picked in Settings. The app rebuilds when it changes, so every board follows.
class BoardLook extends ValueNotifier<({String board, String pieces})> {
  BoardLook._() : super((board: 'Green', pieces: 'California'));
  static final instance = BoardLook._();

  static const _key = 'boardLook';
  static const _cbKey = 'colorBlindGrades';

  /// Grade colours from the colour-blind-safe palette (Settings; off by default).
  bool get colorBlindGrades => MoveClass.colorBlind;

  Future<void> setColorBlindGrades(bool on) async {
    MoveClass.colorBlind = on;
    await (await SharedPreferences.getInstance()).setBool(_cbKey, on);
    notifyListeners();
  }

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    MoveClass.colorBlind = prefs.getBool(_cbKey) ?? false;
    final saved = prefs.getStringList(_key);
    if (saved != null && saved.length == 2 && boardThemes.containsKey(saved[0]) && pieceSets.containsKey(saved[1])) {
      value = (board: saved[0], pieces: saved[1]);
    }
  }

  Future<void> set({String? board, String? pieces}) async {
    value = (board: board ?? value.board, pieces: pieces ?? value.pieces);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_key, [value.board, value.pieces]);
  }
}

ChessboardSettings get boardSettings {
  final look = BoardLook.instance.value;
  return ChessboardSettings(
    colorScheme: boardThemes[look.board] ?? ChessboardColorScheme.green,
    pieceAssets: (pieceSets[look.pieces] ?? PieceSet.california).assets,
    enableCoordinates: true,
    showValidMoves: false,
    borderRadius: const BorderRadius.all(Radius.circular(4)),
    boxShadow: const [BoxShadow(color: Color(0x66000000), blurRadius: 16, offset: Offset(0, 6))],
  );
}

/// Rounded panel used everywhere instead of Material cards.
/// Hairline top edge reads as light catching the surface.
class Panel extends StatelessWidget {
  const Panel({super.key, required this.child, this.padding = const EdgeInsets.all(16), this.color});
  final Widget child;
  final EdgeInsets padding;
  final Color? color;

  @override
  Widget build(BuildContext context) => Container(
        padding: padding,
        decoration: BoxDecoration(
          color: color ?? Palette.panel,
          borderRadius: BorderRadius.circular(12),
          border: const Border(top: BorderSide(color: Color(0x0FFFFFFF))),
        ),
        child: child,
      );
}

/// True when the OS asks for reduced motion.
bool reduceMotion(BuildContext context) => MediaQuery.disableAnimationsOf(context);

/// One-shot entrance: fade + 8px rise, ease-out 240ms, staggered by [index]
/// (40ms steps, capped). Plays once on mount; skipped when [animate] is false
/// or the OS asks for reduced motion (then it is a plain fade).
class Reveal extends StatefulWidget {
  const Reveal({super.key, required this.child, this.index = 0, this.animate = true});
  final Widget child;
  final int index;
  final bool animate;

  @override
  State<Reveal> createState() => _RevealState();
}

class _RevealState extends State<Reveal> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 240));
  late final Animation<double> _t = CurvedAnimation(parent: _c, curve: const Cubic(0.23, 1, 0.32, 1));
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (!widget.animate) {
      _c.value = 1;
      return;
    }
    Future<void>.delayed(Duration(milliseconds: 40 * widget.index.clamp(0, 8)), () {
      if (mounted) _c.forward();
    });
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final still = reduceMotion(context);
    return AnimatedBuilder(
      animation: _t,
      child: widget.child,
      builder: (_, child) => Opacity(
        opacity: _t.value,
        child: Transform.translate(offset: Offset(0, still ? 0 : 8 * (1 - _t.value)), child: child),
      ),
    );
  }
}

/// Instant press feedback: scales down on pointer-down (not on release),
/// springs back on up/cancel. Implicit animation, so it is interruptible
/// and always starts from the current on-screen scale.
class Pressable extends StatefulWidget {
  const Pressable({super.key, required this.child, this.onTap, this.onLongPress, this.scale = 0.97});
  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final double scale;

  @override
  State<Pressable> createState() => _PressableState();
}

class _PressableState extends State<Pressable> {
  bool _down = false;

  void _set(bool v) {
    if (_down != v) setState(() => _down = v);
  }

  @override
  Widget build(BuildContext context) {
    final still = reduceMotion(context);
    return MouseRegion(
      cursor: widget.onTap == null ? MouseCursor.defer : SystemMouseCursors.click,
      child: Listener(
        onPointerDown: (_) => _set(true),
        onPointerUp: (_) => _set(false),
        onPointerCancel: (_) => _set(false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          onLongPress: widget.onLongPress,
          child: AnimatedScale(
            scale: _down && !still ? widget.scale : 1,
            duration: Duration(milliseconds: _down ? 90 : 320),
            curve: _down ? Curves.easeOut : Curves.easeOutBack,
            child: widget.child,
          ),
        ),
      ),
    );
  }
}

/// True when an error text means the hub was not reached (timeout, refused, no route), as opposed
/// to the hub answering with a problem.
bool isConnectionError(Object? e) {
  if (e == null) return false;
  final s = '$e';
  if (s.startsWith('Hub error')) return false;
  return s.contains('TimeoutException') ||
      s.contains('SocketException') ||
      s.contains('ClientException') ||
      s.contains('Connection') ||
      s.contains('Failed host lookup') ||
      s.contains('Network is unreachable');
}

/// One calm card for every failure: icon, plain title, one line of detail, Retry.
/// Connection failures get a friendly message instead of the raw exception.
class ErrorCard extends StatelessWidget {
  const ErrorCard({super.key, required this.error, this.onRetry, this.compact = false});
  final Object error;
  final VoidCallback? onRetry;

  /// Inline banner (inside a page) instead of a centered block.
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final conn = isConnectionError(error);
    // On the phone an unreachable PC is normal (asleep, other network). Say what is missing and
    // when it comes back instead of raising an alarm.
    final phone = conn && AppScope.maybeOf(context)?.offlineEnabled == true;
    final title = phone ? 'Not on this phone yet' : (conn ? "Can't reach your PC" : 'Something went wrong');
    final detail = phone
        ? "This page hasn't been saved for offline use. It downloads the next time the phone reaches your PC."
        : (conn ? 'Make sure the hub is running on the PC and both devices are on the same network.' : friendlyError(error));
    final icon = phone ? Icons.cloud_off_rounded : (conn ? Icons.wifi_off_rounded : Icons.error_outline_rounded);
    final tint = phone ? Palette.muted : (conn ? Palette.gold : Palette.loss);

    final retry = onRetry == null
        ? null
        : Pressable(
            child: OutlinedButton.icon(
              onPressed: onRetry,
              icon: const Icon(Icons.refresh_rounded, size: 18),
              label: const Text('Retry'),
            ),
          );

    if (compact) {
      return Container(
        padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
        decoration: BoxDecoration(
          color: Palette.panel,
          borderRadius: BorderRadius.circular(12),
          border: Border(left: BorderSide(color: tint, width: 3)),
        ),
        child: Row(children: [
          Icon(icon, size: 20, color: tint),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Text(title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
              const SizedBox(height: 2),
              Text(detail,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Palette.muted, fontSize: 12.5, height: 1.35)),
            ]),
          ),
          if (onRetry != null) TextButton(onPressed: onRetry, child: const Text('Retry')),
        ]),
      );
    }

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 380),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Container(
              width: 52,
              height: 52,
              decoration: BoxDecoration(color: tint.withValues(alpha: 0.14), shape: BoxShape.circle),
              child: Icon(icon, color: tint, size: 26),
            ),
            const SizedBox(height: 14),
            Text(title, textAlign: TextAlign.center, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
            const SizedBox(height: 6),
            Text(detail,
                textAlign: TextAlign.center,
                maxLines: 4,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Palette.muted, height: 1.4)),
            if (retry != null) ...[const SizedBox(height: 16), retry],
          ]),
        ),
      ),
    );
  }
}
