import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:teach_assist_plus/data/changes.dart';
import 'package:teach_assist_plus/data/demo_data.dart';
import 'package:teach_assist_plus/data/grades_repository.dart';
import 'package:teach_assist_plus/data/snapshot_store.dart';
import 'package:teach_assist_plus/ta/models.dart';
import 'package:teach_assist_plus/ta/session.dart';
import 'package:teach_assist_plus/ta/ta_client.dart';

import 'fake_ta_server.dart';

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('tap_test'));
  tearDown(() => dir.deleteSync(recursive: true));

  test('refresh fetches home + every report and caches them', () async {
    final server = FakeTaServer();
    final session = TaSession(
      client: TaClient(httpClient: server.client),
      loadCredentials: () async => const Credentials('123456789', 'secret'),
    );
    final repo = GradesRepository(session: session, store: SnapshotStore(dir));

    final result = await repo.refresh();
    expect(result.snapshot.home.courses, hasLength(10));
    expect(result.snapshot.reports.keys, unorderedEquals(['700001', '700002', '700003']));
    expect(result.snapshot.reports['700001']!.assessments, hasLength(11));
    expect(result.changes, isEmpty); // first sync
    expect(result.warnings, isEmpty);

    final cached = await repo.cached();
    expect(cached!.reports['700001']!.courseCode, 'MHF4U1-3');

    // Second refresh after the session expired: still works (silent re-login).
    server.expireSession();
    final again = await repo.refresh();
    expect(again.snapshot.reports, hasLength(3));
    expect(server.loginCount, 2);
  });

  test('diff spots new marks and course mark changes', () {
    final before = demoSnapshot(DateTime(2026, 11, 1));
    final mhf = before.reports['900001']!;
    final newAssessment = Assessment(
      name: 'U5 Quiz - Logarithms',
      marks: const [
        CategoryMark(categoryKey: 'K', status: MarkStatus.counted, score: 5, outOf: 10, weight: 10),
      ],
    );
    final after = GradesSnapshot(
      fetchedAt: DateTime(2026, 11, 2),
      home: before.home,
      reports: {
        ...before.reports,
        '900001': CourseReport(
          courseCode: mhf.courseCode,
          categories: mhf.categories,
          assessments: [...mhf.assessments, newAssessment],
        ),
      },
    );

    final changes = diffSnapshots(before, after);
    expect(changes.map((c) => c.kind), containsAll([ChangeKind.newMark, ChangeKind.courseMarkChanged]));
    final added = changes.firstWhere((c) => c.kind == ChangeKind.newMark);
    expect(added.assessmentName, 'U5 Quiz - Logarithms');
    expect(added.courseName, 'Advanced Functions');
    expect(diffSnapshots(before, before), isEmpty);
  });

  test('history records a point only when the mark moves', () async {
    final store = SnapshotStore(dir);
    final s = demoSnapshot(DateTime(2026, 11, 1));
    await store.save(s);
    await store.save(GradesSnapshot(fetchedAt: DateTime(2026, 11, 2), home: s.home, reports: s.reports));
    final h = await store.history();
    expect(h['900001'], hasLength(1));
  });
}
