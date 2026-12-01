import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:teach_assist_plus/data/demo_data.dart';
import 'package:teach_assist_plus/data/snapshot_store.dart';
import 'package:teach_assist_plus/data/stats.dart';
import 'package:teach_assist_plus/ta/grade_math.dart';
import 'package:teach_assist_plus/ta/models.dart';
import 'package:teach_assist_plus/ta/parsers.dart';

Course course(String key, {DateTime? start, DateTime? end, double? mark}) => Course(
      code: 'MHF4U1-$key',
      name: 'Course $key',
      subjectId: key,
      startDate: start,
      endDate: end,
      currentMark: mark,
    );

void main() {
  test('replaying the real report ends at TeachAssist\'s mark', () {
    final r = parseCourseReport(File('test/fixtures/report_mhf4u.html').readAsStringSync());
    final steps = markAfterEachAssessment(r);
    expect(steps, hasLength(10)); // 11 assessments, "Bonus Identity" not marked
    expect(steps.first.$1.name, 'U1 Quiz - Polynomial Functions');
    expect(steps.last.$2.toStringAsFixed(1), '84.1');
    // First quiz alone: K 9.5/11, T 3/3, A 9/10 weighted .2/.15/.2
    expect(steps.first.$2, closeTo((0.2 * 86.364 + 0.15 * 100 + 0.2 * 90) / 0.55, 0.01));
  });

  test('semester average only uses courses running at that time', () {
    final s = GradesSnapshot(
      fetchedAt: DateTime(2026, 12, 1),
      home: StudentHome(courses: [
        course('1', start: DateTime(2026, 9, 1), end: DateTime(2027, 1, 31), mark: 80),
        course('2', start: DateTime(2026, 9, 1), end: DateTime(2027, 1, 31), mark: 90),
        course('3', start: DateTime(2027, 2, 1), end: DateTime(2027, 6, 30), mark: 50),
        const Course(code: 'SHAL1-1', name: ''),
      ]),
      reports: const {},
    );
    expect(semesterAverage(s), 85);
    expect(semesterAverage(s, at: DateTime(2027, 3, 1)), 50);
  });

  test('backfill rebuilds the average from course history', () {
    final courses = [course('a'), course('b')];
    final h = {
      'a': [MarkPoint(DateTime(2026, 10, 1), 80), MarkPoint(DateTime(2026, 10, 10), 90)],
      'b': [MarkPoint(DateTime(2026, 10, 5), 70)],
    };
    final avg = backfillAverage(h, courses);
    expect(avg.map((p) => p.mark), [80, 75, 80]);
    expect(avg.map((p) => p.at.day), [1, 5, 10]);
  });

  group('store', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('tap_hist'));
    tearDown(() => dir.deleteSync(recursive: true));

    GradesSnapshot snap(DateTime at, double a, double b) => GradesSnapshot(
          fetchedAt: at,
          home: StudentHome(courses: [course('1', mark: a), course('2', mark: b)]),
          reports: const {},
        );

    test('records the average whenever it changes', () async {
      final store = SnapshotStore(dir);
      await store.save(snap(DateTime(2026, 11, 1), 80, 90));
      await store.save(snap(DateTime(2026, 11, 2), 80, 90)); // no change
      await store.save(snap(DateTime(2026, 11, 3), 84, 90));
      final h = await store.history();
      expect(h[averageHistoryKey]!.map((p) => p.mark), [85, 87]);
      expect(h['1']!.map((p) => p.mark), [80, 84]);
    });

    test('existing installs get their average backfilled once', () async {
      // History written by an older version: courses only.
      File('${dir.path}/history.json').writeAsStringSync(jsonEncode({
        '1': [MarkPoint(DateTime(2026, 10, 1), 70).toJson()],
        '2': [MarkPoint(DateTime(2026, 10, 1), 90).toJson()],
      }));
      final store = SnapshotStore(dir);
      await store.save(snap(DateTime(2026, 11, 1), 76, 90));
      final avg = (await store.history())[averageHistoryKey]!;
      expect(avg.map((p) => p.mark), [80, 83]);
      expect(avg.first.at, DateTime(2026, 10, 1));
    });
  });

  test('demo history has a line for every course with marks and the average', () {
    final s = demoSnapshot(DateTime(2026, 12, 1));
    final h = demoHistory(s);
    expect(h[averageHistoryKey]!.length, greaterThan(3));
    for (final key in s.reports.keys) {
      expect(h[key], isNotNull, reason: key);
    }
  });
}
