import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:window_manager/window_manager.dart';

import '../app_state.dart';
import 'desktop_chrome.dart' show ownTitleBar;
import 'theme.dart';

/// Desktop: the app owns the hub. Opening the app starts it (with a loading screen until it
/// answers); closing the app shuts it down.
class HubGate extends StatefulWidget {
  const HubGate({super.key, required this.child});
  final Widget child;

  @override
  State<HubGate> createState() => _HubGateState();
}

enum _Phase { starting, ready, failed }

/// The hub folder: `GAMBIT_HUB_DIR` if set, else the nearest `hub/run_hub.py` above the app's
/// executable or the working folder (a source checkout runs the exe from `app/build/...`).
String? findHubDir() {
  final env = Platform.environment['GAMBIT_HUB_DIR'];
  if (env != null && File('$env${Platform.pathSeparator}run_hub.py').existsSync()) return env;
  final sep = Platform.pathSeparator;
  for (final start in [File(Platform.resolvedExecutable).parent, Directory.current]) {
    Directory? d = start.absolute;
    for (var i = 0; i < 10 && d != null; i++) {
      if (File('${d.path}${sep}hub${sep}run_hub.py').existsSync()) return '${d.path}${sep}hub';
      final parent = d.parent;
      d = parent.path == d.path ? null : parent;
    }
  }
  return null;
}

/// The venv's Python: pythonw.exe (no console) on Windows, bin/python elsewhere.
String hubPython(String hubDir) {
  final sep = Platform.pathSeparator;
  return Platform.isWindows
      ? '$hubDir$sep.venv${sep}Scripts${sep}pythonw.exe'
      : '$hubDir$sep.venv${sep}bin${sep}python';
}

class _HubGateState extends State<HubGate> with WindowListener {
  _Phase _phase = _Phase.starting;
  String _step = 'Connecting to the hub…';
  bool _closing = false;
  int _restarts = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final n = AppScope.of(context).hubRestarts;
    if (n != _restarts) {
      _restarts = n;
      WidgetsBinding.instance.addPostFrameCallback((_) => _restart());
    }
  }

  /// Phone access changed: stop the hub and start it again with the new listen address.
  Future<void> _restart() async {
    final hub = AppScope.of(context).hub;
    setState(() {
      _phase = _Phase.starting;
      _step = 'Restarting the hub…';
    });
    try {
      await hub.shutdownHub().timeout(const Duration(seconds: 3));
    } catch (_) {}
    for (var i = 0; i < 20 && await hub.ping(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    if (mounted) await _start();
  }

  @override
  void initState() {
    super.initState();
    if (ownTitleBar) {
      windowManager.addListener(this);
      windowManager.setPreventClose(true);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => _start());
  }

  @override
  void dispose() {
    if (ownTitleBar) windowManager.removeListener(this);
    super.dispose();
  }

  Future<void> _start() async {
    final state = AppScope.of(context);
    setState(() {
      _phase = _Phase.starting;
      _step = 'Connecting to the hub…';
    });
    if (await state.hub.ping()) return _ready();
    final hubDir = findHubDir();
    final python = hubDir == null ? null : hubPython(hubDir);
    if (hubDir == null || !File(python!).existsSync()) {
      setState(() {
        _phase = _Phase.failed;
        _step = hubDir == null
            ? 'Could not find the hub folder. Set GAMBIT_HUB_DIR to the folder that holds run_hub.py.'
            : 'The hub has no Python environment yet. In $hubDir run: python -m venv .venv, then install requirements.txt.';
      });
      return;
    }
    setState(() => _step = 'Starting the hub…');
    try {
      await Process.start(python, ['run_hub.py', if (state.allowPhones) '--lan'],
          workingDirectory: hubDir, mode: ProcessStartMode.detached);
    } catch (e) {
      setState(() {
        _phase = _Phase.failed;
        _step = 'Could not start the hub: $e';
      });
      return;
    }
    // Up to 60 s. Python, Stockfish and the database take a few seconds on this PC.
    for (var i = 0; i < 120; i++) {
      if (!mounted) return;
      if (i == 6) setState(() => _step = 'Loading Stockfish and your games…');
      if (i == 30) setState(() => _step = 'Still starting, almost there…');
      if (await state.hub.ping()) return _ready();
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
    if (mounted) {
      setState(() {
        _phase = _Phase.failed;
        _step = "The hub didn't answer within a minute.";
      });
    }
  }

  void _ready() {
    if (!mounted) return;
    AppScope.of(context).startSync();
    setState(() => _phase = _Phase.ready);
  }

  /// Closing the window: stop the hub first, then close.
  @override
  Future<void> onWindowClose() async {
    if (_closing) return;
    setState(() => _closing = true);
    await windowManager.hide(); // feels instant; the hub stops in the background
    try {
      await AppScope.of(context).hub.shutdownHub().timeout(const Duration(seconds: 3));
    } catch (_) {
      // Already gone or not reachable: nothing to stop.
    }
    await windowManager.setPreventClose(false);
    await windowManager.destroy();
  }

  @override
  Widget build(BuildContext context) {
    if (_phase == _Phase.ready && !_closing) return widget.child;
    final failed = _phase == _Phase.failed;
    return Scaffold(
      backgroundColor: Palette.bg,
      body: Stack(children: [
        if (ownTitleBar) const Positioned(left: 0, right: 0, top: 0, height: 40, child: DragToMoveArea(child: SizedBox.expand())),
        Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(18),
              child: Image.asset('assets/icon/app_icon.png', width: 84, height: 84),
            ),
            const SizedBox(height: 20),
            const Text('Gambit', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800, letterSpacing: -0.5)),
            const SizedBox(height: 18),
            if (!failed)
              const SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(strokeWidth: 2.4, color: Palette.accent),
              )
            else
              const Icon(Icons.error_outline_rounded, color: Palette.loss, size: 26),
            const SizedBox(height: 14),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Text(_closing ? 'Stopping the hub…' : _step,
                  textAlign: TextAlign.center, style: const TextStyle(color: Palette.muted, fontSize: 13.5)),
            ),
            if (failed && !_closing) ...[
              const SizedBox(height: 18),
              Row(mainAxisSize: MainAxisSize.min, children: [
                FilledButton.icon(
                  onPressed: _start,
                  icon: const Icon(Icons.refresh_rounded, size: 18),
                  label: const Text('Try again'),
                ),
                const SizedBox(width: 10),
                OutlinedButton(
                  onPressed: () => setState(() => _phase = _Phase.ready),
                  child: const Text('Open anyway'),
                ),
              ]),
            ],
          ]),
        ),
      ]),
    );
  }
}
