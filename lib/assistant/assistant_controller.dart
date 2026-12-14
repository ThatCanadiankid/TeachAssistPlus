/// State for the AI assistant: setup (own key or on-device model), the
/// download, the conversation, memory, and turning it all off.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter_edge_ai/flutter_edge_ai.dart' show CancelToken;
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import '../app/app_controller.dart';
import '../data/credential_store.dart';
import 'backends.dart';
import 'device_check.dart';
import 'grounding.dart';
import 'local_model.dart';
import 'memory.dart';
import 'prompt.dart';
import 'providers.dart';
import 'toolbox.dart';

/// What the controller needs from the on-device engine (swappable in tests).
abstract class LocalModels {
  Future<bool> isInstalled(LocalTier tier);
  Future<void> download(LocalTier tier, {required void Function(int percent) onProgress, CancelToken? cancel});
  Future<void> removeAll();
  AssistantBackend backend(LocalTier tier, {bool thinkHarder = false});
}

class _EdgeLocalModels implements LocalModels {
  const _EdgeLocalModels();
  @override
  Future<bool> isInstalled(LocalTier tier) => LocalModelManager.instance.isInstalled(tier);
  @override
  Future<void> download(LocalTier tier, {required void Function(int percent) onProgress, CancelToken? cancel}) =>
      LocalModelManager.instance.download(tier, onProgress: onProgress, cancel: cancel);
  @override
  Future<void> removeAll() => LocalModelManager.instance.removeAll();
  @override
  AssistantBackend backend(LocalTier tier, {bool thinkHarder = false}) => LocalBackend(tier, thinkHarder: thinkHarder);
}

class AssistantController extends ChangeNotifier {
  AssistantController({
    required this.app,
    required this.memory,
    required this.credentials,
    LocalModels? local,
    this.httpClient,
    DateTime Function()? clock,
  })  : local = local ?? const _EdgeLocalModels(),
        _now = clock ?? DateTime.now;

  final AppController app;
  final AssistantMemory memory;
  final CredentialStore credentials;
  final LocalModels local;
  final http.Client? httpClient;
  final DateTime Function() _now;

  List<ChatEntry> entries = const [];
  List<MemoryFact> facts = const [];
  bool busy = false;

  /// Steps of the answer being worked on right now.
  List<String> liveSteps = const [];

  /// The last error, shown under the conversation (not saved).
  String? error;

  // Download of the on-device model.
  int? downloadPercent;
  String? downloadError;
  CancelToken? _cancel;
  bool get downloading => downloadPercent != null;

  /// The model being downloaded right now.
  LocalTier? downloadingTier;

  /// Whether the last download finished (as opposed to failing or being
  /// cancelled).
  bool downloadFinished = false;

  bool get enabled => app.settings.aiEnabled;
  bool get isLocal => app.settings.aiMode == 'local';

  /// No AI: the app answers what it can work out itself.
  bool get isBasic => app.settings.aiMode == 'basic';
  LocalTier get localTier => LocalTier.standard;
  AiProvider? get provider => providerById(app.settings.aiProvider);

  /// "Gemma 4 E2B (on this phone)" or "Claude Opus 5.5 via Claude (Anthropic)".
  String get description {
    if (!enabled) return 'Off';
    if (isBasic) return 'Basic mode: the app answers, no AI';
    if (isLocal) return '${tierInfo[localTier]!.modelName}, on this phone';
    final p = provider;
    final model = app.settings.aiModel ?? '';
    final label = p?.models.where((m) => m.id == model).map((m) => m.label).firstOrNull ?? model;
    return '$label via ${p?.name ?? 'your API key'}';
  }

  Future<void> load() async {
    entries = await memory.chat();
    facts = await memory.facts();
    // Earlier test builds offered a small "Lite" model, now dropped: its
    // users move to Basic mode, and its download is deleted.
    if (app.settings.localTier == 'lite') {
      await app.updateSettings(app.settings.copyWith(localTier: 'standard', aiMode: isLocal ? 'basic' : null));
      try {
        await local.removeAll();
      } catch (_) {}
    }
    notifyListeners();
  }

  /// Basic mode: no AI, nothing to download.
  Future<void> useBasic() async {
    await app.updateSettings(app.settings.copyWith(aiMode: 'basic'));
    error = null;
    notifyListeners();
  }

  // -------------------------------------------------------------------------
  // Setup
  // -------------------------------------------------------------------------

  AssistantBackend _cloudBackend(AiProvider p, String key, String model, String? baseUrl, {bool thinkHarder = false}) =>
      p.api == ProviderApi.anthropic
          ? AnthropicBackend(apiKey: key, model: model, thinkHarder: thinkHarder, client: httpClient)
          : OpenAiCompatibleBackend(
              providerName: p.name,
              baseUrl: (p.isCustom ? baseUrl : p.baseUrl) ?? '',
              apiKey: key,
              model: model,
              thinkHarder: thinkHarder,
              client: httpClient,
            );

  /// Think longer before answering (Settings → AI assistant).
  Future<void> setThinkHarder(bool on) => app.updateSettings(app.settings.copyWith(aiThinkHarder: on));

  /// Sends a tiny request to check the key and model work. Throws an
  /// [AssistantException] with a readable message if not.
  Future<void> testCloud({required AiProvider provider, required String key, required String model, String? baseUrl}) async {
    final backend = _cloudBackend(provider, key, model, baseUrl);
    await backend.respond(
      system: 'You are being connected to an app. Reply with the single word OK.',
      history: const [],
      message: 'Reply with OK.',
      runTool: (name, args) async => const ToolOutcome({'note': 'Not needed for this test.'}, ''),
    );
  }

  Future<void> useCloud({required AiProvider provider, required String key, required String model, String? baseUrl}) async {
    await credentials.saveAiKey(key);
    await app.updateSettings(app.settings.copyWith(
      aiMode: 'cloud',
      aiProvider: provider.id,
      aiModel: model,
      aiBaseUrl: baseUrl ?? '',
    ));
    error = null;
    notifyListeners();
  }

  /// Downloads the on-device model and switches the assistant to it.
  /// Returns true when it finished; false if cancelled or it failed (see
  /// [downloadError]).
  Future<bool> downloadLocal(LocalTier tier) async {
    if (downloading) return false;
    downloadPercent = 0;
    downloadError = null;
    downloadFinished = false;
    downloadingTier = tier;
    _cancel = CancelToken();
    notifyListeners();
    try {
      await local.download(tier, onProgress: (p) {
        downloadPercent = p;
        notifyListeners();
      }, cancel: _cancel);
      await app.updateSettings(app.settings.copyWith(aiMode: 'local', localTier: tier.name));
      downloadFinished = true;
      return true;
    } catch (e) {
      final cancelled = _cancel?.isCancelled ?? false;
      downloadError = cancelled ? null : 'The download didn\'t finish ($e). Check your connection and try again.';
      return false;
    } finally {
      downloadPercent = null;
      downloadingTier = null;
      _cancel = null;
      notifyListeners();
    }
  }

  void cancelDownload() => _cancel?.cancel('Cancelled by the student');

  /// Turns on an on-device model that's already downloaded.
  Future<bool> useLocal(LocalTier tier) async {
    if (!await local.isInstalled(tier)) return false;
    await app.updateSettings(app.settings.copyWith(aiMode: 'local', localTier: tier.name));
    error = null;
    notifyListeners();
    return true;
  }

  /// The on-device model left on the phone, if any (to turn back on, or to
  /// delete, while the assistant is off).
  Future<LocalTier?> installedTier() async {
    for (final t in LocalTier.values) {
      try {
        if (await local.isInstalled(t)) return t;
      } catch (_) {}
    }
    return null;
  }

  /// The provider whose key is still saved, if any.
  Future<AiProvider?> savedCloud() async {
    final p = provider;
    if (p == null) return null;
    final key = await credentials.aiKey();
    return key == null || key.isEmpty ? null : p;
  }

  /// Turns the assistant back on with the key that's still saved.
  Future<void> resumeCloud() async {
    await app.updateSettings(app.settings.copyWith(aiMode: 'cloud'));
    error = null;
    notifyListeners();
  }

  /// Deletes the downloaded model (when the assistant is off or using a key).
  Future<void> removeDownload() async {
    try {
      await local.removeAll();
    } catch (_) {}
    if (isLocal) await app.updateSettings(app.settings.copyWith(aiMode: 'off'));
    notifyListeners();
  }

  /// Turns the assistant off. With [removeEverything], also deletes the
  /// downloaded model, the API key, and what the assistant remembers.
  Future<void> turnOff({bool removeEverything = false}) async {
    if (removeEverything) {
      try {
        await local.removeAll();
      } catch (_) {}
      await credentials.deleteAiKey();
      await memory.clearAll();
      entries = const [];
      facts = const [];
    }
    await app.updateSettings(app.settings.copyWith(aiMode: 'off'));
    error = null;
    notifyListeners();
  }

  /// Signing out removes everything personal: the API key, the chat and
  /// what the assistant remembers. A downloaded model isn't personal and stays.
  Future<void> onSignOut() async {
    await credentials.deleteAiKey();
    await memory.clearAll();
    entries = const [];
    facts = const [];
    error = null;
    if (!isLocal && enabled) await app.updateSettings(app.settings.copyWith(aiMode: 'off'));
    notifyListeners();
  }

  // -------------------------------------------------------------------------
  // Conversation
  // -------------------------------------------------------------------------

  Future<AssistantBackend> _backend() async {
    final think = app.settings.aiThinkHarder;
    if (isLocal) return local.backend(localTier, thinkHarder: think);
    final p = provider;
    final key = await credentials.aiKey();
    if (p == null || key == null || key.isEmpty) {
      throw const AssistantException('Your API key is missing. Set the assistant up again in Settings.');
    }
    return _cloudBackend(p, key, app.settings.aiModel ?? p.defaultModel ?? '', app.settings.aiBaseUrl, thinkHarder: think);
  }

  Future<void> send(String text) async {
    final q = text.trim();
    if (q.isEmpty || busy) return;
    final history = [
      for (final e in entries.length > 10 ? entries.sublist(entries.length - 10) : entries)
        ChatTurn(
          fromUser: e.fromUser,
          text: e.context == null ? e.text : '${e.text}\n[App results behind this answer: ${e.context}]',
        ),
    ];
    // What the last answer was worked out from, for follow-ups.
    final lastAnswer = entries.where((e) => !e.fromUser).lastOrNull;
    final previous = [
      for (final c in lastAnswer?.calls ?? const <Map<String, Object?>>[]) ?PlannedCall.fromJson(c),
    ];
    entries = [...entries, ChatEntry(fromUser: true, text: q, at: _now())];
    busy = true;
    error = null;
    liveSteps = const [];
    notifyListeners();

    final toolbox = Toolbox(snapshot: () => app.snapshot, settings: () => app.settings, memory: memory, clock: _now);
    // Everything the tools returned this turn: the only source of numbers.
    final evidence = <Map<String, Object?>>[];
    final calls = <PlannedCall>[];
    Future<ToolOutcome> runTool(String name, Map<String, Object?> args) async {
      final outcome = await toolbox.run(name, args);
      evidence.add(outcome.result);
      if (followableTools.contains(name) && !outcome.isError && outcome.result['error'] == null) {
        calls.add(PlannedCall(name, args));
      }
      return outcome;
    }

    void addStep(String s) {
      liveSteps = [...liveSteps, s];
      notifyListeners();
    }

    AssistantBackend? backend;
    try {
      final basic = isBasic;
      backend = basic ? null : await _backend();
      final ai = backend;
      // Small models get a short prompt and the app's answers as sentences.
      final small = !(ai?.usesTools ?? false);
      final system = buildSystemPrompt(
        snapshot: app.snapshot,
        settings: app.settings,
        facts: await memory.facts(),
        now: _now(),
        demo: app.isDemo,
        compact: small,
      );

      // 1. Questions the app recognises are worked out before the model
      //    sees them, so it has the right numbers in front of it.
      final steps = <String>[];
      final grounded = <(String, Map<String, Object?>)>[];
      final plan = planCalls(q, app.snapshot, now: _now(), courseGoals: app.settings.courseGoals, previous: previous);
      for (final call in plan) {
        final outcome = await runTool(call.tool, call.args);
        grounded.add((call.tool, outcome.result));
        if (outcome.step.isNotEmpty && !steps.contains(outcome.step)) {
          steps.add(outcome.step);
          addStep(outcome.step);
        }
      }
      final note = grounded.isEmpty
          ? ''
          : small
              ? plainGroundingNote([for (final (_, r) in grounded) r])
              : groundingNote(grounded, followUp: plan.any((c) => c.followUp));
      final message = note.isEmpty ? q : '$q\n\n$note';

      List<String> answers() => [
            for (final e in evidence)
              if (e['answer'] case final String a) a,
          ];

      /// The model's answer, or the app's own when the model fails and the
      /// app has already worked the question out. In Basic mode, always the
      /// app's own (or what it can answer).
      Future<AssistantReply> ask(List<ChatTurn> turns, String text) async {
        if (ai == null) {
          final own = answers();
          return AssistantReply(own.isEmpty ? basicHelp(app.snapshot, _now()) : own.join('\n\n'), const []);
        }
        try {
          return await ai.respond(system: system, history: turns, message: text, runTool: runTool, onStep: addStep);
        } on AssistantException catch (e) {
          final own = answers();
          if (own.isEmpty) rethrow;
          if (!isLocal) error = '${e.message} This answer was worked out by the app instead.';
          return AssistantReply(own.join('\n\n'), const []);
        }
      }

      var reply = await ask(history, message);

      // 2. Every percentage in the answer must come from the app.
      List<String> check(String text) {
        final worked = [q, for (final e in evidence) jsonEncode(e)];
        return unsupportedNumbers(
          text,
          numbersIn([system, ...worked]),
          // A vague "low 90s" has to match what was worked out for this
          // question, not just any course in the list.
          rangeSupport: numbersIn(worked),
        );
      }
      var bad = basic ? const <String>[] : check(reply.text);
      if (bad.isNotEmpty) {
        final retry = await ask(
          [...history, ChatTurn(fromUser: true, text: message), ChatTurn(fromUser: false, text: reply.text)],
          correctionNote(bad, answers()),
        );
        bad = check(retry.text);
        final good = answers();
        reply = bad.isEmpty
            ? AssistantReply(retry.text, [...reply.steps, ...retry.steps])
            : AssistantReply(
                good.isNotEmpty
                    ? good.join('\n\n')
                    : 'Sorry, I couldn\'t work that out reliably. Try asking about one course, for example '
                        '"What if I get 90% on my next ${_exampleCourse()} test?"',
                [...reply.steps, ...retry.steps],
              );
      }
      reply = AssistantReply(reply.text, [...steps, ...reply.steps.where((s) => !steps.contains(s))]);
      final behind = [
        for (final e in evidence)
          if (e['answer'] case final String a) a,
      ];
      entries = [
        ...entries,
        ChatEntry(
          fromUser: false,
          text: reply.text,
          at: _now(),
          steps: reply.steps,
          context: behind.isEmpty ? null : behind.join(' '),
          calls: [for (final c in calls) c.toJson()],
        ),
      ];
      await memory.saveChat(entries);
      facts = await memory.facts();
    } on AssistantException catch (e) {
      error = e.message;
      // Don't keep a question that never got an answer.
      entries = entries.sublist(0, entries.length - 1);
    } catch (e) {
      error = 'Something went wrong: $e';
      entries = entries.sublist(0, entries.length - 1);
    } finally {
      if (!isLocal) await backend?.close();
      busy = false;
      liveSteps = const [];
      notifyListeners();
    }
  }

  String _exampleCourse() {
    final courses = app.snapshot?.home.courses ?? const [];
    for (final c in courses) {
      if (!c.isPlaceholder && c.hasReport) return c.baseCode.length > 5 ? c.baseCode.substring(0, 5) : c.baseCode;
    }
    return 'math';
  }

  Future<void> clearChat() async {
    await memory.clearChat();
    entries = const [];
    error = null;
    notifyListeners();
  }

  Future<void> forgetFact(String id) async {
    await memory.forget(id);
    facts = await memory.facts();
    notifyListeners();
  }

  Future<void> clearMemory() async {
    await memory.clearAll();
    entries = const [];
    facts = const [];
    notifyListeners();
  }
}
