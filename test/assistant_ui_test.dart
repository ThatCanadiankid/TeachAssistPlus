import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_edge_ai/flutter_edge_ai.dart' show CancelToken;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:teach_assist_plus/app/app.dart';
import 'package:teach_assist_plus/app/app_controller.dart';
import 'package:teach_assist_plus/app/theme.dart';
import 'package:teach_assist_plus/assistant/assistant_controller.dart';
import 'package:teach_assist_plus/assistant/backends.dart';
import 'package:teach_assist_plus/assistant/device_check.dart';
import 'package:teach_assist_plus/assistant/memory.dart';
import 'package:teach_assist_plus/data/credential_store.dart';
import 'package:teach_assist_plus/data/demo_data.dart';
import 'package:teach_assist_plus/data/settings_store.dart';
import 'package:teach_assist_plus/data/snapshot_store.dart';
import 'package:teach_assist_plus/features/assistant/chat_screen.dart';
import 'package:teach_assist_plus/features/assistant/setup_screen.dart';
import 'package:teach_assist_plus/features/onboarding_screen.dart';
import 'package:teach_assist_plus/features/settings_screen.dart';

/// Keeps settings in memory (no file IO inside widget tests).
class _MemorySettings extends SettingsStore {
  _MemorySettings() : super(Directory.systemTemp);
  @override
  Future<void> save(AppSettings s) async {}
}

/// Keeps the assistant's notes and chat in memory.
class _MemoryNotes extends AssistantMemory {
  _MemoryNotes() : super(Directory.systemTemp);
  List<MemoryFact> _facts = [];
  List<ChatEntry> _chat = [];
  @override
  Future<List<MemoryFact>> facts() async => _facts;
  @override
  Future<MemoryFact?> remember(String text, {DateTime? now}) async {
    final f = MemoryFact(id: '${_facts.length + 1}', text: text, createdAt: now ?? DateTime(2026));
    _facts = [..._facts, f];
    return f;
  }

  @override
  Future<bool> forget(String id) async {
    _facts = [for (final f in _facts) if (f.id != id) f];
    return true;
  }

  @override
  Future<List<ChatEntry>> chat() async => _chat;
  @override
  Future<void> saveChat(List<ChatEntry> entries) async => _chat = entries;
  @override
  Future<void> clearChat() async => _chat = [];
  @override
  Future<void> clearAll() async {
    _facts = [];
    _chat = [];
  }
}

class _FakeLocal implements LocalModels {
  final installed = <LocalTier>{};
  bool removed = false;

  @override
  Future<bool> isInstalled(LocalTier tier) async => installed.contains(tier);

  @override
  Future<void> download(LocalTier tier, {required void Function(int percent) onProgress, CancelToken? cancel}) async {
    onProgress(50);
    onProgress(100);
    installed
      ..clear()
      ..add(tier);
  }

  @override
  Future<void> removeAll() async {
    installed.clear();
    removed = true;
  }

  @override
  AssistantBackend backend(LocalTier tier, {bool thinkHarder = false}) => throw UnimplementedError();
}

const _flagship = {'totalRam': 11600000000, 'freeStorage': 120000000000, 'sdk': 36, 'abis': ['arm64-v8a']};

void main() {
  late _FakeLocal local;

  Future<AppController> app(WidgetTester t, {String aiMode = 'off', http.Client? client}) async {
    // ignore: invalid_use_of_visible_for_testing_member
    FlutterSecureStorage.setMockInitialValues({});
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('teachassistplus/system'), (call) async {
      if (call.method == 'deviceInfo') return _flagship;
      return true;
    });
    t.view.physicalSize = const Size(824, 1830);
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    local = _FakeLocal();
    final c = AppController(
      credentials: CredentialStore(),
      snapshots: SnapshotStore(Directory.systemTemp),
      settingsStore: _MemorySettings(),
    )
      ..auth = AuthState.signedIn
      ..settings = AppSettings(demoMode: true, onboardingVersion: 1, aiMode: aiMode, localTier: 'standard')
      ..snapshot = demoSnapshot(DateTime(2026, 12, 1));
    c.assistant = AssistantController(
      app: c,
      memory: _MemoryNotes(),
      credentials: CredentialStore(),
      local: local,
      httpClient: client,
    );
    if (aiMode == 'local') local.installed.add(LocalTier.standard);
    return c;
  }

  Future<void> show(WidgetTester t, AppController c, Widget home) async {
    await t.pumpWidget(AppScope(
      controller: c,
      child: MaterialApp(theme: buildTheme(Brightness.light), home: home),
    ));
    await t.pumpAndSettle();
  }

  testWidgets('setup: no key → device check → download → on', (t) async {
    final c = await app(t);
    await show(t, c, const OnboardingScreen(initialStep: 5)); // goal page (demo has no permissions page)
    await t.tap(find.text('No goal for now'));
    await t.pumpAndSettle();
    expect(find.text('Want an AI assistant?'), findsOneWidget);

    await t.tap(find.text('Set it up'));
    await t.pumpAndSettle();
    await t.tap(find.text('Get started'));
    await t.pumpAndSettle();
    await t.tap(find.text('No, or I don\'t know what that is'));
    await t.pumpAndSettle();
    expect(find.text('What\'s an API key?'), findsOneWidget);
    expect(find.text('Your phone'), findsOneWidget);
    expect(find.textContaining('Download size: 2.6 GB', findRichText: true), findsOneWidget);
    expect(find.textContaining('Android version', findRichText: true), findsOneWidget);

    await t.tap(find.text('Download (2.6 GB)'));
    await t.pumpAndSettle();
    expect(find.text('Your assistant is ready'), findsOneWidget);
    expect(c.settings.aiMode, 'local');
    expect(c.settings.localTier, 'standard');

    await t.tap(find.text('Continue'));
    await t.pumpAndSettle();
    expect(find.text('You\'re all set!'), findsOneWidget);
    expect(find.text('AI assistant on'), findsOneWidget);
  });

  testWidgets('setup: "Not now" in setup leaves the assistant off', (t) async {
    final c = await app(t);
    await show(t, c, const OnboardingScreen(initialStep: 5));
    await t.tap(find.text('No goal for now'));
    await t.pumpAndSettle();
    await t.tap(find.text('Not now'));
    await t.pumpAndSettle();
    expect(find.text('You\'re all set!'), findsOneWidget);
    expect(c.settings.aiMode, 'off');
  });

  testWidgets('setup: own Claude key, tested before it is saved', (t) async {
    var calls = 0;
    final client = MockClient((req) async {
      calls++;
      expect(req.url.host, 'api.anthropic.com');
      return http.Response(
        jsonEncode({'stop_reason': 'end_turn', 'content': [{'type': 'text', 'text': 'OK'}]}),
        200,
      );
    });
    final c = await app(t, client: client);
    await show(t, c, const AssistantSetupScreen(initialStep: SetupStep.haveKey));
    await t.tap(find.text('Yes, I have an API key'));
    await t.pumpAndSettle();
    await t.tap(find.text('Use my API key'));
    await t.pumpAndSettle();
    await t.tap(find.text('Claude (Anthropic)'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField), 'sk-ant-test');
    await t.pump();
    await t.tap(find.text('Next'));
    await t.pumpAndSettle();
    expect(find.text('Claude Opus 5.5'), findsOneWidget);
    await t.tap(find.text('Connect'));
    await t.pumpAndSettle();
    expect(calls, 1);
    expect(find.text('Your assistant is ready'), findsOneWidget);
    expect(c.settings.aiMode, 'cloud');
    expect(c.settings.aiModel, 'claude-opus-5-5');
    expect(await CredentialStore().aiKey(), 'sk-ant-test');
  });

  testWidgets('setup: a rejected key is explained and nothing is saved', (t) async {
    final client = MockClient((_) async => http.Response('{"error":{"message":"invalid x-api-key"}}', 401));
    final c = await app(t, client: client);
    await show(t, c, const AssistantSetupScreen(initialStep: SetupStep.provider));
    await t.tap(find.text('Claude (Anthropic)'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField), 'sk-bad');
    await t.pump();
    await t.tap(find.text('Next'));
    await t.pumpAndSettle();
    await t.tap(find.text('Connect'));
    await t.pumpAndSettle();
    expect(find.textContaining('didn\'t accept the API key'), findsOneWidget);
    expect(c.settings.aiMode, 'off');
    expect(await CredentialStore().aiKey(), isNull);
  });

  testWidgets('settings: turn off and delete everything in one go', (t) async {
    final c = await app(t, aiMode: 'local');
    await show(t, c, const SettingsScreen());
    await t.ensureVisible(find.text('Turn off'));
    await t.pumpAndSettle();
    await t.tap(find.text('Turn off'));
    await t.pumpAndSettle();
    await t.tap(find.text('Delete everything'));
    await t.pumpAndSettle();
    expect(c.settings.aiMode, 'off');
    expect(local.removed, isTrue);
    await t.scrollUntilVisible(find.text('Set up the AI assistant'), -200, scrollable: find.byType(Scrollable).first);
    expect(find.text('Set up the AI assistant'), findsOneWidget);
  });

  testWidgets('settings: plain "Turn off" keeps the download for a one-tap return', (t) async {
    final c = await app(t, aiMode: 'local');
    await show(t, c, const SettingsScreen());
    await t.ensureVisible(find.text('Turn off'));
    await t.pumpAndSettle();
    await t.tap(find.text('Turn off'));
    await t.pumpAndSettle();
    await t.tap(find.text('Turn off').last);
    await t.pumpAndSettle();
    expect(c.settings.aiMode, 'off');
    expect(local.removed, isFalse);
    await t.pump(const Duration(seconds: 5)); // let the snackbar go
    await t.pumpAndSettle();
    await t.scrollUntilVisible(find.text('Turn back on'), -200, scrollable: find.byType(Scrollable).first);
    await t.ensureVisible(find.text('Turn back on'));
    await t.pumpAndSettle();
    await t.tap(find.text('Turn back on'));
    await t.pumpAndSettle();
    expect(c.settings.aiMode, 'local');
  });

  testWidgets('chat: a suggestion is sent and answered', (t) async {
    final client = MockClient((req) async => http.Response(
          jsonEncode({'stop_reason': 'end_turn', 'content': [{'type': 'text', 'text': 'You are doing **great**.'}]}),
          200,
        ));
    final c = await app(t, client: client);
    await CredentialStore().saveAiKey('k');
    c.settings = c.settings.copyWith(aiMode: 'cloud', aiProvider: 'anthropic', aiModel: 'claude-opus-5-5');
    await show(t, c, const AssistantChatScreen());
    expect(find.text('Ask about your marks'), findsWidgets);
    await t.tap(find.text('Which course is pulling my average down?'));
    await t.pumpAndSettle();
    expect(find.text('Which course is pulling my average down?'), findsOneWidget); // now a bubble
    expect(find.textContaining('You are doing'), findsOneWidget);
    expect(c.assistant!.entries, hasLength(2));
  });

  test('answers get light formatting', () {
    final span = formatReply('**Big** news\n- one\n- two', const TextStyle());
    final text = span.toPlainText();
    expect(text, 'Big news\n•  one\n•  two');
    expect((span.children!.first as TextSpan).style?.fontWeight, FontWeight.w700);
  });
}
