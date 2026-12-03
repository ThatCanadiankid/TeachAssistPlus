import 'package:material_ui/material_ui.dart';

import '../app/app.dart';
import '../app/history_chart.dart';
import '../app/theme.dart';
import '../app/widgets.dart';
import '../data/snapshot_store.dart';
import '../data/stats.dart';
import '../ta/grade_math.dart';
import '../ta/models.dart';
import 'goal_ui.dart';

String shortDate(DateTime t) {
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  return '${months[t.month - 1]} ${t.day}';
}

List<ChartPoint> _timePoints(List<MarkPoint> pts) => [
      for (final p in pts) ChartPoint(p.at.millisecondsSinceEpoch.toDouble(), p.mark, shortDateTime(p.at)),
    ];

// ---------------------------------------------------------------------------
// Semester average
// ---------------------------------------------------------------------------

class AverageHistoryScreen extends StatelessWidget {
  const AverageHistoryScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final snap = app.snapshot;
    final points = app.history[averageHistoryKey] ?? const <MarkPoint>[];
    final current = snap == null ? null : semesterAverage(snap, at: DateTime.now());
    final count = snap == null ? 0 : semesterMarks(snap, at: DateTime.now()).length;

    return Scaffold(
      appBar: AppBar(title: const Text('Average history')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 40),
        children: [
          _SummaryCard(
            title: 'Average this semester',
            value: current,
            subtitle: count == 0 ? 'No marks yet' : 'across $count course${count == 1 ? '' : 's'} with marks',
            points: points,
          ),
          const SizedBox(height: 16),
          _GoalCard(
            current: current,
            goal: app.settings.averageGoal,
            what: 'average',
            onChanged: app.setAverageGoal,
          ),
          const SizedBox(height: 16),
          _TimelineCard(points: points, goal: app.settings.averageGoal),
          const SizedBox(height: 16),
          _ChangesCard(points: points),
          const SizedBox(height: 12),
          const _RecordingNote(),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// One course
// ---------------------------------------------------------------------------

class CourseHistoryScreen extends StatefulWidget {
  const CourseHistoryScreen({super.key, required this.course});
  final Course course;

  @override
  State<CourseHistoryScreen> createState() => _CourseHistoryScreenState();
}

class _CourseHistoryScreenState extends State<CourseHistoryScreen> {
  bool? _overTime;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final course = widget.course;
    final report = app.reportFor(course);
    final recorded = app.history[course.key] ?? const <MarkPoint>[];
    final progression = report == null ? const <(Assessment, double)>[] : markAfterEachAssessment(report);
    final colors = AppColors.of(context);

    // Default to whichever view has more to show.
    final overTime = _overTime ?? (recorded.length >= 2 || progression.length < 2);

    return Scaffold(
      appBar: AppBar(title: Text(course.displayName)),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 40),
        children: [
          _SummaryCard(
            title: 'Course mark',
            value: coursePercent(course, report),
            subtitle: course.baseCode,
            points: recorded,
          ),
          const SizedBox(height: 16),
          _GoalCard(
            current: coursePercent(course, report),
            goal: app.courseGoal(course),
            what: 'mark in ${course.displayName}',
            onChanged: (g) => app.setCourseGoal(course, g),
          ),
          const SizedBox(height: 16),
          SegmentedButton<bool>(
            segments: const [
              ButtonSegment(value: false, label: Text('By assessment'), icon: Icon(Icons.format_list_numbered_rounded)),
              ButtonSegment(value: true, label: Text('Over time'), icon: Icon(Icons.calendar_month_rounded)),
            ],
            selected: {overTime},
            showSelectedIcon: false,
            onSelectionChanged: (v) => setState(() => _overTime = v.first),
          ),
          const SizedBox(height: 16),
          if (overTime) ...[
            _TimelineCard(points: recorded, goal: app.courseGoal(course)),
            const SizedBox(height: 16),
            _ChangesCard(points: recorded),
            const SizedBox(height: 12),
            const _RecordingNote(),
          ] else ...[
            SoftCard(
              child: progression.length < 2
                  ? const _Empty('Not enough marked assessments yet to show a trend.')
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Mark after each assessment', style: Theme.of(context).textTheme.titleMedium),
                        const SizedBox(height: 4),
                        HistoryChart(
                          points: [
                            for (final (i, (a, m)) in progression.indexed) ChartPoint(i.toDouble(), m, a.name),
                          ],
                          startLabel: 'first',
                          endLabel: 'latest',
                          goal: app.courseGoal(course),
                        ),
                      ],
                    ),
            ),
            if (progression.isNotEmpty) ...[
              const SizedBox(height: 16),
              SoftCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('How each one moved your mark', style: Theme.of(context).textTheme.titleMedium),
                    const SizedBox(height: 8),
                    for (final (i, (a, m)) in progression.indexed.toList().reversed)
                      _ChangeRow(
                        title: a.name,
                        value: m,
                        delta: i == 0 ? null : m - progression[i - 1].$2,
                      ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 12),
            Text(
              'TeachAssist doesn\'t date assessments, so this replays them in the order your '
              'teacher entered them, using today\'s weights.',
              style: TextStyle(color: colors.muted, fontSize: 12),
            ),
          ],
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Shared pieces
// ---------------------------------------------------------------------------

class _SummaryCard extends StatelessWidget {
  const _SummaryCard({required this.title, required this.value, required this.subtitle, required this.points});
  final String title;
  final double? value;
  final String subtitle;
  final List<MarkPoint> points;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final on = colors.onStrong;
    final first = points.isEmpty ? null : points.first;
    final delta = (first != null && value != null) ? value! - first.mark : null;

    return SizedBox(
      height: 156,
      child: SoftCard(
        color: colors.strong,
        padding: EdgeInsets.zero,
        child: Stack(
          children: [
            const Positioned.fill(child: Blobs(style: BlobStyle.card)),
            Padding(
              padding: const EdgeInsets.all(22),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: TextStyle(color: on.withValues(alpha: 0.7), fontSize: 13)),
                  const SizedBox(height: 4),
                  Text(value == null ? '—' : formatPercent(value!),
                      style: TextStyle(color: on, fontSize: 36, fontWeight: FontWeight.w800, letterSpacing: -1)),
                  const SizedBox(height: 4),
                  Text(
                    delta == null || points.length < 2
                        ? subtitle
                        : '${delta >= 0 ? '▲' : '▼'} ${delta.abs().toStringAsFixed(1)} since ${shortDate(first!.at)}',
                    style: TextStyle(color: on.withValues(alpha: 0.75), fontSize: 12.5),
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

class _TimelineCard extends StatelessWidget {
  const _TimelineCard({required this.points, this.goal});
  final List<MarkPoint> points;
  final double? goal;

  @override
  Widget build(BuildContext context) => SoftCard(
        child: points.length < 2
            ? _Empty(points.isEmpty
                ? 'No history yet. Each time your marks are refreshed and something has changed, '
                    'the app saves a point here.'
                : 'History started ${shortDate(points.first.at)}. You\'ll see a line once your mark changes.')
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Over time', style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 4),
                  HistoryChart(
                    points: _timePoints(points),
                    startLabel: shortDate(points.first.at),
                    endLabel: shortDate(points.last.at),
                    goal: goal,
                  ),
                ],
              ),
      );
}

class _ChangesCard extends StatelessWidget {
  const _ChangesCard({required this.points});
  final List<MarkPoint> points;

  @override
  Widget build(BuildContext context) {
    if (points.isEmpty) return const SizedBox.shrink();
    final rows = <Widget>[];
    for (var i = points.length - 1; i >= 0 && rows.length < 30; i--) {
      rows.add(_ChangeRow(
        title: shortDateTime(points[i].at),
        value: points[i].mark,
        delta: i == 0 ? null : points[i].mark - points[i - 1].mark,
      ));
    }
    return SoftCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Changes', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          ...rows,
        ],
      ),
    );
  }
}

class _ChangeRow extends StatelessWidget {
  const _ChangeRow({required this.title, required this.value, this.delta});
  final String title;
  final double value;
  final double? delta;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final d = delta;
    final up = d != null && d >= 0.05;
    final down = d != null && d <= -0.05;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(
        children: [
          Expanded(child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13.5))),
          const SizedBox(width: 8),
          if (d != null)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: (up ? Palette.success : down ? Palette.coral : colors.muted).withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                up ? '+${d.toStringAsFixed(1)}' : down ? d.toStringAsFixed(1) : '±0',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: up ? Palette.success : down ? Palette.coral : colors.muted,
                ),
              ),
            ),
          const SizedBox(width: 10),
          SizedBox(
            width: 56,
            child: Text(formatPercent(value),
                textAlign: TextAlign.right, style: const TextStyle(fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty(this.message);
  final String message;

  @override
  Widget build(BuildContext context) => Row(
        children: [
          Icon(Icons.show_chart_rounded, color: AppColors.of(context).muted),
          const SizedBox(width: 12),
          Expanded(child: Text(message, style: const TextStyle(fontSize: 13, height: 1.4))),
        ],
      );
}

class _RecordingNote extends StatelessWidget {
  const _RecordingNote();

  @override
  Widget build(BuildContext context) => Text(
        'TeachAssist doesn\'t keep dates, so the app records your marks itself whenever they change: '
        'when you open the app, and every ~2 hours in the background if "Remember me" is on.',
        style: TextStyle(color: AppColors.of(context).muted, fontSize: 12),
      );
}

class _GoalCard extends StatelessWidget {
  const _GoalCard({required this.current, required this.goal, required this.what, required this.onChanged});
  final double? current;
  final double? goal;

  /// "average" or "mark in Physics", used in the editor's wording.
  final String what;
  final Future<void> Function(double?) onChanged;

  Future<void> _edit(BuildContext context) async {
    final result = await showGoalEditor(
      context,
      title: goal == null ? 'Set a goal' : 'Edit your goal',
      subtitle: 'What do you want your $what to be?',
      initial: goal,
      current: current,
    );
    if (result != null) await onChanged(result.goal);
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final g = goal;
    if (g == null) {
      return SoftCard(
        onTap: () => _edit(context),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(color: colors.softFill, borderRadius: BorderRadius.circular(14)),
              child: const Icon(Icons.flag_rounded, color: Palette.coral),
            ),
            const SizedBox(width: 14),
            const Expanded(
              child: Text('Set a goal', style: TextStyle(fontWeight: FontWeight.w700)),
            ),
            Icon(Icons.add_rounded, color: colors.muted),
          ],
        ),
      );
    }
    return SoftCard(
      onTap: () => _edit(context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.flag_rounded, color: Palette.coral, size: 20),
              const SizedBox(width: 8),
              Expanded(child: Text(goalCaption(current, g), style: const TextStyle(fontWeight: FontWeight.w700))),
              Icon(Icons.edit_rounded, color: colors.muted, size: 18),
            ],
          ),
          const SizedBox(height: 12),
          GoalTrack(current: current, goal: g),
          const SizedBox(height: 6),
          Row(
            children: [
              Text('50%', style: TextStyle(color: colors.muted, fontSize: 11)),
              const Spacer(),
              Text('100%', style: TextStyle(color: colors.muted, fontSize: 11)),
            ],
          ),
        ],
      ),
    );
  }
}
