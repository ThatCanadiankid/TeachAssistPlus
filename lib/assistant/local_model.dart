/// The on-device AI: download, remove, and chat with tool calling, through
/// flutter_edge_ai's LiteRT-LM engine. Nothing leaves the phone.
///
/// The engine's native library is only loaded when the local AI is actually
/// used, so phones that can't run it (older than Android 11, or not 64-bit
/// ARM) can still use the rest of the app.
library;

import 'dart:async';

import 'package:flutter_edge_ai/flutter_edge_ai.dart';
import 'package:flutter_edge_ai_litertlm/flutter_edge_ai_litertlm.dart';

import 'backends.dart';
import 'device_check.dart';
import 'toolbox.dart';

LiteRtLmVariant variantFor(LocalTier tier) => switch (tier) {
      LocalTier.standard => LiteRtLmModels.gemma4E2bIt.generic,
    };

String _fileOf(LocalTier tier) => variantFor(tier).file.installFilename;

/// Models earlier test builds could download (the dropped "Lite" Qwen3
/// 0.6B), deleted when found.
final _droppedFiles = [LiteRtLmModels.qwen3_0_6b.dynamicInt4.file.installFilename];

class LocalModelManager {
  LocalModelManager._();
  static final instance = LocalModelManager._();

  Future<void>? _init;

  Future<void> ensureInitialized() =>
      _init ??= FlutterEdgeAi.initialize(inferenceEngines: const [LiteRtLmEngine()]);

  Future<bool> isInstalled(LocalTier tier) async {
    await ensureInitialized();
    return FlutterEdgeAi.isModelInstalled(_fileOf(tier));
  }

  /// Downloads and activates [tier]; removes the other tier if present so
  /// only one model takes up space.
  Future<void> download(LocalTier tier, {required void Function(int percent) onProgress, CancelToken? cancel}) async {
    await ensureInitialized();
    var builder = FlutterEdgeAi.installModelFromCatalog(variantFor(tier)).withProgress(onProgress);
    if (cancel != null) builder = builder.withCancelToken(cancel);
    await builder.install();
    for (final file in _droppedFiles) {
      await _removeQuietly(file);
    }
  }

  /// Deletes the downloaded model(s) and frees the space.
  Future<void> removeAll() async {
    await ensureInitialized();
    for (final file in [for (final t in LocalTier.values) _fileOf(t), ..._droppedFiles]) {
      await _removeQuietly(file);
    }
  }

  /// Deletes models from earlier builds that are no longer offered.
  Future<void> removeDropped() async {
    await ensureInitialized();
    for (final file in _droppedFiles) {
      await _removeQuietly(file);
    }
  }

  Future<void> _removeQuietly(String file) async {
    try {
      if (await FlutterEdgeAi.isModelInstalled(file)) await FlutterEdgeAi.uninstallModel(file);
    } catch (_) {
      // Already gone.
    }
  }
}

class LocalBackend extends AssistantBackend {
  LocalBackend(this.tier, {this.thinkHarder = false});
  final LocalTier tier;

  /// Let the model reason before answering, where it can (Gemma 4 can).
  /// Slower on a phone.
  final bool thinkHarder;

  @override
  String get label => '${tierInfo[tier]!.modelName} (on this phone)';


  @override
  Future<AssistantReply> respond({
    required String system,
    required List<ChatTurn> history,
    required String message,
    required ToolRunner runTool,
    void Function(String step)? onStep,
  }) async {
    final manager = LocalModelManager.instance;
    await manager.ensureInitialized();
    if (!await manager.isInstalled(tier)) {
      throw const AssistantException('The on-device AI isn\'t downloaded. Set it up again in Settings.');
    }

    // Small context window: fold the last few turns into the instructions
    // instead of replaying them as messages.
    final recent = history.length > 6 ? history.sublist(history.length - 6) : history;
    final instructions = recent.isEmpty
        ? system
        : '$system\n\nRecent conversation:\n${[
            for (final (i, t) in recent.indexed)
              // The latest exchange in full (follow-ups depend on it), older ones shortened.
              '${t.fromUser ? 'Student' : 'You'}: ${_clip(t.text, i >= recent.length - 2 ? 900 : 300)}',
          ].join('\n')}';

    final InferenceModel model;
    try {
      model = await FlutterEdgeAi.getActiveModel(defaults: variantFor(tier).runtimeDefaults, maxTokens: 4096);
    } catch (e) {
      throw AssistantException('The on-device AI couldn\'t start ($e). Try restarting the app.');
    }
    final thinking = usesTools && thinkHarder && variantFor(tier).supportsThinking;
    final chat = await model.openChat(
      tools: [
        if (usesTools)
          for (final t in toolSpecs) Tool(name: t.name, description: t.description, parameters: t.parameters),
      ],
      supportsFunctionCalls: usesTools,
      enableThinking: thinking,
      systemInstruction: instructions,
      // Thinking takes tokens too.
      maxOutputTokens: thinking ? 1500 : usesTools ? 700 : 400,
      temperature: usesTools ? 0.3 : 0.2,
    );

    final steps = <String>[];
    try {
      await chat.addQueryChunk(Message.text(text: message, isUser: true));
      for (var round = 0; round <= maxToolRounds; round++) {
        final text = StringBuffer();
        final calls = <FunctionCallResponse>[];
        await for (final r in chat.generateChatResponseAsync()) {
          switch (r) {
            case TextResponse(:final token):
              text.write(token);
            case FunctionCallResponse():
              calls.add(r);
            case ParallelFunctionCallResponse(calls: final many):
              calls.addAll(many);
            case ThinkingResponse():
              break;
          }
        }
        if (calls.isEmpty || !usesTools) {
          final answer = cleanLocalReply(text.toString());
          if (answer.isEmpty) throw const AssistantException('The on-device AI gave an empty answer. Try rephrasing.');
          return AssistantReply(answer, steps);
        }
        if (round == maxToolRounds) break;
        for (final call in calls) {
          final outcome = await runTool(call.name, call.args.cast<String, Object?>());
          if (outcome.step.isNotEmpty) {
            steps.add(outcome.step);
            onStep?.call(outcome.step);
          }
          await chat.addQueryChunk(
            Message.toolResponse(toolName: call.name, response: outcome.result, toolCallId: call.id),
          );
        }
      }
      throw const AssistantException('The AI went in circles looking things up. Try asking more simply.');
    } finally {
      await chat.close();
    }
  }
}

String _clip(String s, int n) => s.length <= n ? s : '${s.substring(0, n)}…';

/// Tidies what a small on-device model wrote: drops reasoning left inline,
/// tool calls it printed as text instead of making them, mentions of the
/// app's tool names, and "Response:"/"Explanation:" scaffolding.
String cleanLocalReply(String raw) {
  var t = raw
      .replaceAll(RegExp(r'<think>[\s\S]*?(</think>|$)'), '')
      .replaceAll(RegExp(r'<(tool_code|tool_call|function_call|tool)>[\s\S]*?(</\1>|$)'), '')
      .replaceAll(RegExp(r'```(tool_code|tool_call|json)?[\s\S]*?```'), '');
  // Only the app's internal names ("Advanced Functions" must survive).
  final toolNames = RegExp(r'\b(get_overview|get_course|what_if|needed_on_final|explain_weights)\b');
  final lines = <String>[];
  var skipping = false;
  for (var line in t.split('\n')) {
    final label = RegExp(r'^\s*\**\s*(response|answer|explanation|reasoning|note)\s*:?\s*\**\s*:?\s*', caseSensitive: false);
    final m = label.firstMatch(line);
    if (m != null) {
      final name = m.group(1)!.toLowerCase();
      // Keep the answer itself; drop the explanation of how it was found.
      skipping = name == 'explanation' || name == 'reasoning';
      line = line.substring(m.end);
      if (line.trim().isEmpty) continue;
    }
    if (skipping) continue;
    // Sentences about tools and functions are scaffolding, not answers.
    final kept = [
      for (final sentence in line.split(RegExp(r'(?<=[.!?])\s+')))
        if (!toolNames.hasMatch(sentence)) sentence,
    ].join(' ');
    if (kept.trim().isNotEmpty || line.trim().isEmpty) lines.add(kept);
  }
  t = lines.join('\n').replaceAll(RegExp(r'\n{3,}'), '\n\n').trim();
  return t;
}
