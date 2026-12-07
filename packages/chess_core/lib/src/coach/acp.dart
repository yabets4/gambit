// The coding agents (Antigravity `agy`, OpenCode) as a coach, over the Agent Client Protocol
// (JSON-RPC on stdio). Desktop only. Ported from hub/hub/agent.py.
//
// The agent works in a sandbox folder whose only commands are `sf` (Stockfish) and `gb` (the
// user's data). Both are small scripts that ask this app's own server on 127.0.0.1 to run the
// tool, so the agent never touches the database or the engine directly. Every command the agent
// wants to run comes to us first as a permission request, and only single `sf`/`gb` calls pass.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'tools.dart' show gbHelp, sfHelp;

const acpBackends = ['agy', 'opencode'];
const defaultOpencodeModel = 'opencode/deepseek-v4.1-flash-free';

final _toolCmd = RegExp(r'^\s*(?:\.[\\/])?(sf|gb)(?:\.cmd)?\s+\w+');
final _shellMeta = RegExp(r'[;&|<>`$%^\r\n(){}]|\.\.');
final _chain = RegExp(r'\s*(?:&&|;)\s*');

/// True only for `sf ...` / `gb ...` calls (with an optional `./`), optionally chained with ; or
/// && (each part checked). Nothing else runs.
bool toolCommandOk(String command) {
  final parts = command.trim().split(_chain);
  return parts.isNotEmpty && parts.every((p) => _toolCmd.hasMatch(p) && !_shellMeta.hasMatch(p));
}

class AgentError implements Exception {
  AgentError(this.message);
  final String message;
  @override
  String toString() => message;
}

/// The program for [name] on the PATH (also `name.cmd` / `name.exe` on Windows), or null.
String? which(String name) {
  final sep = Platform.isWindows ? ';' : ':';
  final exts = Platform.isWindows ? ['.cmd', '.exe', '.bat', ''] : [''];
  for (final dir in (Platform.environment['PATH'] ?? Platform.environment['Path'] ?? '').split(sep)) {
    if (dir.isEmpty) continue;
    for (final e in exts) {
      final f = File('$dir${Platform.pathSeparator}$name$e');
      if (f.existsSync()) return f.path;
    }
  }
  return null;
}

String _agentsMd(String extra) {
  final dot = Platform.isWindows ? r'.\' : './';
  String local(String help) => help.split('\n').map((l) => '  $dot$l').join('\n');
  return '''# Chess coach sandbox

You are a chess coach. Your tools are these shell commands (run them from this folder):

Stockfish:
${local(sfHelp)}

$extra
Rules:
- Never trust your own chess calculation. Check every concrete claim (a tactic, a threat,
  "this wins material", "this is better") with sf before you write it.
- Evaluations are from White's side in pawns.
- Run ONE command per shell call. Do not chain commands, do not edit files and do not run any
  other program: Gambit refuses them.
''';
}

/// Write the sandbox: the tool scripts (which call this app on [port]), opencode.json and
/// AGENTS.md. [data] adds the `gb` tools; [extra] is appended to AGENTS.md.
void writeSandbox(Directory dir, {required int port, required String token, bool data = true, String extra = '', String opencodeModel = ''}) {
  dir.createSync(recursive: true);
  String p(String name) => '${dir.path}${Platform.pathSeparator}$name';
  final url = 'http://127.0.0.1:$port/api/tools/run';
  if (Platform.isWindows) {
    File(p('tool.ps1')).writeAsStringSync('''param([Parameter(ValueFromRemainingArguments = \$true)][string[]]\$a)
[Console]::OutputEncoding = [Text.Encoding]::UTF8
\$body = ConvertTo-Json -Compress -InputObject @{ tool = \$a[0]; args = [string[]]@(\$a | Select-Object -Skip 1) }
try {
  \$r = Invoke-RestMethod -Uri '$url' -Method Post -ContentType 'application/json; charset=utf-8' -Body ([Text.Encoding]::UTF8.GetBytes(\$body)) -Headers @{ 'X-Gambit-Client' = 'gambit-tools'; 'X-Tool-Token' = '$token' }
  Write-Output \$r.text
} catch { Write-Output "Gambit is not reachable: \$_" }
''');
    for (final t in ['sf', 'gb']) {
      File(p('$t.cmd')).writeAsStringSync('@powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0tool.ps1" $t %*\r\n');
    }
  } else {
    File(p('tool.py')).writeAsStringSync('''import json, sys, urllib.request
req = urllib.request.Request("$url", data=json.dumps({"tool": sys.argv[1], "args": sys.argv[2:]}).encode(),
                             headers={"Content-Type": "application/json", "X-Gambit-Client": "gambit-tools", "X-Tool-Token": "$token"})
try:
    print(json.load(urllib.request.urlopen(req, timeout=300))["text"])
except Exception as e:
    print("Gambit is not reachable:", e)
''');
    for (final t in ['sf', 'gb']) {
      final f = File(p(t))..writeAsStringSync('#!/bin/sh\nexec python3 "\$(dirname "\$0")/tool.py" $t "\$@"\n');
      Process.runSync('chmod', ['+x', f.path]);
    }
  }
  const tools = ['edit', 'read', 'glob', 'grep', 'list', 'task', 'external_directory', 'webfetch', 'websearch', 'bash', 'todowrite', 'skill', 'codesearch', 'lsp'];
  File(p('opencode.json')).writeAsStringSync(const JsonEncoder.withIndent('  ').convert({
    r'$schema': 'https://opencode.ai/config.json',
    'model': opencodeModel.isEmpty ? defaultOpencodeModel : opencodeModel,
    'permission': {for (final t in tools) t: 'ask'},
  }));
  final gb = data ? 'Your player\'s own data:\n${gbHelp.split('\n').map((l) => '  ${Platform.isWindows ? r'.\' : './'}$l').join('\n')}\n\n' : '';
  File(p('AGENTS.md')).writeAsStringSync(_agentsMd(gb + extra));
}

/// A step the agent took (a command it asked to run), for the app's "what the coach is doing".
typedef AcpStep = ({String kind, String command, bool allowed});

class _Acp {
  _Acp(this.process, this.name, this.web, this.onStep, this.onText) {
    process.stdout.transform(utf8.decoder).transform(const LineSplitter()).listen(_line, onDone: () {
      _closed = true;
      for (final c in _waiting.values) {
        if (!c.isCompleted) c.completeError(AgentError('$name exited'));
      }
    });
    process.stderr.drain<void>();
  }

  final Process process;
  final String name;
  final bool web;
  final void Function(AcpStep)? onStep;
  final void Function(String)? onText;
  final text = <String>[];
  final permissions = <AcpStep>[];
  final _waiting = <int, Completer<Map<String, dynamic>>>{};
  var _next = 0;
  var _closed = false;

  void _send(Map<String, Object?> msg) {
    if (!_closed) process.stdin.writeln(jsonEncode(msg));
  }

  Future<Map<String, dynamic>> request(String method, Map<String, Object?> params, DateTime deadline) {
    final id = ++_next;
    final c = Completer<Map<String, dynamic>>();
    _waiting[id] = c;
    _send({'jsonrpc': '2.0', 'id': id, 'method': method, 'params': params});
    final left = deadline.difference(DateTime.now());
    if (_closed) return Future.error(AgentError('$name exited'));
    return c.future.timeout(left.isNegative ? Duration.zero : left, onTimeout: () => throw AgentError('$name timed out'));
  }

  void _line(String line) {
    Map<String, dynamic> msg;
    try {
      final j = jsonDecode(line);
      if (j is! Map<String, dynamic>) return;
      msg = j;
    } catch (_) {
      return; // banners and notices
    }
    final method = msg['method'] as String?;
    final id = msg['id'];
    if (method == null && id is int) {
      final c = _waiting.remove(id);
      if (c == null || c.isCompleted) return;
      if (msg['error'] is Map) {
        c.completeError(AgentError('${(msg['error'] as Map)['message']}'));
      } else {
        c.complete((msg['result'] as Map?)?.cast<String, dynamic>() ?? {});
      }
      return;
    }
    final params = (msg['params'] as Map?)?.cast<String, dynamic>() ?? const {};
    if (method == 'session/update') {
      final up = (params['update'] as Map?) ?? const {};
      if (up['sessionUpdate'] == 'agent_message_chunk') {
        final c = (up['content'] as Map?) ?? const {};
        if (c['type'] == 'text') {
          text.add(c['text'] as String? ?? '');
          onText?.call(text.join());
        }
      }
    } else if (method == 'session/request_permission') {
      final call = (params['toolCall'] as Map?) ?? const {};
      final raw = (call['rawInput'] as Map?) ?? const {};
      var command = raw['command'] ?? raw['CommandLine'] ?? raw['cmd'] ?? '';
      if (command is List) command = command.join(' ');
      final cmd = '$command';
      var ok = cmd.isNotEmpty && toolCommandOk(cmd);
      if (cmd.isEmpty && web && const ['search', 'fetch', 'think'].contains(call['kind'])) ok = true; // course research
      final options = ((params['options'] as List?) ?? const []).cast<Map>();
      final want = ok ? 'allow_once' : 'reject_once';
      var choice = options.where((o) => o['kind'] == want).firstOrNull;
      if (choice == null && !ok) choice = options.where((o) => '${o['kind']}'.startsWith('reject')).firstOrNull;
      if (text.isNotEmpty && !text.last.endsWith('\n')) text.add('\n\n'); // text around a tool call: separate paragraphs
      final step = (kind: '${call['kind'] ?? ''}', command: cmd.length > 300 ? cmd.substring(0, 300) : cmd, allowed: ok);
      permissions.add(step);
      onStep?.call(step);
      _send({
        'jsonrpc': '2.0',
        'id': id,
        'result': {
          'outcome': choice != null ? {'outcome': 'selected', 'optionId': choice['optionId']} : {'outcome': 'cancelled'},
        },
      });
    } else if (id != null && method != null) {
      _send({
        'jsonrpc': '2.0',
        'id': id,
        'error': {'code': -32601, 'message': 'not supported by Gambit'},
      });
    }
  }

  void close() {
    _closed = true;
    process.kill();
  }
}

/// One prompt to [backend] (`agy` or `opencode`) in [work]. Returns the agent's answer.
Future<String> runAcp(String backend, String prompt,
    {required Directory work, Duration timeout = const Duration(minutes: 4), bool web = false, void Function(AcpStep)? onStep, void Function(String)? onText}) async {
  final exe = which(backend);
  if (exe == null) throw AgentError('$backend is not installed');
  final args = backend == 'agy' ? ['acp', '--disable-telemetry'] : ['acp'];
  final deadline = DateTime.now().add(timeout);
  final Process p;
  try {
    p = await Process.start(exe, args, workingDirectory: work.path, runInShell: Platform.isWindows && !exe.toLowerCase().endsWith('.exe'));
  } catch (e) {
    throw AgentError('$backend did not start: $e');
  }
  final acp = _Acp(p, backend, web, onStep, onText);
  try {
    await acp.request('initialize', {
      'protocolVersion': 1,
      'clientCapabilities': {
        'fs': {'readTextFile': false, 'writeTextFile': false},
        'terminal': false,
      },
    }, deadline);
    final sess = await acp.request('session/new', {'cwd': work.path, 'mcpServers': const []}, deadline);
    var text = prompt;
    for (var i = 0; i < 3; i++) {
      final deniedBefore = acp.permissions.where((s) => !s.allowed).length;
      await acp.request('session/prompt', {
        'sessionId': sess['sessionId'],
        'prompt': [
          {'type': 'text', 'text': text},
        ],
      }, deadline);
      final denied = acp.permissions.where((s) => !s.allowed).length - deniedBefore;
      if (acp.text.join().trim().isNotEmpty || denied == 0) break;
      // A refused command ends agy's turn. Tell it why and let it carry on in the same session.
      final last = acp.permissions.lastWhere((s) => !s.allowed);
      text = 'Gambit refused this command: ${last.command.length > 200 ? last.command.substring(0, 200) : last.command}\n'
          'Only single `sf ...` or `gb ...` calls are allowed (one command per call, no chaining, no other programs). '
          'Continue the original task from where you stopped.';
    }
    final out = acp.text.join().trim();
    if (out.isEmpty) throw AgentError('$backend gave no answer');
    return out;
  } finally {
    acp.close();
  }
}
