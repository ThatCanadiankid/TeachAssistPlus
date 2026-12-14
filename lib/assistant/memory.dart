/// What the assistant remembers between sessions. Everything stays on the
/// phone, in the app's private storage, and can be seen and deleted in
/// Settings.
///
/// - Facts: short notes the assistant saves when the student tells it
///   something lasting ("my chem tests are usually worth 25%"). Marks are
///   never stored here; they always come fresh from TeachAssist.
/// - Chat: the recent conversation, so a new session can pick up where the
///   last one left off.
library;

import 'dart:convert';
import 'dart:io';

class MemoryFact {
  const MemoryFact({required this.id, required this.text, required this.createdAt});
  final String id;
  final String text;
  final DateTime createdAt;

  Map<String, Object?> toJson() => {'id': id, 'text': text, 'createdAt': createdAt.toIso8601String()};
  factory MemoryFact.fromJson(Map<String, Object?> j) => MemoryFact(
        id: j['id'] as String,
        text: j['text'] as String,
        createdAt: DateTime.parse(j['createdAt'] as String),
      );
}

class ChatEntry {
  const ChatEntry({
    required this.fromUser,
    required this.text,
    required this.at,
    this.steps = const [],
    this.context,
    this.calls = const [],
  });

  final bool fromUser;
  final String text;
  final DateTime at;

  /// What the assistant looked at to answer ("Checked your MHF4U tests").
  final List<String> steps;

  /// Not shown: the app's own results behind an answer (e.g. "100% on the
  /// next test → 87.2%, semester average 86.3%"), given back to the model
  /// with the conversation so follow-up questions have the numbers.
  final String? context;

  /// Not shown: the calculations behind an answer ({tool, args}), so a
  /// follow-up like "what about 80%?" can redo them.
  final List<Map<String, Object?>> calls;

  Map<String, Object?> toJson() => {
        'u': fromUser,
        'text': text,
        'at': at.toIso8601String(),
        if (steps.isNotEmpty) 'steps': steps,
        if (context != null) 'context': context,
        if (calls.isNotEmpty) 'calls': calls,
      };
  factory ChatEntry.fromJson(Map<String, Object?> j) => ChatEntry(
        fromUser: j['u'] as bool,
        text: j['text'] as String,
        at: DateTime.parse(j['at'] as String),
        steps: [for (final s in (j['steps'] as List?) ?? const []) s as String],
        context: j['context'] as String?,
        calls: [
          for (final c in (j['calls'] as List?) ?? const [])
            if (c is Map) c.cast<String, Object?>(),
        ],
      );
}

class AssistantMemory {
  AssistantMemory(this.directory);

  final Directory directory;

  /// Hard limits so the prompt stays small (on-device models have little room).
  static const maxFacts = 40;
  static const maxFactLength = 200;
  static const maxChatEntries = 60;

  File get _factsFile => File('${directory.path}/assistant_memory.json');
  File get _chatFile => File('${directory.path}/assistant_chat.json');

  Future<List<MemoryFact>> facts() async {
    try {
      if (!await _factsFile.exists()) return [];
      final j = jsonDecode(await _factsFile.readAsString()) as List;
      return [for (final f in j) MemoryFact.fromJson((f as Map).cast<String, Object?>())];
    } catch (_) {
      return [];
    }
  }

  /// Saves a fact (trimmed, deduplicated). Returns the stored fact, or null
  /// if it was empty or already known.
  Future<MemoryFact?> remember(String text, {DateTime? now}) async {
    var t = text.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (t.isEmpty) return null;
    if (t.length > maxFactLength) t = '${t.substring(0, maxFactLength - 1)}…';
    final all = await facts();
    if (all.any((f) => f.text.toLowerCase() == t.toLowerCase())) return null;
    final nextId = all.fold(0, (m, f) => (int.tryParse(f.id) ?? 0) > m ? int.parse(f.id) : m) + 1;
    final fact = MemoryFact(id: '$nextId', text: t, createdAt: now ?? DateTime.now());
    final kept = [...all, fact];
    await _writeFacts(kept.length > maxFacts ? kept.sublist(kept.length - maxFacts) : kept);
    return fact;
  }

  /// Deletes a fact by id. True if something was removed.
  Future<bool> forget(String id) async {
    final all = await facts();
    final kept = [for (final f in all) if (f.id != id) f];
    if (kept.length == all.length) return false;
    await _writeFacts(kept);
    return true;
  }

  Future<void> _writeFacts(List<MemoryFact> facts) async {
    await directory.create(recursive: true);
    await _factsFile.writeAsString(jsonEncode([for (final f in facts) f.toJson()]));
  }

  Future<List<ChatEntry>> chat() async {
    try {
      if (!await _chatFile.exists()) return [];
      final j = jsonDecode(await _chatFile.readAsString()) as List;
      return [for (final e in j) ChatEntry.fromJson((e as Map).cast<String, Object?>())];
    } catch (_) {
      return [];
    }
  }

  Future<void> saveChat(List<ChatEntry> entries) async {
    await directory.create(recursive: true);
    final kept = entries.length > maxChatEntries ? entries.sublist(entries.length - maxChatEntries) : entries;
    await _chatFile.writeAsString(jsonEncode([for (final e in kept) e.toJson()]));
  }

  Future<void> clearChat() async {
    if (await _chatFile.exists()) await _chatFile.delete();
  }

  /// Forget everything: facts and conversation.
  Future<void> clearAll() async {
    for (final f in [_factsFile, _chatFile]) {
      if (await f.exists()) await f.delete();
    }
  }
}
