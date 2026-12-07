import 'dart:io';

import 'package:chess_core/chess_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_state.dart';
import 'theme.dart';

/// Phone: pair with the Gambit PC app. The phone's own data moves to the PC first.
class ConnectPage extends StatefulWidget {
  const ConnectPage({super.key});

  @override
  State<ConnectPage> createState() => _ConnectPageState();
}

class _ConnectPageState extends State<ConnectPage> {
  final _address = TextEditingController();
  final _code = TextEditingController();
  bool _busy = false;
  String? _error;

  /// Name shown in the PC's paired-device list.
  static String _deviceName() {
    final host = Platform.localHostname;
    final os = Platform.isAndroid ? 'Android' : Platform.isIOS ? 'iPhone' : Platform.operatingSystem;
    return host.isEmpty || host == 'localhost' ? '$os phone' : '$host ($os)';
  }

  Future<void> _connect() async {
    final url = AppState.normalizeAddress(_address.text);
    if (url.isEmpty || _code.text.trim().length != 6) {
      setState(() => _error = 'Enter the PC address and the 6-digit code.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final probe = HubClient(baseUrl: url);
      if (!await probe.ping()) {
        throw Exception('No Gambit PC app at $url. Is the PC on, on the same Wi-Fi, with "Allow phones to connect" switched on?');
      }
      final token = await probe.pairClaim(_code.text.trim(), name: _deviceName());
      if (!mounted) return;
      final moved = await AppScope.of(context).pairWith(url, token);
      if (!mounted) return;
      final n = moved == null ? 0 : (moved['games'] ?? 0);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(moved == null ? 'Paired with your PC.' : 'Paired. $n games and your training moved to the PC.')));
      Navigator.of(context).maybePop();
    } catch (e) {
      setState(() => _error = friendlyError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Center(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(22),
                    child: Image.asset('assets/icon/app_icon.png', width: 96, height: 96),
                  ),
                ),
                const SizedBox(height: 20),
                const Text('Connect to your PC',
                    textAlign: TextAlign.center, style: TextStyle(fontSize: 26, fontWeight: FontWeight.w800)),
                const SizedBox(height: 8),
                const Text(
                  'Your PC analyses faster and can run the AI coding agents. What you did on this phone moves to the PC.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Palette.muted, height: 1.4),
                ),
                const SizedBox(height: 24),
                Panel(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: const [
                    _Step(n: 1, text: 'On the PC, open Gambit → Settings → Pair a phone.'),
                    SizedBox(height: 10),
                    _Step(n: 2, text: 'Type the address and the 6-digit code it shows.'),
                  ]),
                ),
                const SizedBox(height: 20),
                TextField(
                  controller: _address,
                  keyboardType: TextInputType.url,
                  decoration: const InputDecoration(labelText: 'PC address', hintText: '192.168.1.20'),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _code,
                  keyboardType: TextInputType.number,
                  maxLength: 6,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  style: const TextStyle(fontSize: 22, letterSpacing: 8, fontWeight: FontWeight.w700),
                  decoration: const InputDecoration(labelText: 'Pairing code', counterText: ''),
                  onSubmitted: (_) => _connect(),
                ),
                if (_error != null) ...[
                  const SizedBox(height: 12),
                  Text(_error!, style: const TextStyle(color: Palette.loss)),
                ],
                const SizedBox(height: 20),
                FilledButton(
                  onPressed: _busy ? null : _connect,
                  child: _busy
                      ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.5))
                      : const Text('Connect', style: TextStyle(fontSize: 16)),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

class _Step extends StatelessWidget {
  const _Step({required this.n, required this.text});
  final int n;
  final String text;

  @override
  Widget build(BuildContext context) => Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Container(
          width: 24,
          height: 24,
          alignment: Alignment.center,
          decoration: const BoxDecoration(color: Palette.accentDim, shape: BoxShape.circle),
          child: Text('$n', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12)),
        ),
        const SizedBox(width: 10),
        Expanded(child: Text(text, style: const TextStyle(height: 1.4))),
      ]);
}
