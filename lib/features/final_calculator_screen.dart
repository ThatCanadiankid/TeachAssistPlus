import 'package:material_ui/material_ui.dart';

import '../app/theme.dart';
import '../app/widgets.dart';
import '../ta/grade_math.dart';
import '../ta/models.dart';

/// "What do I need on the final to finish with X%?"
class FinalCalculatorScreen extends StatefulWidget {
  const FinalCalculatorScreen({super.key, required this.course, required this.report, this.goal});
  final Course course;
  final CourseReport report;

  /// The course goal, if set: used as the starting target.
  final double? goal;

  /// Whether the calculator makes sense for this report.
  static bool supports(CourseReport? report) {
    if (report == null || report.isOverallExpectations) return false;
    return categoryOutlook(report).any((c) => c.isFinalCandidate);
  }

  @override
  State<FinalCalculatorScreen> createState() => _FinalCalculatorScreenState();
}

class _FinalCalculatorScreenState extends State<FinalCalculatorScreen> {
  late final List<CategoryOutlook> _cats = categoryOutlook(widget.report);
  late Set<String> _finalKeys;
  late double _target;

  /// Estimates for categories that aren't the final: participation, and
  /// anything not marked yet.
  final Map<String, double> _expected = {};

  @override
  void initState() {
    super.initState();
    _finalKeys = defaultFinalKeys(_cats);
    if (_finalKeys.isEmpty) {
      _finalKeys = {for (final c in _cats) if (c.isFinalCandidate) c.key};
    }

    final termCats = _cats.where((c) => c.isMarked && !c.isParticipation).toList();
    final termAvg = termCats.isEmpty
        ? 80.0
        : termCats.map((c) => c.average!).reduce((a, b) => a + b) / termCats.length;
    for (final c in _cats) {
      if (_finalKeys.contains(c.key)) continue;
      if (c.isParticipation) {
        // Participation usually ends close to full marks; start from what's
        // been recorded so far, or 100% if nothing has.
        _expected[c.key] = c.average ?? 100;
      } else if (!c.isMarked) {
        _expected[c.key] = termAvg.clamp(0, 100).toDouble();
      }
    }

    final now = projectedCourseMark(_cats, finalKeys: const {}, finalMark: 0, expected: _expected) ?? 80;
    _target = widget.goal ?? ((now / 5).ceil() * 5).clamp(50, 100).toDouble();
  }

  /// Categories the user can adjust (not the final, and either participation
  /// or not marked yet).
  List<CategoryOutlook> get _adjustable => [
        for (final c in _cats)
          if (!_finalKeys.contains(c.key) && (c.isParticipation || !c.isMarked)) c,
      ];

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final text = Theme.of(context).textTheme;
    final needed = neededOnFinal(_cats, finalKeys: _finalKeys, target: _target, expected: _expected);
    final finalWeight = _cats.where((c) => _finalKeys.contains(c.key)).fold(0.0, (s, c) => s + c.weight);
    final totalWeight = _cats.fold(0.0, (s, c) => s + c.weight);

    return Scaffold(
      appBar: AppBar(title: const Text('Final mark calculator')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 40),
        children: [
          Text(widget.course.displayName, style: text.titleMedium?.copyWith(color: colors.muted)),
          const SizedBox(height: 14),
          _ResultCard(needed: needed, target: _target, finalWeight: finalWeight / totalWeight * 100),
          const SizedBox(height: 18),
          SoftCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text('I want to finish with', style: text.titleMedium),
                    const Spacer(),
                    Text(_pct(_target),
                        style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: Palette.coral)),
                  ],
                ),
                Slider(
                  value: _target,
                  min: 50,
                  max: 100,
                  divisions: 100,
                  onChanged: (v) => setState(() => _target = v),
                ),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final t in const [70.0, 75.0, 80.0, 85.0, 90.0, 95.0])
                      ChoiceChip(
                        label: Text('${t.round()}%'),
                        selected: _target == t,
                        showCheckmark: false,
                        onSelected: (_) => setState(() => _target = t),
                      ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          SoftCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('What counts as the final', style: text.titleMedium),
                const SizedBox(height: 4),
                Text('Tap to change. Already-marked parts use your current mark.',
                    style: TextStyle(color: colors.muted, fontSize: 12.5)),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final c in _cats)
                      if (c.isFinalCandidate || !c.isMarked)
                        FilterChip(
                          label: Text('${c.category.name} · ${(c.weight / totalWeight * 100).round()}%'),
                          selected: _finalKeys.contains(c.key),
                          onSelected: (on) => setState(() {
                            if (on) {
                              _finalKeys = {..._finalKeys, c.key};
                              _expected.remove(c.key);
                            } else {
                              _finalKeys = {..._finalKeys}..remove(c.key);
                              if (c.isParticipation || !c.isMarked) {
                                _expected[c.key] = c.average ?? (c.isParticipation ? 100 : 80);
                              }
                            }
                          }),
                        ),
                  ],
                ),
              ],
            ),
          ),
          for (final c in _adjustable) ...[
            const SizedBox(height: 14),
            _EstimateCard(
              outlook: c,
              share: c.weight / totalWeight * 100,
              value: _expected[c.key] ?? c.average ?? 100,
              onChanged: (v) => setState(() => _expected[c.key] = v),
            ),
          ],
          const SizedBox(height: 14),
          _WhatIfTable(cats: _cats, finalKeys: _finalKeys, expected: _expected),
          const SizedBox(height: 14),
          _Breakdown(cats: _cats, finalKeys: _finalKeys, expected: _expected, needed: needed, totalWeight: totalWeight),
          const SizedBox(height: 12),
          Text(
            'Uses the category weights from TeachAssist. Teachers can change marks and weights, '
            'so treat this as an estimate.',
            style: TextStyle(color: colors.muted, fontSize: 12),
          ),
        ],
      ),
    );
  }
}

class _ResultCard extends StatelessWidget {
  const _ResultCard({required this.needed, required this.target, required this.finalWeight});
  final double? needed;
  final double target;
  final double finalWeight;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final on = colors.onStrong;
    final n = needed;

    String headline;
    String detail;
    if (n == null) {
      headline = '—';
      detail = 'Choose which category is the final.';
    } else if (n > 100) {
      headline = 'Out of reach';
      detail = 'Even 100% on the final won\'t get you to ${_pct(target)}. '
          'You\'d need ${n.toStringAsFixed(1)}%.';
    } else if (n <= 0) {
      headline = 'Already there';
      detail = 'You\'ll finish with at least ${_pct(target)} whatever you get on the final.';
    } else {
      headline = '${n.toStringAsFixed(1)}%';
      detail = 'on the final (${finalWeight.round()}% of your mark) to finish with ${_pct(target)}.';
    }

    return SizedBox(
      height: 170,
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
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text('You need', style: TextStyle(color: on.withValues(alpha: 0.7), fontSize: 13)),
                  const SizedBox(height: 4),
                  Text(headline,
                      style: TextStyle(color: on, fontSize: 36, fontWeight: FontWeight.w800, letterSpacing: -1)),
                  const SizedBox(height: 6),
                  Text(detail, style: TextStyle(color: on.withValues(alpha: 0.8), fontSize: 12.5, height: 1.35)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _EstimateCard extends StatelessWidget {
  const _EstimateCard({required this.outlook, required this.share, required this.value, required this.onChanged});
  final CategoryOutlook outlook;
  final double share;
  final double value;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final note = outlook.isMarked
        ? 'Currently ${formatPercent(outlook.average!)}. ${share.round()}% of your mark. '
            'Adjust if you expect it to change.'
        : 'Not marked yet. ${share.round()}% of your mark. What do you expect to get?';
    return SoftCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  outlook.isParticipation ? 'Expected ${outlook.category.name.toLowerCase()}' : 'Expected ${outlook.category.name}',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              Text(formatPercent(value), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
            ],
          ),
          const SizedBox(height: 4),
          Text(note, style: TextStyle(color: colors.muted, fontSize: 12.5)),
          Slider(value: value.clamp(0, 100), min: 0, max: 100, divisions: 100, onChanged: onChanged),
        ],
      ),
    );
  }
}

class _WhatIfTable extends StatelessWidget {
  const _WhatIfTable({required this.cats, required this.finalKeys, required this.expected});
  final List<CategoryOutlook> cats;
  final Set<String> finalKeys;
  final Map<String, double> expected;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    if (finalKeys.isEmpty) return const SizedBox.shrink();
    return SoftCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('If you get… on the final', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              for (final f in const [50.0, 60.0, 70.0, 80.0, 90.0, 100.0])
                Column(
                  children: [
                    Text('${f.round()}%', style: TextStyle(color: colors.muted, fontSize: 12)),
                    const SizedBox(height: 6),
                    Text(
                      projectedCourseMark(cats, finalKeys: finalKeys, finalMark: f, expected: expected)
                              ?.toStringAsFixed(1) ??
                          '—',
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ],
                ),
            ],
          ),
          const SizedBox(height: 8),
          Text('your course mark', style: TextStyle(color: colors.muted, fontSize: 11.5)),
        ],
      ),
    );
  }
}

class _Breakdown extends StatelessWidget {
  const _Breakdown({
    required this.cats,
    required this.finalKeys,
    required this.expected,
    required this.needed,
    required this.totalWeight,
  });
  final List<CategoryOutlook> cats;
  final Set<String> finalKeys;
  final Map<String, double> expected;
  final double? needed;
  final double totalWeight;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return SoftCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Breakdown', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 10),
          for (final c in cats)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 5),
              child: Row(
                children: [
                  Container(
                    width: 9,
                    height: 9,
                    decoration: BoxDecoration(
                      color: c.category.color == null ? Palette.coral : Color(0xFF000000 | c.category.color!),
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(child: Text(c.category.name, style: const TextStyle(fontSize: 13))),
                  SizedBox(
                    width: 44,
                    child: Text('${(c.weight / totalWeight * 100).round()}%',
                        textAlign: TextAlign.right, style: TextStyle(color: colors.muted, fontSize: 12)),
                  ),
                  SizedBox(
                    width: 92,
                    child: Text(
                      _value(c),
                      textAlign: TextAlign.right,
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 13,
                        color: finalKeys.contains(c.key) ? Palette.coral : null,
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  String _value(CategoryOutlook c) {
    if (finalKeys.contains(c.key)) {
      final n = needed;
      return n == null ? 'final' : 'need ${n.clamp(0, 999).toStringAsFixed(1)}%';
    }
    final e = expected[c.key];
    if (e != null) return 'expect ${e.round()}%';
    return c.average == null ? '—' : formatPercent(c.average!);
  }
}

/// 80 → `80%`, 82.5 → `82.5%`.
String _pct(double v) => '${v == v.roundToDouble() ? v.round() : v.toStringAsFixed(1)}%';
