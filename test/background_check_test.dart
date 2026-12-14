import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:teach_assist_plus/background/background.dart';
import 'package:teach_assist_plus/data/changes.dart';
import 'package:teach_assist_plus/data/grades_repository.dart';
import 'package:teach_assist_plus/data/snapshot_store.dart';
import 'package:teach_assist_plus/data/stats.dart';
import 'package:teach_assist_plus/ta/grade_math.dart';
import 'package:teach_assist_plus/ta/parsers.dart';
import 'package:teach_assist_plus/ta/session.dart';
import 'package:teach_assist_plus/ta/ta_client.dart';

import 'fake_ta_server.dart';

void main() {
  late Directory dir;
  late FakeTaServer server;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('tap_bg');
    server = FakeTaServer();
  });
  tearDown(() => dir.deleteSync(recursive: true));

  TaSession session() => TaSession(
        client: TaClient(httpClient: server.client),
        loadCredentials: () async => const Credentials('123456789', 'secret'),
      );

  String home({String mhf = '84.1', String? eng, String? finalMark}) {
    var html = fixture('student_reports.html').replaceFirst('current mark =  84.1%', 'current mark =  $mhf%');
    if (eng != null) html = html.replaceFirst('current mark =  79.0%', 'current mark =  $eng%');
    if (finalMark != null) {
      html = html.replaceFirst('MIDTERM MARK: 100%', 'MIDTERM MARK: 100%</span>&nbsp;<span>FINAL MARK: $finalMark%');
    }
    return html;
  }

  test('quiet hours are 11 PM to 7 AM', () {
    expect(isQuietHours(DateTime(2026, 12, 3, 6, 59)), isTrue);
    expect(isQuietHours(DateTime(2026, 12, 3, 7)), isFalse);
    expect(isQuietHours(DateTime(2026, 12, 3, 22, 59)), isFalse);
    expect(isQuietHours(DateTime(2026, 12, 3, 23)), isTrue);
  });

  test('only the course list is fetched (no course reports)', () async {
    final store = SnapshotStore(dir);
    final changes = await runHomeCheck(session: session(), store: store, now: DateTime(2026, 12, 3, 16));
    expect(changes, isEmpty); // first check: nothing to compare with
    expect(server.requestedPaths.where((p) => p.contains('viewReport')), isEmpty);
    expect(server.requestedPaths.where((p) => p.contains('listReports')), hasLength(1));
  });

  test('a changed course mark is reported once, and recorded in history', () async {
    final store = SnapshotStore(dir);
    final s = session();
    await runHomeCheck(session: s, store: store, now: DateTime(2026, 12, 3, 16));

    server.homeHtml = home(mhf: '86.0', finalMark: '91');
    final changes = await runHomeCheck(session: s, store: store, now: DateTime(2026, 12, 3, 16, 30));
    expect(changes.map((c) => c.kind), containsAll([ChangeKind.courseMarkChanged, ChangeKind.finalPosted]));
    final mhf = changes.firstWhere((c) => c.kind == ChangeKind.courseMarkChanged);
    expect(mhf.courseName, 'Advanced Functions');
    expect(mhf.summary, 'Course mark 84.1% → 86.0%');

    // Same page again: nothing new.
    final again = await runHomeCheck(session: s, store: store, now: DateTime(2026, 12, 3, 17));
    expect(again, isEmpty);

    // History gets the app's own calculation from the report (fetched
    // because the mark changed), not TeachAssist's list number.
    final h = await store.history();
    expect(h['700001']!.map((p) => p.mark.toStringAsFixed(2)), ['84.10']);
    expect(h[averageHistoryKey]!.last.at, DateTime(2026, 12, 3, 16, 30));
  });

  test('history only records the app\'s own calculation, never TeachAssist\'s list number', () async {
    final store = SnapshotStore(dir);
    final s = session();
    // TeachAssist's course list says 85.0; the app's calculation from the
    // report is 84.1. Nothing changes all morning.
    server.homeHtml = home(mhf: '85.0');
    Future<void> openApp(DateTime at) => GradesRepository(session: s, store: store, clock: () => at).refresh();
    int reportsFetched() => server.requestedPaths.where((p) => p.contains('viewReport')).length;
    await openApp(DateTime(2026, 12, 3, 9));
    final afterOpen = reportsFetched();
    await runHomeCheck(session: s, store: store, now: DateTime(2026, 12, 3, 9, 30));
    await runHomeCheck(session: s, store: store, now: DateTime(2026, 12, 3, 10));
    // Nothing changed, so the background checks fetched no reports.
    expect(reportsFetched(), afterOpen);
    await openApp(DateTime(2026, 12, 3, 10, 30));
    await runHomeCheck(session: s, store: store, now: DateTime(2026, 12, 3, 11));

    final h = await store.history();
    expect(h['700001']!.map((p) => p.mark.toStringAsFixed(1)), ['84.1']);
    expect(h[averageHistoryKey], hasLength(1));
  });

  test('a real change found in the background records the precise mark', () async {
    final store = SnapshotStore(dir);
    final s = session();
    await GradesRepository(session: s, store: store, clock: () => DateTime(2026, 12, 3, 9)).refresh();
    final before = (await store.history())['700001']!.single.mark;

    // A new mark: TeachAssist's list and the report both change.
    final changedReport = fixture('report_mhf4u.html').replaceFirst('17.5 / 20', '20 / 20');
    final precise = effectiveCourseMark(parseCourseReport(changedReport))!;
    expect((precise - before).abs(), greaterThan(0.05));
    server
      ..homeHtml = home(mhf: '85.0')
      ..reportHtml['700001'] = changedReport
      ..requestedPaths.clear();
    final changes = await runHomeCheck(session: s, store: store, now: DateTime(2026, 12, 3, 9, 30));

    // Only the changed course's report was fetched.
    expect(server.requestedPaths.where((p) => p.contains('viewReport')), hasLength(1));
    final h = await store.history();
    expect(h['700001']!.map((p) => p.mark), [before, precise]);
    // The notification uses the app's numbers too.
    final mhf = changes.firstWhere((c) => c.kind == ChangeKind.courseMarkChanged);
    expect(mhf.summary, 'Course mark ${before.toStringAsFixed(1)}% → ${precise.toStringAsFixed(1)}%');
  });

  test('compares against the newer of the full refresh and the last check', () async {
    final store = SnapshotStore(dir);
    final s = session();
    await runHomeCheck(session: s, store: store, now: DateTime(2026, 12, 3, 9));
    // The app refreshed later and already saw 86.0 (simulate with a newer
    // background home): the check shouldn't re-announce it.
    server.homeHtml = home(mhf: '86.0');
    await runHomeCheck(session: s, store: store, now: DateTime(2026, 12, 3, 10));
    final changes = await runHomeCheck(session: s, store: store, now: DateTime(2026, 12, 3, 11));
    expect(changes, isEmpty);
  });

  test('expired session: logs in again, still one page of marks', () async {
    final store = SnapshotStore(dir);
    final s = session();
    await runHomeCheck(session: s, store: store, now: DateTime(2026, 12, 3, 9));
    server.expireSession();
    server.requestedPaths.clear();
    await runHomeCheck(session: s, store: store, now: DateTime(2026, 12, 3, 10));
    expect(server.loginCount, 2);
    expect(server.requestedPaths.where((p) => p.contains('viewReport')), isEmpty);
  });
}
