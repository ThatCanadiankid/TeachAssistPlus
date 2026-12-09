/// The tools the assistant can call. The model decides which to use; the
/// numbers always come from here (the model is told never to do maths).
///
/// Tool results are small JSON maps. Where a question can't be answered
/// with certainty (irregular test weights, hidden marks, an ambiguous course
/// name), the result says so explicitly and tells the model what to do:
/// ask the student, or give a range and say it's uncertain.
library;

import '../data/changes.dart' show courseMarkOf;
import '../data/settings_store.dart';
import '../data/stats.dart';
import '../ta/grade_math.dart';
import '../ta/models.dart';
import 'insights.dart';
import 'memory.dart';

/// A tool as the model sees it: name, description, JSON-schema parameters.
class ToolSpec {
  const ToolSpec(this.name, this.description, this.parameters);
  final String name;
  final String description;
  final Map<String, Object?> parameters;
}

/// One tool call's outcome: the JSON for the model, and a short line for
/// the chat screen ("Looked at your Advanced Functions tests").
class ToolOutcome {
  const ToolOutcome(this.result, this.step, {this.isError = false});
  final Map<String, Object?> result;
  final String step;

  /// The tool itself failed (not "the answer is uncertain").
  final bool isError;
}

const _courseParam = {
  'type': 'string',
  'description': 'The course, as the student said it: a code like MHF4U, a name, or a subject like "math".',
};

const toolSpecs = <ToolSpec>[
  ToolSpec(
    'get_overview',
    'All of the student\'s courses with current marks, plus semester average and goals.',
    {'type': 'object', 'properties': <String, Object?>{}},
  ),
  ToolSpec(
    'get_course',
    'Details of one course: category weights and averages, and its assessments with marks and weights.',
    {
      'type': 'object',
      'properties': {'course': _courseParam},
      'required': ['course'],
    },
  ),
  ToolSpec(
    'what_if',
    'Course mark and semester average if the student gets certain scores on their next assessment. '
        'Uses how much past assessments of that kind were worth, unless weights are given. '
        'Use for questions like "how much could my next test pull up my grade".',
    {
      'type': 'object',
      'properties': {
        'course': _courseParam,
        'kind': {
          'type': 'string',
          'enum': ['test', 'quiz', 'lab', 'assignment', 'other'],
          'description': 'Kind of the next assessment. Default: test.',
        },
        'scores': {
          'type': 'array',
          'items': {'type': 'number'},
          'description': 'Percent scores to try, e.g. [100, 80, 60]. Default: 100, 90, 80, 70, 60, 50.',
        },
        'total_weight_percent': {
          'type': 'number',
          'description': 'Only if the student says how much it is worth: the assessment\'s share of the term work in percent.',
        },
      },
      'required': ['course'],
    },
  ),
  ToolSpec(
    'needed_on_final',
    'The mark needed on the final exam/culminating to finish the course with a target mark.',
    {
      'type': 'object',
      'properties': {
        'course': _courseParam,
        'target': {'type': 'number', 'description': 'Target final course mark in percent.'},
        'participation': {
          'type': 'number',
          'description': 'Expected participation mark in percent, if the course has a participation category and the student said.',
        },
      },
      'required': ['course', 'target'],
    },
  ),
  ToolSpec(
    'remember',
    'Save a short lasting fact about the student for future chats (e.g. "Chemistry tests are usually worth about 25%", '
        '"Wants to get into engineering"). Never save marks, passwords or anything sensitive.',
    {
      'type': 'object',
      'properties': {
        'fact': {'type': 'string', 'description': 'The fact, in one short sentence.'},
      },
      'required': ['fact'],
    },
  ),
  ToolSpec(
    'forget',
    'Delete a saved fact by its id when the student asks you to forget it or it is no longer true.',
    {
      'type': 'object',
      'properties': {
        'id': {'type': 'string', 'description': 'The fact id, shown as [id] in the memory list.'},
      },
      'required': ['id'],
    },
  ),
];

String _pct(double? v) => v == null ? 'n/a' : '${v.toStringAsFixed(1)}%';
double _round1(double v) => (v * 10).round() / 10;

class Toolbox {
  Toolbox({
    required this.snapshot,
    required this.settings,
    required this.memory,
    DateTime Function()? clock,
  }) : _now = clock ?? DateTime.now;

  final GradesSnapshot? Function() snapshot;
  final AppSettings Function() settings;
  final AssistantMemory memory;
  final DateTime Function() _now;

  Future<ToolOutcome> run(String name, Map<String, Object?> args) async {
    try {
      return switch (name) {
        'get_overview' => _overview(),
        'get_course' => _withCourse(args, 'Looked at', _course),
        'what_if' => _withCourse(args, 'Worked out what-ifs for', (c, r) => _whatIf(c, r, args)),
        'needed_on_final' => _withCourse(args, 'Worked out the final exam for', (c, r) => _neededOnFinal(c, r, args)),
        'remember' => await _remember(args),
        'forget' => await _forget(args),
        _ => ToolOutcome({'error': 'Unknown tool "$name".'}, 'Tried an unknown tool', isError: true),
      };
    } catch (e) {
      return ToolOutcome({'error': 'The tool failed: $e'}, 'Something went wrong with $name', isError: true);
    }
  }

  // -------------------------------------------------------------------------

  ToolOutcome _overview() {
    final s = snapshot();
    if (s == null) {
      return const ToolOutcome({'error': 'No marks loaded yet. Ask the student to refresh.'}, 'Checked your marks');
    }
    final now = _now();
    final goals = settings().courseGoals;
    return ToolOutcome({
      'updated': s.fetchedAt.toIso8601String(),
      'semester_average': semesterAverage(s, at: now) == null ? null : _round1(semesterAverage(s, at: now)!),
      'average_goal': settings().averageGoal,
      'courses': [
        for (final c in s.home.courses)
          if (!c.isPlaceholder)
            {
              'code': c.code,
              'name': c.displayName,
              'mark': _markText(c, s.reports[c.key]),
              if (c.midtermMark != null) 'midterm': c.midtermMark,
              if (c.finalMark != null) 'final': c.finalMark,
              if (goals[c.key] != null) 'goal': goals[c.key],
              'status': c.startDate != null && c.startDate!.isAfter(now)
                  ? 'upcoming'
                  : c.endDate != null && c.endDate!.isBefore(now)
                      ? 'finished'
                      : 'current',
            },
      ],
    }, 'Checked all your courses');
  }

  String _markText(Course c, CourseReport? r) {
    final m = courseMarkOf(c, r);
    final text = c.currentMarkText ?? r?.reportedMarkText;
    if (looksLikeLevel(text)) return '$text (teacher reports levels)';
    if (m != null) return _pct(m);
    return 'hidden by teacher';
  }

  ToolOutcome _withCourse(
    Map<String, Object?> args,
    String verb,
    ToolOutcome Function(Course course, CourseReport? report) body,
  ) {
    final s = snapshot();
    if (s == null) {
      return const ToolOutcome({'error': 'No marks loaded yet. Ask the student to refresh.'}, 'Checked your marks');
    }
    final query = '${args['course'] ?? ''}';
    return switch (resolveCourse(s, query, now: _now())) {
      CourseFound(:final course) => () {
          final outcome = body(course, s.reports[course.key]);
          return ToolOutcome(outcome.result, '$verb ${course.displayName}');
        }(),
      CourseAmbiguous(:final candidates) => ToolOutcome({
          'error': 'ambiguous_course',
          'instruction': 'Ask the student which of these courses they mean.',
          'candidates': [for (final c in candidates) '${c.code} ${c.displayName}'],
        }, 'Found more than one course matching "$query"'),
      CourseNotFound() => ToolOutcome({
          'error': 'course_not_found',
          'instruction': 'Tell the student you could not find that course and list their courses.',
          'courses': [for (final c in s.home.courses) if (!c.isPlaceholder) '${c.code} ${c.displayName}'],
        }, 'Couldn\'t find "$query"'),
    };
  }

  /// Why a course can't be calculated, or null when it can.
  Map<String, Object?>? _unavailable(Course course, CourseReport? report) {
    if (report == null) {
      return {
        'error': 'marks_hidden',
        'instruction': 'The teacher has not made marks visible for this course, so nothing can be calculated. Say so.',
      };
    }
    if (report.isOverallExpectations) {
      return {
        'error': 'no_category_weights',
        'instruction': 'This course is marked by overall expectations without category weights, so what-ifs '
            'can\'t be calculated reliably. Say so; you can describe the expectation marks instead.',
        'expectations': [
          for (final e in report.expectations) {'code': e.code, 'mark': e.percent},
        ],
      };
    }
    if (report.categories.every((c) => (c.weight ?? 0) <= 0)) {
      return {
        'error': 'no_category_weights',
        'instruction': 'TeachAssist does not show category weights for this course, so the result would be a guess. Say so.',
      };
    }
    return null;
  }

  ToolOutcome _course(Course course, CourseReport? report) {
    final na = _unavailable(course, report);
    if (na != null && report == null) return ToolOutcome({'course': course.code, ...na}, '');
    final r = report!;
    final assessments = r.assessments.reversed.take(15).toList().reversed;
    return ToolOutcome({
      'course': '${course.code} ${course.displayName}',
      'mark': _markText(course, r),
      if (looksLikeLevel(course.currentMarkText ?? r.reportedMarkText))
        'note': 'The teacher shows levels; percentages are calculated from the marks and are approximate.',
      'categories': [
        for (final c in r.categories)
          {
            'key': c.key,
            'name': c.name,
            'weight_percent': c.weight == null ? null : _round1(c.weight! * 100),
            'average': categoryAverage(r.assessments, c.key) == null
                ? null
                : _round1(categoryAverage(r.assessments, c.key)!),
          },
      ],
      'assessments_oldest_first': [
        for (final a in assessments)
          {
            'name': a.name,
            'kind': kindOf(a.name).name,
            if (a.isPending) 'status': 'not marked yet',
            'marks': {
              for (final m in a.marks)
                m.categoryKey: m.status == MarkStatus.counted && m.percent != null
                    ? '${m.percent!.round()}% (weight ${m.weight})'
                    : m.status == MarkStatus.noMark
                        ? 'no mark'
                        : 'not marked (weight ${m.weight})',
            },
            if (a.feedback != null) 'feedback': a.feedback,
          },
      ],
      if (r.assessments.length > 15) 'note_more': '${r.assessments.length - 15} older assessments not shown.',
    }, '');
  }

  ToolOutcome _whatIf(Course course, CourseReport? report, Map<String, Object?> args) {
    final na = _unavailable(course, report);
    if (na != null) return ToolOutcome({'course': course.code, ...na}, '');
    final r = report!;
    final s = snapshot()!;
    final current = courseMark(r.categories, r.assessments);
    final kind = parseKind('${args['kind'] ?? 'test'}') ?? AssessmentKind.test;
    final scores = [
      for (final v in (args['scores'] as List?) ?? const [100, 90, 80, 70, 60, 50])
        if (v is num) v.toDouble().clamp(0, 100).toDouble(),
    ];
    final pattern = assessmentPattern(r, kind);
    final statedShare = (args['total_weight_percent'] as num?)?.toDouble();

    List<Map<String, Object?>> rows(Map<String, double> weights) => [
          for (final sc in scores)
            if (markWithExtra(r, weights, sc) case final m?)
              {
                'score': sc,
                'course_mark': _round1(m),
                'change': _round1(m - (current ?? m)),
                if (averageWith(s, course, m) case final avg?) 'semester_average': _round1(avg),
              },
        ];

    final base = {
      'course': '${course.code} ${course.displayName}',
      'current_mark': current == null ? null : _round1(current),
      'current_semester_average': semesterAverage(s, at: _now()) == null ? null : _round1(semesterAverage(s, at: _now())!),
    };

    // The student told us how much it's worth: spread that share over the
    // categories this kind of assessment usually covers (or K/T/C/A).
    if (statedShare != null) {
      final weights = _weightsForShare(r, pattern, statedShare);
      return ToolOutcome({
        ...base,
        'assumption': 'Worth $statedShare% of term work, as the student said.',
        'results': rows(weights),
      }, '');
    }

    final sampleNames = [for (final a in pattern.samples) a.name];
    switch (pattern.pattern) {
      case WeightPattern.none:
        return ToolOutcome({
          ...base,
          'pattern': 'no_history',
          'instruction': 'There are no marked ${kind.name}s in this course yet, so its weight is unknown. '
              'Ask the student how much the ${kind.name} is worth (or which categories). If they don\'t know, '
              'say you can\'t give a reliable answer.',
          'other_kinds_available': [
            for (final k in AssessmentKind.values)
              if (k != kind && assessmentPattern(r, k).samples.isNotEmpty) k.name,
          ],
        }, '');
      case WeightPattern.irregular:
        return ToolOutcome({
          ...base,
          'pattern': 'irregular',
          'instruction': 'Past ${kind.name}s in this course had very different weights, so the result depends on '
              'how much the next one is worth. Ask the student if they know its weight. If they don\'t, give the '
              'range between the lightest and heaviest case and say clearly it is uncertain.',
          'past_examples': sampleNames,
          'if_like_lightest_past': rows(pattern.minWeights),
          'if_like_heaviest_past': rows(pattern.maxWeights),
        }, '');
      case WeightPattern.single:
        return ToolOutcome({
          ...base,
          'pattern': 'one_example',
          'instruction': 'Only one past ${kind.name} to go on, so mention the estimate assumes the next one is '
              'weighted like "${sampleNames.single}".',
          'results': rows(pattern.typicalWeights),
        }, '');
      case WeightPattern.regular:
        return ToolOutcome({
          ...base,
          'pattern': 'regular',
          'assumption': 'Weighted like a typical past ${kind.name} (${sampleNames.length} examples).',
          'results': rows(pattern.typicalWeights),
        }, '');
    }
  }

  /// Category weights for an assessment worth [share]% of the term work.
  Map<String, double> _weightsForShare(CourseReport r, AssessmentPattern pattern, double share) {
    // Which categories, in what proportion: the usual ones for this kind,
    // else the four achievement categories evenly.
    var mix = pattern.typicalWeights;
    if (mix.isEmpty) {
      mix = {
        for (final c in r.categories)
          if (const {'K', 'T', 'C', 'A'}.contains(c.key) && (c.weight ?? 0) > 0) c.key: 1.0,
      };
    }
    final mixTotal = AssessmentPattern.total(mix);
    // Existing weight in each category, so the new assessment ends up being
    // `share` percent of all term work.
    final termWeight = r.assessments
        .expand((a) => a.marks)
        .where((m) => m.countsTowardMark && mix.containsKey(m.categoryKey))
        .fold(0.0, (t, m) => t + m.weight);
    final total = share >= 100 ? termWeight : termWeight * share / (100 - share);
    return {for (final e in mix.entries) e.key: total * e.value / mixTotal};
  }

  ToolOutcome _neededOnFinal(Course course, CourseReport? report, Map<String, Object?> args) {
    final na = _unavailable(course, report);
    if (na != null) return ToolOutcome({'course': course.code, ...na}, '');
    final r = report!;
    final target = (args['target'] as num?)?.toDouble();
    if (target == null) {
      return const ToolOutcome({'error': 'Ask the student what final mark they are aiming for.'}, '');
    }
    final cats = categoryOutlook(r);
    var finals = defaultFinalKeys(cats);
    if (finals.isEmpty) {
      final marked = [for (final c in cats) if (c.isFinalCandidate) c.category.name];
      return ToolOutcome({
        'course': course.code,
        'error': 'no_unmarked_final',
        'instruction': marked.isEmpty
            ? 'This course has no final/culminating category in TeachAssist. Say so.'
            : 'The final (${marked.join(', ')}) already has marks, so the result is mostly decided. Say so.',
      }, '');
    }
    final participation = (args['participation'] as num?)?.toDouble();
    final expected = <String, double>{
      for (final c in cats)
        if (!finals.contains(c.key) && c.isParticipation) c.key: participation ?? c.average ?? 100,
    };
    final needed = neededOnFinal(cats, finalKeys: finals, target: target, expected: expected);
    final finalShare = cats.where((c) => finals.contains(c.key)).fold(0.0, (t, c) => t + c.weight) /
        cats.fold(0.0, (t, c) => t + c.weight) *
        100;
    return ToolOutcome({
      'course': '${course.code} ${course.displayName}',
      'target': target,
      'final_is_worth_percent': _round1(finalShare),
      'needed_on_final': needed == null ? null : _round1(needed),
      if (needed != null && needed > 100) 'verdict': 'not reachable even with 100%',
      if (needed != null && needed <= 0) 'verdict': 'already guaranteed',
      if (expected.isNotEmpty)
        'participation_assumed': {for (final e in expected.entries) e.key: _round1(e.value)},
      'if_final_score': {
        for (final f in const [100.0, 90.0, 80.0, 70.0, 60.0])
          '${f.round()}%': _round1(projectedCourseMark(cats, finalKeys: finals, finalMark: f, expected: expected)!),
      },
    }, '');
  }

  Future<ToolOutcome> _remember(Map<String, Object?> args) async {
    final fact = await memory.remember('${args['fact'] ?? ''}', now: _now());
    return ToolOutcome(
      fact == null ? {'saved': false, 'reason': 'Empty or already saved.'} : {'saved': true, 'id': fact.id},
      'Saved a note to memory',
    );
  }

  Future<ToolOutcome> _forget(Map<String, Object?> args) async {
    final ok = await memory.forget('${args['id'] ?? ''}');
    return ToolOutcome({'deleted': ok}, ok ? 'Forgot a note' : 'Couldn\'t find that note');
  }
}
