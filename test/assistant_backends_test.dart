import 'dart:convert';
import 'dart:io';

import 'package:flutter_edge_ai/flutter_edge_ai.dart' show CancelToken;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:teach_assist_plus/app/app_controller.dart';
import 'package:teach_assist_plus/assistant/assistant_controller.dart';
import 'package:teach_assist_plus/assistant/backends.dart';
import 'package:teach_assist_plus/assistant/device_check.dart';
import 'package:teach_assist_plus/assistant/memory.dart';
import 'package:teach_assist_plus/assistant/providers.dart';
import 'package:teach_assist_plus/assistant/toolbox.dart';
import 'package:teach_assist_plus/data/credential_store.dart';
import 'package:teach_assist_plus/data/demo_data.dart';
import 'package:teach_assist_plus/data/settings_store.dart';
import 'package:teach_assist_plus/data/snapshot_store.dart';

Future<ToolOutcome> fakeTool(String name, Map<String, Object?> args) async =>
    ToolOutcome({'tool': name, 'course': args['course'], 'course_mark': 86.3}, 'Looked at $name');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Claude backend', () {
    test('runs the tool loop and returns the final text', () async {
      final requests = <Map<String, Object?>>[];
      final headers = <Map<String, String>>[];
      final client = MockClient((req) async {
        headers.add(req.headers);
        final body = (jsonDecode(req.body) as Map).cast<String, Object?>();
        requests.add(body);
        if (requests.length == 1) {
          return http.Response(
              jsonEncode({
                'stop_reason': 'tool_use',
                'content': [
                  {'type': 'thinking', 'thinking': '', 'signature': 'sig'},
                  {'type': 'tool_use', 'id': 'toolu_1', 'name': 'what_if', 'input': {'course': 'math'}},
                ],
              }),
              200);
        }
        return http.Response(
            jsonEncode({
              'stop_reason': 'end_turn',
              'content': [
                {'type': 'text', 'text': 'A perfect test would take you to 86.3%.'},
              ],
            }),
            200);
      });
      final backend = AnthropicBackend(apiKey: 'sk-test', model: 'claude-opus-5-5', client: client);
      final steps = <String>[];
      final reply = await backend.respond(
        system: 'sys',
        history: const [ChatTurn(fromUser: true, text: 'hi'), ChatTurn(fromUser: false, text: 'hello')],
        message: 'How much could my next math test pull up my grade?',
        runTool: fakeTool,
        onStep: steps.add,
      );
      expect(reply.text, 'A perfect test would take you to 86.3%.');
      expect(steps, ['Looked at what_if']);

      final first = requests.first;
      expect(first['model'], 'claude-opus-5-5');
      expect(first['system'], 'sys');
      expect(first['fallbacks'], 'default');
      expect((first['output_config'] as Map)['effort'], 'medium');
      expect((first['tools'] as List).map((t) => (t as Map)['name']), contains('what_if'));
      expect(first.containsKey('thinking'), isFalse);
      expect(headers.first['x-api-key'], 'sk-test');
      expect(headers.first['anthropic-version'], '2026-10-21');
      expect(headers.first['anthropic-beta'], 'server-side-fallback-2026-07-01');

      // The assistant turn (thinking block included) is echoed unchanged,
      // then the tool result in one user turn.
      final second = requests[1]['messages'] as List;
      final assistantTurn = second[second.length - 2] as Map;
      expect((assistantTurn['content'] as List).first, {'type': 'thinking', 'thinking': '', 'signature': 'sig'});
      final toolTurn = second.last as Map;
      final result = (toolTurn['content'] as List).single as Map;
      expect(result['type'], 'tool_result');
      expect(result['tool_use_id'], 'toolu_1');
      expect(jsonDecode(result['content'] as String)['course_mark'], 86.3);
    });

    test('Haiku gets no fallback parameter', () async {
      late Map<String, Object?> body;
      final client = MockClient((req) async {
        body = (jsonDecode(req.body) as Map).cast<String, Object?>();
        return http.Response(jsonEncode({'stop_reason': 'end_turn', 'content': [{'type': 'text', 'text': 'OK'}]}), 200);
      });
      await AnthropicBackend(apiKey: 'k', model: 'claude-haiku-5-5', client: client)
          .respond(system: 's', history: const [], message: 'hi', runTool: fakeTool);
      expect(body.containsKey('fallbacks'), isFalse);
    });

    test('refusals and bad keys become friendly messages', () async {
      final refusal = MockClient((_) async =>
          http.Response(jsonEncode({'stop_reason': 'refusal', 'content': <Object>[]}), 200));
      final r = await AnthropicBackend(apiKey: 'k', model: 'claude-opus-5-5', client: refusal)
          .respond(system: 's', history: const [], message: 'x', runTool: fakeTool);
      expect(r.text, contains('can\'t help'));

      final unauthorized = MockClient((_) async =>
          http.Response(jsonEncode({'error': {'message': 'invalid x-api-key'}}), 401));
      await expectLater(
        AnthropicBackend(apiKey: 'bad', model: 'claude-opus-5-5', client: unauthorized)
            .respond(system: 's', history: const [], message: 'x', runTool: fakeTool),
        throwsA(isA<AssistantException>().having((e) => e.message, 'message', contains('API key'))),
      );
    });
  });

  group('OpenAI-compatible backend', () {
    test('runs the tool loop', () async {
      final requests = <Map<String, Object?>>[];
      final client = MockClient((req) async {
        expect(req.url.toString(), 'https://openrouter.ai/api/v1/chat/completions');
        expect(req.headers['authorization'], 'Bearer or-key');
        requests.add((jsonDecode(req.body) as Map).cast<String, Object?>());
        if (requests.length == 1) {
          return http.Response(
              jsonEncode({
                'choices': [
                  {
                    'message': {
                      'role': 'assistant',
                      'content': null,
                      'tool_calls': [
                        {
                          'id': 'call_1',
                          'type': 'function',
                          'function': {'name': 'get_course', 'arguments': '{"course":"MHF4U"}'},
                        },
                      ],
                    },
                    'finish_reason': 'tool_calls',
                  },
                ],
              }),
              200);
        }
        return http.Response(
            jsonEncode({
              'choices': [
                {'message': {'role': 'assistant', 'content': 'Your MHF4U mark is 84.1%.'}, 'finish_reason': 'stop'},
              ],
            }),
            200);
      });
      final backend = OpenAiCompatibleBackend(
          providerName: 'OpenRouter', baseUrl: 'https://openrouter.ai/api/v1', apiKey: 'or-key', model: 'x/y:free', client: client);
      final reply = await backend.respond(system: 'sys', history: const [], message: 'math mark?', runTool: fakeTool);
      expect(reply.text, 'Your MHF4U mark is 84.1%.');
      expect(reply.steps, ['Looked at get_course']);
      final msgs = requests[1]['messages'] as List;
      expect((msgs.first as Map)['role'], 'system');
      expect((msgs.last as Map)['role'], 'tool');
      expect((msgs.last as Map)['tool_call_id'], 'call_1');
    });

    test('OpenRouter model list keeps free models that support tools', () async {
      final client = MockClient((req) async => http.Response(
          jsonEncode({
            'data': [
              {'id': 'a/free-tools:free', 'pricing': {'prompt': '0', 'completion': '0'}, 'supported_parameters': ['tools']},
              {'id': 'b/free-no-tools:free', 'pricing': {'prompt': '0', 'completion': '0'}, 'supported_parameters': ['temperature']},
              {'id': 'c/paid', 'pricing': {'prompt': '0.000001', 'completion': '0.000002'}, 'supported_parameters': ['tools']},
            ],
          }),
          200));
      final ids = await OpenAiCompatibleBackend.listModels(
          provider: providerById('openrouter')!, baseUrl: 'https://openrouter.ai/api/v1', apiKey: 'k', client: client);
      expect(ids, ['a/free-tools:free']);
    });
  });

  group('device check', () {
    const s25 = DeviceInfo(totalRamBytes: 11600000000, freeStorageBytes: 120000000000, sdkInt: 36, abis: ['arm64-v8a']);
    test('a flagship gets Standard, recommended', () {
      final v = recommendTier(s25);
      expect(v.tier, LocalTier.standard);
      expect(v.verdict, Verdict.recommended);
    });

    test('a 4 GB phone gets Lite', () {
      final v = recommendTier(const DeviceInfo(totalRamBytes: 3700000000, freeStorageBytes: 20000000000, sdkInt: 31, abis: ['arm64-v8a']));
      expect(v.tier, LocalTier.lite);
      expect(v.verdict, Verdict.recommended);
      expect(evaluateDevice(const DeviceInfo(totalRamBytes: 3700000000, freeStorageBytes: 20000000000, sdkInt: 31, abis: ['arm64-v8a']), LocalTier.standard).verdict,
          Verdict.unsupported);
    });

    test('old Android, 32-bit CPU and a full phone are explained', () {
      final old = evaluateDevice(const DeviceInfo(totalRamBytes: 8000000000, freeStorageBytes: 50000000000, sdkInt: 29, abis: ['arm64-v8a']), LocalTier.lite);
      expect(old.verdict, Verdict.unsupported);
      expect(old.checks.first.detail, contains('Android 10'));
      final arm32 = evaluateDevice(const DeviceInfo(totalRamBytes: 8000000000, freeStorageBytes: 50000000000, sdkInt: 33, abis: ['armeabi-v7a']), LocalTier.lite);
      expect(arm32.checks[1].level, CheckLevel.fail);
      final full = evaluateDevice(s25.copyWithFree(1000000000), LocalTier.standard);
      expect(full.checks.last.level, CheckLevel.fail);
      final tight = evaluateDevice(s25.copyWithFree(3000000000), LocalTier.standard);
      expect(tight.checks.last.level, CheckLevel.warn);
      expect(tight.verdict, Verdict.mayBeSlow);
    });
  });

  group('assistant controller', () {
    late Directory dir;
    late AppController app;
    setUp(() async {
      // ignore: invalid_use_of_visible_for_testing_member
      FlutterSecureStorage.setMockInitialValues({});
      dir = Directory.systemTemp.createTempSync('tap_ac');
      await SettingsStore(dir).save(const AppSettings(onboardingVersion: 1));
      app = AppController(credentials: CredentialStore(), snapshots: SnapshotStore(dir), settingsStore: SettingsStore(dir));
      await app.init();
      app.snapshot = demoSnapshot(DateTime(2026, 12, 1));
    });
    tearDown(() => dir.deleteSync(recursive: true));

    test('cloud setup, a conversation that uses tools, then turning off removes everything', () async {
      final client = MockClient((req) async {
        final body = jsonDecode(req.body) as Map;
        final msgs = body['messages'] as List;
        final last = msgs.last as Map;
        if (last['content'] is String) {
          // First call: ask for the course.
          return http.Response(
              jsonEncode({
                'stop_reason': 'tool_use',
                'content': [
                  {'type': 'tool_use', 'id': 't1', 'name': 'what_if', 'input': {'course': 'math', 'scores': [100]}},
                ],
              }),
              200);
        }
        final result = jsonDecode(((last['content'] as List).single as Map)['content'] as String) as Map;
        final row = (result['results'] as List).single as Map;
        return http.Response(
            jsonEncode({'stop_reason': 'end_turn', 'content': [{'type': 'text', 'text': '100% -> ${row['course_mark']}%'}]}),
            200);
      });
      final assistant = AssistantController(
        app: app,
        memory: AssistantMemory(dir),
        credentials: CredentialStore(),
        httpClient: client,
        local: _FakeLocal(),
        clock: () => DateTime(2026, 12, 1, 12),
      );
      app.assistant = assistant;
      await assistant.useCloud(provider: anthropicProvider, key: 'sk-x', model: 'claude-opus-5-5');
      expect(app.settings.aiMode, 'cloud');
      expect(await CredentialStore().aiKey(), 'sk-x');

      await assistant.send('How much could my next math test pull up my grade?');
      expect(assistant.error, isNull);
      expect(assistant.entries, hasLength(2));
      expect(assistant.entries.last.text, startsWith('100% -> '));
      expect(assistant.entries.last.steps.single, contains('Advanced Functions'));
      expect(await AssistantMemory(dir).chat(), hasLength(2)); // persisted

      await assistant.turnOff(removeEverything: true);
      expect(app.settings.aiMode, 'off');
      expect(await CredentialStore().aiKey(), isNull);
      expect(await AssistantMemory(dir).chat(), isEmpty);
    });

    test('a failed answer keeps the error and drops the unanswered question', () async {
      final client = MockClient((_) async => http.Response('{"error":{"message":"bad"}}', 401));
      final assistant = AssistantController(
          app: app, memory: AssistantMemory(dir), credentials: CredentialStore(), httpClient: client, local: _FakeLocal());
      await assistant.useCloud(provider: anthropicProvider, key: 'bad', model: 'claude-opus-5-5');
      await assistant.send('hello');
      expect(assistant.error, contains('API key'));
      expect(assistant.entries, isEmpty);
      expect(assistant.busy, isFalse);
    });

    test('local download switches the assistant to on-device; cancel leaves it off', () async {
      final fake = _FakeLocal();
      final assistant = AssistantController(app: app, memory: AssistantMemory(dir), credentials: CredentialStore(), local: fake);
      final progress = <int?>[];
      assistant.addListener(() => progress.add(assistant.downloadPercent));
      expect(await assistant.downloadLocal(LocalTier.lite), isTrue);
      expect(app.settings.aiMode, 'local');
      expect(app.settings.localTier, 'lite');
      expect(progress, containsAll([0, 50, null]));

      await assistant.turnOff();
      fake.failWithCancel = true;
      expect(await assistant.downloadLocal(LocalTier.standard), isFalse);
      expect(assistant.downloadError, isNull); // cancelled, not an error
      expect(app.settings.aiMode, 'off');

      await assistant.turnOff(removeEverything: true);
      expect(fake.removed, isTrue);
    });

    test('signing out removes the key and memory', () async {
      final assistant = AssistantController(app: app, memory: AssistantMemory(dir), credentials: CredentialStore(), local: _FakeLocal());
      app.assistant = assistant;
      await assistant.useCloud(provider: anthropicProvider, key: 'sk-x', model: 'claude-opus-5-5');
      await AssistantMemory(dir).remember('Likes short answers');
      await app.signOut();
      expect(await CredentialStore().aiKey(), isNull);
      expect(await AssistantMemory(dir).facts(), isEmpty);
      expect(app.settings.aiMode, 'off');
    });
  });
}

extension on DeviceInfo {
  DeviceInfo copyWithFree(int free) =>
      DeviceInfo(totalRamBytes: totalRamBytes, freeStorageBytes: free, sdkInt: sdkInt, abis: abis);
}

class _FakeLocal implements LocalModels {
  bool failWithCancel = false;
  bool removed = false;

  @override
  Future<bool> isInstalled(LocalTier tier) async => true;

  @override
  Future<void> download(LocalTier tier, {required void Function(int percent) onProgress, CancelToken? cancel}) async {
    onProgress(50);
    if (failWithCancel) {
      cancel?.cancel('test');
      throw Exception('cancelled');
    }
    onProgress(100);
  }

  @override
  Future<void> removeAll() async => removed = true;

  @override
  AssistantBackend backend(LocalTier tier, {bool thinkHarder = false}) => throw UnimplementedError();
}
