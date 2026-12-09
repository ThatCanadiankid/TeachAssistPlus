import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:teach_assist_plus/assistant/insights.dart';
import 'package:teach_assist_plus/assistant/memory.dart';
import 'package:teach_assist_plus/assistant/prompt.dart';
import 'package:teach_assist_plus/assistant/toolbox.dart';
import 'package:teach_assist_plus/data/settings_store.dart';
import 'package:teach_assist_plus/ta/grade_math.dart';
import 'package:teach_assist_plus/ta/models.dart';
import 'package:teach_assist_plus/ta/parsers.dart';

String fixture(String name) => File('test/fixtures/$name').readAsStringSync();

/// The real (redacted) Student Reports page plus the real MHF4U report.
GradesSnapshot realSnapshot() {
  final home = parseStudentHome(fixture('student_reports.html'),
      pageUrl: Uri.parse('https://ta.yrdsb.ca/live/students/listReports.php?student_id=100001'));
  return GradesSnapshot(
    fetchedAt: DateTime(2026, 12, 1, 10, 15),
    home: home,
    reports: {'700001': parseCourseReport(fixture('report_mhf4u.html'))},
  );
}

CategoryMark m(String k, double score, double outOf, [double? w]) =>
    CategoryMark(categoryKey: k, status: MarkStatus.counted, score: score, outOf: outOf, weight: w ?? outOf);

void main() {
  final snap = realSnapshot();
  final mhf = snap.reports['700001']!;

  group('assessment kinds and patterns', () {
    test('names are classified', () {
      expect(kindOf('U1 Test - Polynomial Functions'), AssessmentKind.test);
      expect(kindOf('U3 Spooktacular Rational Functions Test'), AssessmentKind.test);
      expect(kindOf('U4 Quiz 2 - Identities'), AssessmentKind.quiz);
      expect(kindOf('Kinematics Lab'), AssessmentKind.lab);
      expect(kindOf('ISU Proposal'), AssessmentKind.assignment);
      expect(kindOf('Radian Craft'), AssessmentKind.other);
    });

    test('MHF4U tests are regular (all weighted about the same)', () {
      final p = assessmentPattern(mhf, AssessmentKind.test);
      expect(p.pattern, WeightPattern.regular);
      expect(p.samples.map((a) => a.name), hasLength(4));
      expect(AssessmentPattern.total(p.typicalWeights), greaterThan(40));
    });

    test('no labs in MHF4U', () {
      expect(assessmentPattern(mhf, AssessmentKind.lab).pattern, WeightPattern.none);
    });

    test('irregular weights are detected', () {
      final r = CourseReport(categories: mhf.categories, assessments: [
        Assessment(name: 'Test 1', marks: [m('K', 8, 10)]),
        Assessment(name: 'Test 2', marks: [m('K', 40, 50)]),
        Assessment(name: 'Test 3', marks: [m('K', 4, 5)]),
      ]);
      final p = assessmentPattern(r, AssessmentKind.test);
      expect(p.pattern, WeightPattern.irregular);
      expect(p.minWeights, {'K': 5.0});
      expect(p.maxWeights, {'K': 50.0});
    });

    test('a perfect test raises the mark, a poor one lowers it', () {
      final p = assessmentPattern(mhf, AssessmentKind.test);
      final now = courseMark(mhf.categories, mhf.assessments)!;
      expect(markWithExtra(mhf, p.typicalWeights, 100)!, greaterThan(now));
      expect(markWithExtra(mhf, p.typicalWeights, 50)!, lessThan(now));
    });
  });

  group('finding courses', () {
    test('by code, name and subject word', () {
      expect((resolveCourse(snap, 'MHF4U') as CourseFound).course.code, 'MHF4U1-3');
      expect((resolveCourse(snap, 'advanced functions') as CourseFound).course.code, 'MHF4U1-3');
      expect((resolveCourse(snap, 'math') as CourseFound).course.code, 'MHF4U1-3');
      expect((resolveCourse(snap, 'my english class') as CourseFound).course.code, 'ENG4U1-2');
      expect(resolveCourse(snap, 'underwater basket weaving'), isA<CourseNotFound>());
    });

    test('two current math courses are ambiguous', () {
      final s = GradesSnapshot(
        fetchedAt: DateTime(2026, 12, 1),
        home: const StudentHome(courses: [
          Course(code: 'MHF4U1-1', name: 'Advanced Functions', subjectId: '1'),
          Course(code: 'MCV4U1-1', name: 'Calculus and Vectors', subjectId: '2'),
        ]),
        reports: const {},
      );
      final r = resolveCourse(s, 'math');
      expect(r, isA<CourseAmbiguous>());
      expect((r as CourseAmbiguous).candidates, hasLength(2));
      expect((resolveCourse(s, 'calculus') as CourseFound).course.code, 'MCV4U1-1');
    });
  });

  group('toolbox', () {
    late Directory dir;
    late Toolbox tools;
    setUp(() {
      dir = Directory.systemTemp.createTempSync('tap_ai');
      tools = Toolbox(
        snapshot: () => snap,
        settings: () => const AppSettings(averageGoal: 90),
        memory: AssistantMemory(dir),
        clock: () => DateTime(2026, 12, 1, 12),
      );
    });
    tearDown(() => dir.deleteSync(recursive: true));

    test('what_if on regular tests gives a table of results', () async {
      final o = await tools.run('what_if', {'course': 'math', 'scores': [100, 60]});
      expect(o.result['pattern'], 'regular');
      final rows = o.result['results'] as List;
      expect(rows, hasLength(2));
      expect((rows[0] as Map)['change'] as double, greaterThan(0));
      expect((rows[1] as Map)['change'] as double, lessThan(0));
      expect((rows[0] as Map)['semester_average'], isNotNull);
      expect(o.step, contains('Advanced Functions'));
    });

    test('what_if for a kind with no history tells the model to ask', () async {
      final o = await tools.run('what_if', {'course': 'MHF4U', 'kind': 'lab'});
      expect(o.result['pattern'], 'no_history');
      expect(o.result['instruction'], contains('Ask the student'));
      expect(o.result['other_kinds_available'], containsAll(['test', 'quiz']));
    });

    test('what_if with a weight the student gave', () async {
      final o = await tools.run('what_if', {'course': 'MHF4U', 'total_weight_percent': 20, 'scores': [100]});
      expect(o.result['assumption'], contains('20'));
      expect((o.result['results'] as List), hasLength(1));
    });

    test('hidden marks and unknown courses are explained', () async {
      final hidden = await tools.run('what_if', {'course': 'world history'});
      expect(hidden.result['error'], 'marks_hidden');
      final missing = await tools.run('get_course', {'course': 'astronomy'});
      expect(missing.result['error'], 'course_not_found');
      expect(missing.result['courses'], isNotEmpty);
    });

    test('needed_on_final matches the calculator', () async {
      final o = await tools.run('needed_on_final', {'course': 'MHF4U', 'target': 85});
      expect(o.result['needed_on_final'], closeTo(81.3, 0.05));
      expect(o.result['final_is_worth_percent'], 25.0);
      expect((o.result['participation_assumed'] as Map)['P'], 100.0);
    });

    test('overview lists real courses only, with goals', () async {
      final o = await tools.run('get_overview', {});
      final courses = o.result['courses'] as List;
      expect(courses.map((c) => (c as Map)['code']), isNot(contains('LUNCH-1')));
      expect(o.result['average_goal'], 90);
    });

    test('remember and forget', () async {
      final saved = await tools.run('remember', {'fact': 'Chemistry tests are usually worth 25%.'});
      expect(saved.result['saved'], isTrue);
      final dup = await tools.run('remember', {'fact': 'chemistry tests are usually worth 25%.'});
      expect(dup.result['saved'], isFalse);
      final gone = await tools.run('forget', {'id': saved.result['id']});
      expect(gone.result['deleted'], isTrue);
      expect(await AssistantMemory(dir).facts(), isEmpty);
    });
  });

  test('memory keeps the newest facts and chat entries within limits', () async {
    final dir = Directory.systemTemp.createTempSync('tap_mem');
    final mem = AssistantMemory(dir);
    for (var i = 0; i < AssistantMemory.maxFacts + 5; i++) {
      await mem.remember('Fact number $i');
    }
    final facts = await mem.facts();
    expect(facts, hasLength(AssistantMemory.maxFacts));
    expect(facts.last.text, 'Fact number ${AssistantMemory.maxFacts + 4}');

    await mem.saveChat([
      for (var i = 0; i < 70; i++) ChatEntry(fromUser: i.isEven, text: 'm$i', at: DateTime(2026)),
    ]);
    expect(await mem.chat(), hasLength(AssistantMemory.maxChatEntries));
    await mem.clearAll();
    expect(await mem.facts(), isEmpty);
    dir.deleteSync(recursive: true);
  });

  test('system prompt carries courses, goals and memory', () {
    final prompt = buildSystemPrompt(
      snapshot: snap,
      settings: const AppSettings(averageGoal: 90, courseGoals: {'700001': 88}),
      facts: [MemoryFact(id: '3', text: 'Wants to study engineering', createdAt: DateTime(2026))],
      now: DateTime(2026, 12, 1),
    );
    expect(prompt, contains('MHF4U1 Advanced Functions: 84.1%, goal 88%'));
    expect(prompt, contains('[3] Wants to study engineering'));
    expect(prompt, contains('goal 90%'));
    expect(prompt, isNot(contains('LUNCH')));
    expect(prompt.length, lessThan(3500)); // fits a small on-device context
  });
}
