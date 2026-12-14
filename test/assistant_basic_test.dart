import 'dart:io';

import 'package:flutter_edge_ai/flutter_edge_ai.dart' show CancelToken;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teach_assist_plus/app/app_controller.dart';
import 'package:teach_assist_plus/assistant/assistant_controller.dart';
import 'package:teach_assist_plus/assistant/backends.dart';
import 'package:teach_assist_plus/assistant/device_check.dart';
import 'package:teach_assist_plus/assistant/grounding.dart';
import 'package:teach_assist_plus/assistant/memory.dart';
import 'package:teach_assist_plus/data/credential_store.dart';
import 'package:teach_assist_plus/data/demo_data.dart';
import 'package:teach_assist_plus/data/settings_store.dart';
import 'package:teach_assist_plus/data/snapshot_store.dart';
import 'package:teach_assist_plus/ta/models.dart';

/// Fails the test if anything tries to use an AI model.
class _NoModel implements LocalModels {
  bool removed = false;
  @override
  Future<bool> isInstalled(LocalTier tier) async => false;
  @override
  Future<void> download(LocalTier tier, {required void Function(int percent) onProgress, CancelToken? cancel}) async {}
  @override
  Future<void> removeAll() async => removed = true;
  @override
  AssistantBackend backend(LocalTier tier, {bool thinkHarder = false}) => throw StateError('Basic mode used a model');
}

CategoryMark _m(String key, double score, double outOf, double weight) =>
    CategoryMark(categoryKey: key, status: MarkStatus.counted, score: score, outOf: outOf, weight: weight);
CategoryMark _pending(String key, double weight) =>
    CategoryMark(categoryKey: key, status: MarkStatus.pending, outOf: 10, weight: weight);

GradesSnapshot englishWith(List<Assessment> unmarked, DateTime at) {
  final course = Course(
    code: 'ENG4U1-1',
    name: 'English',
    currentMark: 80,
    startDate: DateTime(2026, 9, 3),
    endDate: DateTime(2027, 1, 29),
    subjectId: 'e',
    reportUrl: 'x',
  );
  return GradesSnapshot(
    fetchedAt: at,
    home: StudentHome(courses: [course]),
    reports: {
      'e': CourseReport(
        categories: const [
          Category(key: 'K', name: 'Knowledge/Understanding', weight: 0.25),
          Category(key: 'T', name: 'Thinking', weight: 0.25),
          Category(key: 'C', name: 'Communication', weight: 0.25),
          Category(key: 'A', name: 'Application', weight: 0.25),
        ],
        assessments: [
          Assessment(name: 'Poetry Essay', marks: [_m('K', 8, 10, 3), _m('T', 7, 10, 5), _m('C', 8, 10, 3), _m('A', 7.5, 10, 4)]),
          ...unmarked,
        ],
      ),
    },
  );
}

final _thesis = Assessment(name: 'Novel Thesis and Response', marks: [_pending('T', 3), _pending('C', 3), _pending('A', 3)]);
final _seminar = Assessment(name: 'Poetry Seminar', marks: [_pending('C', 2)]);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final now = DateTime(2026, 12, 1, 12);
  late Directory dir;
  late AppController app;
  late _NoModel local;

  setUp(() async {
    // ignore: invalid_use_of_visible_for_testing_member
    FlutterSecureStorage.setMockInitialValues({});
    dir = Directory.systemTemp.createTempSync('tap_basic');
    await SettingsStore(dir).save(const AppSettings(onboardingVersion: 1, aiMode: 'basic'));
    app = AppController(credentials: CredentialStore(), snapshots: SnapshotStore(dir), settingsStore: SettingsStore(dir));
    await app.init();
    app.snapshot = demoSnapshot(DateTime(2026, 12, 1));
    local = _NoModel();
  });
  tearDown(() => dir.deleteSync(recursive: true));

  AssistantController basic() =>
      AssistantController(app: app, memory: AssistantMemory(dir), credentials: CredentialStore(), local: local, clock: () => now);

  test('answers a what-if itself, exactly, with no model', () async {
    final a = basic();
    expect(a.isBasic, isTrue);
    expect(a.description, 'Basic mode: the app answers, no AI');
    await a.send('What would my math grade be if I got a 95% on my next test?');
    expect(a.error, isNull);
    expect(a.entries.last.text, startsWith('If you get 95% on your next test in Advanced Functions, your mark would go from 86.7%'));
    expect(a.entries.last.steps, ['Worked out what-ifs for Advanced Functions']);
  });

  test('"what\'s my math mark?" gets the course summary', () async {
    final a = basic();
    await a.send('What\'s my math mark?');
    expect(a.entries.last.text, startsWith('Your Advanced Functions mark is 86.7%.'));
    expect(a.entries.last.text, contains('Not marked yet: Bonus Identity'));
  });

  test('anything else: what it can answer, with the student\'s own courses', () async {
    final a = basic();
    await a.send('Sonion');
    final help = a.entries.last.text;
    expect(help, startsWith('In Basic mode the app answers these itself'));
    expect(help, contains('"What if I get 85% on my next Advanced Functions test?"'));
    expect(help, contains('"What if Bonus Identity gets 9/10?"'));
    expect(help, contains('Settings → AI assistant'));
  });

  group('"my ungraded assignment"', () {
    test('the only unmarked one is used, with its real weights', () async {
      app.snapshot = englishWith([_thesis], now);
      final plan = planCalls('If my ungraded English assignment gets a 9/10 what will my grade be', app.snapshot, now: now);
      expect(plan.single.args, {'course': 'ENG4U1-1', 'assessment': 'ungraded assignment', 'scores': [90.0]});
      final a = basic();
      await a.send('If my ungraded English assignment gets a 9/10 what will my grade be');
      expect(a.entries.last.text, startsWith('If you get 90% on "Novel Thesis and Response", your English mark would go'));
      expect(a.entries.last.text, contains('Its TeachAssist weights are Thinking 3, Communication 3, Application 3'));
    });

    test('with two, it asks which', () async {
      app.snapshot = englishWith([_thesis, _seminar], now);
      final a = basic();
      await a.send('If my ungraded English assignment gets a 9/10 what will my grade be');
      expect(a.entries.last.text,
          'Which one do you mean? Not marked yet in English: Novel Thesis and Response, Poetry Seminar.');
    });
  });

  group('earlier Lite users', () {
    test('on-device Lite moves to Basic mode and its download is deleted', () async {
      await app.updateSettings(app.settings.copyWith(aiMode: 'local', localTier: 'lite'));
      final a = basic();
      await a.load();
      expect(app.settings.aiMode, 'basic');
      expect(app.settings.localTier, 'standard');
      expect(local.removed, isTrue);
    });

    test('someone using an API key keeps it', () async {
      await app.updateSettings(app.settings.copyWith(aiMode: 'cloud', localTier: 'lite'));
      await basic().load();
      expect(app.settings.aiMode, 'cloud');
      expect(app.settings.localTier, 'standard');
    });
  });
}
