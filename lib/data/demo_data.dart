/// Made-up data for the offline demo account (and for UI previews).
library;

import '../ta/grade_math.dart';
import '../ta/models.dart';
import 'snapshot_store.dart';
import 'stats.dart';

const _k = Category(key: 'K', name: 'Knowledge/Understanding', color: 0xffffaa, weight: 0.2);
const _t = Category(key: 'T', name: 'Thinking', color: 0xc0fea4, weight: 0.15);
const _c = Category(key: 'C', name: 'Communication', color: 0xafafff, weight: 0.15);
const _a = Category(key: 'A', name: 'Application', color: 0xffd490, weight: 0.2);
const _f = Category(key: 'F', name: 'Final Culminating', color: 0xcccccc, weight: 0.3);
const _f20 = Category(key: 'F', name: 'Final Culminating', color: 0xcccccc, weight: 0.2);
const _p = Category(key: 'P', name: 'Attendance and Participation', color: 0xffdddd, weight: 0.1);

CategoryMark _m(String key, double score, double outOf, [double? weight]) =>
    CategoryMark(
      categoryKey: key,
      status: MarkStatus.counted,
      score: score,
      outOf: outOf,
      weight: weight ?? outOf,
    );

CategoryMark _pending(String key, double outOf) =>
    CategoryMark(categoryKey: key, status: MarkStatus.pending, outOf: outOf, weight: outOf);

Course _course(String code, String name, String block, String room, double? mark,
        {double? midterm, String? markText, bool sem2 = false, int id = 0}) =>
    Course(
      code: code,
      name: name,
      block: block,
      room: room,
      startDate: sem2 ? DateTime(2027, 2, 3) : DateTime(2026, 9, 8),
      endDate: sem2 ? DateTime(2027, 6, 28) : DateTime(2027, 2, 2),
      currentMark: mark,
      currentMarkText: markText ?? (mark == null ? null : '${mark.toStringAsFixed(1)}%'),
      midtermMark: midterm,
      subjectId: mark == null && markText == null ? null : '90000$id',
      reportUrl: mark == null && markText == null
          ? null
          : 'https://ta.yrdsb.ca/live/students/viewReport.php?subject_id=90000$id&student_id=1',
    );

GradesSnapshot demoSnapshot([DateTime? now]) {
  final fetched = now ?? DateTime.now();
  final reports = <String, CourseReport>{
    '900001': CourseReport(
      courseCode: 'MHF4U1-3',
      categories: const [_k, _t, _c, _a, _f],
      generatedAt: fetched,
      assessments: [
        Assessment(name: 'U1 Quiz - Polynomial Functions', marks: [_m('K', 9.5, 11), _m('T', 3, 3), _m('A', 9, 10)]),
        Assessment(
          name: 'U1 Test - Polynomial Functions',
          marks: [_m('K', 17.5, 20), _m('T', 4, 6), _m('C', 5, 5), _m('A', 16, 17)],
          feedback: 'Strong work. Show every step on the thinking questions.',
        ),
        Assessment(name: 'U2 Quiz - Polynomial Equations', marks: [_m('K', 8, 8), _m('C', 4, 4), _m('A', 4, 6)]),
        Assessment(name: 'U2 Test - Polynomial Equations', marks: [_m('K', 20, 22), _m('T', 3, 4), _m('C', 6, 8), _m('A', 11, 14)]),
        Assessment(name: 'U3 Rational Functions Test', marks: [_m('K', 14, 17), _m('T', 7, 9), _m('C', 6, 6), _m('A', 14, 17)]),
        Assessment(name: 'Radian Craft', marks: [_m('C', 4.5, 5), _m('A', 4.5, 5)]),
        Assessment(name: 'U4 Test - Trigonometry', marks: [_m('K', 23, 23), _m('C', 7, 7), _m('A', 17, 20)]),
        Assessment(name: 'Bonus Identity', marks: [_pending('T', 4)]),
      ],
    ),
    '900002': CourseReport(
      courseCode: 'SPH4U1-1',
      categories: const [_k, _t, _c, _a, _f],
      generatedAt: fetched,
      assessments: [
        Assessment(name: 'Kinematics Lab', marks: [_m('T', 18, 20), _m('C', 9, 10)], feedback: 'Excellent error analysis!'),
        Assessment(name: 'Unit 1 Test', marks: [_m('K', 24, 25), _m('T', 9, 10), _m('A', 14, 15)]),
        Assessment(name: 'Forces Quiz', marks: [_m('K', 10, 10), _m('A', 8, 10)]),
        Assessment(name: 'Energy Test', marks: [_m('K', 21, 24), _m('T', 8, 10), _m('C', 5, 5), _m('A', 13, 15)]),
      ],
    ),
    '900003': CourseReport(
      courseCode: 'ENG4U1-2',
      categories: const [_k, _t, _c, _a, _f20, _p],
      generatedAt: fetched,
      assessments: [
        Assessment(name: 'Personal Essay', marks: [_m('T', 15, 20), _m('C', 16, 20)], feedback: 'Vivid voice; tighten your conclusion.'),
        Assessment(name: 'Hamlet Quiz', marks: [_m('K', 17, 20)]),
        Assessment(name: 'Participation (Term 1)', marks: [_m('P', 9, 10)]),
        Assessment(name: 'Seminar Presentation', marks: [_m('C', 12, 15), _m('A', 11, 15)]),
        Assessment(name: 'ISU Proposal', marks: [_pending('A', 10)]),
      ],
    ),
    '900004': CourseReport(
      courseCode: 'SCH4U1-1',
      categories: const [_k, _t, _c, _a, _f],
      reportedMarkText: 'Level 4-',
      generatedAt: fetched,
      assessments: [
        Assessment(name: 'Atomic Structure Quiz', marks: [_m('K', 3.5, 4), _m('T', 3, 4)]),
        Assessment(name: 'Bonding Lab', marks: [_m('T', 3.5, 4), _m('C', 4, 4)]),
        Assessment(name: 'Unit 1 Test', marks: [_m('K', 3, 4), _m('T', 3, 4), _m('A', 3.5, 4)]),
      ],
    ),
  };

  double? m(String id) => courseMark(reports[id]!.categories, reports[id]!.assessments);

  final courses = [
    _course('MHF4U1-3', 'Advanced Functions', 'P1', '353', m('900001'), midterm: 81, id: 1),
    _course('SPH4U1-1', 'Physics', 'P2', '210', m('900002'), midterm: 89, id: 2),
    _course('LUNCH-1', '', 'P3', 'Cafe', null),
    _course('ENG4U1-2', 'English', 'P4', '333', m('900003'), midterm: 82, id: 3),
    _course('SCH4U1-1', 'Chemistry', 'P5', '214', null, markText: 'Level 4-', id: 4),
    _course('CHY4U1-1', 'World History: The West and the World', 'P1', '315', null, sem2: true),
    _course('HZT4U1-1', 'Philosophy: Questions and Theories', 'P2', '323', null, sem2: true),
  ];

  return GradesSnapshot(
    fetchedAt: fetched,
    home: StudentHome(
      courses: courses,
      studentNumber: '000000000',
      schoolName: 'Demo Secondary School',
      dayCycle: 'Day 2',
    ),
    reports: reports,
  );
}

/// Made-up history for the demo: each course's mark replayed assessment by
/// assessment, spread over the semester, plus the matching average.
Map<String, List<MarkPoint>> demoHistory(GradesSnapshot s) {
  final out = <String, List<MarkPoint>>{};
  final start = DateTime(s.fetchedAt.year, 9, 20);
  final span = s.fetchedAt.difference(start).inMinutes;
  for (final c in s.home.courses) {
    final r = s.reports[c.key];
    if (r == null) continue;
    final steps = markAfterEachAssessment(r);
    if (steps.isEmpty) continue;
    out[c.key] = [
      for (final (i, (_, mark)) in steps.indexed)
        MarkPoint(
          start.add(Duration(minutes: (span * (i + 1) / (steps.length + 1)).round() + c.key.hashCode % 2000)),
          mark,
        ),
    ];
  }
  out[averageHistoryKey] = backfillAverage(out, s.home.courses);
  return out;
}
