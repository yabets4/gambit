import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app_state.dart';
import 'connect_page.dart';
import 'review_page.dart';
import 'theme.dart';

/// Where people get the PC app (the releases page).
final releasesUrl = Uri.parse('https://github.com/yabets4/gambit/releases/latest');

/// First run: pick your accounts, import, review your latest game, then land in the app.
/// Or look around with sample games first.
class WelcomePage extends StatefulWidget {
  const WelcomePage({super.key});

  @override
  State<WelcomePage> createState() => _WelcomePageState();
}

class _WelcomePageState extends State<WelcomePage> {
  final _chesscom = TextEditingController();
  final _lichess = TextEditingController();
  bool _busy = false;
  String? _status;
  double? _progress;
  String? _error;

  @override
  void dispose() {
    _chesscom.dispose();
    _lichess.dispose();
    super.dispose();
  }

  Future<void> _start() async {
    final chesscom = _chesscom.text.trim(), lichess = _lichess.text.trim();
    if (chesscom.isEmpty && lichess.isEmpty) {
      setState(() => _error = 'Enter a chess.com or Lichess username.');
      return;
    }
    final app = AppScope.of(context);
    final hub = app.hub;
    setState(() {
      _busy = true;
      _error = null;
      _status = 'Importing your games…';
      _progress = null;
    });
    try {
      await hub.saveSettings({'chesscom_username': chesscom, 'lichess_username': lichess});
      final sync = await hub.waitJob(await hub.sync(), every: const Duration(milliseconds: 700), onUpdate: (j) {
        if (mounted) setState(() => _status = j.message?.isNotEmpty == true ? j.message : 'Importing your games…');
      });
      if (sync.status == 'error') throw Exception(sync.message ?? 'the import failed');
      final latest = (await hub.games(limit: 1)).games.firstOrNull;
      if (latest == null) throw Exception('No games found for ${[chesscom, lichess].where((s) => s.isNotEmpty).join(' / ')}. Check the spelling.');
      if (!mounted) return;
      setState(() => _status = 'Stockfish is reviewing your latest game…');
      final review = await hub.waitJob(await hub.analyze(latest.id), every: const Duration(milliseconds: 700), onUpdate: (j) {
        if (mounted) setState(() => _progress = j.progress);
      });
      if (review.status == 'done') hub.analyzeRecent().ignore(); // the next ones review in the background
      if (!mounted) return;
      // finishing swaps this page for the app, so keep the app's navigator and messenger first
      final nav = Navigator.of(context), messenger = ScaffoldMessenger.of(context);
      await app.finishOnboarding();
      if (review.status == 'done') {
        nav.push(MaterialPageRoute(builder: (_) => ReviewPage(gameId: latest.id)));
      } else {
        messenger.showSnackBar(SnackBar(
            content: Text(AppState.isPhone
                ? 'Your games are in. The review did not finish: ${review.message ?? 'try again from Games'}.'
                : 'Your games are in. To review them on this PC, get Stockfish in Settings.')));
      }
    } catch (e) {
      if (mounted) setState(() => _error = friendlyError(e, doing: 'import your games'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Center(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(22),
                    child: Image.asset('assets/icon/app_icon.png', width: 96, height: 96, semanticLabel: 'Gambit'),
                  ),
                ),
                const SizedBox(height: 20),
                Semantics(
                  header: true,
                  child: const Text('Welcome to Gambit',
                      textAlign: TextAlign.center, style: TextStyle(fontSize: 26, fontWeight: FontWeight.w800)),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Import your games. Stockfish reviews them, and your mistakes become puzzles and drills.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Palette.muted, height: 1.4),
                ),
                const SizedBox(height: 24),
                TextField(
                  controller: _chesscom,
                  enabled: !_busy,
                  autocorrect: false,
                  decoration: const InputDecoration(labelText: 'chess.com username'),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _lichess,
                  enabled: !_busy,
                  autocorrect: false,
                  decoration: const InputDecoration(labelText: 'Lichess username', helperText: 'Fill in one or both.'),
                  onSubmitted: (_) => _start(),
                ),
                if (_error != null) ...[
                  const SizedBox(height: 12),
                  Semantics(liveRegion: true, child: Text(_error!, style: const TextStyle(color: Palette.loss))),
                ],
                const SizedBox(height: 20),
                FilledButton(
                  onPressed: _busy ? null : _start,
                  child: _busy
                      ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.5))
                      : const Text('Import my games', style: TextStyle(fontSize: 16)),
                ),
                if (_busy && _status != null) ...[
                  const SizedBox(height: 14),
                  LinearProgressIndicator(value: _progress, minHeight: 3, borderRadius: BorderRadius.circular(2)),
                  const SizedBox(height: 8),
                  Semantics(
                    liveRegion: true,
                    child: Text(_status!, textAlign: TextAlign.center, style: const TextStyle(color: Palette.muted, fontSize: 13)),
                  ),
                ],
                const SizedBox(height: 18),
                TextButton(
                  onPressed: _busy ? null : () => app.startDemo(),
                  child: const Text('Try with sample games'),
                ),
                if (AppState.isPhone)
                  TextButton(
                    onPressed: _busy
                        ? null
                        : () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ConnectPage())),
                    child: const Text('I have Gambit on my PC'),
                  ),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

/// The strip shown over the app while it shows sample games.
class DemoStrip extends StatelessWidget {
  const DemoStrip({super.key});

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    if (!s.demo) return const SizedBox(width: double.infinity);
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 4, 14, 6),
      child: Material(
        color: Palette.panel,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 6, 8),
          child: Row(children: [
            const Icon(Icons.science_outlined, size: 18, color: Palette.accent),
            const SizedBox(width: 10),
            Expanded(
              child: Text.rich(
                TextSpan(children: [
                  const TextSpan(text: 'Sample games  ', style: TextStyle(fontWeight: FontWeight.w700, color: Palette.text)),
                  TextSpan(
                      text: AppState.isPhone
                          ? 'Gambit has a PC app that enables powerful analysis.'
                          : 'Three classics, reviewed by Stockfish.'),
                ]),
                maxLines: 2,
                style: const TextStyle(fontSize: 13, color: Palette.muted, height: 1.3),
              ),
            ),
            if (AppState.isPhone)
              TextButton(
                onPressed: () => launchUrl(releasesUrl, mode: LaunchMode.externalApplication),
                style: TextButton.styleFrom(visualDensity: VisualDensity.compact, padding: const EdgeInsets.symmetric(horizontal: 10)),
                child: const Text('Get it'),
              ),
            TextButton(
              onPressed: () => s.stopDemo(),
              style: TextButton.styleFrom(visualDensity: VisualDensity.compact, padding: const EdgeInsets.symmetric(horizontal: 10)),
              child: const Text('Use my games'),
            ),
          ]),
        ),
      ),
    );
  }
}
