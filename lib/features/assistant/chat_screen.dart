/// Chatting with the AI assistant.
library;

import 'package:material_ui/material_ui.dart';

import '../../app/app.dart';
import '../../app/app_controller.dart';
import '../../app/theme.dart';
import '../../app/widgets.dart';
import '../../assistant/assistant_controller.dart';
import '../../assistant/memory.dart';
import '../../data/stats.dart';
import 'memory_screen.dart';
import 'setup_screen.dart';

class AssistantChatScreen extends StatefulWidget {
  const AssistantChatScreen({super.key});

  @override
  State<AssistantChatScreen> createState() => _AssistantChatScreenState();
}

class _AssistantChatScreenState extends State<AssistantChatScreen> {
  final _input = TextEditingController();
  final _scroll = ScrollController();

  @override
  void dispose() {
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _send(AssistantController a, [String? text]) async {
    final q = (text ?? _input.text).trim();
    if (q.isEmpty || a.busy) return;
    _input.clear();
    FocusScope.of(context).unfocus();
    await a.send(q);
    // Put a question that failed back, so it can be sent again.
    if (a.error != null && mounted && _input.text.isEmpty) _input.text = q;
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final a = app.assistant!;
    return ListenableBuilder(
      listenable: a,
      builder: (context, _) {
        final colors = AppColors.of(context);
        return Scaffold(
          appBar: AppBar(
            titleSpacing: 0,
            title: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Assistant'),
                if (a.enabled)
                  Text(a.description,
                      style: TextStyle(fontSize: 12, color: colors.muted, fontWeight: FontWeight.w500),
                      overflow: TextOverflow.ellipsis),
              ],
            ),
            actions: [
              if (a.enabled)
                PopupMenuButton<String>(
                  tooltip: 'More',
                  onSelected: (v) async {
                    switch (v) {
                      case 'memory':
                        await Navigator.of(context)
                            .push(MaterialPageRoute<void>(builder: (_) => const AssistantMemoryScreen()));
                      case 'clear':
                        await a.clearChat();
                      case 'setup':
                        await openAssistantSetup(context);
                    }
                  },
                  itemBuilder: (_) => [
                    PopupMenuItem(value: 'memory', child: Text('What it remembers (${a.facts.length})')),
                    if (a.entries.isNotEmpty) const PopupMenuItem(value: 'clear', child: Text('Clear conversation')),
                    const PopupMenuItem(value: 'setup', child: Text('Change setup')),
                  ],
                ),
            ],
          ),
          body: SafeArea(
            top: false,
            child: !a.enabled ? _off(context, a) : _chat(context, app, a),
          ),
        );
      },
    );
  }

  Widget _off(BuildContext context, AssistantController a) {
    final colors = AppColors.of(context);
    final text = Theme.of(context).textTheme;
    if (a.downloading) {
      final p = a.downloadPercent ?? 0;
      return Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.download_rounded, color: Palette.coral, size: 40),
            const SizedBox(height: 16),
            Text('Downloading the assistant… $p%', style: text.titleMedium),
            const SizedBox(height: 14),
            LinearProgressIndicator(value: p / 100, minHeight: 8, borderRadius: BorderRadius.circular(5)),
            const SizedBox(height: 10),
            Text('It turns on by itself when it\'s done.', style: TextStyle(color: colors.muted)),
          ],
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.all(32),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Icon(Icons.auto_awesome_rounded, color: Palette.coral, size: 40),
          const SizedBox(height: 16),
          Text('The assistant is off', style: text.titleMedium),
          const SizedBox(height: 8),
          Text('Set it up to ask questions about your marks.',
              textAlign: TextAlign.center, style: TextStyle(color: colors.muted)),
          const SizedBox(height: 20),
          FilledButton(onPressed: () => openAssistantSetup(context), child: const Text('Set it up')),
        ],
      ),
    );
  }

  Widget _chat(BuildContext context, AppController app, AssistantController a) {
    final colors = AppColors.of(context);
    final items = <Widget>[
      for (final e in a.entries) _Bubble(entry: e),
      if (a.busy) _Thinking(steps: a.liveSteps, local: a.isLocal),
    ];
    return Column(
      children: [
        Expanded(
          child: a.entries.isEmpty && !a.busy
              ? _Empty(suggestions: _suggestions(app), onPick: (q) => _send(a, q))
              : ListView(
                  controller: _scroll,
                  reverse: true,
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                  children: items.reversed.toList(),
                ),
        ),
        if (a.error != null)
          Container(
            margin: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
            decoration: BoxDecoration(
              color: Palette.coral.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Row(
              children: [
                const Icon(Icons.error_outline_rounded, color: Palette.coral, size: 20),
                const SizedBox(width: 10),
                Expanded(child: Text(a.error!, style: const TextStyle(fontSize: 13))),
              ],
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: TextField(
                  controller: _input,
                  minLines: 1,
                  maxLines: 5,
                  textCapitalization: TextCapitalization.sentences,
                  textInputAction: TextInputAction.send,
                  onSubmitted: (_) => _send(a),
                  decoration: InputDecoration(
                    hintText: 'Ask about your marks',
                    filled: true,
                    fillColor: colors.card,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(24), borderSide: BorderSide.none),
                    enabledBorder:
                        OutlineInputBorder(borderRadius: BorderRadius.circular(24), borderSide: BorderSide.none),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(24),
                      borderSide: const BorderSide(color: Palette.coral, width: 1.5),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              IconButton.filled(
                tooltip: 'Send',
                style: IconButton.styleFrom(backgroundColor: Palette.coral, minimumSize: const Size(50, 50)),
                onPressed: a.busy ? null : () => _send(a),
                icon: const Icon(Icons.arrow_upward_rounded, color: Colors.white),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Text(
            a.isBasic
                ? 'Basic mode: answers are worked out by the app from your marks.'
                : a.isLocal
                    ? 'Runs on this phone. Answers can be wrong; check important numbers.'
                    : 'Sent to ${a.provider?.name ?? 'your AI service'}. Answers can be wrong; check important numbers.',
            style: TextStyle(color: colors.muted, fontSize: 11),
          ),
        ),
      ],
    );
  }

  /// Example questions using the student's own courses.
  List<String> _suggestions(AppController app) {
    final snap = app.snapshot;
    final now = DateTime.now();
    final courses = [
      for (final c in snap?.home.courses ?? const [])
        if (!c.isPlaceholder && c.currentMark != null && isCurrentCourse(c, now)) c,
    ];
    String short(String name) => name.length > 28 ? name.substring(0, 28).trimRight() : name;
    final goal = app.settings.averageGoal;
    return [
      if (courses.isNotEmpty) 'How much could my next test raise my ${short(courses.first.name)} mark?'
      else 'How much could my next test raise my mark?',
      if (courses.length > 1)
        'What do I need on the ${short(courses[1].name)} final to get ${courses[1].currentMark! >= 88 ? 90 : 85}%?'
      else
        'What do I need on my final to get an 85?',
      'Which course is pulling my average down?',
      goal != null ? 'How close am I to my ${goal.round()}% goal?' : 'How am I doing this semester?',
    ];
  }
}

class _Empty extends StatelessWidget {
  const _Empty({required this.suggestions, required this.onPick});
  final List<String> suggestions;
  final ValueChanged<String> onPick;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final text = Theme.of(context).textTheme;
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 32, 20, 20),
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: Container(
            width: 64,
            height: 64,
            decoration: BoxDecoration(color: colors.softFill, borderRadius: BorderRadius.circular(22)),
            child: const Icon(Icons.auto_awesome_rounded, color: Palette.coral, size: 30),
          ),
        ),
        const SizedBox(height: 18),
        Text('Ask about your marks', style: text.headlineSmall),
        const SizedBox(height: 8),
        Text(
          'It reads your courses and does the math. Tell it things worth remembering, like how your teacher '
          'weighs tests, and it keeps them in mind.',
          style: TextStyle(color: colors.muted, height: 1.45),
        ),
        const SizedBox(height: 22),
        for (final s in suggestions)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: SoftCard(
              radius: 18,
              padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
              onTap: () => onPick(s),
              child: Row(
                children: [
                  Expanded(child: Text(s, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14))),
                  const Icon(Icons.north_east_rounded, size: 18, color: Palette.coral),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class _Bubble extends StatelessWidget {
  const _Bubble({required this.entry});
  final ChatEntry entry;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final mine = entry.fromUser;
    final maxWidth = MediaQuery.sizeOf(context).width * 0.82;
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Column(
            crossAxisAlignment: mine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
            children: [
              if (!mine && entry.steps.isNotEmpty) _Steps(entry.steps),
              Container(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                decoration: BoxDecoration(
                  color: mine ? Palette.coral : colors.card,
                  borderRadius: BorderRadius.only(
                    topLeft: const Radius.circular(20),
                    topRight: const Radius.circular(20),
                    bottomLeft: Radius.circular(mine ? 20 : 6),
                    bottomRight: Radius.circular(mine ? 6 : 20),
                  ),
                  boxShadow: mine ? null : [BoxShadow(color: colors.shadow, blurRadius: 16, offset: const Offset(0, 6))],
                ),
                child: mine
                    ? Text(entry.text, style: const TextStyle(color: Colors.white, height: 1.4))
                    : SelectableText.rich(formatReply(entry.text, Theme.of(context).textTheme.bodyMedium!)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// "Looked at Advanced Functions" lines above an answer.
class _Steps extends StatelessWidget {
  const _Steps(this.steps);
  final List<String> steps;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 6, left: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final s in steps)
            Padding(
              padding: const EdgeInsets.only(bottom: 2),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.check_rounded, size: 14, color: colors.muted),
                  const SizedBox(width: 6),
                  Flexible(child: Text(s, style: TextStyle(color: colors.muted, fontSize: 12))),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _Thinking extends StatelessWidget {
  const _Thinking({required this.steps, required this.local});
  final List<String> steps;
  final bool local;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return Align(
      alignment: Alignment.centerLeft,
      child: Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (steps.isNotEmpty) _Steps(steps),
            Container(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
              decoration: BoxDecoration(color: colors.card, borderRadius: BorderRadius.circular(20)),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2, color: Palette.coral),
                  ),
                  const SizedBox(width: 10),
                  Text(
                    steps.isEmpty && local ? 'Thinking… (the first answer takes a moment)' : 'Thinking…',
                    style: TextStyle(color: colors.muted, fontSize: 13),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Light formatting for answers: **bold**, and "- " lists as bullets.
TextSpan formatReply(String text, TextStyle base) {
  final spans = <InlineSpan>[];
  final lines = text.trim().split('\n');
  final bold = RegExp(r'\*\*(.+?)\*\*');
  for (final (i, raw) in lines.indexed) {
    var line = raw;
    final bullet = RegExp(r'^\s*[-*•]\s+').firstMatch(line);
    if (bullet != null) line = '•  ${line.substring(bullet.end)}';
    line = line.replaceAll(RegExp(r'^#{1,6}\s+'), '');
    var at = 0;
    for (final m in bold.allMatches(line)) {
      if (m.start > at) spans.add(TextSpan(text: line.substring(at, m.start)));
      spans.add(TextSpan(text: m.group(1), style: const TextStyle(fontWeight: FontWeight.w700)));
      at = m.end;
    }
    if (at < line.length) spans.add(TextSpan(text: line.substring(at)));
    if (i < lines.length - 1) spans.add(const TextSpan(text: '\n'));
  }
  return TextSpan(style: base.copyWith(height: 1.45), children: spans);
}
