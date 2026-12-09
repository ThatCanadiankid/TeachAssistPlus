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
import 'package:teach_assist_plus/assistant/insights.dart';
import 'package:teach_assist_plus/assistant/memory.dart';
import 'package:teach_assist_plus/assistant/providers.dart';
import 'package:teach_assist_plus/assistant/toolbox.dart';
import 'package:teach_assist_plus/data/credential_store.dart';
import 'package:teach_assist_plus/data/demo_data.dart';
import 'package:teach_assist_plus/data/settings_store.dart';
import 'package:teach_assist_plus/data/snapshot_store.dart';
import 'package:teach_assist_plus/ta/models.dart';

CategoryMark _m(String key, double score, double outOf) =>
    CategoryMark(categoryKey: key, status: MarkStatus.counted, score: score, outOf: outOf, weight: outOf);

/// A small course: K 30%, A 30%, F 40% (no final yet). Weights are mark counts.
final _report = CourseReport(
  categories: const [
    Category(key: 'K', name: 'Knowledge/Understanding', weight: 0.3),
    Category(key: 'A', name: 'Application', weight: 0.3),
    Category(key: 'F', name: 'Final', weight: 0.4),
  ],
  assessments: [
    Assessment(name: 'Unit 1 Test', marks: [_m('K', 18, 20), _m('A', 24, 30)]),
    Assessment(name: 'Quiz 1', marks: [_m('K', 9, 10)]),
    Assessment(name: 'Unit 2 Test', marks: [_m('K', 15, 20), _m('A', 27, 30)]),
  ],
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final now = DateTime(2026, 12, 1, 12);

  group('what TeachAssist weights mean', () {
    test('a weight only counts against its own category', () {
      expect(categoryWeightTotals(_report), {'K': 50, 'A': 60});
      // Unit 1 Test: K 20 of 50, A 30 of 60, each category 30% of the 60% in use.
      final unit1 = weightsOf(_report.assessments.first);
      expect(shareOfMark(_report, unit1, included: true), closeTo((20 / 50 * 0.3 + 30 / 60 * 0.3) / 0.6, 1e-9));
      // Of the whole course (once the final is in), the same test is 27%.
      expect(shareOfMark(_report, unit1, included: true, ofFinal: true), closeTo(0.27, 1e-9));
      // The quiz: K 10 of 50 → 20% of K → 10% of the mark.
      expect(shareOfMark(_report, weightsOf(_report.assessments[1]), included: true), closeTo(0.1, 1e-9));
    });

    test('a new test like the others would count for less as work piles up', () {
      final next = shareOfMark(_report, {'K': 20, 'A': 30});
      expect(next, closeTo((20 / 70 * 0.3 + 30 / 90 * 0.3) / 0.6, 1e-9));
    });

    test('weights for "it counts for 20% of my mark" really give 20%', () {
      final w = weightsForShare(_report, {'K': 20, 'A': 30}, 20);
      expect(shareOfMark(_report, w), closeTo(0.2, 1e-6));
      expect(w['A']! / w['K']!, closeTo(1.5, 1e-9)); // keeps the usual split
    });

    test('spots teachers who use the number of marks as the weight', () {
      expect(weightsAreMarkCounts(_report), isTrue);
    });
  });

  group('tools', () {
    late Toolbox tools;
    setUp(() {
      final course = Course(
        code: 'MHF4U1-1',
        name: 'Advanced Functions',
        currentMark: 84.4,
        startDate: DateTime(2026, 9, 3),
        endDate: DateTime(2027, 1, 29),
        subjectId: 's',
        reportUrl: 'x',
      );
      final snap = GradesSnapshot(fetchedAt: now, home: StudentHome(courses: [course]), reports: {'s': _report});
      tools = Toolbox(
        snapshot: () => snap,
        settings: () => const AppSettings(),
        memory: AssistantMemory(Directory.systemTemp.createTempSync('tap_w')),
        clock: () => now,
      );
    });

    test('explain_weights says what the numbers mean, with real shares', () async {
      final o = await tools.run('explain_weights', {'course': 'functions'});
      final answer = o.result['answer']! as String;
      expect(answer, contains('points, not percentages'));
      expect(answer, contains('Knowledge/Understanding 30%, Application 30%, Final 40%'));
      expect(answer, contains('number of marks as the weight'));
      expect(answer, contains('a test (total weight 50) counts for about 45.0% of your mark')); // both 45%
      expect(answer, contains('a quiz (total weight 10) counts for about 10.0% of your mark'));
      expect(answer, contains('Final (40%) has no marks yet, so your mark only covers the other 60%'));
      final kinds = o.result['by_kind']! as List;
      expect((kinds.first as Map)['kind'], 'test');
      expect((kinds.first as Map)['next_one_would_count_for_percent'], isNotNull);
    });

    test('get_course shows how much each assessment really counts', () async {
      final o = await tools.run('get_course', {'course': 'MHF4U'});
      final first = (o.result['assessments_oldest_first']! as List).first as Map;
      expect(first['counts_for'], '45.0% of the current mark');
    });

    test('"weighted 50" is TeachAssist\'s number, not 50%', () async {
      final asTa = await tools.run('what_if', {'course': 'MHF4U', 'scores': [100], 'teachassist_weight': 50});
      final asPercent = await tools.run('what_if', {'course': 'MHF4U', 'scores': [100], 'total_weight_percent': 50});
      final share = asTa.result['next_counts_for_percent_of_mark']! as double;
      expect(share, lessThan(40)); // a test like the others, about 36%
      expect(share, greaterThan(30));
      double markOf(ToolOutcome o) => ((o.result['results']! as List).single as Map)['course_mark'] as double;
      expect(markOf(asPercent), greaterThan(markOf(asTa))); // 50% of the mark moves it much more
    });
  });

  group('follow-up questions', () {
    final snap = demoSnapshot(DateTime(2026, 12, 1));
    const lastWhatIf = PlannedCall('what_if', {'course': 'MHF4U1-3', 'kind': 'test', 'scores': [100.0]});

    test('"what would this bring my average to?" redoes the last calculation', () {
      final p = planCalls('What would this bring my average to?', snap, now: now, previous: const [lastWhatIf]);
      expect(p.single.tool, 'what_if');
      expect(p.single.args, lastWhatIf.args);
      expect(p.single.followUp, isTrue);
    });

    test('"what about 80%?" changes just the score', () {
      final p = planCalls('What about 80%?', snap, now: now, previous: const [lastWhatIf]);
      expect(p.single.args, {'course': 'MHF4U1-3', 'kind': 'test', 'scores': [80.0]});
    });

    test('a final-exam follow-up changes the target', () {
      final p = planCalls('And if I want 95 instead?', snap,
          now: now, previous: const [PlannedCall('needed_on_final', {'course': 'MHF4U1-3', 'target': 90.0})]);
      expect(p.single.args, {'course': 'MHF4U1-3', 'target': 95.0});
    });

    test('a new question isn\'t treated as a follow-up', () {
      expect(planCalls('What\'s my average?', snap, now: now, previous: const [lastWhatIf]).single.tool, 'get_overview');
      expect(planCalls('How much could my next physics test raise my mark?', snap, now: now, previous: const [lastWhatIf])
          .single
          .args['course'], 'SPH4U1-1');
    });

    test('weight questions get explain_weights; a TeachAssist weight goes in as one', () {
      expect(planCalls('What does a weight of 50 mean on my math tests?', snap, now: now).single.tool, 'explain_weights');
      final p = planCalls('If I get 90 on my next math test weighted 50?', snap, now: now);
      expect(p.single.args, {'course': 'MHF4U1-3', 'kind': 'test', 'scores': [90.0], 'teachassist_weight': 50.0});
    });
  });

  group('conversation', () {
    late Directory dir;
    late AppController app;
    setUp(() async {
      // ignore: invalid_use_of_visible_for_testing_member
      FlutterSecureStorage.setMockInitialValues({});
      dir = Directory.systemTemp.createTempSync('tap_w2');
      await SettingsStore(dir).save(const AppSettings(onboardingVersion: 1));
      app = AppController(credentials: CredentialStore(), snapshots: SnapshotStore(dir), settingsStore: SettingsStore(dir));
      await app.init();
      app.snapshot = demoSnapshot(DateTime(2026, 12, 1));
    });
    tearDown(() => dir.deleteSync(recursive: true));

    test('the follow-up gets the last answer\'s numbers and the new average', () async {
      final bodies = <Map>[];
      final replies = ['You\'d go from 86.7% to 89.0%.', 'Your semester average would go from 85.9% to 86.5%.'];
      final client = MockClient((req) async {
        bodies.add(jsonDecode(req.body) as Map);
        return http.Response(
          jsonEncode({'stop_reason': 'end_turn', 'content': [{'type': 'text', 'text': replies[bodies.length - 1]}]}),
          200,
        );
      });
      final a = AssistantController(
          app: app, memory: AssistantMemory(dir), credentials: CredentialStore(), httpClient: client, local: _NoLocal(), clock: () => now);
      await a.useCloud(provider: anthropicProvider, key: 'k', model: 'claude-opus-5-5');

      await a.send('How much could a perfect score on my next math test raise my mark?');
      expect(a.entries.last.context, contains('89.0%'));
      expect(a.entries.last.calls.single['tool'], 'what_if');

      await a.send('What would this bring my average to?');
      final msgs = bodies.last['messages'] as List;
      // The earlier answer comes with the app's numbers behind it…
      expect((msgs[1] as Map)['content'], contains('[App results behind this answer:'));
      // …and the follow-up is worked out again, including the average.
      final last = (msgs.last as Map)['content'] as String;
      expect(last, contains('follows on from the previous question'));
      expect(last, contains('semester average from 85.9% to 86.5%'));
      expect(a.entries.last.text, 'Your semester average would go from 85.9% to 86.5%.');
      // Saved with the chat, so it still works after a restart.
      expect((await AssistantMemory(dir).chat())[1].calls, isNotEmpty);
    });
  });

  group('think longer', () {
    test('Claude gets more effort', () async {
      late Map body;
      final client = MockClient((req) async {
        body = jsonDecode(req.body) as Map;
        return http.Response(jsonEncode({'stop_reason': 'end_turn', 'content': [{'type': 'text', 'text': 'OK'}]}), 200);
      });
      await AnthropicBackend(apiKey: 'k', model: 'claude-opus-5-5', thinkHarder: true, client: client)
          .respond(system: 's', history: const [], message: 'hi', runTool: (_, _) async => const ToolOutcome({}, ''));
      expect((body['output_config'] as Map)['effort'], 'high');
    });

    test('other providers: reasoning is asked for, and dropped if a model rejects it', () async {
      final bodies = <Map>[];
      final client = MockClient((req) async {
        final b = jsonDecode(req.body) as Map;
        bodies.add(b);
        if (b.containsKey('reasoning_effort')) {
          return http.Response('{"error":{"message":"Unrecognized request argument supplied: reasoning_effort"}}', 400);
        }
        if (b.containsKey('max_tokens')) {
          return http.Response('{"error":{"message":"Unsupported parameter: \'max_tokens\'. Use max_completion_tokens."}}', 400);
        }
        return http.Response(jsonEncode({'choices': [{'message': {'content': 'OK'}}]}), 200);
      });
      final backend = OpenAiCompatibleBackend(
          providerName: 'OpenAI', baseUrl: 'https://api.openai.com/v1', apiKey: 'k', model: 'm', thinkHarder: true, client: client);
      final r = await backend.respond(system: 's', history: const [], message: 'hi', runTool: (_, _) async => const ToolOutcome({}, ''));
      expect(r.text, 'OK');
      expect(bodies.first['reasoning_effort'], 'high');
      expect(bodies.last.containsKey('reasoning_effort'), isFalse);
      expect(bodies.last['max_completion_tokens'], 4000);

      late Map orBody;
      final or = MockClient((req) async {
        orBody = jsonDecode(req.body) as Map;
        return http.Response(jsonEncode({'choices': [{'message': {'content': 'OK'}}]}), 200);
      });
      await OpenAiCompatibleBackend(
              providerName: 'OpenRouter', baseUrl: 'https://openrouter.ai/api/v1', apiKey: 'k', model: 'm', thinkHarder: true, client: or)
          .respond(system: 's', history: const [], message: 'hi', runTool: (_, _) async => const ToolOutcome({}, ''));
      expect(orBody['reasoning'], {'effort': 'high'});
    });

    test('on by default', () {
      expect(const AppSettings().aiThinkHarder, isTrue);
      expect(AppSettings.fromJson(const {}).aiThinkHarder, isTrue);
      expect(AppSettings.fromJson(const AppSettings(aiThinkHarder: false).toJson()).aiThinkHarder, isFalse);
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
