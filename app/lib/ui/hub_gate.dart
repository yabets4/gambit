import 'package:flutter/material.dart';
import 'package:window_manager/window_manager.dart';

import '../app_state.dart';
import 'desktop_chrome.dart' show ownTitleBar;

/// Desktop: closing the window stops Stockfish and the phone server cleanly before the app exits.
class HubGate extends StatefulWidget {
  const HubGate({super.key, required this.child});
  final Widget child;

  @override
  State<HubGate> createState() => _HubGateState();
}

class _HubGateState extends State<HubGate> with WindowListener {
  bool _closing = false;

  @override
  void initState() {
    super.initState();
    if (ownTitleBar) {
      windowManager.addListener(this);
      windowManager.setPreventClose(true);
    }
  }

  @override
  void dispose() {
    if (ownTitleBar) windowManager.removeListener(this);
    super.dispose();
  }

  @override
  Future<void> onWindowClose() async {
    if (_closing) return;
    _closing = true;
    final local = AppScope.of(context).local;
    await windowManager.hide(); // feels instant; the engine stops in the background
    try {
      await local?.close().timeout(const Duration(seconds: 3));
    } catch (_) {}
    await windowManager.setPreventClose(false);
    await windowManager.destroy();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
