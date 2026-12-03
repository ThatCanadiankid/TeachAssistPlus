/// A small line chart for mark history. Tap or drag to inspect a point.
library;

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'theme.dart';

class ChartPoint {
  const ChartPoint(this.x, this.y, this.label);

  /// Position on the x axis (milliseconds for time, index for sequences).
  final double x;

  /// Mark in percent.
  final double y;

  /// Shown when the point is selected, e.g. "Dec 1" or an assessment name.
  final String label;
}

class HistoryChart extends StatefulWidget {
  const HistoryChart({
    super.key,
    required this.points,
    this.height = 210,
    this.startLabel,
    this.endLabel,
    this.goal,
  });

  final List<ChartPoint> points;

  /// Draws a dashed "goal" line at this mark.
  final double? goal;
  final double height;

  /// Captions under the first and last point (e.g. dates).
  final String? startLabel;
  final String? endLabel;

  @override
  State<HistoryChart> createState() => _HistoryChartState();
}

class _HistoryChartState extends State<HistoryChart> {
  int? _selected;

  @override
  void didUpdateWidget(HistoryChart old) {
    super.didUpdateWidget(old);
    if (old.points.length != widget.points.length) _selected = null;
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final pts = widget.points;
    final sel = _selected == null || _selected! >= pts.length ? pts.length - 1 : _selected!;
    final focus = pts.isEmpty ? null : pts[sel];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          height: 40,
          child: focus == null
              ? null
              : Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text('${focus.y.toStringAsFixed(1)}%',
                        style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800, letterSpacing: -0.5)),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.only(bottom: 3),
                        child: Text(focus.label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: colors.muted, fontSize: 13)),
                      ),
                    ),
                  ],
                ),
        ),
        const SizedBox(height: 8),
        LayoutBuilder(
          builder: (context, box) {
            void pick(Offset p) {
              if (pts.isEmpty) return;
              final geo = _Geometry(pts, Size(box.maxWidth, widget.height), goal: widget.goal);
              var best = 0;
              var bestDist = double.infinity;
              for (var i = 0; i < pts.length; i++) {
                final d = (geo.toOffset(pts[i]).dx - p.dx).abs();
                if (d < bestDist) {
                  best = i;
                  bestDist = d;
                }
              }
              setState(() => _selected = best);
            }

            return GestureDetector(
              onTapDown: (d) => pick(d.localPosition),
              onHorizontalDragUpdate: (d) => pick(d.localPosition),
              child: CustomPaint(
                size: Size(box.maxWidth, widget.height),
                painter: _ChartPainter(
                  points: pts,
                  goal: widget.goal,
                  selected: sel,
                  line: Palette.coral,
                  grid: colors.track,
                  label: colors.muted,
                  dotFill: colors.card,
                ),
              ),
            );
          },
        ),
        if (widget.startLabel != null || widget.endLabel != null) ...[
          const SizedBox(height: 6),
          Row(
            children: [
              Text(widget.startLabel ?? '', style: TextStyle(color: colors.muted, fontSize: 11.5)),
              const Spacer(),
              Text(widget.endLabel ?? '', style: TextStyle(color: colors.muted, fontSize: 11.5)),
            ],
          ),
        ],
      ],
    );
  }
}

/// Maps data to pixels, leaving room on the left for y labels.
class _Geometry {
  _Geometry(this.points, this.size, {double? goal}) {
    final ys = [...points.map((p) => p.y), ?goal];
    var lo = ys.reduce(math.min);
    var hi = ys.reduce(math.max);
    // Pad and snap to multiples of 5 so the axis reads nicely.
    lo = ((lo - 2) / 5).floor() * 5.0;
    hi = ((hi + 2) / 5).ceil() * 5.0;
    if (hi - lo < 10) {
      final mid = (hi + lo) / 2;
      lo = mid - 5;
      hi = mid + 5;
    }
    minY = math.max(0, lo);
    maxY = math.min(100, hi);
    if (maxY - minY < 5) minY = maxY - 5;
    minX = points.first.x;
    maxX = points.last.x;
  }

  static const leftPad = 34.0;
  static const topPad = 10.0;
  static const bottomPad = 10.0;
  static const rightPad = 10.0;

  final List<ChartPoint> points;
  final Size size;
  late double minY, maxY, minX, maxX;

  Offset toOffset(ChartPoint p) {
    final w = size.width - leftPad - rightPad;
    final h = size.height - topPad - bottomPad;
    final fx = maxX == minX ? 0.5 : (p.x - minX) / (maxX - minX);
    final fy = (p.y - minY) / (maxY - minY);
    return Offset(leftPad + fx * w, topPad + (1 - fy) * h);
  }

  double yFor(double v) => topPad + (1 - (v - minY) / (maxY - minY)) * (size.height - topPad - bottomPad);
}

class _ChartPainter extends CustomPainter {
  _ChartPainter({
    required this.points,
    this.goal,
    required this.selected,
    required this.line,
    required this.grid,
    required this.label,
    required this.dotFill,
  });

  final List<ChartPoint> points;
  final double? goal;
  final int selected;
  final Color line;
  final Color grid;
  final Color label;
  final Color dotFill;

  @override
  void paint(Canvas canvas, Size size) {
    if (points.isEmpty) return;
    final g = _Geometry(points, size, goal: goal);

    // Grid lines with labels.
    final gridPaint = Paint()
      ..color = grid
      ..strokeWidth = 1;
    for (var i = 0; i <= 3; i++) {
      final v = g.minY + (g.maxY - g.minY) * i / 3;
      final y = g.yFor(v);
      canvas.drawLine(Offset(_Geometry.leftPad, y), Offset(size.width - _Geometry.rightPad, y), gridPaint);
      final tp = TextPainter(
        text: TextSpan(text: v.round().toString(), style: TextStyle(color: label, fontSize: 11, fontFamily: 'Montserrat')),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(0, y - tp.height / 2));
    }

    final offsets = [for (final p in points) g.toOffset(p)];

    final goalValue = goal;
    if (goalValue != null) {
      final y = g.yFor(goalValue);
      final dash = Paint()
        ..color = label
        ..strokeWidth = 1.5;
      for (var x = _Geometry.leftPad; x < size.width - _Geometry.rightPad; x += 9) {
        canvas.drawLine(Offset(x, y), Offset(math.min(x + 5, size.width - _Geometry.rightPad), y), dash);
      }
      final tp = TextPainter(
        text: TextSpan(
          text: 'goal',
          style: TextStyle(color: label, fontSize: 10.5, fontWeight: FontWeight.w600, fontFamily: 'Montserrat'),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(size.width - _Geometry.rightPad - tp.width, y - tp.height - 2));
    }

    if (offsets.length > 1) {
      // Smooth-ish line through the points.
      final path = Path()..moveTo(offsets.first.dx, offsets.first.dy);
      for (var i = 1; i < offsets.length; i++) {
        final a = offsets[i - 1], b = offsets[i];
        final mx = (a.dx + b.dx) / 2;
        path.cubicTo(mx, a.dy, mx, b.dy, b.dx, b.dy);
      }
      final fill = Path.from(path)
        ..lineTo(offsets.last.dx, size.height - _Geometry.bottomPad)
        ..lineTo(offsets.first.dx, size.height - _Geometry.bottomPad)
        ..close();
      canvas.drawPath(
        fill,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [line.withValues(alpha: 0.28), line.withValues(alpha: 0.0)],
          ).createShader(Offset.zero & size),
      );
      canvas.drawPath(
        path,
        Paint()
          ..color = line
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3
          ..strokeCap = StrokeCap.round,
      );
    }

    // Dots (small ones only when there aren't too many).
    if (offsets.length <= 40) {
      for (final o in offsets) {
        canvas.drawCircle(o, 3.2, Paint()..color = line);
      }
    }
    final s = offsets[selected];
    canvas.drawLine(
      Offset(s.dx, _Geometry.topPad),
      Offset(s.dx, size.height - _Geometry.bottomPad),
      Paint()
        ..color = line.withValues(alpha: 0.35)
        ..strokeWidth = 1.5,
    );
    canvas.drawCircle(s, 7.5, Paint()..color = line);
    canvas.drawCircle(s, 4, Paint()..color = dotFill);
  }

  @override
  bool shouldRepaint(_ChartPainter old) =>
      old.points != points || old.selected != selected || old.line != line || old.grid != grid || old.goal != goal;
}
