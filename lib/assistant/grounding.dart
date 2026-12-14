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

import '../data/changes.dart' show courseMarkOf;
import '../data/stats.dart';
import '../ta/models.dart';
import 'insights.dart';
import 'toolbox.dart' show ungradedWords;

class PlannedCall {
  const PlannedCall(this.tool, this.args, {this.followUp = false});
  final String tool;
  final Map<String, Object?> args;

  /// Re-run of the previous question's calculation ("what would this bring
  /// my average to?").
  final bool followUp;

  Map<String, Object?> toJson() => {'tool': tool, 'args': args};
  static PlannedCall? fromJson(Object? j) => j is Map && j['tool'] is String && j['args'] is Map
      ? PlannedCall(j['tool'] as String, (j['args'] as Map).cast<String, Object?>())
      : null;

  @override
  String toString() => '$tool($args)';
}

/// The calculations worth carrying into a follow-up question.
const followableTools = {'what_if', 'needed_on_final', 'explain_weights'};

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
    r'best|worst|pulling|dragging|all my (courses|marks|classes|grades)|goal|goals|target|on track)\b');
final _worth = RegExp(r'worth\s+(about\s+|around\s+)?(\d{1,3}(?:\.\d+)?)\s*(%|percent)');
final _taWeight = RegExp(r'\b(?:weight|weights|weighs|weighted|weighting)\s*(?:of|is|=|:|at)?\s*(\d{1,3}(?:\.\d+)?)(?!\s*(?:%|percent|\.\d))');
final _weightWords = RegExp(
    r'\b(weight|weights|weighted|weighting|worth|count for|counts for|count towards?|counts towards?)\b|'
    r'how much (does|do|is|are|will|would)\b.*\b(count|matter)');
final _followUpWords = RegExp(r'\b(this|that|it|those|these|then|same|instead|what about|how about|and if|what if)\b');
final _numbers = RegExp(r'(?<![\w.])(\d{1,3}(?:\.\d+)?)\s*(%|percent)?');
final _fraction = RegExp(r'(?<![\w.])(\d{1,3}(?:\.\d+)?)\s*(?:/|out of)\s*(\d{1,3}(?:\.\d+)?)');
final _ifAnywhere = RegExp(r'\b(if|get|gets|got|getting|score|scores|scored)\b');

/// The tool calls to run before asking the model, for questions the app
/// can recognise. Empty when unsure (the model then uses tools itself).
///
/// [previous] is what the last answer was worked out from, so a follow-up
/// that names no course ("what would this bring my average to?", "what
/// about 80%?") continues it instead of starting over.
List<PlannedCall> planCalls(
  String question,
  GradesSnapshot? snapshot, {
  required DateTime now,
  Map<String, double> courseGoals = const {},
  List<PlannedCall> previous = const [],
}) {
  if (snapshot == null) return const [];
  final q = question.toLowerCase();
  final courses = coursesMentioned(snapshot, question, now: now);
  final last = [for (final c in previous) if (followableTools.contains(c.tool)) c].lastOrNull;
  final followUp = courses.isEmpty && last != null && _followUpWords.hasMatch(q);
  final courseCode = courses.length == 1 ? courses.single.code : followUp ? '${last.args['course']}' : null;

  // "worth 25%" is how much it counts; "weighted 50" is TeachAssist's
  // weight number. Neither is a score.
  final share = _worth.firstMatch(q);
  final taWeight = _taWeight.firstMatch(q);
  var rest = q;
  for (final m in [share, taWeight].nonNulls.toList()..sort((a, b) => b.start - a.start)) {
    rest = rest.replaceRange(m.start, m.end, ' ');
  }
  // "8/10" or "8 out of 10" is a score of 80%.
  final fractions = [
    for (final m in _fraction.allMatches(rest))
      if (double.parse(m.group(2)!) case final d when d > 0) double.parse(m.group(1)!) / d * 100,
  ];
  rest = rest.replaceAll(_fraction, ' ');
  final numbers = [
    ...fractions.where((v) => v <= 100).map((v) => (v * 10).round() / 10),
    for (final m in _numbers.allMatches(rest))
      if (double.parse(m.group(1)!) case final v when v <= 100 && (v >= 20 || m.group(2) != null)) v,
  ];

  final wantsFinal = _finalWords.hasMatch(q) && _needWords.hasMatch(q) && !_ifWords.hasMatch(q);
  final kindWord = _kindWords.firstMatch(q)?.group(1);
  final wantsWhatIf = !_finalWords.hasMatch(q) &&
      (_ifWords.hasMatch(q) ||
          (kindWord != null && (_nextWords.hasMatch(q) || _effectWords.hasMatch(q))));
  final wantsWeights = !wantsFinal && !wantsWhatIf && _weightWords.hasMatch(q);

  // A specific assessment ("what if my Hamlet thesis gets 85?"): its real
  // weights. "Next" with one that's already marked means a new one instead.
  final mention = findAssessment(snapshot, question, courses: courses.isNotEmpty ? courses : null);
  if (mention != null &&
      !wantsFinal &&
      !(mention.assessment.isPending == false && _nextWords.hasMatch(q) && kindWord != null) &&
      (numbers.isNotEmpty || _perfectWords.hasMatch(q) || _ifAnywhere.hasMatch(q))) {
    final scores = <double>{if (_perfectWords.hasMatch(q)) 100, ...numbers}.toList();
    return [
      PlannedCall('what_if', {
        'course': mention.course.code,
        'assessment': mention.assessment.name,
        'scores': scores.isEmpty ? [100, 90, 80, 70] : scores,
      }),
    ];
  }

  // "If my ungraded English assignment gets 9/10": the course's assessment
  // that isn't marked yet (the tool picks it, or asks which).
  if (!wantsFinal && courseCode != null && ungradedWords.hasMatch(q) && (numbers.isNotEmpty || _ifAnywhere.hasMatch(q))) {
    final scores = <double>{if (_perfectWords.hasMatch(q)) 100, ...numbers}.toList();
    return [
      PlannedCall('what_if', {
        'course': courseCode,
        'assessment': '${ungradedWords.firstMatch(q)!.group(0)} ${kindWord ?? ''}'.trim(),
        'scores': scores.isEmpty ? [100, 90, 80, 70] : scores,
      }),
    ];
  }

  if (wantsFinal && courseCode != null) {
    final goal = courses.length == 1 ? courseGoals[courses.single.key] : null;
    final targets = numbers.isNotEmpty ? [numbers.first] : goal != null ? [goal] : const [80.0, 90.0];
    return [
      for (final t in targets) PlannedCall('needed_on_final', {'course': courseCode, 'target': t}),
    ];
  }

  if (wantsWhatIf && courseCode != null) {
    final scores = <double>{
      if (_perfectWords.hasMatch(q)) 100,
      ...numbers,
    }.toList();
    final before = followUp && last.tool == 'what_if' ? last.args : const <String, Object?>{};
    return [
      PlannedCall('what_if', {
        'course': courseCode,
        'kind': parseKind(kindWord)?.name ?? before['kind'] ?? 'test',
        if (kindWord == null && before['assessment'] != null) 'assessment': before['assessment'],
        'scores': scores.isNotEmpty ? scores : before['scores'] ?? [100, 90, 80, 70],
        if (share != null) 'total_weight_percent': double.parse(share.group(2)!),
        if (taWeight != null) 'teachassist_weight': double.parse(taWeight.group(1)!),
      }, followUp: followUp),
    ];
  }

  if (wantsWeights && courseCode != null) {
    return [PlannedCall('explain_weights', {'course': courseCode}, followUp: followUp)];
  }

  // "What would this bring my average to?" / "What about 80%?": the last
  // calculation again, with any new numbers.
  if (followUp) {
    final args = {...last.args};
    if (numbers.isNotEmpty) {
      if (last.tool == 'what_if') args['scores'] = numbers;
      if (last.tool == 'needed_on_final') args['target'] = numbers.first;
    }
    return [PlannedCall(last.tool, args, followUp: true)];
  }

  if (!wantsFinal && !wantsWhatIf && _overviewWords.hasMatch(q)) {
    return const [PlannedCall('get_overview', {})];
  }

  // "What's my math mark?" / "How am I doing in physics?"
  if (courseCode != null && courses.length == 1 && _markWords.hasMatch(q)) {
    return [PlannedCall('get_course', {'course': courseCode})];
  }
  return const [];
}

final _markWords = RegExp(r'\b(mark|marks|grade|grades|doing|standing|percent|score|level|status)\b');

/// What Basic mode (no AI) can answer, with examples from the student's own
/// courses.
String basicHelp(GradesSnapshot? s, DateTime now) {
  final courses = [
    for (final c in s?.home.courses ?? const <Course>[])
      if (!c.isPlaceholder && isCurrentCourse(c, now) && courseMarkOf(c, s!.reports[c.key]) != null) c,
  ];
  String name(int i, String fallback) => courses.length > i ? courses[i].displayName : fallback;
  String? pending;
  for (final c in courses) {
    final p = s!.reports[c.key]?.assessments.where((a) => a.isPending).firstOrNull;
    if (p != null) {
      pending = p.name;
      break;
    }
  }
  return [
    'In Basic mode the app answers these itself, from your marks:',
    '- What-ifs: "What if I get 85% on my next ${name(0, 'math')} test?"',
    if (pending != null) '- Something not marked yet: "What if $pending gets 9/10?"',
    '- Finals: "What do I need on the ${name(courses.length > 1 ? 1 : 0, 'English')} exam to get 85?"',
    '- Goals and your average: "How close am I to my goal?"',
    '- Weights: "What do the weights mean in ${name(0, 'math')}?"',
    'For other questions, turn on the on-device AI or use an API key in Settings → AI assistant.',
  ].join('\n');
}

/// What goes under the student's question when the app looked things up
/// first.
String groundingNote(List<(String tool, Map<String, Object?> result)> results, {bool followUp = false}) => [
      '[${followUp ? 'This follows on from the previous question; "this"/"that" refers to it. ' : ''}'
          'The app already worked this out from the student\'s marks. Use these results and their numbers exactly; '
          'don\'t recalculate or estimate. If a result has an "answer", give it in your own words, answering '
          'what the student asked. If it has an "instruction", follow it.]',
      for (final (tool, result) in results) '$tool: ${jsonEncode(result)}',
    ].join('\n');

/// For a small model: just the app's ready-made answers, as sentences.
String plainGroundingNote(List<Map<String, Object?>> results) {
  final lines = [
    for (final r in results)
      if (r['answer'] case final String a)
        a
      else if (r['instruction'] case final String i)
        i,
  ];
  if (lines.isEmpty) return '';
  return 'The app worked out (use these numbers exactly, and say them in your own words):\n'
      '${lines.map((l) => '- $l').join('\n')}';
}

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
