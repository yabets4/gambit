import 'dart:math' show min;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:screen_retriever/screen_retriever.dart';
import 'package:window_manager/window_manager.dart';

import 'app_state.dart';
import 'l10n/app_localizations.dart';
import 'ui/desktop_chrome.dart' show ownTitleBar;
import 'ui/home_shell.dart';
import 'ui/hub_gate.dart';
import 'ui/theme.dart';
import 'ui/welcome_page.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (AppState.isPhone) {
    // Draw behind the status and navigation bars, as current Android and iOS apps do; the bars
    // stay transparent so the app's own background and bottom bar show through.
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    SystemChrome.setSystemUIOverlayStyle(systemBars);
  }
  if (ownTitleBar) {
    // A real desktop window: the app draws its own title bar (with the command search and
    // Gambit) and keeps Windows' snap layouts, shadow and resize edges.
    await windowManager.ensureInitialized();
    // Fit the screen: 1440x900 at most, never wider or taller than 90% of the work area (at 150%
    // scaling a fixed 1440 px window runs off a laptop screen and hides the close button).
    var size = const Size(1440, 900);
    try {
      final area = (await screenRetriever.getPrimaryDisplay()).visibleSize;
      if (area != null) size = Size(min(size.width, area.width * 0.9), min(size.height, area.height * 0.9));
    } catch (_) {}
    await windowManager.waitUntilReadyToShow(
      WindowOptions(
        title: 'Gambit',
        size: size,
        minimumSize: const Size(900, 600),
        center: true,
        backgroundColor: Color(0xFF161513),
        titleBarStyle: TitleBarStyle.hidden,
      ),
      () async {
        await windowManager.show();
        await windowManager.focus();
      },
    );
  }
  await BoardLook.instance.load();
  final state = await AppState.load();
  state.startSync(); // a paired phone syncs with its PC; otherwise this does nothing
  runApp(AppScope(state: state, child: const ChessTrainerApp()));
}

class ChessTrainerApp extends StatelessWidget {
  const ChessTrainerApp({super.key});

  @override
  Widget build(BuildContext context) {
    // Rebuild everything when the board look changes in Settings, so every board follows.
    return ValueListenableBuilder(
      valueListenable: BoardLook.instance,
      builder: (context, _, _) => MaterialApp(
      title: 'Gambit',
      debugShowCheckedModeBanner: false,
      theme: buildTheme(),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: ownTitleBar ? const HubGate(child: _Home()) : const _Home(),
      ),
    );
  }
}

/// The first-run wizard until it is done (or while sample games are open: the app itself).
class _Home extends StatelessWidget {
  const _Home();

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    return s.onboarded || s.demo ? const HomeShell() : const WelcomePage();
  }
}
