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
import 'package:teach_assist_plus/assistant/grounding.dart';
import 'package:teach_assist_plus/assistant/memory.dart';
import 'package:teach_assist_plus/assistant/providers.dart';
import 'package:teach_assist_plus/assistant/toolbox.dart';
import 'package:teach_assist_plus/data/credential_store.dart';
import 'package:teach_assist_plus/data/demo_data.dart';
import 'package:teach_assist_plus/data/settings_store.dart';
import 'package:teach_assist_plus/data/snapshot_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final now = DateTime(2026, 12, 1, 12);
  final snap = demoSnapshot(DateTime(2026, 12, 1));

  group('the app works out common questions before the model answers', () {
    List<PlannedCall> plan(String q, {Map<String, double> goals = const {}}) =>
        planCalls(q, snap, now: now, courseGoals: goals);

    test('a perfect score on the next math test', () {
      final p = plan('What would my math mark become if I get a perfect score on my next test?');
      expect(p.single.tool, 'what_if');
      expect(p.single.args, {'course': 'MHF4U1-3', 'kind': 'test', 'scores': [100], });
    });

    test('next quiz, no score given: a small table', () {
      final p = plan('How much could my next physics quiz pull up my grade?');
      expect(p.single.args, {'course': 'SPH4U1-1', 'kind': 'quiz', 'scores': [100, 90, 80, 70]});
    });

    test('a score and a stated weight', () {
      final p = plan('If I get 85% on my next chem test and it\'s worth 30%, what happens?');
      expect(p.single.args, {'course': 'SCH4U1-1', 'kind': 'test', 'scores': [85.0], 'total_weight_percent': 30.0});
    });

    test('what is needed on a final', () {
      final p = plan('What do I need on the English exam to get an 85?');
      expect(p.single.tool, 'needed_on_final');
      expect(p.single.args, {'course': 'ENG4U1-2', 'target': 85.0});
    });

    test('a final with no target uses the course goal', () {
      final key = snap.home.courses.firstWhere((c) => c.code.startsWith('MHF')).key;
      final p = plan('What do I need on my functions final?', goals: {key: 88});
      expect(p.single.args, {'course': 'MHF4U1-3', 'target': 88.0});
    });

    test('averages get the overview', () {
      expect(plan('Which course is pulling my average down?').single.tool, 'get_overview');
    });

    test('unclear questions are left to the model', () {
      expect(plan('What do I need on my final to get 90?'), isEmpty); // which course?
      expect(plan('Tell me a joke'), isEmpty);
      expect(plan('What is a culminating task?'), isEmpty);
    });
  });

  group('number check', () {
    final allowed = numbersIn(['current 85.5, with 100%: 87.2, change 1.7']);

    test('catches made-up numbers and vague ranges', () {
      expect(unsupportedNumbers('A perfect score would put you in the low 90s!', allowed), ['low 90s']);
      expect(unsupportedNumbers('You would get about 92% overall.', allowed), ['92%']);
      expect(unsupportedNumbers('That puts you in the mid-90s.', allowed), ['mid-90s']);
    });

    test('a vague range must match what was worked out, not just any course', () {
      final everything = numbersIn(['Physics 90.4%, Advanced Functions 86.7%', 'what_if: 89.0']);
      final worked = numbersIn(['what_if: 89.0']);
      expect(unsupportedNumbers('Low 90s!', everything, rangeSupport: worked), ['low 90s']);
      expect(unsupportedNumbers('High 80s.', everything, rangeSupport: worked), isEmpty);
    });

    test('accepts the app\'s numbers, rounded or not', () {
      expect(unsupportedNumbers('You\'d go from 85.5% to 87.2% (up 1.7%).', allowed), isEmpty);
      expect(unsupportedNumbers('About 87%, so the high 80s.', allowed), isEmpty);
      expect(unsupportedNumbers('Even 100% won\'t hurt.', allowed), isEmpty);
      expect(unsupportedNumbers('Nice work on that test!', allowed), isEmpty);
    });
  });

  group('tool answers', () {
    late Toolbox tools;
    setUp(() {
      tools = Toolbox(
        snapshot: () => snap,
        settings: () => const AppSettings(),
        memory: AssistantMemory(Directory.systemTemp.createTempSync('tap_g')),
        clock: () => now,
      );
    });

    test('what_if comes with a ready-made sentence', () async {
      final o = await tools.run('what_if', {'course': 'math', 'scores': [100]});
      expect(o.result['answer'],
          'If you get 100% on your next test in Advanced Functions, your mark would go from 86.7% to 89.0% (up 2.3), '
          'and your semester average from 85.9% to 86.5%. This assumes it\'s weighted like your past tests, so it '
          'counts for about 16.8% of your mark.');
    });

    test('sloppy arguments from small models still work', () async {
      final o = await tools.run('what_if', {'course': 'MHF4U', 'scores': '100%', 'kind': 'Test'});
      expect(((o.result['results'] as List).single as Map)['course_mark'], 89.0);
      final f = await tools.run('needed_on_final', {'course': 'MHF4U', 'target': '85%'});
      final exact = await tools.run('needed_on_final', {'course': 'MHF4U', 'target': 85});
      expect(f.result['needed_on_final'], exact.result['needed_on_final']);
      expect(f.result['answer'],
          startsWith('To finish Advanced Functions with 85%, you need about ${exact.result['needed_on_final']}% on the final'));
    });
  });

  group('the assistant never shows made-up numbers', () {
    late Directory dir;
    late AppController app;

    setUp(() async {
      // ignore: invalid_use_of_visible_for_testing_member
      FlutterSecureStorage.setMockInitialValues({});
      dir = Directory.systemTemp.createTempSync('tap_g2');
      await SettingsStore(dir).save(const AppSettings(onboardingVersion: 1));
      app = AppController(credentials: CredentialStore(), snapshots: SnapshotStore(dir), settingsStore: SettingsStore(dir));
      await app.init();
      app.snapshot = demoSnapshot(DateTime(2026, 12, 1));
    });
    tearDown(() => dir.deleteSync(recursive: true));

    /// A Claude stand-in that gives [replies] in order and records what it was sent.
    Future<(AssistantController, List<String>)> assistantSaying(List<String> replies) async {
      final sent = <String>[];
      var i = 0;
      final client = MockClient((req) async {
        final msgs = (jsonDecode(req.body) as Map)['messages'] as List;
        sent.add('${(msgs.last as Map)['content']}');
        return http.Response(
          jsonEncode({'stop_reason': 'end_turn', 'content': [{'type': 'text', 'text': replies[i++]}]}),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });
      final a = AssistantController(
        app: app,
        memory: AssistantMemory(dir),
        credentials: CredentialStore(),
        httpClient: client,
        local: _NoLocal(),
        clock: () => now,
      );
      await a.useCloud(provider: anthropicProvider, key: 'k', model: 'claude-opus-5-5');
      return (a, sent);
    }

    const question = 'What would my math mark become if I get a perfect score on my next test?';

    test('the model is given the right numbers up front', () async {
      final (a, sent) = await assistantSaying(['You\'d go from 86.7% to 89.0%, up 2.3 points.']);
      await a.send(question);
      expect(sent, hasLength(1));
      expect(sent.single, startsWith(question));
      expect(sent.single, contains('89.0%'));
      expect(a.entries.last.text, 'You\'d go from 86.7% to 89.0%, up 2.3 points.');
      expect(a.entries.last.steps, ['Worked out what-ifs for Advanced Functions']);
      // Only the question itself is kept in the conversation.
      expect(a.entries.first.text, question);
    });

    test('"low 90s" gets corrected', () async {
      final (a, sent) = await assistantSaying([
        'A perfect score would bring you up into the low 90s!',
        'If you ace it, your mark goes from 86.7% to 89.0%.',
      ]);
      await a.send(question);
      expect(sent, hasLength(2));
      expect(sent.last, contains('low 90s'));
      expect(sent.last, contains('from 86.7% to 89.0%'));
      expect(a.entries.last.text, 'If you ace it, your mark goes from 86.7% to 89.0%.');
    });

    test('if it guesses twice, the app\'s own answer is shown', () async {
      final (a, _) = await assistantSaying([
        'Probably the low 90s.',
        'I think around 92%.',
      ]);
      await a.send(question);
      expect(a.entries.last.text,
          'If you get 100% on your next test in Advanced Functions, your mark would go from 86.7% to 89.0% (up 2.3), '
          'and your semester average from 85.9% to 86.5%. This assumes it\'s weighted like your past tests, so it '
          'counts for about 16.8% of your mark.');
    });
  });
}

class _NoLocal implements LocalModels {
  @override
  Future<bool> isInstalled(LocalTier tier) async => false;
  @override
  Future<void> download(LocalTier tier, {required void Function(int percent) onProgress, CancelToken? cancel}) async {}
  @override
  Future<void> removeAll() async {}
  @override
  AssistantBackend backend(LocalTier tier, {bool thinkHarder = false}) => throw UnimplementedError();
}
