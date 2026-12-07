import 'dart:async';
import 'dart:io' show Platform;

import 'package:chess_core/chess_core.dart' show PairedDevice, coachProviders, downloadFullNet, downloadStockfish, fullNetSize, stockfishAssetForHost;
import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app_state.dart';
import '../update_checker.dart';
import 'board_look_picker.dart';
import 'connect_page.dart';
import 'theme.dart';

/// Settings as its own page. On the phone it is opened from the gear in the Review header
/// instead of taking a sixth slot in the bottom bar.
Future<void> openSettings(BuildContext context) => Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => Scaffold(
        appBar: AppBar(),
        body: const SafeArea(top: false, child: SettingsPage()),
      ),
    ));

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  final _chesscom = TextEditingController();
  final _lichess = TextEditingController();
  final _model = TextEditingController();
  final _nodes = TextEditingController();
  final _token = TextEditingController();
  final _ocModel = TextEditingController();
  final _apiKey = TextEditingController();
  final _baseUrl = TextEditingController();
  late final _fields = [_chesscom, _lichess, _model, _nodes, _token, _ocModel, _apiKey, _baseUrl];
  String _backend = 'none';
  bool _testing = false;
  String? _testResult;
  bool _testOk = false;
  String? _error;
  bool _loaded = false;
  bool _ready = false;
  bool _saving = false;
  bool _justSaved = false;
  Timer? _savedTimer;

  /// Values as last loaded or saved, so the save bar only shows when something changed.
  Map<String, String> _baseline = const {};

  // Pairing (desktop only)
  String? _pairCode;
  List<String> _pairAddresses = const [];
  int _pairLeft = 0;
  Timer? _pairTimer;
  List<PairedDevice> _devices = const [];

  @override
  void initState() {
    super.initState();
    for (final c in _fields) {
      c.addListener(_onEdit);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_loaded) return;
    _loaded = true;
    _loadHubSettings();
    if (!AppState.isPhone) _loadDevices();
  }

  Future<void> _loadDevices() async {
    try {
      final d = await AppScope.of(context).hub.devices();
      if (mounted) setState(() => _devices = d);
    } catch (_) {
      // Older hub without device tokens, or not reachable: the list stays empty.
    }
  }

  Future<void> _revokeDevice(PairedDevice d) async {
    try {
      await AppScope.of(context).hub.revokeDevice(d.id);
      await _loadDevices();
    } catch (e) {
      setState(() => _error = friendlyError(e, doing: 'remove the device'));
    }
  }

  @override
  void dispose() {
    _pairTimer?.cancel();
    _savedTimer?.cancel();
    for (final c in _fields) {
      c.dispose();
    }
    super.dispose();
  }

  void _onEdit() {
    if (mounted) setState(() {});
  }

  Map<String, String> _snapshot() => {
        'chesscom': _chesscom.text.trim(),
        'lichess': _lichess.text.trim(),
        'model': _model.text.trim(),
        'nodes': _nodes.text.trim(),
        'token': _token.text.trim(),
        'ocModel': _ocModel.text.trim(),
        'backend': _backend,
        'apiKey': _apiKey.text.trim(),
        'baseUrl': _baseUrl.text.trim(),
      };

  static const _apiProviders = {'openai', 'anthropic', 'gemini'};
  static const _allBackends = {'none', 'openai', 'anthropic', 'gemini', 'agy', 'opencode'};

  bool get _dirty {
    if (!_ready) return false;
    final now = _snapshot();
    return now.keys.any((k) => now[k] != _baseline[k]);
  }

  Future<void> _loadHubSettings() async {
    try {
      final h = await AppScope.of(context).hub.settings();
      setState(() {
        _chesscom.text = h['chesscom_username'] as String? ?? '';
        _lichess.text = h['lichess_username'] as String? ?? '';
        _model.text = h['coach_model'] as String? ?? '';
        _baseUrl.text = h['coach_base_url'] as String? ?? '';
        _nodes.text = '${h['review_nodes'] ?? ''}';
        _token.text = h['lichess_token'] as String? ?? '';
        _backend = _allBackends.contains(h['coach_backend']) ? h['coach_backend'] as String : 'none';
        _apiKey.text = _keyFor(_backend);
        _ocModel.text = h['opencode_model'] as String? ?? '';
        _baseline = _snapshot();
        _ready = true;
        _error = null;
      });
    } catch (e) {
      setState(() => _error = friendlyError(e, doing: 'reach the hub'));
    }
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      final app = AppScope.of(context);
      // API keys stay on this device, in secure storage: never in the settings, never sent to a PC
      final keys = app.local?.keys;
      if (keys != null && !app.paired && _apiProviders.contains(_backend) && _apiKey.text.trim() != _baseline['apiKey']) {
        await keys.setKey(_backend, _apiKey.text);
      }
      await app.hub.saveSettings({
        'chesscom_username': _chesscom.text.trim(),
        'lichess_username': _lichess.text.trim(),
        'coach_model': _model.text.trim(),
        if (!app.paired) 'coach_base_url': _baseUrl.text.trim(),
        'coach_backend': _backend,
        if (_ocModel.text.trim().isNotEmpty) 'opencode_model': _ocModel.text.trim(),
        'lichess_token': _token.text.trim(),
        if (int.tryParse(_nodes.text) != null) 'review_nodes': int.parse(_nodes.text),
      });
      _savedTimer?.cancel();
      setState(() {
        _baseline = _snapshot();
        _error = null;
        _justSaved = true;
      });
      _savedTimer = Timer(const Duration(milliseconds: 1600), () {
        if (mounted) setState(() => _justSaved = false);
      });
    } catch (e) {
      setState(() => _error = friendlyError(e, doing: 'reach the hub'));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _revert() {
    final b = _baseline;
    setState(() {
      _chesscom.text = b['chesscom'] ?? '';
      _lichess.text = b['lichess'] ?? '';
      _model.text = b['model'] ?? '';
      _nodes.text = b['nodes'] ?? '';
      _token.text = b['token'] ?? '';
      _ocModel.text = b['ocModel'] ?? '';
      _backend = b['backend'] ?? 'none';
      _apiKey.text = b['apiKey'] ?? '';
      _baseUrl.text = b['baseUrl'] ?? '';
    });
  }

  Future<void> _startPairing() async {
    try {
      final r = await AppScope.of(context).hub.pairStart();
      _pairTimer?.cancel();
      setState(() {
        _pairCode = r.code;
        _pairAddresses = r.addresses;
        _pairLeft = 600;
      });
      _pairTimer = Timer.periodic(const Duration(seconds: 1), (t) {
        if (!mounted) return;
        setState(() => _pairLeft--);
        if (_pairLeft <= 0) {
          t.cancel();
          setState(() => _pairCode = null);
        }
      });
    } catch (e) {
      setState(() => _error = friendlyError(e, doing: 'start pairing'));
    }
  }

  // ---------------- layout ----------------

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    return LayoutBuilder(builder: (context, c) {
      final phone = c.maxWidth < 600;
      final pad = phone ? 14.0 : 28.0;
      final showBar = _dirty || _saving || _justSaved;
      final list = ListView(
        padding: EdgeInsets.fromLTRB(pad, phone ? 12 : 28, pad, showBar ? 110 : 40),
        children: [
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 680),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                ShellTitle.large(context) ??
                    Text('Settings',
                        style: TextStyle(fontSize: phone ? 22 : 28, fontWeight: FontWeight.w800, letterSpacing: -0.5)),
                const SizedBox(height: 4),
                const Text("Saved on this device. A paired phone uses its PC's settings.",
                    style: TextStyle(color: Palette.muted, fontSize: 13)),
                if (_error != null) ...[const SizedBox(height: 14), _errorBanner()],
                SizedBox(height: phone ? 18 : 24),
                _group(AppState.isPhone ? 'Connection' : 'Phone', [
                  if (AppState.isPhone) ..._phoneConnection(app, phone) else ..._pairRows(phone),
                ]),
                _group('Board & pieces', [
                  BoardLookPicker(phone: phone),
                  _row(phone,
                      label: 'Colour-blind grade colours',
                      hint: 'Blues and greens for good moves, yellow to vermillion for errors.',
                      control: Align(
                        alignment: phone ? Alignment.centerLeft : Alignment.centerRight,
                        child: Switch(
                          value: BoardLook.instance.colorBlindGrades,
                          onChanged: (v) async {
                            await BoardLook.instance.setColorBlindGrades(v);
                            if (mounted) setState(() {});
                          },
                        ),
                      )),
                ]),
                _group('Accounts', [
                  _row(phone,
                      label: 'chess.com', hint: 'Games import from this account.',
                      control: _field(_chesscom, 'username')),
                  _row(phone,
                      label: 'Lichess', hint: 'Leave empty to skip.',
                      control: _field(_lichess, 'username')),
                ]),
                _group('Coach', _coachRows(app, phone)),
                _group('Engine', [
                  if (!app.paired) _row(phone, label: 'Stockfish', hint: _engineHint(app), control: _engineControl(app, phone)),
                  _row(phone,
                      label: 'Stockfish nodes', hint: 'Per position in a review. Higher is stronger and slower.',
                      control: _field(_nodes, '1000000', number: true)),
                ]),
                _group('Opening explorer', [
                  _row(phone,
                      label: 'Lichess token',
                      hint: 'Optional. Adds Lichess games at your level. Make one at lichess.org > Preferences > '
                          'API access tokens, no scopes.',
                      control: _field(_token, 'lip_…', secret: true)),
                ]),
                if (app.offlineEnabled)
                  _group('Storage', [
                    _row(phone,
                        label: 'Offline copy',
                        hint: 'Games, reviews, openings and puzzles saved on this phone. Clearing keeps changes '
                            'not yet sent to the PC; the rest downloads again on the next sync.',
                        control: _storageControl(app, phone)),
                  ]),
                _group('About', [
                  _row(phone,
                      label: 'App version',
                      hint: 'Checks the latest release on GitHub. You install the update yourself.',
                      control: const _UpdateControl()),
                ]),
              ]),
            ),
          ),
        ],
      );
      return Stack(children: [
        Positioned.fill(child: list),
        Positioned(left: pad, right: pad, bottom: phone ? 12 : 20, child: _saveBar(showBar)),
      ]);
    });
  }

  /// Section label above a card of rows separated by hairlines.
  Widget _group(String title, List<Widget> rows) => Padding(
        padding: const EdgeInsets.only(bottom: 22),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: 8),
            child: Text(title.toUpperCase(),
                style: const TextStyle(color: Palette.muted, fontSize: 11, fontWeight: FontWeight.w700, letterSpacing: 0.9)),
          ),
          Container(
            decoration: BoxDecoration(
              color: Palette.panel,
              borderRadius: BorderRadius.circular(12),
              border: const Border(top: BorderSide(color: Color(0x0FFFFFFF))),
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              for (var i = 0; i < rows.length; i++) ...[
                if (i > 0) const Divider(height: 1, thickness: 0.5, indent: 16, color: Palette.line),
                rows[i],
              ],
            ]),
          ),
        ]),
      );

  /// Label and hint on the left, control on the right (stacked on a phone).
  Widget _row(bool phone, {required String label, String? hint, required Widget control}) {
    final text = Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      Text(label, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14.5)),
      if (hint != null) ...[
        const SizedBox(height: 3),
        Text(hint, style: const TextStyle(color: Palette.muted, fontSize: 12.5, height: 1.35)),
      ],
    ]);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      child: phone
          ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [text, const SizedBox(height: 10), control])
          : Row(children: [
              Expanded(child: text),
              const SizedBox(width: 24),
              SizedBox(width: 260, child: control),
            ]),
    );
  }

  Widget _field(TextEditingController c, String hint, {bool number = false, bool secret = false}) => TextField(
        controller: c,
        obscureText: secret,
        keyboardType: number ? TextInputType.number : TextInputType.text,
        autocorrect: false,
        enableSuggestions: !secret,
        style: const TextStyle(fontSize: 14),
        decoration: InputDecoration(
          isDense: true,
          hintText: hint,
          hintStyle: TextStyle(color: Palette.muted.withValues(alpha: 0.6), fontSize: 14),
          filled: true,
          fillColor: Palette.bg,
          contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide.none),
          enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: Palette.line, width: 0.5)),
          focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: Palette.accent, width: 1.2)),
        ),
      );

  String _keyFor(String backend) => AppScope.of(context).local?.keys.key(backend) ?? '';

  void _pickBackend(String v) => setState(() {
        if (_apiProviders.contains(v) && v != _backend) {
          _apiKey.text = _keyFor(v);
          if (_backend != v) _model.text = '';
        }
        _backend = v;
        _testResult = null;
      });

  Future<void> _testCoach() async {
    if (_dirty) await _save();
    if (!mounted) return;
    setState(() {
      _testing = true;
      _testResult = null;
    });
    try {
      final r = await AppScope.of(context).hub.testCoach();
      setState(() {
        _testOk = r['ok'] == true;
        _testResult = _testOk ? '${r['text']}' : '${r['error']}';
      });
    } catch (e) {
      setState(() {
        _testOk = false;
        _testResult = friendlyError(e, doing: 'ask the coach');
      });
    } finally {
      if (mounted) setState(() => _testing = false);
    }
  }

  List<Widget> _coachRows(AppState app, bool phone) {
    final api = _apiProviders.contains(_backend);
    final def = coachProviders[_backend];
    return [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Text('Coach brain', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14.5)),
          const SizedBox(height: 3),
          const Text('Explains moves, builds courses and chats as Gambit. It checks every idea with Stockfish first. '
              'Reviews, puzzles and drills work without one.',
              style: TextStyle(color: Palette.muted, fontSize: 12.5, height: 1.35)),
          const SizedBox(height: 12),
          _coachPicker(app, phone),
        ]),
      ),
      if (api && app.paired)
        _row(phone,
            label: 'API key',
            hint: 'The coach runs on your PC. Add the key in Gambit on the PC.',
            control: const SizedBox.shrink()),
      if (api && !app.paired)
        _row(phone,
            label: 'API key',
            hint: _backend == 'openai'
                ? 'Kept in this device\'s secure storage. Leave empty for a local server like Ollama.'
                : 'Kept in this device\'s secure storage, never synced.',
            control: _field(_apiKey, _backend == 'anthropic' ? 'sk-ant-…' : (_backend == 'gemini' ? 'AIza…' : 'sk-…'), secret: true)),
      if (api)
        _row(phone, label: 'Model', hint: 'Leave empty for ${def!.model}.', control: _field(_model, def.model)),
      if (_backend == 'openai' && !app.paired)
        _row(phone,
            label: 'Server URL',
            hint: 'Any OpenAI-compatible API: OpenRouter, DeepSeek, Groq, or http://localhost:11434/v1 for Ollama.',
            control: _field(_baseUrl, 'https://api.openai.com/v1')),
      if (_backend == 'opencode')
        _row(phone,
            label: 'OpenCode model', hint: 'provider/model',
            control: _field(_ocModel, 'opencode/deepseek-v4.1-flash-free')),
      if (_backend != 'none')
        _row(phone,
            label: 'Check the coach',
            hint: _testResult ?? 'Saves, then asks the coach one short question.',
            control: Align(
              alignment: phone ? Alignment.centerLeft : Alignment.centerRight,
              child: Pressable(
                child: OutlinedButton.icon(
                  onPressed: _testing ? null : _testCoach,
                  icon: _testing
                      ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                      : Icon(_testResult == null ? Icons.bolt_rounded : (_testOk ? Icons.check_circle_rounded : Icons.error_outline_rounded),
                          size: 16, color: _testResult == null ? null : (_testOk ? Palette.win : Palette.loss)),
                  label: Text(_testing ? 'Asking…' : 'Test'),
                ),
              ),
            )),
    ];
  }

  Widget _coachPicker(AppState app, bool phone) {
    final agentsLocked = !app.agentsAvailable;
    final opts = [
      ('none', 'Off', 'No AI', Icons.do_not_disturb_on_outlined, false),
      ('openai', 'OpenAI-compatible', 'OpenAI, OpenRouter, Ollama…', Icons.hub_rounded, false),
      ('anthropic', 'Anthropic', 'Claude, with your key', Icons.auto_awesome_rounded, false),
      ('gemini', 'Gemini', 'Google, with your key', Icons.diamond_outlined, false),
      ('agy', 'Antigravity', agentsLocked ? 'Pair your PC to unlock' : 'Agent on the PC', Icons.rocket_launch_rounded, agentsLocked),
      ('opencode', 'OpenCode', agentsLocked ? 'Pair your PC to unlock' : 'Agent, pick a model', Icons.terminal_rounded, agentsLocked),
    ];
    final tiles = [
      for (final (v, title, sub, icon, locked) in opts)
        _CoachTile(
          title: title,
          subtitle: sub,
          icon: locked ? Icons.lock_outline_rounded : icon,
          selected: _backend == v,
          enabled: !locked,
          onTap: () => _pickBackend(v),
        ),
    ];
    if (phone) {
      return Column(spacing: 8, crossAxisAlignment: CrossAxisAlignment.stretch, children: tiles);
    }
    return Column(spacing: 10, children: [
      for (var i = 0; i < tiles.length; i += 3)
        Row(spacing: 10, children: [for (final t in tiles.sublist(i, i + 3)) Expanded(child: t)]),
    ]);
  }

  // ---------------- engine ----------------

  double? _dlProgress;
  bool _downloading = false;

  String _engineHint(AppState app) {
    final local = app.local;
    if (local == null) return '';
    if (AppState.isPhone) {
      return local.engine.engineName.contains('full')
          ? 'Built into the app, with the full network. Reviews start from the Lichess cloud when it knows the position.'
          : 'Built into the app with a small network. The full network makes it stronger (a large download).';
    }
    if (local.engine.hasLocal) return 'Ready: ${local.stockfishPath}. Opening positions come from the Lichess cloud when it has them.';
    return 'Not installed. Without it only positions the Lichess cloud knows can be reviewed (mostly openings).';
  }

  Widget _engineControl(AppState app, bool phone) {
    final local = app.local;
    final fullNetMissing = AppState.isPhone && local != null && !local.engine.engineName.contains('full');
    if (local == null || (local.engine.hasLocal && !fullNetMissing)) {
      return Align(
        alignment: phone ? Alignment.centerLeft : Alignment.centerRight,
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.check_circle_rounded, size: 16, color: local?.engine.hasLocal == true ? Palette.win : Palette.muted),
          const SizedBox(width: 6),
          Text(local?.engine.engineName ?? '—', style: const TextStyle(fontWeight: FontWeight.w600)),
        ]),
      );
    }
    if (_downloading) {
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        LinearProgressIndicator(value: _dlProgress, minHeight: 4, borderRadius: BorderRadius.circular(2)),
        const SizedBox(height: 6),
        Text(_dlProgress == null ? 'Starting…' : 'Downloading… ${(_dlProgress! * 100).round()}%',
            style: const TextStyle(color: Palette.muted, fontSize: 12.5)),
      ]);
    }
    return Align(
      alignment: phone ? Alignment.centerLeft : Alignment.centerRight,
      child: Pressable(
        child: FilledButton.icon(
          onPressed: fullNetMissing
              ? () => _downloadNet(app)
              : (stockfishAssetForHost() == null ? null : () => _downloadStockfish(app)),
          icon: const Icon(Icons.download_rounded, size: 18),
          label: Text(fullNetMissing ? 'Get the full network' : 'Get Stockfish'),
        ),
      ),
    );
  }

  Future<void> _downloadNet(AppState app) async {
    final local = app.local;
    if (local == null) return;
    final size = await fullNetSize();
    if (!mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Download the full network?'),
        content: Text('Stockfish gets stronger with its full network: '
            '${size != null ? 'about ${(size / (1024 * 1024)).toStringAsFixed(0)} MB' : 'a large file'} from tests.stockfishchess.org. '
            'Use Wi-Fi.\n\n'
            "The file is checked against its fingerprint and kept in Gambit's own storage."),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Not now')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Download')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() {
      _downloading = true;
      _dlProgress = null;
    });
    try {
      await downloadFullNet(local.engineDir, consented: true, progress: (got, total) {
        if (mounted && total > 0) setState(() => _dlProgress = got / total);
      });
      await app.reloadEngine();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('The full network is ready.')));
    } catch (e) {
      if (mounted) setState(() => _error = friendlyError(e, doing: 'download the network'));
    } finally {
      if (mounted) setState(() => _downloading = false);
    }
  }

  Future<void> _downloadStockfish(AppState app) async {
    final asset = stockfishAssetForHost();
    final local = app.local;
    if (asset == null || local == null) return;
    final mb = (asset.sizeBytes / (1024 * 1024)).toStringAsFixed(0);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Download Stockfish?'),
        content: Text('Gambit will download the official Stockfish ${asset.version.replaceAll('sf_', '')} '
            '(${asset.fileName}, about $mb MB) from github.com/official-stockfish.\n\n'
            "It is checked against the official release fingerprint before it runs, and saved in Gambit's own folder. "
            'Stockfish is free software (GPL-3.0).'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Not now')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Download')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() {
      _downloading = true;
      _dlProgress = null;
    });
    try {
      await downloadStockfish(asset, local.engineDir, consented: true, progress: (got, total) {
        if (mounted && total > 0) setState(() => _dlProgress = got / total);
      });
      await app.reloadEngine();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Stockfish is ready. Reviews now run on this PC.')));
      }
    } catch (e) {
      if (mounted) setState(() => _error = friendlyError(e, doing: 'download Stockfish'));
    } finally {
      if (mounted) setState(() => _downloading = false);
    }
  }

  Widget _saveBar(bool show) {
    final still = reduceMotion(context);
    return IgnorePointer(
      ignoring: !show,
      child: AnimatedSlide(
        offset: show || still ? Offset.zero : const Offset(0, 0.4),
        duration: const Duration(milliseconds: 220),
        curve: const Cubic(0.23, 1, 0.32, 1),
        child: AnimatedOpacity(
          opacity: show ? 1 : 0,
          duration: Duration(milliseconds: show ? 180 : 140),
          curve: Curves.easeOut,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 680),
              child: Container(
                padding: const EdgeInsets.fromLTRB(16, 10, 10, 10),
                decoration: BoxDecoration(
                  color: Palette.panelHi,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: Palette.line, width: 0.5),
                  boxShadow: const [BoxShadow(color: Color(0x66000000), blurRadius: 24, offset: Offset(0, 8))],
                ),
                child: Row(children: [
                  Expanded(
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 160),
                      child: Text(
                        _justSaved && !_dirty ? 'Saved' : 'Unsaved changes',
                        key: ValueKey(_justSaved && !_dirty),
                        style: TextStyle(
                            fontWeight: FontWeight.w600, color: _justSaved && !_dirty ? Palette.accent : Palette.text),
                      ),
                    ),
                  ),
                  if (_dirty) TextButton(onPressed: _saving ? null : _revert, child: const Text('Revert')),
                  const SizedBox(width: 6),
                  Pressable(
                    child: FilledButton(
                      onPressed: _dirty && !_saving ? _save : null,
                      child: _saving
                          ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                          : const Text('Save'),
                    ),
                  ),
                ]),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _errorBanner() => ErrorCard(error: _error!, compact: true, onRetry: _loadHubSettings);

  // ---------------- storage (phone) ----------------

  Future<int>? _storageSize;
  bool _clearing = false;

  static String _bytes(int b) {
    if (b < 1024) return '$b B';
    if (b < 1024 * 1024) return '${(b / 1024).toStringAsFixed(0)} KB';
    return '${(b / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  Widget _storageControl(AppState app, bool phone) {
    _storageSize ??= app.storageBytes();
    return Row(mainAxisAlignment: phone ? MainAxisAlignment.spaceBetween : MainAxisAlignment.end, children: [
      FutureBuilder<int>(
        future: _storageSize,
        builder: (_, snap) => Text(
          snap.hasData ? _bytes(snap.data!) : '…',
          style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15, fontFeatures: [FontFeature.tabularFigures()]),
        ),
      ),
      const SizedBox(width: 14),
      Pressable(
        child: OutlinedButton.icon(
          style: OutlinedButton.styleFrom(foregroundColor: Palette.loss, side: const BorderSide(color: Palette.line)),
          onPressed: _clearing ? null : () => _confirmClear(app),
          icon: _clearing
              ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(Icons.delete_outline_rounded, size: 18),
          label: const Text('Clear'),
        ),
      ),
    ]);
  }

  Future<void> _confirmClear(AppState app) async {
    final pending = app.pendingChanges;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Palette.panel,
        title: const Text('Clear offline copy?'),
        content: Text(
          'Saved games, reviews, openings and puzzles are removed from this phone. They download again '
          'from the PC on the next sync.'
          '${pending > 0 ? '\n\n$pending change${pending == 1 ? '' : 's'} not yet sent to the PC will be kept.' : ''}',
          style: const TextStyle(height: 1.4),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Palette.loss),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Clear'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _clearing = true);
    try {
      await app.clearStorage();
    } finally {
      if (mounted) {
        setState(() {
          _clearing = false;
          _storageSize = app.storageBytes();
        });
      }
    }
  }

  // ---------------- connection / pairing ----------------

  List<Widget> _phoneConnection(AppState app, bool phone) => !app.paired
      ? [
          Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ConnectPage())),
              child: const Padding(
                padding: EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                child: Row(children: [
                  Icon(Icons.computer_rounded, size: 18, color: Palette.accent),
                  SizedBox(width: 12),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('Pair with your PC', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14.5)),
                      SizedBox(height: 2),
                      Text('Optional. Gambit has a PC app that enables powerful analysis.',
                          style: TextStyle(color: Palette.muted, fontSize: 12.5)),
                    ]),
                  ),
                ]),
              ),
            ),
          ),
        ]
      : [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: Row(children: [
            Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(color: app.isOffline ? Palette.gold : Palette.win, shape: BoxShape.circle),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(app.isOffline ? 'PC hub offline' : 'Connected to PC hub',
                    style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14.5)),
                const SizedBox(height: 2),
                Text(app.hubUrl, style: const TextStyle(color: Palette.muted, fontSize: 12.5)),
              ]),
            ),
          ]),
        ),
        Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: () async {
              final messenger = ScaffoldMessenger.of(context);
              try {
                await app.disconnect();
                messenger.showSnackBar(const SnackBar(content: Text('Unpaired. Your games are kept on this phone.')));
              } on UnsentChanges catch (e) {
                messenger.showSnackBar(SnackBar(content: Text(e.message)));
              }
            },
            child: const Padding(
              padding: EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              child: Row(children: [
                Icon(Icons.link_off_rounded, size: 18, color: Palette.loss),
                SizedBox(width: 12),
                Text('Unpair this phone', style: TextStyle(color: Palette.loss, fontWeight: FontWeight.w600)),
              ]),
            ),
          ),
        ),
      ];

  List<Widget> _pairRows(bool phone) {
    final app = AppScope.of(context);
    return [
        _row(phone,
            label: 'Allow phones to connect',
            hint: 'Lets paired phones reach this PC over your network. Off: only this PC can use the hub.',
            control: Align(
              alignment: phone ? Alignment.centerLeft : Alignment.centerRight,
              child: Switch(
                value: app.allowPhones,
                onChanged: (v) {
                  if (!v) setState(() => _pairCode = null);
                  app.setAllowPhones(v);
                },
              ),
            )),
        _row(phone,
            label: 'Pair a phone',
            hint: 'Open Gambit on the phone and enter an address and the code. All analysis still runs on this PC.',
            control: Align(
              alignment: phone ? Alignment.centerLeft : Alignment.centerRight,
              child: Pressable(
                child: FilledButton.tonalIcon(
                  onPressed: app.allowPhones ? _startPairing : null,
                  icon: const Icon(Icons.qr_code_2_rounded, size: 18),
                  label: Text(_pairCode == null ? 'Show code' : 'New code'),
                ),
              ),
            )),
        AnimatedSize(
          duration: const Duration(milliseconds: 220),
          curve: const Cubic(0.23, 1, 0.32, 1),
          alignment: Alignment.topCenter,
          child: _pairCode == null
              ? const SizedBox(width: double.infinity)
              : Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                  child: Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(color: Palette.bg, borderRadius: BorderRadius.circular(10)),
                    child: Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.end,
                      spacing: 24,
                      runSpacing: 16,
                      children: [
                        Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                          const Text('PC ADDRESS',
                              style: TextStyle(color: Palette.muted, fontSize: 11, letterSpacing: 1, fontWeight: FontWeight.w700)),
                          const SizedBox(height: 4),
                          for (final a in _pairAddresses)
                            SelectableText(a, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                          if (_pairAddresses.isEmpty) const Text('No network address found'),
                        ]),
                        Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                          const Text('CODE',
                              style: TextStyle(color: Palette.muted, fontSize: 11, letterSpacing: 1, fontWeight: FontWeight.w700)),
                          const SizedBox(height: 2),
                          SelectableText(_pairCode!,
                              style: const TextStyle(
                                  fontSize: 30,
                                  fontWeight: FontWeight.w900,
                                  letterSpacing: 6,
                                  color: Palette.accent,
                                  fontFeatures: [FontFeature.tabularFigures()])),
                          Text('expires in ${_pairLeft ~/ 60}:${(_pairLeft % 60).toString().padLeft(2, '0')}',
                              style: const TextStyle(
                                  color: Palette.muted, fontSize: 12, fontFeatures: [FontFeature.tabularFigures()])),
                        ]),
                      ],
                    ),
                  ),
                ),
        ),
        for (final d in _devices)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 8, 6),
            child: Row(children: [
              const Icon(Icons.smartphone_rounded, size: 18, color: Palette.muted),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(d.name, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14)),
                  Text(d.lastSeen == null ? 'Not used yet' : 'Last seen ${_ago(d.lastSeen!)}',
                      style: const TextStyle(color: Palette.muted, fontSize: 12.5)),
                ]),
              ),
              TextButton(
                onPressed: () => _revokeDevice(d),
                child: const Text('Remove', style: TextStyle(color: Palette.loss)),
              ),
            ]),
          ),
        const Padding(
          padding: EdgeInsets.fromLTRB(16, 12, 16, 14),
          child: Text('Away from home? Install Tailscale on both devices and use the PC\'s Tailscale address.',
              style: TextStyle(color: Palette.muted, fontSize: 12.5, height: 1.35)),
        ),
      ];
  }

  static String _ago(int unixSeconds) {
    final s = DateTime.now().millisecondsSinceEpoch ~/ 1000 - unixSeconds;
    if (s < 120) return 'just now';
    if (s < 7200) return '${s ~/ 60} min ago';
    if (s < 172800) return '${s ~/ 3600} h ago';
    return '${s ~/ 86400} days ago';
  }
}

/// One choice in the coach picker: icon, title, short line; selected gets an accent ring.
class _CoachTile extends StatelessWidget {
  const _CoachTile({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.selected,
    required this.onTap,
    this.enabled = true,
  });
  final String title, subtitle;
  final IconData icon;
  final bool selected, enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Opacity(
        opacity: enabled ? 1 : 0.5,
        child: Pressable(
        onTap: enabled ? onTap : null,
        scale: 0.98,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          curve: Curves.ease,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
          decoration: BoxDecoration(
            color: selected ? Palette.accentDim.withValues(alpha: 0.22) : Palette.bg,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: selected ? Palette.accent : Palette.line, width: selected ? 1.2 : 0.5),
          ),
          child: Row(children: [
            Icon(icon, size: 18, color: selected ? Palette.accent : Palette.muted),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5)),
                Text(subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Palette.muted, fontSize: 11.5)),
              ]),
            ),
          ]),
        ),
      ),
      );
}

/// Version label plus a "Check for updates" button. Result shows inline; a new release opens in the browser.
class _UpdateControl extends StatefulWidget {
  const _UpdateControl();

  @override
  State<_UpdateControl> createState() => _UpdateControlState();
}

class _UpdateControlState extends State<_UpdateControl> {
  final _checker = UpdateChecker();
  String _current = '';
  bool _busy = false;
  String? _message;
  ReleaseInfo? _release;

  @override
  void initState() {
    super.initState();
    PackageInfo.fromPlatform().then((p) {
      if (mounted) setState(() => _current = p.version);
    }).catchError((_) {});
  }

  @override
  void dispose() {
    _checker.close();
    super.dispose();
  }

  Future<void> _check() async {
    setState(() {
      _busy = true;
      _message = null;
      _release = null;
    });
    try {
      final r = await _checker.check(_current, assetSuffixes: UpdateChecker.assetSuffixesFor(Platform.operatingSystem));
      if (!mounted) return;
      setState(() {
        _release = r.latest;
        _message = r.hasUpdate ? 'Version ${r.latest!.version} is available.' : "You're on the latest version.";
      });
    } on UpdateCheckException catch (e) {
      if (mounted) setState(() => _message = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _open(String url) async {
    final ok = await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
    if (!ok && mounted) setState(() => _message = 'Could not open the browser.');
  }

  @override
  Widget build(BuildContext context) {
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      Text(_current.isEmpty ? '…' : 'v$_current', style: const TextStyle(color: Palette.muted, fontSize: 13)),
      const SizedBox(height: 8),
      OutlinedButton(
        onPressed: _busy || _current.isEmpty ? null : _check,
        child: _busy
            ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
            : const Text('Check for updates'),
      ),
      if (_message != null) ...[
        const SizedBox(height: 8),
        Text(_message!, style: const TextStyle(color: Palette.muted, fontSize: 12.5)),
      ],
      if (_release != null) ...[
        const SizedBox(height: 8),
        FilledButton(
          onPressed: () => _open(_release!.assetUrl ?? _release!.url),
          child: Text(_release!.assetUrl == null ? 'Open release page' : (Platform.isAndroid ? 'Download APK' : 'Download update')),
        ),
        if (_release!.assetUrl != null)
          TextButton(onPressed: () => _open(_release!.url), child: const Text('Release notes')),
      ],
    ]);
  }
}
