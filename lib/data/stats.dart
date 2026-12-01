/// Averages and history derived from snapshots.
library;

import '../ta/models.dart';
import 'changes.dart';
import 'snapshot_store.dart';

/// History key under which the semester average is recorded.
const averageHistoryKey = '_average';

DateTime _day(DateTime t) => DateTime(t.year, t.month, t.day);

/// Whether [c] is running on [at] (courses without dates count as current).
bool isCurrentCourse(Course c, DateTime at) {
  final day = _day(at);
  if (c.startDate != null && c.startDate!.isAfter(day)) return false;
  if (c.endDate != null && c.endDate!.isBefore(day)) return false;
  return true;
}

/// Marks of the courses that make up the semester average at [at].
List<double> semesterMarks(GradesSnapshot s, {DateTime? at}) => [
      for (final c in s.home.courses)
        if (!c.isPlaceholder && isCurrentCourse(c, at ?? s.fetchedAt)) ?courseMarkOf(c, s.reports[c.key]),
    ];

/// Average of the current semester's course marks, or null without marks.
double? semesterAverage(GradesSnapshot s, {DateTime? at}) {
  final marks = semesterMarks(s, at: at);
  if (marks.isEmpty) return null;
  return marks.reduce((a, b) => a + b) / marks.length;
}

/// Rebuilds an average history from per-course histories (for data recorded
/// before the average itself was tracked). At each moment a course's mark
/// changed, the average of the latest known marks of the courses running
/// then.
List<MarkPoint> backfillAverage(Map<String, List<MarkPoint>> history, List<Course> courses) {
  final byKey = {for (final c in courses) if (!c.isPlaceholder) c.key: c};
  final times = <DateTime>{
    for (final e in history.entries)
      if (byKey.containsKey(e.key)) ...e.value.map((p) => p.at),
  }.toList()
    ..sort();

  final out = <MarkPoint>[];
  for (final t in times) {
    final marks = <double>[];
    for (final e in history.entries) {
      final course = byKey[e.key];
      if (course == null || !isCurrentCourse(course, t)) continue;
      MarkPoint? latest;
      for (final p in e.value) {
        if (!p.at.isAfter(t)) latest = p;
      }
      if (latest != null) marks.add(latest.mark);
    }
    if (marks.isEmpty) continue;
    final avg = marks.reduce((a, b) => a + b) / marks.length;
    if (out.isEmpty || (out.last.mark - avg).abs() >= 0.05) out.add(MarkPoint(t, avg));
  }
  return out;
}
