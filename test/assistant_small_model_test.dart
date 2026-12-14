import 'dart:io';

import 'package:flutter_edge_ai/flutter_edge_ai.dart' show CancelToken;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teach_assist_plus/app/app_controller.dart';
import 'package:teach_assist_plus/assistant/assistant_controller.dart';
import 'package:teach_assist_plus/assistant/backends.dart';
import 'package:teach_assist_plus/assistant/device_check.dart';
import 'package:teach_assist_plus/assistant/grounding.dart';
import 'package:teach_assist_plus/assistant/local_model.dart';
import 'package:teach_assist_plus/assistant/memory.dart';
import 'package:teach_assist_plus/assistant/toolbox.dart';
import 'package:teach_assist_plus/data/credential_store.dart';
import 'package:teach_assist_plus/data/demo_data.dart';
import 'package:teach_assist_plus/data/settings_store.dart';
import 'package:teach_assist_plus/data/snapshot_store.dart';

/// Stands in for the Lite on-device model: no tools, records what it was given.
class _SmallModel extends AssistantBackend {
  _SmallModel(this.replies);
  final List<String?> replies; // null = an empty answer
  final systems = <String>[];
  final messages = <String>[];

  @override
  String get label => 'small';
  @override
  bool get usesTools => false;

  @override
  Future<AssistantReply> respond({
    required String system,
    required List<ChatTurn> history,
    required String message,
    required ToolRunner runTool,
    void Function(String step)? onStep,
  }) async {
    systems.add(system);
    messages.add(message);
    final r = replies.removeAt(0);
    if (r == null) throw const AssistantException('The on-device AI gave an empty answer. Try rephrasing.');
    return AssistantReply(r, const []);
  }
}

class _Local implements LocalModels {
  _Local(this.model);
  final AssistantBackend model;
  @override
  Future<bool> isInstalled(LocalTier tier) async => true;
  @override
  Future<void> download(LocalTier tier, {required void Function(int percent) onProgress, CancelToken? cancel}) async {}
  @override
  Future<void> removeAll() async {}
  @override
  AssistantBackend backend(LocalTier tier, {bool thinkHarder = false}) => model;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final now = DateTime(2026, 12, 1, 12);

  group('cleaning up what a small model writes', () {
    test('the reply from the bug report', () {
      const raw = '<tool_code>get_overview</tool_code>\n**Response:**\nYour current semester average is 89.0% '
          'with a goal of 90%.\n\n**Explanation:**\nTo track your progress, I can check your current course scores '
          'and goals using the `get_overview` function. Let me know how I can assist!';
      expect(cleanLocalReply(raw), 'Your current semester average is 89.0% with a goal of 90%.');
    });

    test('keeps real answers, course names and notes intact', () {
      expect(cleanLocalReply('Your Advanced Functions mark would go to 87.2%. I\'ll remember that.'),
          'Your Advanced Functions mark would go to 87.2%. I\'ll remember that.');
      expect(cleanLocalReply('<think>let me see... 0.2 × 95'), '');
      expect(cleanLocalReply('<tool_call>{"name": "what_if"}</tool_call>\nAbout 87%.'), 'About 87%.');
    });
  });

  test('goal questions are worked out by the app', () async {
    final snap = demoSnapshot(DateTime(2026, 12, 1));
    final plan = planCalls('How close am I to my 90% goal?', snap, now: now);
    expect(plan.single.tool, 'get_overview');
    final tools = Toolbox(
      snapshot: () => snap,
      settings: () => const AppSettings(averageGoal: 90),
      memory: AssistantMemory(Directory.systemTemp.createTempSync('tap_s')),
      clock: () => now,
    );
    final o = await tools.run('get_overview', {});
    expect(o.result['answer'], startsWith('Your semester average is 85.9%. Your goal is 90%, so you\'re 4.1 away.'));
    expect(o.result['answer'], contains('Advanced Functions 86.7%'));
  });

  group('a model without tools', () {
    late Directory dir;
    late AppController app;
    setUp(() async {
      // ignore: invalid_use_of_visible_for_testing_member
      FlutterSecureStorage.setMockInitialValues({});
      dir = Directory.systemTemp.createTempSync('tap_s2');
      await SettingsStore(dir).save(const AppSettings(onboardingVersion: 1, aiMode: 'local', localTier: 'standard'));
      app = AppController(credentials: CredentialStore(), snapshots: SnapshotStore(dir), settingsStore: SettingsStore(dir));
      await app.init();
      app.snapshot = demoSnapshot(DateTime(2026, 12, 1));
    });
    tearDown(() => dir.deleteSync(recursive: true));

    AssistantController assistant(AssistantBackend model) =>
        AssistantController(app: app, memory: AssistantMemory(dir), credentials: CredentialStore(), local: _Local(model), clock: () => now);

    test('gets a short prompt and the app\'s answer as plain sentences', () async {
      final model = _SmallModel(['That would raise your math mark a little.']);
      final a = assistant(model);
      await a.send('What would my math grade be if I got a 95% on my next test?');
      expect(model.systems.single, isNot(contains('explain_weights')));
      expect(model.systems.single.length, lessThan(1200));
      expect(model.messages.single, contains('The app worked out'));
      expect(model.messages.single, contains('If you get 95% on your next test in Advanced Functions'));
      expect(model.messages.single, isNot(contains('{'))); // no JSON
    });

    test('if it gives nothing, the app\'s own answer is shown instead of an error', () async {
      final a = assistant(_SmallModel([null]));
      await a.send('What would my math grade be if I got a 95% on my next test?');
      expect(a.error, isNull);
      expect(a.entries, hasLength(2));
      expect(a.entries.last.text, startsWith('If you get 95% on your next test in Advanced Functions, your mark would go from 86.7%'));
    });

    test('with nothing worked out, an empty answer is still an error', () async {
      final a = assistant(_SmallModel([null]));
      await a.send('Tell me a joke');
      expect(a.error, contains('empty answer'));
      expect(a.entries, isEmpty);
    });
  });
}
