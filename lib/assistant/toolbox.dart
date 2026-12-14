/// The tools the assistant can call. The model decides which to use; the
/// numbers always come from here (the model is told never to do maths).
///
/// Tool results are small JSON maps. Where a question can't be answered
/// with certainty (irregular test weights, hidden marks, an ambiguous course
/// name), the result says so explicitly and tells the model what to do:
/// ask the student, or give a range and say it's uncertain.
library;

import 'dart:math' as math;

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
    'Course mark and semester average if the student gets certain scores on their next assessment, or on a '
        'specific listed assessment that isn\'t marked yet. Uses how much past assessments of that kind were worth, '
        'unless weights are given. Use for questions like "how much could my next test pull up my grade" or '
        '"what if my Hamlet thesis gets 85".',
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
          'description': 'Only if the student says how much of their mark it is worth, as a percentage '
              '(e.g. "worth 15% of my mark" → 15).',
        },
        'assessment': {
          'type': 'string',
          'description': 'Only if the student names a specific assessment listed in the course (e.g. "Hamlet thesis"): '
              'its name. If it isn\'t marked yet, its real weights are used; if it is, the score replaces its mark.',
        },
        'teachassist_weight': {
          'type': 'number',
          'description': 'Only if the student gives the weight number TeachAssist shows (summed over categories, '
              'e.g. "it\'s weighted 50 like the others" → 50). This is NOT a percentage.',
        },
      },
      'required': ['course'],
    },
  ),
  ToolSpec(
    'explain_weights',
    'Explains what TeachAssist\'s weight numbers mean in a course and how much each assessment and each kind '
        '(test, quiz...) really counts toward the mark. Use for any question about weights or "how much is it worth".',
    {
      'type': 'object',
      'properties': {'course': _courseParam},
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
String _p1(num v) => '${v.toStringAsFixed(1)}%';

/// "My ungraded assignment" and the like: one that's listed but not marked.
final ungradedWords = RegExp(r'\b(ungraded|unmarked|not (yet )?(been )?(marked|graded)|pending|missing)\b');

String _num(num v) => v % 1 == 0 ? '${v.toInt()}' : v.toStringAsFixed(1);

/// A score or target as the student would say it: "100%", "87.5%".
String _p0(num v) => v % 1 == 0 ? '${v.toInt()}%' : '${v.toStringAsFixed(1)}%';

/// A number from a tool argument. Small models sometimes send "90%" or
/// "90" instead of 90.
double? numArg(Object? v) {
  if (v is num) return v.toDouble();
  if (v is String) {
    final m = RegExp(r'-?\d+(\.\d+)?').firstMatch(v);
    return m == null ? null : double.parse(m.group(0)!);
  }
  return null;
}

/// A list of scores from a tool argument: [100, 90], 100, "100, 90" or
/// ["100%"].
List<double>? scoresArg(Object? v) {
  if (v == null) return null;
  final Iterable<Object?> items = switch (v) {
    List() => v,
    String() => RegExp(r'\d+(\.\d+)?').allMatches(v).map((m) => m.group(0)),
    _ => [v],
  };
  final out = [
    for (final i in items)
      if (numArg(i) case final n?) n.clamp(0, 100).toDouble(),
  ];
  return out.isEmpty ? null : out;
}

/// "up 1.7", "down 0.4" or "no change".
String _change(num d) => d.abs() < 0.05 ? 'no change' : d > 0 ? 'up ${d.toStringAsFixed(1)}' : 'down ${(-d).toStringAsFixed(1)}';

String _noun(AssessmentKind k) => k == AssessmentKind.other ? 'assessment' : k.name;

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
        'explain_weights' => _withCourse(args, 'Worked out how weights count in', _explainWeights),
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
    final avg = semesterAverage(s, at: now);
    final goal = settings().averageGoal;
    String toGo(double mark, double target) =>
        mark >= target ? 'reached' : '${(target - mark).toStringAsFixed(1)} to go';
    final current = [
      for (final c in s.home.courses)
        if (!c.isPlaceholder && isCurrentCourse(c, now)) c,
    ];
    final courseText = [
      for (final c in current)
        if (courseMarkOf(c, s.reports[c.key]) case final m?)
          '${c.displayName} ${looksLikeLevel(c.currentMarkText) ? c.currentMarkText : _p1(_round1(m))}'
              '${goals[c.key] == null ? '' : ' (goal ${_p0(goals[c.key]!)}, ${toGo(m, goals[c.key]!)})'}',
    ].join(', ');
    final answer = avg == null
        ? null
        : 'Your semester average is ${_p1(_round1(avg))}'
            '${goal == null ? '' : avg >= goal ? ', so you\'ve reached your ${_p0(goal)} goal' : '. Your goal is ${_p0(goal)}, so you\'re ${(goal - avg).toStringAsFixed(1)} away'}.'
            '${courseText.isEmpty ? '' : ' Your courses: $courseText.'}';
    return ToolOutcome({
      'answer': ?answer,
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
          'answer': 'Which course do you mean: ${candidates.map((c) => c.displayName).join(' or ')}?',
          'instruction': 'Ask the student which of these courses they mean.',
          'candidates': [for (final c in candidates) '${c.code} ${c.displayName}'],
        }, 'Found more than one course matching "$query"'),
      CourseNotFound() => ToolOutcome({
          'error': 'course_not_found',
          'answer': 'I couldn\'t find that course. Your courses are '
              '${[for (final c in s.home.courses) if (!c.isPlaceholder) c.displayName].join(', ')}.',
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
        'answer': 'Your teacher hasn\'t made marks visible in ${course.displayName} yet, so I can\'t work that out.',
        'instruction': 'The teacher has not made marks visible for this course, so nothing can be calculated. Say so.',
      };
    }
    if (report.isOverallExpectations) {
      return {
        'error': 'no_category_weights',
        'answer': '${course.displayName} is marked by overall expectations without category weights, so I can\'t '
            'work out what-ifs for it.',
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
        'answer': 'TeachAssist doesn\'t show category weights for ${course.displayName}, so any answer would be a guess.',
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
    final catText = [
      for (final c in r.categories)
        if (categoryAverage(r.assessments, c.key) case final avg?) '${c.name} ${_p1(_round1(avg))}',
    ].join(', ');
    final waiting = [for (final a in r.assessments) if (a.isPending) a.name];
    final goal = settings().courseGoals[course.key];
    final m = courseMarkOf(course, r);
    final answer = 'Your ${course.displayName} mark is ${_markText(course, r)}'
        '${goal != null && m != null ? ' (goal ${_p0(goal)}: ${m >= goal ? 'reached' : '${(goal - m).toStringAsFixed(1)} to go'})' : ''}.'
        '${catText.isEmpty ? '' : ' By category: $catText.'}'
        '${waiting.isEmpty ? '' : ' Not marked yet: ${waiting.join(', ')}.'}';
    return ToolOutcome({
      'course': '${course.code} ${course.displayName}',
      'answer': answer,
      'mark': _markText(course, r),
      if (looksLikeLevel(course.currentMarkText ?? r.reportedMarkText))
        'note': 'The teacher shows levels; percentages are calculated from the marks and are approximate.',
      'weights_note': 'TeachAssist weights are points within each category, not percentages. counts_for is how '
          'much each assessment really counts toward the current mark.',
      if (r.assessments.any((a) => a.isPending))
        'not_marked_yet': [for (final a in r.assessments) if (a.isPending) a.name],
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
            if (weightsOf(a).isNotEmpty)
              'counts_for': '${_round1(shareOfMark(r, weightsOf(a), included: true) * 100)}% of the current mark',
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
    final scores = scoresArg(args['scores']) ?? const [100.0, 90.0, 80.0, 70.0, 60.0, 50.0];
    final pattern = assessmentPattern(r, kind);
    final statedShare = numArg(args['total_weight_percent']);
    final taWeight = numArg(args['teachassist_weight']);
    final name = course.displayName;
    final noun = _noun(kind);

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

    final semAvg = semesterAverage(s, at: _now());
    final base = {
      'course': '${course.code} ${course.displayName}',
      'current_mark': current == null ? null : _round1(current),
      'current_semester_average': semAvg == null ? null : _round1(semAvg),
    };
    String answer(List<Map<String, Object?>> results, Map<String, double> weights, String assumption) =>
        _whatIfAnswer(name, noun, current, semAvg, results, assumption, _round1(shareOfMark(r, weights) * 100))!;
    final mix = pattern.typicalWeights.isNotEmpty ? pattern.typicalWeights : overallMix(r);

    // A specific assessment: its own weights, filled in or replaced.
    final named = '${args['assessment'] ?? ''}'.trim();
    if (named.isNotEmpty) return _whatIfAssessment(course, r, named, scores, base, semAvg, current);

    // The student gave TeachAssist's own weight number: spread it across the
    // categories like a usual one of this kind.
    if (taWeight != null && taWeight > 0 && mix.isNotEmpty) {
      final mixTotal = AssessmentPattern.total(mix);
      final weights = {for (final e in mix.entries) e.key: e.value * taWeight / mixTotal};
      final results = rows(weights);
      return ToolOutcome({
        ...base,
        'assumption': 'TeachAssist weight ${_num(taWeight)} in total, split across categories like past ${noun}s.',
        'next_counts_for_percent_of_mark': _round1(shareOfMark(r, weights) * 100),
        'results': results,
        'answer': answer(results, weights, 'its TeachAssist weight is ${_num(taWeight)}, split like your past ${noun}s'),
      }, '');
    }

    // The student told us how much it's worth: spread that share over the
    // categories this kind of assessment usually covers (or K/T/C/A).
    if (statedShare != null && statedShare > 0) {
      final weights = weightsForShare(r, mix, statedShare);
      final results = rows(weights);
      return ToolOutcome({
        ...base,
        'assumption': 'Counts for ${_p0(statedShare)} of the mark, as the student said.',
        'results': results,
        'answer': answer(results, weights, 'it counts for ${_p0(statedShare)} of your mark'),
      }, '');
    }

    final sampleNames = [for (final a in pattern.samples) a.name];
    switch (pattern.pattern) {
      case WeightPattern.none:
        return ToolOutcome({
          ...base,
          'pattern': 'no_history',
          'answer': 'There are no marked ${noun}s in $name yet, so I can\'t tell how much the next one would count. '
              'Do you know how much it\'s worth?',
          'instruction': 'There are no marked ${kind.name}s in this course yet, so its weight is unknown. '
              'Ask the student how much the ${kind.name} is worth (or which categories). If they don\'t know, '
              'say you can\'t give a reliable answer.',
          'other_kinds_available': [
            for (final k in AssessmentKind.values)
              if (k != kind && assessmentPattern(r, k).samples.isNotEmpty) k.name,
          ],
        }, '');
      case WeightPattern.irregular:
        final light = rows(pattern.minWeights);
        final heavy = rows(pattern.maxWeights);
        return ToolOutcome({
          ...base,
          'pattern': 'irregular',
          'answer': 'Your past ${noun}s in $name were weighted very differently, so this depends on how much the next '
              'one is worth. ${_rangeText(light, heavy, current)} Do you know how much it\'s worth?',
          'instruction': 'Past ${kind.name}s in this course had very different weights, so the result depends on '
              'how much the next one is worth. Ask the student if they know its weight. If they don\'t, give the '
              'range between the lightest and heaviest case and say clearly it is uncertain.',
          'past_examples': sampleNames,
          'if_like_lightest_past': light,
          'if_like_heaviest_past': heavy,
        }, '');
      case WeightPattern.single:
        final results = rows(pattern.typicalWeights);
        return ToolOutcome({
          ...base,
          'pattern': 'one_example',
          'instruction': 'Only one past ${kind.name} to go on, so mention the estimate assumes the next one is '
              'weighted like "${sampleNames.single}".',
          'next_counts_for_percent_of_mark': _round1(shareOfMark(r, pattern.typicalWeights) * 100),
          'results': results,
          'answer': answer(results, pattern.typicalWeights, 'it\'s weighted like "${sampleNames.single}", your only past $noun'),
        }, '');
      case WeightPattern.regular:
        final results = rows(pattern.typicalWeights);
        return ToolOutcome({
          ...base,
          'pattern': 'regular',
          'assumption': 'Weighted like a typical past ${kind.name} (${sampleNames.length} examples).',
          'next_counts_for_percent_of_mark': _round1(shareOfMark(r, pattern.typicalWeights) * 100),
          'results': results,
          'answer': answer(results, pattern.typicalWeights, 'it\'s weighted like your past ${noun}s'),
        }, '');
    }
  }

  ToolOutcome _whatIfAssessment(
    Course course,
    CourseReport r,
    String named,
    List<double> scores,
    Map<String, Object?> base,
    double? semAvg,
    double? current,
  ) {
    final s = snapshot()!;
    final lower = named.toLowerCase();
    final exact = [for (final a in r.assessments) if (a.name.toLowerCase() == lower) a];
    final contains = [for (final a in r.assessments) if (a.name.toLowerCase().contains(lower)) a];
    // "my ungraded assignment": the one that isn't marked yet, if there's
    // just one (of that kind, when a kind is named).
    final notMarked = [for (final a in r.assessments) if (a.isPending) a];
    Assessment? unmarked;
    if (ungradedWords.hasMatch(lower)) {
      final kind = parseKind(RegExp(r'\b(test|quiz|lab|assignment|project|essay)\b').firstMatch(lower)?.group(1));
      // "Assignment" is what students call most things, so it doesn't narrow.
      final narrow = kind != null && kind != AssessmentKind.assignment;
      final ofKind = [for (final a in notMarked) if (!narrow || kindOf(a.name) == kind) a];
      unmarked = ofKind.length == 1 ? ofKind.single : null;
    }
    final target = exact.length == 1
        ? exact.single
        : contains.length == 1
            ? contains.single
            : unmarked ?? findAssessment(s, named, courses: [course])?.assessment;
    if (target == null) {
      return ToolOutcome({
        ...base,
        'error': 'assessment_not_found',
        'answer': notMarked.isEmpty
            ? 'Which assessment in ${course.displayName} do you mean? Nothing there is waiting for a mark right now.'
            : 'Which one do you mean? Not marked yet in ${course.displayName}: ${notMarked.map((a) => a.name).join(', ')}.',
        'instruction': 'Couldn\'t tell which assessment "$named" is. Ask the student which one they mean.',
        'not_marked_yet': [for (final a in r.assessments) if (a.isPending) a.name],
        'all_assessments': [for (final a in r.assessments) a.name],
      }, '');
    }
    final weights = plannedWeightsOf(target);
    if (weights.isEmpty) {
      return ToolOutcome({
        ...base,
        'error': 'no_weight',
        'instruction': '"${target.name}" has no weight in TeachAssist, so it doesn\'t change the mark. Say so.',
      }, '');
    }
    final pending = target.isPending;
    final before = currentPercentOf(target);
    final rows = [
      for (final sc in scores)
        if (markWithScore(r, target, sc) case final m?)
          {
            'score': sc,
            'course_mark': _round1(m),
            'change': _round1(m - (current ?? m)),
            if (averageWith(s, course, m) case final avg?) 'semester_average': _round1(avg),
          },
    ];
    final countsFor = _round1(shareOfMark(r, weights, included: !pending) * 100);
    final cats = {for (final c in r.categories) c.key: c.name};
    final weightText = [for (final e in weights.entries) '${cats[e.key] ?? e.key} ${_num(e.value)}'].join(', ');
    final name = course.displayName;
    final what = pending
        ? 'It isn\'t marked yet. Its TeachAssist weights are $weightText, so it will count for about '
            '${_p1(countsFor)} of your mark.'
        : 'It\'s marked now (${before == null ? '?' : _p1(_round1(before))}); its weights are $weightText, so it '
            'counts for about ${_p1(countsFor)} of your mark.';
    String avgPart(Map<String, Object?> row) {
      final a = row['semester_average'] as num?;
      if (a == null || semAvg == null) return '';
      if ((a - (row['course_mark']! as num)).abs() < 0.05 || (a - _round1(semAvg)).abs() < 0.05) return '';
      return ', and your semester average ${pending ? 'from ${_p1(_round1(semAvg))} to' : 'would be'} ${_p1(a)}';
    }

    final String answer;
    if (rows.length == 1) {
      final row = rows.single;
      final mark = _p1(row['course_mark']! as num);
      final change = _change(row['change']! as num);
      answer = pending
          ? 'If you get ${_p0(row['score']! as num)} on "${target.name}", your $name mark would go'
              '${current == null ? '' : ' from ${_p1(_round1(current))}'} to $mark ($change)${avgPart(row)}. $what'
          : 'If you had gotten ${_p0(row['score']! as num)} on "${target.name}", your $name mark would be $mark '
              '${current == null ? '' : 'instead of ${_p1(_round1(current))} '}($change)${avgPart(row)}. $what';
    } else {
      final list = [
        for (final row in rows)
          '${_p0(row['score']! as num)} → ${_p1(row['course_mark']! as num)} (${_change(row['change']! as num)})',
      ].join(', ');
      answer = 'Your $name mark is ${current == null ? 'not shown' : _p1(_round1(current))}. On "${target.name}": $list. $what';
    }
    return ToolOutcome({
      ...base,
      'assessment': target.name,
      'status': pending ? 'not marked yet' : 'marked',
      if (before != null) 'its_current_score': _round1(before),
      'weights': weights,
      'counts_for_percent_of_mark': countsFor,
      'results': rows,
      'answer': answer,
    }, '');
  }

  /// A ready-to-say answer, so even a small model has the right numbers.
  String? _whatIfAnswer(
    String name,
    String noun,
    double? current,
    double? semAvg,
    List<Map<String, Object?>> rows,
    String assumption,
    double countsFor,
  ) {
    if (rows.isEmpty) return null;
    String avgPart(Map<String, Object?> r, {bool short = false}) {
      final a = r['semester_average'] as num?;
      if (a == null || semAvg == null || (a - (r['course_mark']! as num)).abs() < 0.05) return '';
      if (!short && (a - _round1(semAvg)).abs() < 0.05) return '';
      return short ? '; average ${_p1(a)}' : ', and your semester average from ${_p1(_round1(semAvg))} to ${_p1(a)}';
    }

    final why = ' This assumes $assumption, so it counts for about ${_p1(countsFor)} of your mark.';
    if (rows.length == 1) {
      final r = rows.single;
      final from = current == null ? '' : ' from ${_p1(_round1(current))}';
      return 'If you get ${_p0(r['score']! as num)} on your next $noun in $name, your mark would go$from to '
          '${_p1(r['course_mark']! as num)} (${_change(r['change']! as num)})${avgPart(r)}.$why';
    }
    final list = [
      for (final r in rows)
        '${_p0(r['score']! as num)} → ${_p1(r['course_mark']! as num)} (${_change(r['change']! as num)}${avgPart(r, short: true)})',
    ].join(', ');
    final avg = semAvg == null ? '' : ' (semester average ${_p1(_round1(semAvg))})';
    return 'Your $name mark is ${current == null ? 'not shown' : _p1(_round1(current))}$avg. On your next $noun: $list.$why';
  }

  String _rangeText(List<Map<String, Object?>> light, List<Map<String, Object?>> heavy, double? current) {
    if (light.isEmpty || heavy.isEmpty) return '';
    final parts = <String>[];
    for (var i = 0; i < light.length && i < heavy.length; i++) {
      final a = light[i]['course_mark']! as num;
      final b = heavy[i]['course_mark']! as num;
      final lo = a < b ? a : b;
      final hi = a < b ? b : a;
      parts.add('${_p0(light[i]['score']! as num)} would put you between ${_p1(lo)} and ${_p1(hi)}');
    }
    return '${parts.join('; ')}${current == null ? '' : ' (you\'re at ${_p1(current)} now)'}.';
  }

  ToolOutcome _explainWeights(Course course, CourseReport? report) {
    final na = _unavailable(course, report);
    if (na != null) return ToolOutcome({'course': course.code, ...na}, '');
    final r = report!;
    final name = course.displayName;
    final totals = categoryWeightTotals(r);
    final cats = [for (final c in r.categories) if ((c.weight ?? 0) > 0) c];
    final allWeight = cats.fold(0.0, (t, c) => t + c.weight!);
    final empty = [for (final c in cats) if ((totals[c.key] ?? 0) <= 0) c];
    final emptyPercent = allWeight == 0 ? 0.0 : empty.fold(0.0, (t, c) => t + c.weight!) / allWeight * 100;
    final markCounts = weightsAreMarkCounts(r);

    final rows = [
      for (final a in r.assessments)
        if (weightsOf(a) case final w when w.isNotEmpty)
          (
            a: a,
            kind: kindOf(a.name),
            total: AssessmentPattern.total(w),
            now: shareOfMark(r, w, included: true) * 100,
            ofCourse: shareOfMark(r, w, included: true, ofFinal: true) * 100,
          ),
    ];
    String range(Iterable<double> xs, String Function(num) f) {
      final lo = xs.reduce(math.min);
      final hi = xs.reduce(math.max);
      return (hi - lo).abs() < 0.05 ? f(lo) : '${f(lo).replaceAll('%', '')}–${f(hi)}';
    }

    final kinds = [
      for (final k in AssessmentKind.values)
        if (rows.where((x) => x.kind == k).toList() case final group when group.isNotEmpty)
          (
            kind: k,
            count: group.length,
            weights: range(group.map((x) => x.total), (v) => v.round().toString()),
            now: range(group.map((x) => x.now), (v) => _p1(_round1(v.toDouble()))),
            next: assessmentPattern(r, k).typicalWeights.isEmpty
                ? null
                : _round1(shareOfMark(r, assessmentPattern(r, k).typicalWeights) * 100),
          ),
    ];

    final catText = [for (final c in cats) '${c.name} ${_p0(_round1(c.weight! * 100))}'].join(', ');
    final kindText = [
      for (final k in kinds)
        if (k.kind != AssessmentKind.other)
          'a ${_noun(k.kind)} (total weight ${k.weights}) counts for about ${k.now} of your mark',
    ];
    final answer = StringBuffer(
        'In $name, TeachAssist\'s weights are points, not percentages: each one only counts against the other '
        'weights in the same category, and the categories count $catText.');
    if (markCounts) {
      answer.write(' Your teacher uses the number of marks as the weight, so every mark counts the same within a category.');
    }
    if (kindText.isNotEmpty) {
      answer.write(' Right now ${kindText.join('; ')}.');
    }
    if (empty.isNotEmpty) {
      answer.write(' ${empty.map((c) => '${c.name} (${_p0(_round1(c.weight! * 100))})').join(' and ')} '
          '${empty.length == 1 ? 'has' : 'have'} no marks yet, so your mark only covers the other '
          '${_p0(_round1(100 - emptyPercent))} for now.');
    }
    answer.write(' Each new assessment makes the earlier ones count a little less.');

    return ToolOutcome({
      'course': '${course.code} ${course.displayName}',
      'answer': answer.toString(),
      'how_weights_work': 'A weight is points within one category. Category average = sum(score% × weight) / '
          'sum(weight). Course mark = categories combined by their percentages, leaving out categories with no marks.',
      'category_percentages': {for (final c in cats) c.name: _round1(c.weight! * 100)},
      'weight_is_number_of_marks': markCounts,
      if (empty.isNotEmpty) 'categories_without_marks_percent': _round1(emptyPercent),
      'by_kind': [
        for (final k in kinds)
          {
            'kind': k.kind.name,
            'count': k.count,
            'total_weight': k.weights,
            'counts_for_now': k.now,
            if (k.next != null) 'next_one_would_count_for_percent': k.next,
          },
      ],
      'assessments': [
        for (final x in rows.reversed.take(15).toList().reversed)
          {
            'name': x.a.name,
            'total_weight': _round1(x.total),
            'counts_for_percent_of_current_mark': _round1(x.now),
            'counts_for_percent_of_whole_course': _round1(x.ofCourse),
          },
      ],
    }, '');
  }

  ToolOutcome _neededOnFinal(Course course, CourseReport? report, Map<String, Object?> args) {
    final na = _unavailable(course, report);
    if (na != null) return ToolOutcome({'course': course.code, ...na}, '');
    final r = report!;
    final target = numArg(args['target']);
    if (target == null) {
      return const ToolOutcome({
        'error': 'Ask the student what final mark they are aiming for.',
        'answer': 'What mark do you want to finish the course with?',
      }, '');
    }
    final cats = categoryOutlook(r);
    var finals = defaultFinalKeys(cats);
    if (finals.isEmpty) {
      final marked = [for (final c in cats) if (c.isFinalCandidate) c.category.name];
      return ToolOutcome({
        'course': course.code,
        'error': 'no_unmarked_final',
        'answer': marked.isEmpty
            ? '${course.displayName} has no final exam or culminating category in TeachAssist.'
            : 'The final in ${course.displayName} (${marked.join(', ')}) already has marks, so your mark is mostly decided.',
        'instruction': marked.isEmpty
            ? 'This course has no final/culminating category in TeachAssist. Say so.'
            : 'The final (${marked.join(', ')}) already has marks, so the result is mostly decided. Say so.',
      }, '');
    }
    final participation = numArg(args['participation']);
    final expected = <String, double>{
      for (final c in cats)
        if (!finals.contains(c.key) && c.isParticipation) c.key: participation ?? c.average ?? 100,
    };
    final needed = neededOnFinal(cats, finalKeys: finals, target: target, expected: expected);
    final finalShare = cats.where((c) => finals.contains(c.key)).fold(0.0, (t, c) => t + c.weight) /
        cats.fold(0.0, (t, c) => t + c.weight) *
        100;
    final name = course.displayName;
    final assumed = [
      for (final c in cats)
        if (expected.containsKey(c.key)) '${_p0(_round1(expected[c.key]!))} for ${c.category.name}',
    ];
    final assumedText = assumed.isEmpty ? '' : ' This assumes ${assumed.join(' and ')}.';
    final best = projectedCourseMark(cats, finalKeys: finals, finalMark: 100, expected: expected);
    final answer = needed == null
        ? null
        : needed > 100
            ? 'Even 100% on the final (worth ${_p1(_round1(finalShare))} of the course) would only get you to '
                '${_p1(_round1(best!))} in $name, so ${_p0(target)} isn\'t reachable.$assumedText'
            : needed <= 0
                ? 'You\'ll finish $name with at least ${_p0(target)} whatever you get on the final.$assumedText'
                : 'To finish $name with ${_p0(target)}, you need about ${_p1(_round1(needed))} on the final, which is worth '
                    '${_p1(_round1(finalShare))} of the course.$assumedText';
    return ToolOutcome({
      'course': '${course.code} ${course.displayName}',
      'target': target,
      'answer': ?answer,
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
