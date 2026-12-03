import 'package:material_ui/material_ui.dart';

import '../app/app.dart';
import '../app/theme.dart';
import '../app/widgets.dart';
import '../ta/grade_math.dart';
import '../ta/models.dart';
import 'final_calculator_screen.dart';
import 'goal_ui.dart';
import 'history_screens.dart';

class CourseScreen extends StatefulWidget {
  const CourseScreen({super.key, required this.course});
  final Course course;

  @override
  State<CourseScreen> createState() => _CourseScreenState();
}

class _CourseScreenState extends State<CourseScreen> {
  /// For courses TA reports as levels: show percentages instead.
  bool _showPercent = false;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    // Re-read the course from the latest snapshot so refreshes show up.
    final course = app.snapshot?.home.courses.firstWhere(
          (c) => c.key == widget.course.key,
          orElse: () => widget.course,
        ) ??
        widget.course;
    final report = app.reportFor(course);
    final colors = AppColors.of(context);
    final taText = course.currentMarkText ?? report?.reportedMarkText;
    final levelCourse = looksLikeLevel(taText);

    final showPercent = _showPercent || !levelCourse;

    return Scaffold(
      body: RefreshIndicator(
        color: Palette.coral,
        onRefresh: app.refresh,
        child: ListView(
          padding: EdgeInsets.zero,
          physics: const AlwaysScrollableScrollPhysics(),
          children: [
            // Peach header with decorations; scrolls with the content.
            Stack(
              children: [
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  height: 300 + MediaQuery.paddingOf(context).top,
                  child: ColoredBox(
                    color: colors.softFill,
                    child: const Blobs(style: BlobStyle.header),
                  ),
                ),
                Padding(
                  padding: EdgeInsets.fromLTRB(20, MediaQuery.paddingOf(context).top + 8, 20, 0),
                  child: Column(
                    children: [
                      Row(
                        children: [
                          _SquareButton(
                            icon: Icons.arrow_back_rounded,
                            tooltip: 'Back',
                            onTap: () => Navigator.of(context).pop(),
                          ),
                          const Spacer(),
                          if (levelCourse)
                            _LevelToggle(
                              showPercent: _showPercent,
                              onChanged: (v) => setState(() => _showPercent = v),
                            ),
                        ],
                      ),
                      const SizedBox(height: 70),
                      _HeaderCard(course: course, report: report, showPercent: _showPercent),
                    ],
                  ),
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 22, 20, 40),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (FinalCalculatorScreen.supports(report)) ...[
                    _CalculatorButton(course: course, report: report!),
                    const SizedBox(height: 16),
                  ],
                  if (report == null)
                    const _NoReport()
                  else if (report.isOverallExpectations)
                    _ExpectationsCard(report: report)
                  else
                    _CategoryChart(report: report, showPercent: showPercent),
                  if (report != null && report.assessments.isNotEmpty) ...[
                    const SizedBox(height: 26),
                    Padding(
                      padding: const EdgeInsets.only(left: 4, bottom: 12),
                      child: Row(
                        children: [
                          Text('Assessments', style: Theme.of(context).textTheme.titleMedium),
                          const Spacer(),
                          Text('newest first', style: TextStyle(color: colors.muted, fontSize: 12)),
                        ],
                      ),
                    ),
                    for (final a in report.assessments.reversed) ...[
                      _AssessmentCard(
                        assessment: a,
                        categories: report.categories,
                        showPercent: showPercent,
                      ),
                      const SizedBox(height: 12),
                    ],
                  ],
                  if (report?.generatedAt != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Center(
                        child: Text(
                          'TeachAssist report generated ${shortDateTime(report!.generatedAt!)}',
                          style: TextStyle(color: colors.muted, fontSize: 12),
                        ),
                      ),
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

class _HeaderCard extends StatelessWidget {
  const _HeaderCard({required this.course, required this.report, required this.showPercent});
  final Course course;
  final CourseReport? report;
  final bool showPercent;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final text = Theme.of(context).textTheme;
    final ours = report == null ? null : courseMark(report!.categories, report!.assessments);
    final percent = ours ?? course.currentMark ?? report?.reportedMark;
    final label = MarkLabel.of(
      percent: percent,
      taText: course.currentMarkText ?? report?.reportedMarkText,
      showPercent: showPercent,
    );
    final courseGoal = AppScope.of(context).courseGoal(course);
    final goalReached = courseGoal != null && percent != null && percent >= courseGoal;
    final taMark = course.currentMark ?? report?.reportedMark;
    final differs = ours != null && taMark != null && (ours - taMark).abs() >= 0.05;
    final details = [
      course.code,
      if (course.block != null) 'Block ${course.block}',
      if (course.room != null) 'Room ${course.room}',
    ].join(' · ');

    return Stack(
      clipBehavior: Clip.none,
      children: [
        SoftCard(
          padding: const EdgeInsets.fromLTRB(20, 44, 20, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(course.displayName, style: text.titleLarge),
              const SizedBox(height: 4),
              Text(details, style: TextStyle(color: colors.muted, fontSize: 13)),
              const SizedBox(height: 18),
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    label?.text ?? 'Hidden',
                    style: TextStyle(
                      fontSize: 40,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -1,
                      color: label == null
                          ? colors.muted
                          : (goalReached ? Palette.goldDeep : Palette.coral),
                      height: 1,
                    ),
                  ),
                  const SizedBox(width: 10),
                  if (label != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: Text(
                        label.isLevel ? 'as reported' : (label.approximate ? 'approx.' : 'course mark'),
                        style: TextStyle(color: colors.muted, fontSize: 12),
                      ),
                    ),
                ],
              ),
              if (AppScope.of(context).courseGoal(course) case final goal?) ...[
                const SizedBox(height: 16),
                GoalTrack(current: percent, goal: goal, height: 8),
                const SizedBox(height: 4),
                Text(goalCaption(percent, goal),
                    style: TextStyle(color: colors.muted, fontSize: 12, fontWeight: FontWeight.w600)),
              ],
              if (course.midtermMark != null || course.finalMark != null || differs) ...[
                const SizedBox(height: 14),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    if (course.midtermMark != null) _InfoChip('Midterm ${course.midtermMark!.round()}%'),
                    if (course.finalMark != null) _InfoChip('Final ${course.finalMark!.round()}%'),
                    if (differs) _InfoChip('TeachAssist shows ${formatPercent(taMark)}'),
                  ],
                ),
              ],
            ],
          ),
        ),
        Positioned(
          top: 12,
          right: 12,
          child: IconButton.filledTonal(
            tooltip: 'Mark history',
            style: IconButton.styleFrom(
              backgroundColor: colors.softFill,
              foregroundColor: Palette.coral,
            ),
            icon: const Icon(Icons.insights_rounded),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => CourseHistoryScreen(course: course)),
            ),
          ),
        ),
        Positioned(
          top: -30,
          left: 20,
          child: Container(
            padding: const EdgeInsets.all(5),
            decoration: BoxDecoration(
              color: colors.card,
              borderRadius: BorderRadius.circular(22),
              boxShadow: [BoxShadow(color: colors.shadow, blurRadius: 16, offset: const Offset(0, 6))],
            ),
            child: SubjectTile(code: course.code, size: 54),
          ),
        ),
      ],
    );
  }
}

class _CategoryChart extends StatelessWidget {
  const _CategoryChart({required this.report, required this.showPercent});
  final CourseReport report;
  final bool showPercent;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final cats = report.categories;
    return SoftCard(
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text('Categories', style: Theme.of(context).textTheme.titleMedium),
              const Spacer(),
              Text('% of course', style: TextStyle(color: colors.muted, fontSize: 12)),
            ],
          ),
          const SizedBox(height: 18),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              for (final c in cats)
                _Bar(
                  category: c,
                  average: categoryAverage(report.assessments, c.key) ?? c.reportedAverage,
                  showPercent: showPercent,
                ),
            ],
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 12,
            runSpacing: 6,
            children: [
              for (final c in cats)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _Dot(color: c.color),
                    const SizedBox(width: 5),
                    Text('${c.key}  ${c.name}', style: TextStyle(color: colors.muted, fontSize: 11.5)),
                  ],
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Bar extends StatelessWidget {
  const _Bar({required this.category, required this.average, required this.showPercent});
  final Category category;
  final double? average;
  final bool showPercent;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final fraction = ((average ?? 0) / 100).clamp(0.0, 1.0);
    final weight = category.weight;
    return Tooltip(
      message: '${category.name}: ${average == null ? 'no marks yet' : formatPercent(average!)}',
      triggerMode: TooltipTriggerMode.tap,
      child: Column(
        children: [
          Text(
            average == null
                ? '—'
                : showPercent
                    ? average!.toStringAsFixed(average! >= 99.95 ? 0 : 1)
                    : 'L${levelForPercent(average!)}',
            style: TextStyle(
              fontWeight: FontWeight.w700,
              fontSize: 12.5,
              color: average == null ? colors.muted : null,
            ),
          ),
          const SizedBox(height: 8),
          Container(
            width: 16,
            height: 130,
            decoration: BoxDecoration(color: colors.track, borderRadius: BorderRadius.circular(10)),
            alignment: Alignment.bottomCenter,
            child: FractionallySizedBox(
              heightFactor: fraction,
              child: Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(10),
                  gradient: const LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Palette.coralSoft, Palette.coral],
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 10),
          Text(category.key, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
          const SizedBox(height: 2),
          Text(
            weight == null ? '' : '${(weight * 100).round()}%',
            style: TextStyle(color: colors.muted, fontSize: 11),
          ),
        ],
      ),
    );
  }
}

class _ExpectationsCard extends StatelessWidget {
  const _ExpectationsCard({required this.report});
  final CourseReport report;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return SoftCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Overall expectations', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 12),
          for (final e in report.expectations) ...[
            Row(
              children: [
                SizedBox(
                  width: 34,
                  child: Text(e.code, style: const TextStyle(fontWeight: FontWeight.w700)),
                ),
                Expanded(
                  child: Text(e.description,
                      maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13)),
                ),
                const SizedBox(width: 8),
                Text(e.percent == null ? '—' : formatPercent(e.percent!),
                    style: TextStyle(fontWeight: FontWeight.w700, color: markColor(e.percent, context))),
              ],
            ),
            const SizedBox(height: 6),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: ((e.percent ?? 0) / 100).clamp(0, 1),
                minHeight: 6,
                backgroundColor: colors.track,
              ),
            ),
            const SizedBox(height: 14),
          ],
        ],
      ),
    );
  }
}

class _AssessmentCard extends StatelessWidget {
  const _AssessmentCard({required this.assessment, required this.categories, required this.showPercent});
  final Assessment assessment;
  final List<Category> categories;
  final bool showPercent;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final pct = assessment.isPending ? null : assessmentPercent(assessment, categories);
    final levelOnly = !showPercent;

    String pillText;
    if (assessment.isPending) {
      pillText = 'Not marked';
    } else if (pct == null) {
      pillText = '—';
    } else if (levelOnly) {
      pillText = 'L${levelForPercent(pct)}';
    } else {
      pillText = formatPercent(pct);
    }

    return SoftCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(assessment.name,
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 14.5,
                      color: assessment.isPending ? colors.muted : null,
                    )),
              ),
              const SizedBox(width: 8),
              MarkPill(label: pillText, percent: pct),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final m in assessment.marks)
                _MarkChip(
                  mark: m,
                  color: _categoryColor(m.categoryKey),
                  showPercent: showPercent,
                ),
            ],
          ),
          if (assessment.feedback != null) ...[
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(color: colors.softFill.withValues(alpha: 0.7), borderRadius: BorderRadius.circular(12)),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(Icons.format_quote_rounded, color: Palette.coral, size: 18),
                  const SizedBox(width: 8),
                  Expanded(child: Text(assessment.feedback!, style: const TextStyle(fontSize: 13))),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  int? _categoryColor(String key) {
    for (final c in categories) {
      if (c.key == key) return c.color;
    }
    return null;
  }
}

class _MarkChip extends StatelessWidget {
  const _MarkChip({required this.mark, required this.color, required this.showPercent});
  final CategoryMark mark;
  final int? color;
  final bool showPercent;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final outOf = _n(mark.outOf);
    String value;
    String? sub;
    switch (mark.status) {
      case MarkStatus.pending:
        value = '– / $outOf';
        sub = 'not marked';
      case MarkStatus.noMark:
        value = 'No mark';
      case MarkStatus.counted:
        if (mark.levelText != null && !showPercent) {
          value = 'Level ${mark.levelText}';
        } else if (mark.levelText != null) {
          final band = parseLevel(mark.levelText);
          value = band == null ? mark.levelText! : '≈${band.mid.round()}%';
        } else {
          value = '${_n(mark.score)} / $outOf';
          if (mark.percent != null) {
            sub = showPercent ? '${mark.percent!.round()}%' : 'L${levelForPercent(mark.percent!)}';
          }
        }
    }
    if (mark.status == MarkStatus.counted && mark.weight == 0) sub = 'no weight';

    final muted = mark.status != MarkStatus.counted || mark.weight == 0;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: colors.softFill.withValues(alpha: muted ? 0.35 : 0.75),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _Dot(color: color),
          const SizedBox(width: 6),
          Text(mark.categoryKey, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12)),
          const SizedBox(width: 6),
          Text(value, style: TextStyle(fontSize: 12, color: muted ? colors.muted : null)),
          if (sub != null) ...[
            const SizedBox(width: 6),
            Text(sub, style: TextStyle(fontSize: 11, color: colors.muted)),
          ],
        ],
      ),
    );
  }

  static String _n(double? v) {
    if (v == null) return '–';
    return v == v.roundToDouble() ? v.toInt().toString() : v.toString();
  }
}

class _Dot extends StatelessWidget {
  const _Dot({required this.color});
  final int? color;

  @override
  Widget build(BuildContext context) => Container(
        width: 9,
        height: 9,
        decoration: BoxDecoration(
          color: color == null ? Palette.coral : Color(0xFF000000 | color!),
          shape: BoxShape.circle,
          border: Border.all(color: Colors.black.withValues(alpha: 0.15), width: 0.5),
        ),
      );
}

class _InfoChip extends StatelessWidget {
  const _InfoChip(this.label);
  final String label;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: AppColors.of(context).softFill,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Text(label, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
      );
}

class _LevelToggle extends StatelessWidget {
  const _LevelToggle({required this.showPercent, required this.onChanged});
  final bool showPercent;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    Widget seg(String label, bool selected, VoidCallback onTap) => GestureDetector(
          onTap: onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
            decoration: BoxDecoration(
              color: selected ? colors.strong : Colors.transparent,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(label,
                style: TextStyle(
                  fontWeight: FontWeight.w600,
                  fontSize: 13,
                  color: selected ? colors.onStrong : null,
                )),
          ),
        );
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(color: colors.card, borderRadius: BorderRadius.circular(16)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          seg('Level', !showPercent, () => onChanged(false)),
          seg('%', showPercent, () => onChanged(true)),
        ],
      ),
    );
  }
}

class _SquareButton extends StatelessWidget {
  const _SquareButton({required this.icon, required this.onTap, this.tooltip});
  final IconData icon;
  final VoidCallback onTap;
  final String? tooltip;

  @override
  Widget build(BuildContext context) => Tooltip(
        message: tooltip ?? '',
        child: SoftCard(
          padding: const EdgeInsets.all(11),
          radius: 15,
          onTap: onTap,
          child: Icon(icon, size: 22),
        ),
      );
}

class _NoReport extends StatelessWidget {
  const _NoReport();

  @override
  Widget build(BuildContext context) => SoftCard(
        child: Row(
          children: [
            Icon(Icons.visibility_off_outlined, color: AppColors.of(context).muted),
            const SizedBox(width: 12),
            const Expanded(
              child: Text(
                "Your teacher hasn't made marks visible for this course yet. "
                'TeachAssist says: "Please see teacher for current status."',
                style: TextStyle(fontSize: 13),
              ),
            ),
          ],
        ),
      );
}

class _CalculatorButton extends StatelessWidget {
  const _CalculatorButton({required this.course, required this.report});
  final Course course;
  final CourseReport report;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return SoftCard(
      padding: const EdgeInsets.all(14),
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => FinalCalculatorScreen(
            course: course,
            report: report,
            goal: AppScope.read(context).courseGoal(course),
          ),
        ),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(color: colors.softFill, borderRadius: BorderRadius.circular(14)),
            child: const Icon(Icons.calculate_rounded, color: Palette.coral),
          ),
          const SizedBox(width: 14),
          const Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('What do I need on the final?', style: TextStyle(fontWeight: FontWeight.w700)),
                SizedBox(height: 2),
                Text('Pick a goal and see the mark you need', style: TextStyle(fontSize: 12.5)),
              ],
            ),
          ),
          Icon(Icons.chevron_right_rounded, color: colors.muted),
        ],
      ),
    );
  }
}
