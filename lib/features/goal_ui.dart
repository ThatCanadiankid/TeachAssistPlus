import 'package:material_ui/material_ui.dart';

import '../app/theme.dart';

/// Lowest point of the goal track. Below a pass the bar would mean little.
const _trackMin = 50.0;

/// A bar from 50% to 100% filled up to [current], with a tick at [goal],
/// so you can see how far you are from your goal at a glance.
class GoalTrack extends StatelessWidget {
  const GoalTrack({
    super.key,
    required this.current,
    required this.goal,
    this.onDark = false,
    this.height = 10,
  });

  final double? current;
  final double goal;
  final bool onDark;
  final double height;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final track = onDark ? colors.onStrong.withValues(alpha: 0.15) : colors.track;
    final tick = onDark ? colors.onStrong : colors.strong;
    final reached = current != null && current! >= goal;
    double frac(double v) => ((v - _trackMin) / (100 - _trackMin)).clamp(0.0, 1.0);

    return LayoutBuilder(
      builder: (context, box) {
        final w = box.maxWidth;
        return SizedBox(
          height: height + 8,
          child: Stack(
            clipBehavior: Clip.none,
            alignment: Alignment.centerLeft,
            children: [
              Container(
                height: height,
                decoration: BoxDecoration(color: track, borderRadius: BorderRadius.circular(height)),
              ),
              AnimatedContainer(
                duration: const Duration(milliseconds: 500),
                curve: Curves.easeOutCubic,
                height: height,
                width: current == null ? 0 : w * frac(current!),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(height),
                  gradient: LinearGradient(
                    colors: reached
                        ? const [Color(0xFF7BD3A0), Palette.success]
                        : const [Palette.coralSoft, Palette.coral],
                  ),
                ),
              ),
              Positioned(
                left: (w * frac(goal) - 1.5).clamp(0, w - 3),
                top: 0,
                bottom: 0,
                child: Container(
                  width: 3,
                  decoration: BoxDecoration(color: tick, borderRadius: BorderRadius.circular(2)),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// "Goal 90% · 4.1 to go" / "Goal 90% · reached".
String goalCaption(double? current, double goal) {
  final g = _fmt(goal);
  if (current == null) return 'Goal $g';
  final gap = goal - current;
  if (gap <= 0) return 'Goal $g · reached';
  return 'Goal $g · ${gap.toStringAsFixed(1)} to go';
}

String _fmt(double v) => '${v == v.roundToDouble() ? v.round() : v.toStringAsFixed(1)}%';

/// Result of the goal editor: [goal] is null when the goal was removed.
class GoalEdit {
  const GoalEdit(this.goal);
  final double? goal;
}

/// Bottom sheet to set, change or remove a goal. Returns null if cancelled.
Future<GoalEdit?> showGoalEditor(
  BuildContext context, {
  required String title,
  required String subtitle,
  double? initial,
  double? current,
}) {
  return showModalBottomSheet<GoalEdit>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    backgroundColor: AppColors.of(context).card,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
    builder: (_) => _GoalEditor(title: title, subtitle: subtitle, initial: initial, current: current),
  );
}

class _GoalEditor extends StatefulWidget {
  const _GoalEditor({required this.title, required this.subtitle, this.initial, this.current});
  final String title;
  final String subtitle;
  final double? initial;
  final double? current;

  @override
  State<_GoalEditor> createState() => _GoalEditorState();
}

class _GoalEditorState extends State<_GoalEditor> {
  late double _goal = widget.initial ?? _suggest(widget.current);

  static double _suggest(double? current) {
    if (current == null) return 85;
    return ((current / 5).ceil() * 5.0).clamp(60, 100);
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.title, style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 4),
            Text(widget.subtitle, style: TextStyle(color: colors.muted, fontSize: 13)),
            const SizedBox(height: 18),
            GoalPicker(value: _goal, onChanged: (v) => setState(() => _goal = v)),
            if (widget.current != null) ...[
              const SizedBox(height: 14),
              GoalTrack(current: widget.current, goal: _goal),
              const SizedBox(height: 6),
              Text(goalCaption(widget.current, _goal), style: TextStyle(color: colors.muted, fontSize: 12.5)),
            ],
            const SizedBox(height: 20),
            Row(
              children: [
                if (widget.initial != null)
                  TextButton(
                    onPressed: () => Navigator.pop(context, const GoalEdit(null)),
                    child: const Text('Remove goal'),
                  ),
                const Spacer(),
                FilledButton(
                  style: FilledButton.styleFrom(minimumSize: const Size(120, 48)),
                  onPressed: () => Navigator.pop(context, GoalEdit(_goal)),
                  child: const Text('Save'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Big number + slider + quick picks. Shared by the editor and setup.
class GoalPicker extends StatelessWidget {
  const GoalPicker({super.key, required this.value, required this.onChanged});
  final double value;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(_fmt(value),
            style: const TextStyle(fontSize: 40, fontWeight: FontWeight.w800, color: Palette.coral, letterSpacing: -1)),
        Slider(value: value, min: 50, max: 100, divisions: 100, onChanged: onChanged),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final v in const [75.0, 80.0, 85.0, 90.0, 95.0])
              ChoiceChip(
                label: Text('${v.round()}%'),
                selected: value == v,
                showCheckmark: false,
                onSelected: (_) => onChanged(v),
              ),
          ],
        ),
      ],
    );
  }
}
