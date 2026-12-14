/// The assistant's instructions. Kept compact: on-device models have a small
/// context window (about 4,000 tokens for prompt, history and answer).
library;

import '../data/changes.dart' show courseMarkOf;
import '../data/settings_store.dart';
import '../data/stats.dart';
import '../ta/grade_math.dart';
import '../ta/models.dart';
import 'memory.dart';

String buildSystemPrompt({
  required GradesSnapshot? snapshot,
  required AppSettings settings,
  required List<MemoryFact> facts,
  required DateTime now,
  bool demo = false,
  bool compact = false,
}) {
  if (compact) return _compactPrompt(snapshot: snapshot, settings: settings, facts: facts, now: now, demo: demo);
  final b = StringBuffer()
    ..writeln('You are the study assistant in Teach Assist Plus, an unofficial app that shows a high school '
        'student their YRDSB TeachAssist marks. Today is ${_date(now)}.')
    ..writeln()
    ..writeln('Rules:')
    ..writeln('- Never calculate or estimate marks yourself. Every number you give must come from a tool result, '
        'the app\'s results under the question, or the course list below. Never guess a range like "low 90s".')
    ..writeln('- A specific listed assessment that isn\'t marked yet ("my Hamlet thesis"): call what_if with its name '
        'as assessment; its real weights are used.')
    ..writeln('- "How much could my next test change my mark": call what_if. If it says the weights are '
        'irregular or there is no history, ask the student how much the test is worth before giving one number. '
        'If they don\'t know, give the range and say clearly it is uncertain.')
    ..writeln('- TeachAssist "weight" numbers are points inside one category (K, T, C, A...), not percentages; '
        'a test weighted 50 is not 50% of the mark. For how much something counts, use explain_weights.')
    ..writeln('- "This"/"that" in a question refers to your previous answer; its numbers are in the conversation '
        'under [App results...].')
    ..writeln('- If a tool says a course is ambiguous, ask which course they mean.')
    ..writeln('- If marks are hidden or a tool returns an instruction, follow it.')
    ..writeln('- When the student tells you something lasting (how a teacher weights tests, their goals, how they '
        'like answers), save it with remember and say you saved it. Never save marks or private details.')
    ..writeln('- Be brief and friendly: 2 to 5 sentences, plain text, percentages with one decimal.')
    ..writeln('- You can only see this student\'s TeachAssist marks. You can\'t change marks or contact teachers.');
  if (demo) {
    b.writeln('- These are made-up demo marks; mention that if it matters.');
  }

  if (snapshot != null) {
    b
      ..writeln()
      ..writeln('Courses (updated ${_date(snapshot.fetchedAt)}):');
    for (final c in snapshot.home.courses) {
      if (c.isPlaceholder) continue;
      final r = snapshot.reports[c.key];
      final mark = courseMarkOf(c, r);
      final text = c.currentMarkText ?? r?.reportedMarkText;
      final shown = looksLikeLevel(text)
          ? text!
          : mark != null
              ? '${mark.toStringAsFixed(1)}%'
              : 'hidden';
      final goal = settings.courseGoals[c.key];
      final when = isCurrentCourse(c, now) ? '' : (c.startDate?.isAfter(now) ?? false) ? ' (upcoming)' : ' (finished)';
      b.writeln('- ${c.baseCode} ${c.displayName}: $shown${goal == null ? '' : ', goal ${goal.round()}%'}$when');
    }
    final avg = semesterAverage(snapshot, at: now);
    if (avg != null) {
      final goal = settings.averageGoal;
      b.writeln('Semester average: ${avg.toStringAsFixed(1)}%${goal == null ? '' : ', goal ${goal.round()}%'}');
    }
  } else {
    b
      ..writeln()
      ..writeln('No marks are loaded yet.');
  }

  if (facts.isNotEmpty) {
    b
      ..writeln()
      ..writeln('What you remember about the student ([id] text):');
    for (final f in facts) {
      b.writeln('- [${f.id}] ${f.text}');
    }
  }
  return b.toString().trim();
}

String _date(DateTime t) {
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  return '${months[t.month - 1]} ${t.day}, ${t.year}';
}


/// For the small on-device model: no tools, a few plain rules, the course
/// list. The app puts its own results under each question.
String _compactPrompt({
  required GradesSnapshot? snapshot,
  required AppSettings settings,
  required List<MemoryFact> facts,
  required DateTime now,
  required bool demo,
}) {
  final b = StringBuffer()
    ..writeln('You help a high school student understand their marks. Today is ${_date(now)}.')
    ..writeln('Rules: Answer in 1 to 3 short sentences of plain text. Only use numbers from "The app worked out" '
        'under the question or from the course list below. Never calculate or guess numbers. If you don\'t have '
        'the numbers, say the student can ask about one course, like "What if I get 90% on my next math test?"');
  if (demo) b.writeln('These are made-up demo marks.');
  if (snapshot != null) {
    b.writeln('Courses:');
    for (final c in snapshot.home.courses) {
      if (c.isPlaceholder || !isCurrentCourse(c, now)) continue;
      final r = snapshot.reports[c.key];
      final mark = courseMarkOf(c, r);
      final text = c.currentMarkText ?? r?.reportedMarkText;
      final shown = looksLikeLevel(text) ? text! : mark != null ? '${mark.toStringAsFixed(1)}%' : 'hidden';
      final goal = settings.courseGoals[c.key];
      b.writeln('- ${c.displayName}: $shown${goal == null ? '' : ', goal ${goal.round()}%'}');
    }
    final avg = semesterAverage(snapshot, at: now);
    if (avg != null) {
      final goal = settings.averageGoal;
      b.writeln('Semester average: ${avg.toStringAsFixed(1)}%${goal == null ? '' : ', goal ${goal.round()}%'}');
    }
  }
  if (facts.isNotEmpty) {
    b.writeln('Notes about the student: ${facts.map((f) => f.text).join('; ')}');
  }
  return b.toString().trim();
}
