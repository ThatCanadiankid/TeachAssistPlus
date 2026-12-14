import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:teach_assist_plus/data/changes.dart';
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

  group('cleaning up the old zig-zag', () {
    MarkPoint at(int day, int hour, int minute, double mark) => MarkPoint(DateTime(2026, 12, day, hour, minute), mark);

    test('the back-and-forth from one day goes; the real change stays', () {
      // Like the chart in the bug report: the app's 86.0 and TeachAssist's 85.0
      // alternating, after a real rise from 85.5.
      final cleaned = removeZigZags([
        at(13, 11, 7, 85.5),
        at(13, 11, 26, 85.0),
        at(13, 15, 29, 86.0),
        at(13, 15, 59, 85.0),
        at(13, 19, 23, 86.0),
      ]);
      expect(cleaned.map((p) => p.mark), [85.5, 86.0]);
    });

    test('real changes days apart, or bigger than a point, are kept', () {
      final real = [at(1, 9, 0, 84.0), at(5, 9, 0, 86.0), at(9, 9, 0, 85.2), at(9, 10, 0, 88.0), at(9, 11, 0, 85.0)];
      expect(removeZigZags(real).map((p) => p.mark), [84.0, 86.0, 85.2, 88.0, 85.0]);
    });

    test('runs once, after the next full refresh', () async {
      final dir = Directory.systemTemp.createTempSync('tap_zig');
      addTearDown(() => dir.deleteSync(recursive: true));
      final snap = demoSnapshot(DateTime(2026, 12, 13, 19, 23));
      final course = snap.home.courses.first;
      final ours = courseMarkOf(course, snap.reports[course.key])!;
      final ta = ((ours + 0.6) * 10).round() / 10; // TeachAssist's number, a little off
      // What older versions recorded: ours and TeachAssist's alternating.
      File('${dir.path}/history.json').writeAsStringSync(jsonEncode({
        course.key: [
          for (final (i, m) in [ours - 2, ours, ta, ours, ta].indexed)
            MarkPoint(DateTime(2026, 12, i == 0 ? 1 : 13, 9 + i), m).toJson(),
        ],
      }));
      final store = SnapshotStore(dir);
      await store.save(snap);
      final points = (await store.history())[course.key]!;
      expect(points.map((p) => p.mark), [ours - 2, ours]); // the real rise stays

      // Later zig-zags aren't touched again (there shouldn't be any now).
      await store.appendHistory(GradesSnapshot(
        fetchedAt: DateTime(2026, 12, 14),
        home: snap.home,
        reports: {course.key: snap.reports[course.key]!},
      ), full: true);
      expect(File('${dir.path}/history_cleaned_v1').existsSync(), isTrue);
    });
  });
}
