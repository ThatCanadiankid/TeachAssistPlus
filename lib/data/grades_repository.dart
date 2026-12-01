/// Fetch → parse → diff → cache. The one place the app gets grades from.
library;

import '../ta/models.dart';
import '../ta/parsers.dart';
import '../ta/session.dart';
import 'changes.dart';
import 'snapshot_store.dart';

class RefreshResult {
  const RefreshResult({
    required this.snapshot,
    required this.changes,
    this.warnings = const [],
  });

  final GradesSnapshot snapshot;
  final List<MarkChange> changes;

  /// Non-fatal problems, e.g. one course's report couldn't be read.
  final List<String> warnings;
}

class GradesRepository {
  GradesRepository({required this.session, required this.store, DateTime Function()? clock})
      : _now = clock ?? DateTime.now;

  final TaSession session;
  final SnapshotStore store;
  final DateTime Function() _now;

  Future<GradesSnapshot?> cached() => store.load();

  /// Pulls fresh data from TeachAssist. Throws a `TaException` if the course
  /// list can't be fetched; problems with single reports become warnings and
  /// the previous copy of that report is kept.
  Future<RefreshResult> refresh() async {
    final previous = await store.load();
    final homeRes = await session.fetchHome();
    final home = parseStudentHome(homeRes.body, pageUrl: homeRes.url);
    session.studentId ??= home.studentId;

    final reports = <String, CourseReport>{};
    final warnings = <String>[];
    // One at a time: be gentle with TeachAssist.
    for (final course in home.courses) {
      final url = course.reportUrl;
      if (url == null) continue;
      try {
        final res = await session.getAuthenticated(Uri.parse(url));
        reports[course.key] = parseCourseReport(res.body, pageUrl: res.url);
      } on TaParseException catch (e) {
        warnings.add('${course.displayName}: ${e.message}');
        final old = previous?.reports[course.key];
        if (old != null) reports[course.key] = old;
      }
    }

    final snapshot = GradesSnapshot(fetchedAt: _now(), home: home, reports: reports);
    final changes = diffSnapshots(previous, snapshot);
    await store.save(snapshot);
    return RefreshResult(snapshot: snapshot, changes: changes, warnings: warnings);
  }
}
