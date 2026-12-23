import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

import 'motion.dart';
import 'theme.dart';

/// Smooth line for the last ~60 values with a soft gradient fill.
class Sparkline extends StatelessWidget {
  final List<List<double>> series;
  final List<Color> colors;
  final double height;
  final double? maxY;
  final int capacity;
  const Sparkline({super.key, required this.series, required this.colors, this.height = 64, this.maxY, this.capacity = 60});

  @override
  Widget build(BuildContext context) => SizedBox(
        height: height,
        width: double.infinity,
        child: DrawIn(
          child: RepaintBoundary(
            child: CustomPaint(painter: _SparkPainter(series.map((s) => List<double>.of(s)).toList(), colors, maxY, capacity)),
          ),
        ),
      );
}

class _SparkPainter extends CustomPainter {
  final List<List<double>> series;
  final List<Color> colors;
  final double? maxY;
  final int capacity;
  _SparkPainter(this.series, this.colors, this.maxY, this.capacity);

  @override
  void paint(Canvas canvas, Size size) {
    double top = maxY ?? 0;
    if (maxY == null) {
      for (final s in series) {
        for (final v in s) {
          if (v > top) top = v;
        }
      }
      top = top <= 0 ? 1 : top * 1.15;
    }
    final dx = size.width / (capacity - 1);
    for (var k = 0; k < series.length; k++) {
      final s = series[k];
      if (s.length < 2) continue;
      final pts = <Offset>[
        for (var i = 0; i < s.length; i++)
          Offset((capacity - s.length + i) * dx, size.height - (s[i].clamp(0, top) / top) * (size.height - 4) - 2),
      ];
      final path = Path()..moveTo(pts.first.dx, pts.first.dy);
      for (var i = 1; i < pts.length; i++) {
        final p0 = pts[i - 1], p1 = pts[i];
        final mx = (p0.dx + p1.dx) / 2;
        path.cubicTo(mx, p0.dy, mx, p1.dy, p1.dx, p1.dy);
      }
      final fill = Path.from(path)
        ..lineTo(pts.last.dx, size.height)
        ..lineTo(pts.first.dx, size.height)
        ..close();
      canvas.drawPath(
        fill,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [colors[k].withValues(alpha: 0.30), colors[k].withValues(alpha: 0.0)],
          ).createShader(Offset.zero & size),
      );
      canvas.drawPath(
        path,
        Paint()
          ..color = colors[k]
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.2
          ..strokeCap = StrokeCap.round,
      );
      canvas.drawCircle(pts.last, 3.2, Paint()..color = colors[k]);
    }
  }

  @override
  bool shouldRepaint(covariant _SparkPainter old) => true;
}

/// Circular gauge with a gradient arc that animates to its value.
class RingGauge extends StatelessWidget {
  final double value; // 0..1
  final double size;
  final double stroke;
  final List<Color>? colors;
  final Widget? center;
  const RingGauge({super.key, required this.value, this.size = 120, this.stroke = 11, this.colors, this.center});

  @override
  Widget build(BuildContext context) => SizedBox(
        width: size,
        height: size,
        child: Entrance(
          lag: 0.06,
          child: Center(child: center),
          builder: (_, t, child) => TweenAnimationBuilder<double>(
            tween: Tween(end: value.clamp(0.0, 1.0)),
            duration: const Duration(milliseconds: 600),
            curve: Curves.easeOutCubic,
            builder: (_, v, child) => CustomPaint(painter: _RingPainter(v * t, stroke, colors ?? [AppColors.cyan, AppColors.violet]), child: child),
            child: child,
          ),
        ),
      );
}

class _RingPainter extends CustomPainter {
  final double v;
  final double stroke;
  final List<Color> colors;
  _RingPainter(this.v, this.stroke, this.colors);

  static const start = math.pi * 0.75;
  static const sweep = math.pi * 1.5;

  @override
  void paint(Canvas canvas, Size size) {
    final r = Rect.fromLTWH(stroke / 2, stroke / 2, size.width - stroke, size.height - stroke);
    canvas.drawArc(
      r, start, sweep, false,
      Paint()
        ..color = Colors.white.withValues(alpha: 0.08)
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..strokeCap = StrokeCap.round,
    );
    if (v <= 0.001) return;
    final paint = Paint()
      ..shader = SweepGradient(
        startAngle: start,
        endAngle: start + sweep,
        colors: colors,
        transform: const GradientRotation(0),
      ).createShader(r)
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(r, start, sweep * v, false, paint);
    // glow
    canvas.drawArc(
      r, start, sweep * v, false,
      Paint()
        ..color = colors.last.withValues(alpha: 0.25)
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke + 6
        ..strokeCap = StrokeCap.round
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8),
    );
  }

  @override
  bool shouldRepaint(covariant _RingPainter old) => old.v != v;
}

/// 24 small bars, one per hour.
class HourBars extends StatelessWidget {
  final List<num> values;
  final Color? colorOverride;
  final double height;
  const HourBars(this.values, {super.key, Color? color, this.height = 90}) : colorOverride = color;
  Color get color => colorOverride ?? AppColors.cyan;

  @override
  Widget build(BuildContext context) {
    final maxV = values.fold<num>(0, (a, b) => b > a ? b : a);
    final now = DateTime.now().hour;
    return Column(children: [
      SizedBox(
        height: height,
        child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          for (var h = 0; h < 24; h++)
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 1.5),
                child: Entrance(
                  lag: 0.05 + h * 0.012,
                  builder: (_, t, __) => TweenAnimationBuilder<double>(
                  tween: Tween(end: maxV == 0 ? 0 : values[h] / maxV),
                  duration: Duration(milliseconds: 400 + h * 15),
                  curve: Curves.easeOutCubic,
                  builder: (_, v, __) => Container(
                    height: math.max(3, v * t * height),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(4),
                      gradient: LinearGradient(
                        begin: Alignment.bottomCenter,
                        end: Alignment.topCenter,
                        colors: values[h] == 0
                            ? [Colors.white.withValues(alpha: 0.07), Colors.white.withValues(alpha: 0.07)]
                            : [color.withValues(alpha: 0.45), h == now ? Colors.white : color],
                      ),
                    ),
                  ),
                ),
                ),
              ),
            ),
        ]),
      ),
      const SizedBox(height: 6),
      const Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
        Text('12 AM', style: T.small),
        Text('6 AM', style: T.small),
        Text('12 PM', style: T.small),
        Text('6 PM', style: T.small),
        Text('11 PM', style: T.small),
      ]),
    ]);
  }
}

/// Line across the whole day: x = minutes since midnight.
class DayLine extends StatelessWidget {
  final List<FlSpot> spots;
  final Color color;
  final double minY;
  final double maxY;
  final String unit;
  const DayLine({super.key, required this.spots, required this.color, this.minY = 0, this.maxY = 100, this.unit = '%'});

  @override
  Widget build(BuildContext context) {
    if (spots.isEmpty) {
      return const SizedBox(height: 140, child: Center(child: Text('No data yet', style: T.sub)));
    }
    // Zoom the time axis to the hours that have data (at least 3 hours wide).
    final firstX = spots.map((s) => s.x).reduce(math.min), lastX = spots.map((s) => s.x).reduce(math.max);
    var x0 = (firstX ~/ 60) * 60.0;
    var x1 = ((lastX / 60).ceil() * 60.0).clamp(x0 + 180, 1440.0);
    if (x1 - x0 < 180) x0 = (x1 - 180).clamp(0.0, 1440.0);
    final span = x1 - x0;
    final xStep = span <= 360 ? 60.0 : span <= 720 ? 120.0 : span <= 1080 ? 180.0 : 360.0;
    // Stretch the value axis if a reading goes past the default range.
    final hi = spots.map((s) => s.y).reduce(math.max), lo = spots.map((s) => s.y).reduce(math.min);
    final yMax = hi > maxY ? ((hi / 10).ceil() * 10.0) : maxY;
    final yMin = lo < minY ? ((lo / 10).floor() * 10.0) : minY;
    return Container(
      height: 160,
      padding: const EdgeInsets.only(top: 12, right: 10),
      child: LineChart(
        LineChartData(
          minX: x0,
          maxX: x1,
          minY: yMin,
          maxY: yMax,
          clipData: const FlClipData.all(),
          gridData: FlGridData(
            show: true,
            drawVerticalLine: false,
            horizontalInterval: (yMax - yMin) / 4,
            getDrawingHorizontalLine: (_) => FlLine(color: Colors.white.withValues(alpha: 0.06), strokeWidth: 1),
          ),
          borderData: FlBorderData(show: false),
          titlesData: FlTitlesData(
            topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
            rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
            leftTitles: AxisTitles(
              sideTitles: SideTitles(
                showTitles: true,
                reservedSize: 38,
                interval: (yMax - yMin) / 2,
                getTitlesWidget: (v, m) => Text('${v.toInt()}$unit', style: T.small),
              ),
            ),
            bottomTitles: AxisTitles(
              sideTitles: SideTitles(
                showTitles: true,
                interval: xStep,
                getTitlesWidget: (v, m) {
                  final h = v ~/ 60;
                  final label = h == 0 || h == 24 ? '12A' : h == 12 ? '12P' : h < 12 ? '${h}A' : '${h - 12}P';
                  return Padding(padding: const EdgeInsets.only(top: 4), child: Text(label, style: T.small));
                },
              ),
            ),
          ),
          lineTouchData: LineTouchData(
            touchTooltipData: LineTouchTooltipData(
              getTooltipColor: (_) => const Color(0xFF1A2040),
              getTooltipItems: (items) => items.map((it) {
                final m = it.x.toInt();
                final h = m ~/ 60, mm = (m % 60).toString().padLeft(2, '0');
                final h12 = h % 12 == 0 ? 12 : h % 12;
                return LineTooltipItem('${it.y.toStringAsFixed(0)}$unit\n$h12:$mm ${h < 12 ? 'AM' : 'PM'}',
                    const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 12));
              }).toList(),
            ),
          ),
          lineBarsData: [
            LineChartBarData(
              spots: spots,
              color: color,
              barWidth: 2.2,
              isCurved: true,
              curveSmoothness: 0.2,
              preventCurveOverShooting: true,
              dotData: FlDotData(show: spots.length < 4),
              belowBarData: BarAreaData(
                show: true,
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [color.withValues(alpha: 0.30), color.withValues(alpha: 0.0)],
                ),
              ),
            ),
          ],
        ),
        duration: const Duration(milliseconds: 300),
      ),
    );
  }
}
