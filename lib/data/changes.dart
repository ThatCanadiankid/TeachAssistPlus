/// Works out what changed between two snapshots, for "new mark" alerts.
library;

import '../ta/grade_math.dart';
import '../ta/models.dart';

enum ChangeKind { newMark, courseMarkChanged, courseMarkAppeared }

class MarkChange {
  const MarkChange({
    required this.kind,
    required this.courseKey,
    required this.courseName,
    this.assessmentName,
    this.oldMark,
    this.newMark,
  });

  final ChangeKind kind;
  final String courseKey;
  final String courseName;
  final String? assessmentName;
  final double? oldMark;
  final double? newMark;

  String get summary => switch (kind) {
        ChangeKind.newMark => 'New mark: $assessmentName',
        ChangeKind.courseMarkAppeared =>
          'Mark now available: ${newMark?.toStringAsFixed(1)}%',
        ChangeKind.courseMarkChanged =>
          'Course mark ${oldMark?.toStringAsFixed(1)}% → ${newMark?.toStringAsFixed(1)}%',
      };
}

/// Mark used for comparisons: our own calculation if we have the report,
/// otherwise the number from the course list.
double? courseMarkOf(Course c, CourseReport? r) =>
    (r == null ? null : effectiveCourseMark(r)) ?? c.currentMark;

List<MarkChange> diffSnapshots(GradesSnapshot? before, GradesSnapshot after) {
  if (before == null) return const []; // first sync: nothing is "new"
  final changes = <MarkChange>[];
  final oldCourses = {for (final c in before.home.courses) c.key: c};

  for (final course in after.home.courses) {
    final old = oldCourses[course.key];
    final oldReport = before.reports[course.key];
    final newReport = after.reports[course.key];

    // New or newly-marked assessments.
    if (newReport != null && oldReport != null) {
      final oldMarked = {
        for (final a in oldReport.assessments)
          if (!a.isPending) a.name,
      };
      for (final a in newReport.assessments) {
        if (!a.isPending && !oldMarked.contains(a.name)) {
          changes.add(MarkChange(
            kind: ChangeKind.newMark,
            courseKey: course.key,
            courseName: course.displayName,
            assessmentName: a.name,
          ));
        }
      }
    }

    final oldMark = old == null ? null : courseMarkOf(old, oldReport);
    final newMark = courseMarkOf(course, newReport);
    if (newMark == null) continue;
    if (oldMark == null) {
      if (old != null) {
        changes.add(MarkChange(
          kind: ChangeKind.courseMarkAppeared,
          courseKey: course.key,
          courseName: course.displayName,
          newMark: newMark,
        ));
      }
    } else if ((newMark - oldMark).abs() >= 0.05) {
      changes.add(MarkChange(
        kind: ChangeKind.courseMarkChanged,
        courseKey: course.key,
        courseName: course.displayName,
        oldMark: oldMark,
        newMark: newMark,
      ));
    }
  }
  return changes;
}
