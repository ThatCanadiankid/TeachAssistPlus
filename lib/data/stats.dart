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

/// The semester average from the latest recorded mark of each course running
/// at [at]. History only holds the app's own calculations, so this stays
/// consistent when a background check has fetched just one course's report.
double? averageFromHistory(Map<String, List<MarkPoint>> history, List<Course> courses, DateTime at) {
  final marks = [
    for (final c in courses)
      if (!c.isPlaceholder && isCurrentCourse(c, at))
        if (history[c.key] case final points? when points.isNotEmpty) points.last.mark,
  ];
  if (marks.isEmpty) return null;
  return marks.reduce((a, b) => a + b) / marks.length;
}

/// Removes the back-and-forth that older versions recorded: background
/// checks saved TeachAssist's own course-list number, app opens saved the
/// app's calculation, and the two can differ by up to about a point, so the
/// line bounced between them every half hour.
///
/// A point goes when it pokes out from both neighbours (higher or lower
/// than both) by at most about a point, and the neighbours are less than a
/// day apart. Real changes that last are kept.
List<MarkPoint> removeZigZags(List<MarkPoint> points) {
  final p = [...points];
  var removed = true;
  while (removed) {
    removed = false;
    for (var i = 1; i < p.length - 1; i++) {
      final a = p[i - 1].mark, b = p[i].mark, c = p[i + 1].mark;
      final pokesOut = (b > a && b > c) || (b < a && b < c);
      if (pokesOut &&
          (b - a).abs() <= 1.05 &&
          (b - c).abs() <= 1.05 &&
          p[i + 1].at.difference(p[i - 1].at) <= const Duration(hours: 24)) {
        p.removeAt(i);
        removed = true;
        break;
      }
    }
  }
  final out = <MarkPoint>[];
  for (final x in p) {
    if (out.isEmpty || (out.last.mark - x.mark).abs() >= 0.05) out.add(x);
  }
  return out;
}
