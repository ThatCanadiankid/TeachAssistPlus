/// Mark calculations that mirror TeachAssist's own maths.
///
/// Verified against a real report: K/T/C/A averages and the course mark
/// (84.1%) are reproduced exactly from the assessment rows and category
/// weights. See `test/grade_math_test.dart`.
library;

import 'models.dart';

/// Weighted average (in percent) of the counted marks in one category,
/// or null when nothing in that category counts yet.
///
/// TA: Σ(score/outOf × weight) / Σ weight.
double? categoryAverage(Iterable<Assessment> assessments, String key) {
  var weighted = 0.0;
  var totalWeight = 0.0;
  for (final a in assessments) {
    final m = a.markFor(key);
    if (m == null || !m.countsTowardMark) continue;
    weighted += m.fraction! * m.weight;
    totalWeight += m.weight;
  }
  if (totalWeight == 0) return null;
  return weighted / totalWeight * 100;
}

/// Course mark (percent) from category averages and category weights.
///
/// Categories with no counted marks are left out and the remaining weights
/// re-normalised, which is what TA does (e.g. before the final culminating).
double? courseMark(
  List<Category> categories,
  Iterable<Assessment> assessments,
) {
  var weighted = 0.0;
  var totalWeight = 0.0;
  for (final c in categories) {
    final w = c.weight;
    if (w == null || w <= 0) continue;
    final avg = categoryAverage(assessments, c.key);
    if (avg == null) continue;
    weighted += avg * w;
    totalWeight += w;
  }
  if (totalWeight == 0) return null;
  return weighted / totalWeight;
}

/// The best course mark we can show: our own calculation when possible,
/// otherwise what TA printed.
double? effectiveCourseMark(CourseReport report) =>
    courseMark(report.categories, report.assessments) ?? report.reportedMark;

/// Percentage for one assessment across all its counted categories, weighted
/// by the course's category weights. Useful as a single headline number.
double? assessmentPercent(Assessment a, List<Category> categories) {
  var weighted = 0.0;
  var totalWeight = 0.0;
  for (final m in a.marks) {
    if (!m.countsTowardMark && m.status != MarkStatus.counted) continue;
    final f = m.fraction;
    if (f == null) continue;
    double w = 1;
    for (final c in categories) {
      if (c.key == m.categoryKey && c.weight != null && c.weight! > 0) {
        w = c.weight!;
      }
    }
    weighted += f * w;
    totalWeight += w;
  }
  if (totalWeight == 0) return null;
  return weighted / totalWeight * 100;
}

// ---------------------------------------------------------------------------
// Levels (Ontario achievement chart).
// ---------------------------------------------------------------------------

/// A level band such as `4-` covering [min, max] percent.
class LevelBand {
  const LevelBand(this.label, this.min, this.max);
  final String label;
  final double min;
  final double max;

  /// Representative percentage for this band (its midpoint).
  double get mid => (min + max) / 2;
}

/// Common Ontario level ⇄ percent conversion. Teachers' exact conversions vary,
/// so anything derived from a level is shown as approximate.
const levelBands = <LevelBand>[
  LevelBand('R', 0, 49),
  LevelBand('1-', 50, 52),
  LevelBand('1', 53, 56),
  LevelBand('1+', 57, 59),
  LevelBand('2-', 60, 62),
  LevelBand('2', 63, 66),
  LevelBand('2+', 67, 69),
  LevelBand('3-', 70, 72),
  LevelBand('3', 73, 76),
  LevelBand('3+', 77, 79),
  LevelBand('4-', 80, 86),
  LevelBand('4', 87, 94),
  LevelBand('4+', 95, 100),
];

final _levelPattern = RegExp(r'(?:level\s*)?\b([1-4]|R)\s*([+-])?', caseSensitive: false);

/// True when TA printed a level instead of a number (e.g. `Level 4-`).
bool looksLikeLevel(String? text) {
  if (text == null) return false;
  final t = text.trim();
  if (t.isEmpty) return false;
  if (RegExp(r'level', caseSensitive: false).hasMatch(t)) return true;
  return RegExp(r'^(R|[1-4][+-]?)$', caseSensitive: false).hasMatch(t);
}

/// Parses `Level 4-`, `4+`, `3`, `R` → the matching band, or null.
LevelBand? parseLevel(String? text) {
  if (text == null) return null;
  final m = _levelPattern.firstMatch(text.trim());
  if (m == null) return null;
  final label = '${m.group(1)!.toUpperCase()}${m.group(2) ?? ''}';
  for (final b in levelBands) {
    if (b.label == label) return b;
  }
  return null;
}

/// Converts a percentage to its level label (e.g. 84.1 → `4-`).
String levelForPercent(double percent) {
  final p = percent.clamp(0, 100).floorToDouble();
  for (final b in levelBands.reversed) {
    if (p >= b.min) return b.label;
  }
  return 'R';
}

// ---------------------------------------------------------------------------
// "What do I need on the final?"
// ---------------------------------------------------------------------------

final _finalName = RegExp(r'final|exam|culminating', caseSensitive: false);
final _participationName =
    RegExp(r'participation|attendance|engagement|work habits', caseSensitive: false);

/// One weighted category, as the final-mark calculator sees it.
class CategoryOutlook {
  const CategoryOutlook({
    required this.category,
    required this.average,
    required this.isFinalCandidate,
    required this.isParticipation,
  });

  final Category category;

  /// Current average in percent, or null if nothing is marked yet.
  final double? average;

  /// Looks like a final exam / culminating category.
  final bool isFinalCandidate;

  /// Attendance / participation-style category.
  final bool isParticipation;

  String get key => category.key;
  double get weight => category.weight ?? 0;
  bool get isMarked => average != null;
}

/// The categories that carry weight in the course mark, with their current
/// averages. Empty when TA didn't give category weights.
List<CategoryOutlook> categoryOutlook(CourseReport report) => [
      for (final c in report.categories)
        if ((c.weight ?? 0) > 0)
          CategoryOutlook(
            category: c,
            average: categoryAverage(report.assessments, c.key) ?? c.reportedAverage,
            isFinalCandidate: c.key == 'F' || _finalName.hasMatch(c.name),
            isParticipation: c.key == 'P' || _participationName.hasMatch(c.name),
          ),
    ];

/// The categories to treat as "the final" by default: final-looking ones
/// that haven't been marked yet.
Set<String> defaultFinalKeys(List<CategoryOutlook> cats) => {
      for (final c in cats)
        if (c.isFinalCandidate && !c.isMarked) c.key,
    };

/// Predicts the course mark at the end of the course.
///
/// - Categories in [finalKeys] get [finalMark].
/// - Other categories use [expected] (e.g. an estimate for participation)
///   if given, else their current average.
/// - Categories with neither are left out, as TA does.
double? projectedCourseMark(
  List<CategoryOutlook> cats, {
  required Set<String> finalKeys,
  required double finalMark,
  Map<String, double> expected = const {},
}) {
  var sum = 0.0;
  var weight = 0.0;
  for (final c in cats) {
    final value = finalKeys.contains(c.key) ? finalMark : (expected[c.key] ?? c.average);
    if (value == null) continue;
    sum += c.weight * value;
    weight += c.weight;
  }
  return weight == 0 ? null : sum / weight;
}

/// Mark needed on the final (percent) to finish with [target]. Can be above
/// 100 (not reachable) or below 0 (already guaranteed). Null when nothing is
/// selected as the final.
double? neededOnFinal(
  List<CategoryOutlook> cats, {
  required Set<String> finalKeys,
  required double target,
  Map<String, double> expected = const {},
}) {
  // The projected mark is linear in the final mark: m(f) = a + b·f.
  final at0 = projectedCourseMark(cats, finalKeys: finalKeys, finalMark: 0, expected: expected);
  final at100 = projectedCourseMark(cats, finalKeys: finalKeys, finalMark: 100, expected: expected);
  if (at0 == null || at100 == null) return null;
  final slope = (at100 - at0) / 100;
  if (slope <= 0) return null;
  return (target - at0) / slope;
}

// ---------------------------------------------------------------------------
// Mark progression
// ---------------------------------------------------------------------------

/// The course mark after each marked assessment, in the order TeachAssist
/// lists them (the order they were entered). TeachAssist gives no dates, so
/// this is a sequence, not a timeline. Empty for reports without weights.
List<(Assessment, double)> markAfterEachAssessment(CourseReport report) {
  final out = <(Assessment, double)>[];
  final seen = <Assessment>[];
  for (final a in report.assessments) {
    seen.add(a);
    if (a.isPending || !a.marks.any((m) => m.countsTowardMark)) continue;
    final mark = courseMark(report.categories, seen);
    if (mark != null) out.add((a, mark));
  }
  return out;
}
