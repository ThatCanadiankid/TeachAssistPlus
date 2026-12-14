import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:teach_assist_plus/assistant/grounding.dart';
import 'package:teach_assist_plus/assistant/insights.dart';
import 'package:teach_assist_plus/assistant/memory.dart';
import 'package:teach_assist_plus/assistant/toolbox.dart';
import 'package:teach_assist_plus/data/settings_store.dart';
import 'package:teach_assist_plus/ta/grade_math.dart';
import 'package:teach_assist_plus/ta/models.dart';

CategoryMark _m(String key, double score, double outOf, double weight) =>
    CategoryMark(categoryKey: key, status: MarkStatus.counted, score: score, outOf: outOf, weight: weight);
CategoryMark _pending(String key, double outOf, double weight) =>
    CategoryMark(categoryKey: key, status: MarkStatus.pending, outOf: outOf, weight: weight);

/// An English-style course where weights are set by the teacher, not mark counts.
final english = CourseReport(
  categories: const [
    Category(key: 'K', name: 'Knowledge/Understanding', weight: 0.15),
    Category(key: 'T', name: 'Thinking', weight: 0.18),
    Category(key: 'C', name: 'Communication', weight: 0.17),
    Category(key: 'A', name: 'Application', weight: 0.15),
    Category(key: 'F', name: 'Final Culminating', weight: 0.25),
  ],
  assessments: [
    Assessment(name: 'Poetry Essay', marks: [_m('K', 8, 10, 3), _m('T', 7, 10, 5), _m('C', 8, 10, 3), _m('A', 7.5, 10, 4)]),
    Assessment(name: 'Novel Debate', marks: [_m('K', 8.5, 10, 4), _m('T', 8.5, 10, 4), _m('C', 9.5, 10, 4)]),
    Assessment(name: 'Novel Multiple Choice Test', marks: [_m('K', 33, 50, 7)]),
    Assessment(name: 'Macbeth Thesis and Response', marks: [_pending('T', 10, 3), _pending('C', 10, 3), _pending('A', 10, 3)]),
  ],
);

void main() {
  final now = DateTime(2026, 12, 1, 12);
  Course course(String code, String name, String id) => Course(
        code: code,
        name: name,
        currentMark: 80,
        startDate: DateTime(2026, 9, 3),
        endDate: DateTime(2027, 1, 29),
        subjectId: id,
        reportUrl: 'x',
      );
  final snap = GradesSnapshot(
    fetchedAt: now,
    home: StudentHome(courses: [course('ENG4U1-1', 'English', 'e')]),
    reports: {'e': english},
  );
  final thesis = english.assessments.last;
  final essay = english.assessments.first;

  group('a specific assessment', () {
    test('an unmarked one is filled in with its real weights', () {
      final m = markWithScore(english, thesis, 85)!;
      // Same as adding T, C and A marks of 85% with weight 3 each.
      final byHand = markWithExtra(english, {'T': 3, 'C': 3, 'A': 3}, 85)!;
      expect(m, closeTo(byHand, 1e-9));
      expect(plannedWeightsOf(thesis), {'T': 3, 'C': 3, 'A': 3});
      expect(currentPercentOf(thesis), isNull);
    });

    test('a marked one has its mark replaced', () {
      // By hand: the essay at 9/10 in every category.
      final changed = [
        Assessment(name: 'Poetry Essay', marks: [_m('K', 9, 10, 3), _m('T', 9, 10, 5), _m('C', 9, 10, 3), _m('A', 9, 10, 4)]),
        ...english.assessments.skip(1),
      ];
      expect(markWithScore(english, essay, 90), closeTo(courseMark(english.categories, changed)!, 1e-9));
      expect(currentPercentOf(essay), closeTo((80 * 3 + 70 * 5 + 80 * 3 + 75 * 4) / 15, 1e-9));
    });

    test('found from how a student would say it', () {
      expect(findAssessment(snap, 'what if my macbeth thesis gets 85')?.assessment.name, 'Macbeth Thesis and Response');
      expect(findAssessment(snap, 'if I had gotten 90 on the essay')?.assessment.name, 'Poetry Essay');
      // Generic words or the course's own name don't pick one.
      expect(findAssessment(snap, 'how much could my next English test raise my mark'), isNull);
    });
  });

  group('tool', () {
    late Toolbox tools;
    setUp(() => tools = Toolbox(
          snapshot: () => snap,
          settings: () => const AppSettings(),
          memory: AssistantMemory(Directory.systemTemp.createTempSync('tap_n')),
          clock: () => now,
        ));

    test('what_if on an unmarked assessment', () async {
      final o = await tools.run('what_if', {'course': 'english', 'assessment': 'macbeth thesis', 'scores': [85]});
      expect(o.result['assessment'], 'Macbeth Thesis and Response');
      expect(o.result['status'], 'not marked yet');
      final row = (o.result['results']! as List).single as Map;
      expect(row['course_mark'], (markWithScore(english, thesis, 85)! * 10).round() / 10);
      final answer = o.result['answer']! as String;
      expect(answer, startsWith('If you get 85% on "Macbeth Thesis and Response", your English mark would go from'));
      expect(answer, contains('Its TeachAssist weights are Thinking 3, Communication 3, Application 3'));
    });

    test('what_if on a marked one says what it would have been', () async {
      final o = await tools.run('what_if', {'course': 'english', 'assessment': 'Poetry Essay', 'scores': [90]});
      expect(o.result['status'], 'marked');
      expect(o.result['answer'], startsWith('If you had gotten 90% on "Poetry Essay", your English mark would be '));
      expect(o.result['answer'], contains('instead of'));
    });

    test('an unknown name asks which one, listing the unmarked ones', () async {
      final o = await tools.run('what_if', {'course': 'english', 'assessment': 'hamlet', 'scores': [80]});
      expect(o.result['error'], 'assessment_not_found');
      expect(o.result['not_marked_yet'], ['Macbeth Thesis and Response']);
    });
  });

  group('planner', () {
    test('a named assessment is used even without naming the course', () {
      final p = planCalls('What would my mark be if my Macbeth thesis got 85?', snap, now: now);
      expect(p.single.args, {'course': 'ENG4U1-1', 'assessment': 'Macbeth Thesis and Response', 'scores': [85.0]});
    });

    test('"8 out of 10" is 80%, and "what about 90?" keeps the same assessment', () {
      final first = planCalls('What if I get 8 out of 10 on the macbeth thesis?', snap, now: now);
      expect(first.single.args['scores'], [80.0]);
      final next = planCalls('what about 9/10?', snap, now: now, previous: first);
      expect(next.single.args, {'course': 'ENG4U1-1', 'assessment': 'Macbeth Thesis and Response', 'scores': [90.0]});
    });

    test('"my next test" is a new one, not the marked test with a similar name', () {
      final p = planCalls('How much could my next English test raise my mark?', snap, now: now);
      expect(p.single.args.containsKey('assessment'), isFalse);
      expect(p.single.args['kind'], 'test');
    });
  });
}
