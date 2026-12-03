/// Works out what changed between two snapshots, for "new mark" alerts.
library;

import '../ta/grade_math.dart';
import '../ta/models.dart';

enum ChangeKind { newMark, courseMarkChanged, courseMarkAppeared, midtermPosted, finalPosted }

class MarkChange {
  const MarkChange({
    required this.kind,
    required this.courseKey,
    required this.courseName,
    this.assessmentName,
    this.oldMark,
    this.newMark,
    this.newText,
  });

  final ChangeKind kind;
  final String courseKey;
  final String courseName;
  final String? assessmentName;
  final double? oldMark;
  final double? newMark;

  /// The mark as TeachAssist printed it, for level-based courses.
  final String? newText;

  String get summary => switch (kind) {
        ChangeKind.newMark => 'New mark: $assessmentName',
        ChangeKind.courseMarkAppeared =>
          'Mark now available: ${newText ?? '${newMark?.toStringAsFixed(1)}%'}',
        ChangeKind.courseMarkChanged => newMark == null || oldMark == null
            ? 'Course mark is now ${newText ?? '${newMark?.toStringAsFixed(1)}%'}'
            : 'Course mark ${oldMark!.toStringAsFixed(1)}% → ${newMark!.toStringAsFixed(1)}%',
        ChangeKind.midtermPosted => 'Midterm mark posted: ${newMark?.round()}%',
        ChangeKind.finalPosted => 'Final mark posted: ${newMark?.round()}%',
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

/// Changes visible on the Student Reports page alone (what the background
/// check fetches): course marks moving or appearing, midterm/final posted.
List<MarkChange> diffHomes(StudentHome before, StudentHome after) {
  final old = {for (final c in before.courses) c.key: c};
  final out = <MarkChange>[];
  for (final c in after.courses) {
    if (c.isPlaceholder) continue;
    final o = old[c.key];
    MarkChange change(ChangeKind kind, {double? from, double? to}) => MarkChange(
          kind: kind,
          courseKey: c.key,
          courseName: c.displayName,
          oldMark: from,
          newMark: to,
          newText: c.currentMarkText,
        );

    final hadMark = o != null && (o.currentMark != null || o.currentMarkText != null);
    final hasMark = c.currentMark != null || c.currentMarkText != null;
    if (hasMark && !hadMark) {
      out.add(change(ChangeKind.courseMarkAppeared, to: c.currentMark));
    } else if (hasMark && o != null) {
      final a = o.currentMark, b = c.currentMark;
      if (a != null && b != null) {
        if ((a - b).abs() >= 0.05) out.add(change(ChangeKind.courseMarkChanged, from: a, to: b));
      } else if (o.currentMarkText != c.currentMarkText) {
        out.add(change(ChangeKind.courseMarkChanged, to: b));
      }
    }
    if (c.midtermMark != null && o?.midtermMark == null && o != null) {
      out.add(change(ChangeKind.midtermPosted, to: c.midtermMark));
    }
    if (c.finalMark != null && o?.finalMark == null && o != null) {
      out.add(change(ChangeKind.finalPosted, to: c.finalMark));
    }
  }
  return out;
}
