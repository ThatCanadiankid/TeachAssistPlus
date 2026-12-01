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
