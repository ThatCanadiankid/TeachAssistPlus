/// Reusable visual pieces shared by the screens.
library;

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../data/changes.dart' show courseMarkOf;
import '../ta/grade_math.dart';
import '../ta/models.dart';
import 'theme.dart';

// ---------------------------------------------------------------------------
// Decorative circles ("blobs"), as in the reference design.
// ---------------------------------------------------------------------------

enum BlobStyle { header, card, login }

class Blobs extends StatelessWidget {
  const Blobs({super.key, this.style = BlobStyle.card, this.seed = 0});
  final BlobStyle style;
  final int seed;

  @override
  Widget build(BuildContext context) => IgnorePointer(
        child: CustomPaint(
          painter: _BlobPainter(style, seed, AppColors.of(context)),
          size: Size.infinite,
        ),
      );
}

class _BlobPainter extends CustomPainter {
  _BlobPainter(this.style, this.seed, this.colors);
  final BlobStyle style;
  final int seed;
  final AppColors colors;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final coral = Paint()..color = Palette.coral;
    final soft = Paint()..color = Palette.coralSoft.withValues(alpha: 0.85);
    final dark = Paint()..color = colors.strong;
    final cream = Paint()..color = Colors.white.withValues(alpha: 0.75);

    switch (style) {
      case BlobStyle.header:
        canvas.drawCircle(Offset(w * 0.86, h * 0.14), h * 0.20, soft);
        _dots(canvas, Offset(w * 0.93, h * 0.30), h * 0.16, colors.strong);
        canvas.drawArc(Rect.fromCircle(center: Offset(w * 0.74, h * 0.34), radius: h * 0.12),
            math.pi / 2, math.pi, true, dark);
        canvas.drawCircle(Offset(w * 0.82, h * 0.40), h * 0.10, cream);
      case BlobStyle.card:
        canvas.drawCircle(Offset(w * 0.47, h * 1.08), h * 0.30, coral);
        canvas.drawCircle(Offset(w * 0.60, h * 1.02), h * 0.12, cream);
        _dots(canvas, Offset(w * 0.98, h * 0.06), h * 0.22, Colors.white);
        canvas.drawCircle(Offset(w * 0.99, h * 0.99), h * 0.16, soft);
      case BlobStyle.login:
        canvas.drawCircle(Offset(w * 0.95, h * 0.06), w * 0.30, soft);
        canvas.drawCircle(Offset(w * 0.62, h * 0.05), w * 0.045, coral);
        _dots(canvas, Offset(w * 0.80, h * 0.20), w * 0.11, colors.strong);
        canvas.drawArc(Rect.fromCircle(center: Offset(w * 0.0, h * 1.0), radius: w * 0.18),
            -math.pi / 2, math.pi, true, dark);
        canvas.drawCircle(Offset(w * 0.93, h * 0.93), w * 0.05, coral);
    }
  }

  /// A circle made of small dots (the textured circles in the design).
  void _dots(Canvas canvas, Offset center, double radius, Color color) {
    final p = Paint()..color = color.withValues(alpha: 0.55);
    const step = 6.0;
    for (var x = -radius; x <= radius; x += step) {
      for (var y = -radius; y <= radius; y += step) {
        if (x * x + y * y <= radius * radius) {
          canvas.drawCircle(center + Offset(x, y), 1.1, p);
        }
      }
    }
  }

  @override
  bool shouldRepaint(_BlobPainter old) => old.style != style || old.seed != seed;
}

// ---------------------------------------------------------------------------
// Cards and tiles
// ---------------------------------------------------------------------------

class SoftCard extends StatelessWidget {
  const SoftCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(18),
    this.color,
    this.onTap,
    this.radius = 24,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final Color? color;
  final VoidCallback? onTap;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(radius));
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        boxShadow: [BoxShadow(color: c.shadow, blurRadius: 24, offset: const Offset(0, 10))],
      ),
      child: Material(
        color: color ?? c.card,
        shape: shape,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(padding: padding, child: child),
        ),
      ),
    );
  }
}

/// Small rounded square with an icon that hints at the subject.
class SubjectTile extends StatelessWidget {
  const SubjectTile({super.key, required this.code, this.size = 48, this.inverted = false});
  final String code;
  final double size;
  final bool inverted;

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: inverted ? Colors.white.withValues(alpha: 0.12) : c.softFill,
        borderRadius: BorderRadius.circular(size * 0.32),
      ),
      child: Icon(subjectIcon(code), color: Palette.coral, size: size * 0.5),
    );
  }
}

IconData subjectIcon(String code) {
  final c = code.toUpperCase();
  if (c.startsWith('LUNCH')) return Icons.restaurant_rounded;
  if (c.startsWith('NOCOURSE') || c.startsWith('SPARE')) return Icons.free_breakfast_rounded;
  if (c.startsWith('ICS') || c.startsWith('TEJ') || c.startsWith('ICD')) return Icons.code_rounded;
  if (c.startsWith('SPH')) return Icons.bolt_rounded;
  if (c.startsWith('SCH')) return Icons.science_rounded;
  if (c.startsWith('SBI')) return Icons.eco_rounded;
  if (c.startsWith('SES') || c.startsWith('SNC')) return Icons.public_rounded;
  if (c.startsWith('M')) return Icons.functions_rounded;
  if (c.startsWith('ENG') || c.startsWith('E')) return Icons.menu_book_rounded;
  if (c.startsWith('F') || c.startsWith('L')) return Icons.translate_rounded;
  if (c.startsWith('CH') || c.startsWith('CL') || c.startsWith('C')) return Icons.account_balance_rounded;
  if (c.startsWith('HZ')) return Icons.psychology_rounded;
  if (c.startsWith('H')) return Icons.groups_rounded;
  if (c.startsWith('A')) return Icons.palette_rounded;
  if (c.startsWith('P')) return Icons.sports_basketball_rounded;
  if (c.startsWith('B')) return Icons.business_center_rounded;
  if (c.startsWith('G')) return Icons.explore_rounded;
  if (c.startsWith('T')) return Icons.build_rounded;
  return Icons.school_rounded;
}

// ---------------------------------------------------------------------------
// Marks
// ---------------------------------------------------------------------------

/// How a mark should be displayed.
class MarkLabel {
  const MarkLabel(this.text, {this.approximate = false, this.isLevel = false});
  final String text;
  final bool approximate;
  final bool isLevel;

  /// Percent (from [percent]) unless TA reported a level and [showPercent]
  /// is off, in which case the level text is shown.
  static MarkLabel? of({double? percent, String? taText, bool showPercent = false}) {
    final isLevel = looksLikeLevel(taText);
    if (isLevel && !showPercent) {
      final band = parseLevel(taText);
      return MarkLabel('Level ${band?.label ?? taText}', isLevel: true);
    }
    if (percent != null) return MarkLabel(formatPercent(percent));
    if (isLevel) {
      final band = parseLevel(taText);
      if (band != null) return MarkLabel('≈${band.mid.round()}%', approximate: true);
    }
    return null;
  }
}

String formatPercent(double p) {
  if (p >= 99.95) return '100%';
  return '${p.toStringAsFixed(1)}%';
}

Color markColor(double? percent, BuildContext context) {
  if (percent == null) return AppColors.of(context).muted;
  if (percent >= 80) return Palette.coral;
  if (percent >= 70) return const Color(0xFFE69B3A);
  if (percent >= 60) return const Color(0xFFCFA93C);
  return const Color(0xFFD64545);
}

/// Rounded pill showing a course mark.
class MarkPill extends StatelessWidget {
  const MarkPill({super.key, required this.label, this.percent, this.inverted = false, this.gold = false});
  final String label;
  final double? percent;
  final bool inverted;

  /// The course goal is reached: show the mark in gold.
  final bool gold;

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final color = inverted ? Colors.white : (gold ? Palette.goldDeep : markColor(percent, context));
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      decoration: BoxDecoration(
        color: inverted ? Palette.coral : (gold ? Palette.gold.withValues(alpha: 0.18) : color.withValues(alpha: 0.12)),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontWeight: FontWeight.w700,
          fontSize: 14,
          color: inverted ? Colors.white : (percent == null ? c.muted : color),
        ),
      ),
    );
  }
}

/// A ring showing a percentage, used for the overall average.
class MarkRing extends StatelessWidget {
  const MarkRing({
    super.key,
    required this.percent,
    this.size = 92,
    this.stroke = 9,
    this.trackColor,
    this.color = Palette.coral,
    this.child,
  });
  final double percent;
  final double size;
  final double stroke;
  final Color? trackColor;
  final Color color;
  final Widget? child;

  @override
  Widget build(BuildContext context) => SizedBox(
        width: size,
        height: size,
        child: CustomPaint(
          painter: _RingPainter(percent / 100, stroke, trackColor ?? Colors.white24, color),
          child: Center(child: child),
        ),
      );
}

class _RingPainter extends CustomPainter {
  _RingPainter(this.fraction, this.stroke, this.track, this.color);
  final double fraction;
  final double stroke;
  final Color track;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final r = rect.deflate(stroke / 2);
    final base = Paint()
      ..color = track
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke;
    canvas.drawArc(r, 0, math.pi * 2, false, base);
    final f = fraction.clamp(0.0, 1.0);
    if (f <= 0) return;
    final light = color == Palette.gold ? Palette.goldLight : Color.lerp(color, Colors.white, 0.45)!;

    if (f >= 0.999) {
      // Full ring: a seamless light-to-colour-to-light loop, no caps.
      canvas.drawArc(
        r,
        0,
        math.pi * 2,
        false,
        Paint()
          ..shader = SweepGradient(
            colors: [color, light, color],
            transform: const GradientRotation(-math.pi / 2),
          ).createShader(r)
          ..style = PaintingStyle.stroke
          ..strokeWidth = stroke,
      );
      return;
    }

    // Partial ring: light at the start, full colour at the end. The gradient
    // begins a little before the arc so the rounded start cap stays light.
    // Rounded ends add half the stroke at each end, so a nearly-full arc
    // would close up and look full. Always leave a visible gap until the
    // ring really is full.
    final cap = (stroke / 2) / (r.width / 2);
    final sweep = math.min(math.pi * 2 * f, math.pi * 2 - cap * 2 - 0.14);
    final fg = Paint()
      ..shader = SweepGradient(
        startAngle: 0,
        endAngle: sweep + cap * 2,
        colors: [light, color],
        transform: GradientRotation(-math.pi / 2 - cap),
      ).createShader(r)
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(r, -math.pi / 2, sweep, false, fg);
  }

  @override
  bool shouldRepaint(_RingPainter old) => old.fraction != fraction || old.color != color;
}

/// Short date like "Dec 1, 10:15".
String shortDateTime(DateTime t) {
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  final h = t.hour % 12 == 0 ? 12 : t.hour % 12;
  final m = t.minute.toString().padLeft(2, '0');
  return '${months[t.month - 1]} ${t.day}, $h:$m ${t.hour < 12 ? 'AM' : 'PM'}';
}

String relativeTime(DateTime t, [DateTime? now]) {
  final d = (now ?? DateTime.now()).difference(t);
  if (d.inMinutes < 1) return 'just now';
  if (d.inMinutes < 60) return '${d.inMinutes} min ago';
  if (d.inHours < 24) return '${d.inHours} h ago';
  return shortDateTime(t);
}

/// Mark for a course: our calculation from the report, else TA's number.
double? coursePercent(Course c, CourseReport? r) => courseMarkOf(c, r);

// ---------------------------------------------------------------------------
// Guided pages (setup and the AI assistant wizard)
// ---------------------------------------------------------------------------

/// A guided step: icon in a soft circle, title, text, content, and buttons pinned at the
/// bottom.
class GuidePage extends StatelessWidget {
  const GuidePage({
    super.key,
    required this.icon,
    required this.title,
    this.body,
    this.content,
    required this.actions,
  });

  final IconData icon;
  final String title;
  final String? body;
  final Widget? content;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 8, 24, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const SizedBox(height: 20),
                  Container(
                    width: 64,
                    height: 64,
                    decoration: BoxDecoration(color: colors.softFill, borderRadius: BorderRadius.circular(22)),
                    child: Icon(icon, color: Palette.coral, size: 30),
                  ),
                  const SizedBox(height: 22),
                  Text(title, style: text.headlineSmall),
                  if (body != null) ...[
                    const SizedBox(height: 10),
                    Text(body!, style: text.bodyMedium?.copyWith(color: colors.muted)),
                  ],
                  if (content != null) ...[
                    const SizedBox(height: 24),
                    content!,
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          for (final (i, a) in actions.indexed) ...[if (i > 0) const SizedBox(height: 4), a],
        ],
      ),
    );
  }
}

/// An icon, a bold line and a muted explanation.
class GuidePoint extends StatelessWidget {
  const GuidePoint(this.icon, this.title, this.text, {super.key, this.action});
  final IconData icon;
  final String title;
  final String text;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: Palette.coral, size: 22),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
                const SizedBox(height: 2),
                Text(text, style: TextStyle(color: colors.muted, fontSize: 13, height: 1.4)),
                ?action,
              ],
            ),
          ),
        ],
      ),
    );
  }
}


/// A big tappable option on a guided page.
class ChoiceCard extends StatelessWidget {
  const ChoiceCard({
    super.key,
    required this.icon,
    required this.title,
    required this.text,
    this.badge,
    this.badgeColor,
    this.selected = false,
    this.onTap,
  });

  final IconData icon;
  final String title;
  final String text;
  final String? badge;
  final Color? badgeColor;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: SoftCard(
        onTap: onTap,
        padding: const EdgeInsets.fromLTRB(16, 16, 12, 16),
        color: selected ? Color.alphaBlend(Palette.coral.withValues(alpha: 0.12), colors.card) : null,
        child: Row(
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(color: colors.softFill, borderRadius: BorderRadius.circular(15)),
              child: Icon(icon, color: Palette.coral, size: 22),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                      if (badge != null) Pill(badge!, color: badgeColor ?? Palette.success),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(text, style: TextStyle(color: colors.muted, fontSize: 12.5, height: 1.4)),
                ],
              ),
            ),
            const SizedBox(width: 6),
            Icon(
              selected ? Icons.check_circle_rounded : Icons.chevron_right_rounded,
              color: selected ? Palette.coral : colors.muted,
            ),
          ],
        ),
      ),
    );
  }
}

/// A small coloured label.
class Pill extends StatelessWidget {
  const Pill(this.text, {super.key, this.color = Palette.coral});
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(color: color.withValues(alpha: 0.15), borderRadius: BorderRadius.circular(8)),
        child: Text(text, style: TextStyle(color: color, fontSize: 11, fontWeight: FontWeight.w700)),
      );
}
