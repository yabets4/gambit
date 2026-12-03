/// Gambit, the chat agent: messages, conversations, and the pieces a reply is drawn from.
library;

/// One tool call Gambit made while answering ("Checked a move with Stockfish").
class GambitStep {
  const GambitStep({required this.tool, required this.label, required this.command, required this.allowed});
  final String tool; // 'sf.check', 'gb.games', 'other'
  final String label;
  final String command;
  final bool allowed;

  /// 'sf' (Stockfish), 'gb' (your data) or 'other' (refused).
  String get family => tool.split('.').first;

  factory GambitStep.fromJson(Map<String, dynamic> j) => GambitStep(
        tool: j['tool'] as String? ?? 'other',
        label: j['label'] as String? ?? '',
        command: j['command'] as String? ?? '',
        allowed: j['allowed'] as bool? ?? true,
      );
}

class GambitMessage {
  const GambitMessage({
    required this.id,
    required this.role,
    required this.text,
    required this.status,
    this.steps = const [],
    this.backend,
    this.createdAt,
  });
  final int id;
  final String role; // 'user' | 'gambit'
  final String text;
  final String status; // 'thinking' | 'done' | 'error'
  final List<GambitStep> steps;
  final String? backend;
  final DateTime? createdAt;

  bool get fromUser => role == 'user';
  bool get thinking => status == 'thinking';
  bool get failed => status == 'error';

  factory GambitMessage.fromJson(Map<String, dynamic> j) => GambitMessage(
        id: j['id'] as int,
        role: j['role'] as String,
        text: j['text'] as String? ?? '',
        status: j['status'] as String? ?? 'done',
        steps: [for (final s in (j['steps'] as List? ?? const [])) GambitStep.fromJson(s as Map<String, dynamic>)],
        backend: j['backend'] as String?,
        createdAt: j['created_at'] == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch((j['created_at'] as int) * 1000),
      );
}

class GambitConversation {
  const GambitConversation({required this.conv, required this.title, required this.updatedAt, required this.messages});
  final String conv;
  final String title;
  final DateTime? updatedAt;
  final int messages;

  factory GambitConversation.fromJson(Map<String, dynamic> j) => GambitConversation(
        conv: j['conv'] as String,
        title: j['title'] as String? ?? 'New chat',
        updatedAt: j['updated_at'] == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch((j['updated_at'] as int) * 1000),
        messages: j['messages'] as int? ?? 0,
      );
}

/// A piece of a Gambit reply: plain markdown-ish text, a board, or a link to a game.
sealed class GambitPart {
  const GambitPart();
}

class GambitText extends GambitPart {
  const GambitText(this.text);
  final String text;
}

class GambitBoard extends GambitPart {
  const GambitBoard(this.fen, this.arrows);
  final String fen;

  /// UCI moves ("e2e4") drawn as arrows, best first.
  final List<String> arrows;
}

class GambitGame extends GambitPart {
  const GambitGame(this.gameId);
  final String gameId;
}

final _tag = RegExp(r'\[(board|game):\s*([^\]]+?)\s*\]');

/// Split a reply into text, boards ([board: fen | e2e4]) and game links ([game: id]).
List<GambitPart> parseGambitReply(String text) {
  final parts = <GambitPart>[];
  var at = 0;
  void addText(String t) {
    final s = t.trim();
    if (s.isNotEmpty) parts.add(GambitText(s));
  }

  for (final m in _tag.allMatches(text)) {
    addText(text.substring(at, m.start));
    at = m.end;
    final body = m.group(2)!;
    if (m.group(1) == 'game') {
      parts.add(GambitGame(body.trim()));
    } else {
      final bar = body.indexOf('|');
      final fen = (bar < 0 ? body : body.substring(0, bar)).trim();
      final arrows = bar < 0
          ? const <String>[]
          : [
              for (final a in body.substring(bar + 1).split(RegExp(r'\s+')))
                if (RegExp(r'^[a-h][1-8][a-h][1-8][qrbn]?$').hasMatch(a)) a
            ];
      if (fen.split(' ').length >= 2) parts.add(GambitBoard(fen, arrows));
    }
  }
  addText(text.substring(at));
  return parts;
}
