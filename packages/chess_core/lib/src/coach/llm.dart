// AI providers for the coach, with real tool calling: an OpenAI-compatible URL (OpenAI,
// OpenRouter, DeepSeek, Groq, a local Ollama or LM Studio), Anthropic and Gemini.
//
// Each provider keeps the conversation in its own wire format; [runToolLoop] drives any of them
// the same way: ask, run the tools the model calls, send the results back, until it answers.
import 'dart:convert';

import 'package:http/http.dart' as http;

/// One tool the model may call: name, what it does, and its arguments as a JSON schema.
class ToolSpec {
  const ToolSpec(this.name, this.description, [this.properties = const {}, this.required = const []]);
  final String name;
  final String description;
  final Map<String, Map<String, Object?>> properties;
  final List<String> required;

  Map<String, Object?> get schema => {'type': 'object', 'properties': properties, 'required': required};
}

class ToolCall {
  const ToolCall(this.id, this.name, this.args);
  final String id;
  final String name;
  final Map<String, dynamic> args;
}

/// What the model said in one round: text, and the tools it wants run (if any).
class LlmTurn {
  LlmTurn(this.text, this.calls, this.echo);
  final String text;
  final List<ToolCall> calls;

  /// The assistant message in the provider's own format, to send back with the tool results.
  final Object echo;
}

class LlmError implements Exception {
  LlmError(this.message, [this.status]);
  final String message;
  final int? status;
  @override
  String toString() => message;
}

/// The providers the coach offers, with the model used when none is set.
const coachProviders = {
  'openai': (label: 'OpenAI-compatible', model: 'gpt-4.1-mini', url: 'https://api.openai.com/v1'),
  'anthropic': (label: 'Anthropic', model: 'claude-haiku-5-5', url: 'https://api.anthropic.com'),
  'gemini': (label: 'Google Gemini', model: 'gemini-2.5-flash', url: 'https://generativelanguage.googleapis.com'),
};

abstract class LlmProvider {
  String get id;
  String get model;

  Object user(String text);
  List<Object> toolResults(List<(ToolCall, String)> results);
  Future<LlmTurn> complete(String system, List<Object> messages, List<ToolSpec> tools, {int maxTokens = 2000});

  /// The provider for [id] (`openai`, `anthropic`, `gemini`), or null.
  static LlmProvider? create(String id, {required String apiKey, String model = '', String baseUrl = '', http.Client? client}) {
    final def = coachProviders[id];
    if (def == null) return null;
    final m = model.trim().isEmpty ? def.model : model.trim();
    final url = baseUrl.trim().isEmpty ? def.url : baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    final c = client ?? http.Client();
    return switch (id) {
      'openai' => OpenAiCompatProvider(url, apiKey, m, c),
      'anthropic' => AnthropicProvider(url, apiKey, m, c),
      _ => GeminiProvider(url, apiKey, m, c),
    };
  }
}

Future<Map<String, dynamic>> _post(http.Client client, Uri url, Map<String, String> headers, Object body) async {
  final http.Response r;
  try {
    r = await client
        .post(url, headers: {'content-type': 'application/json', ...headers}, body: jsonEncode(body))
        .timeout(const Duration(minutes: 3));
  } catch (e) {
    throw LlmError('could not reach ${url.host}: $e');
  }
  final text = utf8.decode(r.bodyBytes);
  if (r.statusCode >= 400) {
    var msg = text;
    try {
      final j = jsonDecode(text);
      final err = j is Map ? (j['error'] ?? j) : j;
      msg = (err is Map ? err['message'] ?? err : err).toString();
    } catch (_) {}
    if (msg.length > 300) msg = '${msg.substring(0, 300)}…';
    throw LlmError('${url.host} said ${r.statusCode}: $msg', r.statusCode);
  }
  return jsonDecode(text) as Map<String, dynamic>;
}

Map<String, dynamic> _args(Object? raw) {
  if (raw is Map) return raw.cast<String, dynamic>();
  if (raw is String && raw.trim().isNotEmpty) {
    try {
      final j = jsonDecode(raw);
      if (j is Map) return j.cast<String, dynamic>();
    } catch (_) {}
  }
  return {};
}

class OpenAiCompatProvider extends LlmProvider {
  OpenAiCompatProvider(this.baseUrl, this.apiKey, this.model, this.client);
  final String baseUrl, apiKey;
  @override
  final String model;
  final http.Client client;
  @override
  String get id => 'openai';

  @override
  Object user(String text) => {'role': 'user', 'content': text};

  @override
  List<Object> toolResults(List<(ToolCall, String)> results) =>
      [for (final (c, out) in results) {'role': 'tool', 'tool_call_id': c.id, 'content': out}];

  @override
  Future<LlmTurn> complete(String system, List<Object> messages, List<ToolSpec> tools, {int maxTokens = 2000}) async {
    final j = await _post(client, Uri.parse('$baseUrl/chat/completions'), {if (apiKey.isNotEmpty) 'authorization': 'Bearer $apiKey'}, {
      'model': model,
      'messages': [
        {'role': 'system', 'content': system},
        ...messages,
      ],
      if (tools.isNotEmpty)
        'tools': [
          for (final t in tools)
            {'type': 'function', 'function': {'name': t.name, 'description': t.description, 'parameters': t.schema}},
        ],
      'max_tokens': maxTokens,
    });
    final msg = ((j['choices'] as List?)?.firstOrNull as Map?)?['message'] as Map?;
    if (msg == null) throw LlmError('the model gave no answer');
    final calls = [
      for (final c in (msg['tool_calls'] as List? ?? const []).cast<Map>())
        ToolCall(c['id'] as String? ?? '', (c['function'] as Map)['name'] as String, _args((c['function'] as Map)['arguments'])),
    ];
    return LlmTurn(msg['content'] as String? ?? '', calls, {
      'role': 'assistant',
      'content': msg['content'],
      if (calls.isNotEmpty) 'tool_calls': msg['tool_calls'],
    });
  }
}

class AnthropicProvider extends LlmProvider {
  AnthropicProvider(this.baseUrl, this.apiKey, this.model, this.client);
  final String baseUrl, apiKey;
  @override
  final String model;
  final http.Client client;
  @override
  String get id => 'anthropic';

  @override
  Object user(String text) => {'role': 'user', 'content': text};

  @override
  List<Object> toolResults(List<(ToolCall, String)> results) => [
        {
          'role': 'user',
          'content': [
            for (final (c, out) in results) {'type': 'tool_result', 'tool_use_id': c.id, 'content': out},
          ],
        },
      ];

  @override
  Future<LlmTurn> complete(String system, List<Object> messages, List<ToolSpec> tools, {int maxTokens = 2000}) async {
    final j = await _post(client, Uri.parse('$baseUrl/v1/messages'), {'x-api-key': apiKey, 'anthropic-version': '2023-06-01'}, {
      'model': model,
      'max_tokens': maxTokens,
      'system': system,
      'messages': messages,
      if (tools.isNotEmpty)
        'tools': [
          for (final t in tools) {'name': t.name, 'description': t.description, 'input_schema': t.schema},
        ],
    });
    final content = (j['content'] as List? ?? const []).cast<Map>();
    final text = [for (final b in content) if (b['type'] == 'text') b['text'] as String].join('\n\n');
    final calls = [
      for (final b in content)
        if (b['type'] == 'tool_use') ToolCall(b['id'] as String, b['name'] as String, _args(b['input'])),
    ];
    return LlmTurn(text, calls, {'role': 'assistant', 'content': content});
  }
}

class GeminiProvider extends LlmProvider {
  GeminiProvider(this.baseUrl, this.apiKey, this.model, this.client);
  final String baseUrl, apiKey;
  @override
  final String model;
  final http.Client client;
  @override
  String get id => 'gemini';

  @override
  Object user(String text) => {
        'role': 'user',
        'parts': [
          {'text': text},
        ],
      };

  @override
  List<Object> toolResults(List<(ToolCall, String)> results) => [
        {
          'role': 'user',
          'parts': [
            for (final (c, out) in results)
              {
                'functionResponse': {
                  'name': c.name,
                  'response': {'result': out},
                },
              },
          ],
        },
      ];

  @override
  Future<LlmTurn> complete(String system, List<Object> messages, List<ToolSpec> tools, {int maxTokens = 2000}) async {
    final j = await _post(client, Uri.parse('$baseUrl/v1beta/models/$model:generateContent'), {'x-goog-api-key': apiKey}, {
      'systemInstruction': {
        'parts': [
          {'text': system},
        ],
      },
      'contents': messages,
      if (tools.isNotEmpty)
        'tools': [
          {
            'functionDeclarations': [
              for (final t in tools)
                {'name': t.name, 'description': t.description, if (t.properties.isNotEmpty) 'parameters': t.schema},
            ],
          },
        ],
      'generationConfig': {'maxOutputTokens': maxTokens},
    });
    final cand = (j['candidates'] as List?)?.firstOrNull as Map?;
    final parts = ((cand?['content'] as Map?)?['parts'] as List? ?? const []).cast<Map>();
    if (cand == null) throw LlmError('the model gave no answer');
    final text = [for (final p in parts) if (p['text'] != null && p['thought'] != true) p['text'] as String].join();
    var n = 0;
    final calls = [
      for (final p in parts)
        if (p['functionCall'] is Map)
          ToolCall('call_${n++}', (p['functionCall'] as Map)['name'] as String, _args((p['functionCall'] as Map)['args'])),
    ];
    // the parts go back unchanged: newer models check their thought signatures
    return LlmTurn(text, calls, {'role': 'model', 'parts': parts});
  }
}

/// One tool the loop ran, for the "what the coach is doing" steps.
class ToolStep {
  ToolStep(this.name, this.args);
  final String name;
  final Map<String, dynamic> args;
}

/// Ask [provider] with [prompt], running the tools it calls through [run], for at most [rounds]
/// rounds. Returns the final answer.
Future<String> runToolLoop(
  LlmProvider provider, {
  required String system,
  required String prompt,
  List<ToolSpec> tools = const [],
  Future<String> Function(String name, Map<String, dynamic> args)? run,
  void Function(ToolStep step)? onStep,
  void Function(String text)? onText,
  int rounds = 14,
  int maxTokens = 2000,
}) async {
  final messages = <Object>[provider.user(prompt)];
  final said = <String>[];
  for (var i = 0; i < rounds; i++) {
    final last = i == rounds - 1;
    final turn = await provider.complete(system, messages, last ? const [] : tools, maxTokens: maxTokens);
    if (turn.text.trim().isNotEmpty) {
      said.add(turn.text.trim());
      onText?.call(said.join('\n\n'));
    }
    if (turn.calls.isEmpty || run == null) return said.join('\n\n');
    messages.add(turn.echo);
    final results = <(ToolCall, String)>[];
    for (final c in turn.calls) {
      onStep?.call(ToolStep(c.name, c.args));
      String out;
      try {
        out = await run(c.name, c.args);
      } catch (e) {
        out = '${c.name} failed: $e';
      }
      results.add((c, out.length > 6000 ? '${out.substring(0, 6000)}\n…(cut)' : out));
    }
    messages.addAll(provider.toolResults(results));
    if (last) break;
  }
  final text = said.join('\n\n');
  if (text.isEmpty) throw LlmError('the model used all its steps without answering');
  return text;
}
