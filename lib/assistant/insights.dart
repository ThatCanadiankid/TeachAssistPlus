/// Grade analysis the assistant relies on. The model never does arithmetic:
/// it calls tools that use these functions and reports their numbers.
library;

import 'dart:math' as math;

import '../data/changes.dart' show courseMarkOf;
import '../data/stats.dart';
import '../ta/grade_math.dart';
import '../ta/models.dart';

// ---------------------------------------------------------------------------
// Assessment kinds
// ---------------------------------------------------------------------------

enum AssessmentKind { test, quiz, lab, assignment, other }

AssessmentKind? parseKind(String? s) => switch (s?.toLowerCase().trim()) {
      'test' || 'tests' || 'exam' || 'unit test' => AssessmentKind.test,
      'quiz' || 'quizzes' => AssessmentKind.quiz,
      'lab' || 'labs' => AssessmentKind.lab,
      'assignment' || 'assignments' || 'project' || 'essay' => AssessmentKind.assignment,
      'other' => AssessmentKind.other,
      _ => null,
    };

/// Guesses what kind of assessment something is from its name.
AssessmentKind kindOf(String name) {
  final n = name.toLowerCase();
  bool has(String pattern) => RegExp(pattern).hasMatch(n);
  if (has(r'quiz')) return AssessmentKind.quiz;
  if (has(r'\b(test|exam|midterm)')) return AssessmentKind.test;
  if (has(r'\blab\b|experiment')) return AssessmentKind.lab;
  if (has(r'assignment|project|essay|report|presentation|\bisu\b|\bcpt\b|homework|worksheet|portfolio')) {
    return AssessmentKind.assignment;
  }
  return AssessmentKind.other;
}

// ---------------------------------------------------------------------------
// "What does a typical test look like in this course?"
// ---------------------------------------------------------------------------

enum WeightPattern {
  /// Past assessments of this kind carry similar weight: a prediction is fair.
  regular,

  /// Weights vary a lot: ask the student, or give a range.
  irregular,

  /// Only one past example: usable, but low confidence.
  single,

  /// Nothing of this kind yet.
  none,
}

class AssessmentPattern {
  const AssessmentPattern({
    required this.kind,
    required this.pattern,
    required this.samples,
    required this.typicalWeights,
    required this.minWeights,
    required this.maxWeights,
  });

  final AssessmentKind kind;
  final WeightPattern pattern;

  /// The past assessments of this kind that were marked.
  final List<Assessment> samples;

  /// Category key → typical weight (median of the samples).
  final Map<String, double> typicalWeights;

  /// The lightest and heaviest past example (by total weight).
  final Map<String, double> minWeights;
  final Map<String, double> maxWeights;

  static double total(Map<String, double> w) => w.values.fold(0.0, (a, b) => a + b);
}

Map<String, double> _weightsOf(Assessment a) => {
      for (final m in a.marks)
        if (m.countsTowardMark) m.categoryKey: m.weight,
    };

double _median(List<double> xs) {
  final s = [...xs]..sort();
  final mid = s.length ~/ 2;
  return s.length.isOdd ? s[mid] : (s[mid - 1] + s[mid]) / 2;
}

/// How spread out the weights are, relative to their size.
double _spread(List<double> xs) {
  if (xs.length < 2) return 0;
  final mean = xs.reduce((a, b) => a + b) / xs.length;
  if (mean == 0) return 0;
  final variance = xs.map((x) => (x - mean) * (x - mean)).reduce((a, b) => a + b) / xs.length;
  return math.sqrt(variance) / mean;
}

/// Above this spread (standard deviation / mean of total weight), weights
/// are considered too irregular to predict from.
const irregularSpread = 0.35;

AssessmentPattern assessmentPattern(CourseReport report, AssessmentKind kind) {
  final samples = [
    for (final a in report.assessments)
      if (kindOf(a.name) == kind && a.marks.any((m) => m.countsTowardMark)) a,
  ];
  if (samples.isEmpty) {
    return AssessmentPattern(
      kind: kind,
      pattern: WeightPattern.none,
      samples: const [],
      typicalWeights: const {},
      minWeights: const {},
      maxWeights: const {},
    );
  }

  final weights = samples.map(_weightsOf).toList();
  final keys = {for (final w in weights) ...w.keys};
  final typical = {
    for (final k in keys) k: _median([for (final w in weights) w[k] ?? 0]),
  }..removeWhere((_, v) => v <= 0);

  final totals = weights.map(AssessmentPattern.total).toList();
  var minI = 0, maxI = 0;
  for (var i = 1; i < totals.length; i++) {
    if (totals[i] < totals[minI]) minI = i;
    if (totals[i] > totals[maxI]) maxI = i;
  }

  final pattern = samples.length == 1
      ? WeightPattern.single
      : _spread(totals) > irregularSpread
          ? WeightPattern.irregular
          : WeightPattern.regular;

  return AssessmentPattern(
    kind: kind,
    pattern: pattern,
    samples: samples,
    typicalWeights: typical,
    minWeights: weights[minI],
    maxWeights: weights[maxI],
  );
}

// ---------------------------------------------------------------------------
// What-if
// ---------------------------------------------------------------------------

/// The course mark if one more assessment were added, scored [percent] in
/// every category it covers, with these category [weights].
double? markWithExtra(CourseReport report, Map<String, double> weights, double percent) {
  final hypothetical = Assessment(
    name: 'Hypothetical',
    marks: [
      for (final e in weights.entries)
        if (e.value > 0)
          CategoryMark(
            categoryKey: e.key,
            status: MarkStatus.counted,
            score: percent / 100 * e.value,
            outOf: e.value,
            weight: e.value,
          ),
    ],
  );
  return courseMark(report.categories, [...report.assessments, hypothetical]);
}

/// The semester average if [course]'s mark became [newMark].
double? averageWith(GradesSnapshot s, Course course, double newMark) {
  final marks = <double>[];
  var found = false;
  for (final c in s.home.courses) {
    if (c.isPlaceholder || !isCurrentCourse(c, s.fetchedAt)) continue;
    if (c.key == course.key) {
      marks.add(newMark);
      found = true;
    } else if (courseMarkOf(c, s.reports[c.key]) case final m?) {
      marks.add(m);
    }
  }
  if (!found) return semesterAverage(s);
  if (marks.isEmpty) return null;
  return marks.reduce((a, b) => a + b) / marks.length;
}

// ---------------------------------------------------------------------------
// Finding a course from what the student typed
// ---------------------------------------------------------------------------

/// Everyday subject words → course code prefixes (Ontario codes).
const _subjectPrefixes = <String, List<String>>{
  'math': ['M'],
  'maths': ['M'],
  'functions': ['MHF', 'MCR', 'MCF'],
  'calculus': ['MCV'],
  'data': ['MDM'],
  'english': ['ENG', 'EWC', 'ETS'],
  'french': ['FSF', 'FEF', 'FIF'],
  'science': ['S'],
  'physics': ['SPH'],
  'chemistry': ['SCH'],
  'chem': ['SCH'],
  'biology': ['SBI'],
  'bio': ['SBI'],
  'history': ['CH'],
  'geography': ['CG'],
  'computer': ['ICS', 'ICD', 'TEJ'],
  'cs': ['ICS'],
  'coding': ['ICS'],
  'business': ['B'],
  'accounting': ['BAF', 'BAT'],
  'art': ['AVI', 'AWQ'],
  'music': ['AMU', 'AMI'],
  'drama': ['ADA'],
  'gym': ['PPL', 'PAF'],
  'phys ed': ['PPL', 'PAF'],
  'health': ['PPL'],
  'philosophy': ['HZT', 'HZB'],
  'law': ['CLN', 'CLU'],
  'economics': ['CIA', 'CIE'],
  'civics': ['CHV'],
  'careers': ['GLC'],
};

sealed class CourseMatch {
  const CourseMatch();
}

class CourseFound extends CourseMatch {
  const CourseFound(this.course);
  final Course course;
}

class CourseAmbiguous extends CourseMatch {
  const CourseAmbiguous(this.candidates);
  final List<Course> candidates;
}

class CourseNotFound extends CourseMatch {
  const CourseNotFound();
}

/// Finds the course the student means: by code ("MHF4U"), name ("advanced
/// functions") or subject word ("math"). Prefers courses running now.
CourseMatch resolveCourse(GradesSnapshot s, String query, {DateTime? now}) {
  final q = query.toLowerCase().trim();
  if (q.isEmpty) return const CourseNotFound();
  final courses = [for (final c in s.home.courses) if (!c.isPlaceholder) c];

  List<Course> pick(bool Function(Course c) test) => [for (final c in courses) if (test(c)) c];

  var matches = pick((c) => c.code.toLowerCase() == q || c.baseCode.toLowerCase() == q);
  if (matches.isEmpty) {
    final compact = q.replaceAll(RegExp(r'[^a-z0-9]'), '');
    if (compact.length >= 3) {
      matches = pick((c) => c.baseCode.toLowerCase().startsWith(compact));
    }
  }
  if (matches.isEmpty) matches = pick((c) => c.name.isNotEmpty && c.name.toLowerCase() == q);
  if (matches.isEmpty) {
    matches = pick((c) => c.name.isNotEmpty && (c.name.toLowerCase().contains(q) || q.contains(c.name.toLowerCase())));
  }
  if (matches.isEmpty) {
    for (final e in _subjectPrefixes.entries) {
      if (RegExp('\\b${RegExp.escape(e.key)}\\b').hasMatch(q)) {
        matches = pick((c) => e.value.any((p) => c.baseCode.toUpperCase().startsWith(p)));
        if (matches.isNotEmpty) break;
      }
    }
  }

  if (matches.isEmpty) return const CourseNotFound();
  if (matches.length == 1) return CourseFound(matches.single);

  // Several: prefer the ones running now, then the ones with marks.
  final at = now ?? s.fetchedAt;
  final current = [for (final c in matches) if (isCurrentCourse(c, at)) c];
  if (current.length == 1) return CourseFound(current.single);
  final pool = current.isNotEmpty ? current : matches;
  final withMarks = [for (final c in pool) if (c.hasReport) c];
  if (withMarks.length == 1) return CourseFound(withMarks.single);
  return CourseAmbiguous(pool);
}

/// Words in course names too generic to identify a course on their own.
const _genericNameWords = {
  'grade', 'introduction', 'studies', 'world', 'general', 'applied', 'academic', 'university', 'college',
  'canadian', 'international', 'foundations', 'topics', 'issues', 'questions', 'theories', 'skills', 'their',
  'society', 'today', 'perspectives', 'principles', 'workplace', 'preparation', 'learning',
};

/// The courses a whole question mentions: by code ("MHF4U"), full name,
/// a distinctive word of the name ("functions", "physics") or a subject
/// word ("math"). Courses running now win over others.
List<Course> coursesMentioned(GradesSnapshot s, String question, {DateTime? now}) {
  final q = question.toLowerCase();
  final courses = [for (final c in s.home.courses) if (!c.isPlaceholder) c];
  bool hasWord(String w) => RegExp('\\b${RegExp.escape(w)}\\b').hasMatch(q);

  final found = <Course>{};
  for (final c in courses) {
    final base = c.baseCode.toLowerCase();
    final short = base.length > 5 ? base.substring(0, 5) : base;
    if (short.length >= 3 && RegExp('\\b${RegExp.escape(short)}').hasMatch(q)) found.add(c);
    final name = c.name.toLowerCase().trim();
    if (name.isEmpty) continue;
    if (q.contains(name)) found.add(c);
    for (final w in name.split(RegExp(r'[^a-z]+'))) {
      if (w.length >= 5 && !_genericNameWords.contains(w) && hasWord(w)) found.add(c);
    }
  }
  if (found.isEmpty) {
    for (final e in _subjectPrefixes.entries) {
      if (hasWord(e.key)) {
        found.addAll(courses.where((c) => e.value.any((p) => c.baseCode.toUpperCase().startsWith(p))));
      }
    }
  }
  final at = now ?? s.fetchedAt;
  final current = [for (final c in found) if (isCurrentCourse(c, at)) c];
  return current.isNotEmpty ? current : found.toList();
}
