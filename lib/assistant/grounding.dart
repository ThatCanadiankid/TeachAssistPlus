/// Keeps the assistant's numbers honest.
///
/// Small models (especially on-device ones) often skip the tools and guess
/// ("a perfect test would put you in the low 90s"). So:
///
/// 1. [planCalls]: for the common questions (what-ifs, final-exam targets,
///    averages) the app runs the right tool itself *before* asking the
///    model, and hands it the results with a ready-made answer.
/// 2. [unsupportedNumbers]: after the model answers, every percentage it
///    gives must be one the app produced (or that was in the question or
///    the course list). Vague ranges like "low 90s" must contain one.
///
/// The controller retries once when the check fails, then falls back to the
/// app's own answer.
library;

import 'dart:convert';

import '../ta/models.dart';
import 'insights.dart';

class PlannedCall {
  const PlannedCall(this.tool, this.args);
  final String tool;
  final Map<String, Object?> args;

  @override
  String toString() => '$tool($args)';
}

final _finalWords = RegExp(r'\b(final|finals|exam|exams|culminating|summative)\b');
final _needWords = RegExp(
    r'\b(need|needs|needed|require|required|to (get|finish|end|keep|have|hit|reach|stay|maintain|pass))\b');
final _kindWords = RegExp(r'\b(test|tests|quiz|quizzes|lab|labs|assignment|assignments|project|essay)\b');
final _ifWords = RegExp(r'\bif i (get|got|score|scored|do|did|ace|aced|bomb|bombed|fail|failed|make|made|write)\b');
final _nextWords = RegExp(r'\b(next|upcoming|coming|another|one more|this)\b');
final _effectWords = RegExp(
    r'\b(perfect|ace|pull|raise|boost|bring|drop|lower|affect|change|help|hurt|improve|go up|go down|tank)\b');
final _perfectWords = RegExp(r'\b(perfect|ace|aced|full marks|100 ?%|a hundred)');
final _overviewWords = RegExp(
    r'\b(average|overall|how am i doing|which (course|class|subject)|what (course|class|subject)|lowest|highest|'
    r'best|worst|pulling|dragging|all my (courses|marks|classes|grades))\b');
final _worth = RegExp(r'worth\s+(about\s+|around\s+)?(\d{1,3}(?:\.\d+)?)\s*(%|percent)');
final _numbers = RegExp(r'(?<![\w.])(\d{1,3}(?:\.\d+)?)\s*(%|percent)?');

/// The tool calls to run before asking the model, for questions the app
/// can recognise. Empty when unsure (the model then uses tools itself).
List<PlannedCall> planCalls(
  String question,
  GradesSnapshot? snapshot, {
  required DateTime now,
  Map<String, double> courseGoals = const {},
}) {
  if (snapshot == null) return const [];
  final q = question.toLowerCase();
  final courses = coursesMentioned(snapshot, question, now: now);
  final course = courses.length == 1 ? courses.single : null;

  // "worth 25%" is the assessment's weight, not a score.
  final share = _worth.firstMatch(q);
  final rest = share == null ? q : q.replaceRange(share.start, share.end, ' ');
  final numbers = [
    for (final m in _numbers.allMatches(rest))
      if (double.parse(m.group(1)!) case final v when v <= 100 && (v >= 20 || m.group(2) != null)) v,
  ];

  final wantsFinal = _finalWords.hasMatch(q) && _needWords.hasMatch(q) && !_ifWords.hasMatch(q);
  final kindWord = _kindWords.firstMatch(q)?.group(1);
  final wantsWhatIf = !_finalWords.hasMatch(q) &&
      (_ifWords.hasMatch(q) ||
          (kindWord != null && (_nextWords.hasMatch(q) || _effectWords.hasMatch(q))));

  if (wantsFinal && course != null) {
    final goal = courseGoals[course.key];
    final targets = numbers.isNotEmpty ? [numbers.first] : goal != null ? [goal] : const [80.0, 90.0];
    return [
      for (final t in targets) PlannedCall('needed_on_final', {'course': course.code, 'target': t}),
    ];
  }

  if (wantsWhatIf && course != null) {
    final scores = <double>{
      if (_perfectWords.hasMatch(q)) 100,
      ...numbers,
    }.toList();
    return [
      PlannedCall('what_if', {
        'course': course.code,
        'kind': parseKind(kindWord)?.name ?? 'test',
        'scores': scores.isEmpty ? [100, 90, 80, 70] : scores,
        if (share != null) 'total_weight_percent': double.parse(share.group(2)!),
      }),
    ];
  }

  if (!wantsFinal && !wantsWhatIf && _overviewWords.hasMatch(q)) {
    return const [PlannedCall('get_overview', {})];
  }
  return const [];
}

/// What goes under the student's question when the app looked things up
/// first.
String groundingNote(List<(String tool, Map<String, Object?> result)> results) => [
      '[The app already worked this out from the student\'s marks. Use these results and their numbers exactly; '
          'don\'t recalculate or estimate. If a result has an "answer", give it in your own words. '
          'If it has an "instruction", follow it.]',
      for (final (tool, result) in results) '$tool: ${jsonEncode(result)}',
    ].join('\n');

/// The correction sent when an answer used numbers the app didn't produce.
String correctionNote(List<String> bad, List<String> answers) => [
      'Your answer used numbers the app didn\'t calculate (${bad.join(', ')}). The student must only get numbers '
          'from the app. Rewrite your answer in 2 to 4 sentences.',
      if (answers.isNotEmpty) ...[
        'Use exactly these results:',
        for (final a in answers) '- $a',
      ] else
        'Call the right tool (what_if, needed_on_final, get_course or get_overview) and use only its numbers.',
    ].join('\n');

/// Every number that appears in [texts] (tool results, the question, the
/// system prompt with the course list, remembered notes).
Set<double> numbersIn(Iterable<String> texts) => {
      0,
      100,
      for (final t in texts)
        for (final m in RegExp(r'-?\d+(?:\.\d+)?').allMatches(t)) double.parse(m.group(0)!).abs(),
    };

final _percentInReply = RegExp(r'(?<![\w.])(\d{1,3}(?:\.\d+)?)\s*(%|percent\b)');
final _decade = RegExp(r'\b(?:(low|lower|mid|middle|high|upper)[\s-]+)?(?:the\s+)?([1-9])0s\b');

/// Percentages and vague ranges ("low 90s") in [reply] that none of the
/// [allowed] numbers support. Rounding to a whole number is fine.
///
/// A vague range must contain one of [rangeSupport] (the numbers the app
/// worked out for this question; defaults to [allowed]): otherwise "low 90s"
/// would pass just because another course happens to be at 91%.
List<String> unsupportedNumbers(String reply, Set<double> allowed, {Set<double>? rangeSupport}) {
  final ranges = rangeSupport ?? allowed;
  final text = reply.toLowerCase();
  final bad = <String>[];
  for (final m in _percentInReply.allMatches(text)) {
    final raw = m.group(1)!;
    final v = double.parse(raw);
    final tolerance = raw.contains('.') ? 0.11 : 0.51;
    if (!allowed.any((a) => (a - v).abs() <= tolerance)) bad.add('$raw%');
  }
  for (final m in _decade.allMatches(text)) {
    final base = int.parse(m.group(2)!) * 10.0;
    final (lo, hi) = switch (m.group(1)) {
      'low' || 'lower' => (base, base + 4),
      'mid' || 'middle' => (base + 3, base + 7),
      'high' || 'upper' => (base + 6, base + 10),
      _ => (base, base + 10),
    };
    if (!ranges.any((a) => a >= lo && a < hi)) bad.add(m.group(0)!.trim());
  }
  return bad;
}
