import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

import 'theme.dart';

const _monthNames = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/// A line over real time (x = milliseconds since 1970). Labels show hours for one day, dates for longer.
class TimeLine extends StatelessWidget {
  final List<FlSpot> spots;
  final Color color;
  final String unit;
  final double? minY, maxY;
  final double height;

  /// A longer silence than this (Mac off or asleep) leaves a hole instead of a made-up line.
  final Duration? hole;
  const TimeLine({super.key, required this.spots, required this.color, this.unit = '', this.minY, this.maxY, this.height = 180, this.hole});

  @override
  Widget build(BuildContext context) {
    if (spots.length < 2) {
      return SizedBox(height: height, child: const Center(child: Text('Not enough readings yet. Satas adds one every 10 minutes.', style: T.sub)));
    }
    final x0 = spots.first.x, x1 = spots.last.x;
    final span = x1 - x0;
    final longSpan = span > 30 * 3600000;
    final hi = spots.map((s) => s.y).reduce(math.max), lo = spots.map((s) => s.y).reduce(math.min);
    final yMax = maxY ?? (hi + math.max(2, (hi - lo) * 0.15)).ceilToDouble();
    final yMin = minY ?? math.max(0, lo - math.max(2, (hi - lo) * 0.15)).floorToDouble();
    // whole hours (or half hours) as marks, so the label is exactly where the line says
    const hour = 3600000.0;
    final step = longSpan ? math.max(1.0, span / 5) : [0.25, 0.5, 1.0, 2.0, 3.0, 4.0, 6.0].firstWhere((h) => span / (h * hour) <= 7, orElse: () => 6.0) * hour;
    String xl(double v) {
      final d = DateTime.fromMillisecondsSinceEpoch(v.toInt());
      if (longSpan) return '${d.day} ${_monthNames[d.month - 1]}';
      final h = d.hour % 12 == 0 ? 12 : d.hour % 12;
      return '$h${d.minute == 0 ? '' : ':${'${d.minute}'.padLeft(2, '0')}'} ${d.hour < 12 ? 'AM' : 'PM'}';
    }

    return SizedBox(
      height: height,
      child: LineChart(LineChartData(
        minX: x0,
        maxX: x1,
        minY: yMin,
        maxY: yMax <= yMin ? yMin + 1 : yMax,
        clipData: const FlClipData.all(),
        gridData: FlGridData(
          drawVerticalLine: false,
          getDrawingHorizontalLine: (_) => FlLine(color: Colors.white.withValues(alpha: 0.06), strokeWidth: 1),
        ),
        borderData: FlBorderData(show: false),
        titlesData: FlTitlesData(
          topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
          rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
          leftTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: 44,
              interval: math.max(1, (yMax - yMin) / 4),
              getTitlesWidget: (v, m) => Text('${v.toStringAsFixed(0)}$unit', style: T.small),
            ),
          ),
          bottomTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: 24,
              interval: step,
              minIncluded: longSpan,
              maxIncluded: false,
              getTitlesWidget: (v, m) => v == m.max || v == m.min && span < 1 ? const SizedBox() : Padding(padding: const EdgeInsets.only(top: 6), child: Text(xl(v), style: T.small)),
            ),
          ),
        ),
        lineTouchData: LineTouchData(
          touchTooltipData: LineTouchTooltipData(
            getTooltipColor: (_) => const Color(0xFF1A2040),
            getTooltipItems: (items) => items.map((it) {
              final d = DateTime.fromMillisecondsSinceEpoch(it.x.toInt());
              final h = d.hour % 12 == 0 ? 12 : d.hour % 12;
              return LineTooltipItem('${it.y.toStringAsFixed(it.y < 10 ? 1 : 0)}$unit\n${d.day} ${_monthNames[d.month - 1]}, $h:${d.minute.toString().padLeft(2, '0')} ${d.hour < 12 ? 'AM' : 'PM'}',
                  const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 12));
            }).toList(),
          ),
        ),
        lineBarsData: [
          LineChartBarData(
            spots: hole == null
                ? spots
                : [
                    for (var i = 0; i < spots.length; i++) ...[
                      if (i > 0 && spots[i].x - spots[i - 1].x > hole!.inMilliseconds) FlSpot.nullSpot,
                      spots[i],
                    ],
                  ],
            color: color,
            barWidth: 2,
            isCurved: true,
            curveSmoothness: 0.15,
            preventCurveOverShooting: true,
            dotData: const FlDotData(show: false),
            belowBarData: BarAreaData(
              show: true,
              gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [color.withValues(alpha: 0.28), color.withValues(alpha: 0)]),
            ),
          ),
        ],
      )),
    );
  }
}

/// 24 thin bars, one per hour of the day.
class ClockBars extends StatelessWidget {
  final List<double> hours;
  final Color color;
  final String Function(double) label;
  final double height;
  const ClockBars(this.hours, {super.key, required this.color, required this.label, this.height = 110});

  static String hour(int h) => '${h % 12 == 0 ? 12 : h % 12}${h < 12 ? 'AM' : 'PM'}';

  @override
  Widget build(BuildContext context) {
    final top = hours.reduce(math.max);
    return SizedBox(
      height: height,
      child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
        for (var h = 0; h < 24; h++)
          Expanded(
            child: Tooltip(
              message: '${hour(h)} – ${hour((h + 1) % 24)}: ${label(hours[h])}',
              waitDuration: const Duration(milliseconds: 150),
              child: Container(
                color: Colors.transparent,
                padding: const EdgeInsets.symmetric(horizontal: 3),
                child: Column(mainAxisAlignment: MainAxisAlignment.end, children: [
                  Container(
                    height: math.max(2, top <= 0 ? 0 : (height - 24) * hours[h] / top),
                    constraints: const BoxConstraints(maxWidth: 22),
                    decoration: BoxDecoration(color: hours[h] > 0 ? color : Colors.white.withValues(alpha: 0.08), borderRadius: const BorderRadius.vertical(top: Radius.circular(4))),
                  ),
                  const SizedBox(height: 6),
                  SizedBox(height: 16, child: h % 4 == 0 ? Text(hour(h), maxLines: 1, softWrap: false, overflow: TextOverflow.visible, style: T.small) : null),
                ]),
              ),
            ),
          ),
      ]),
    );
  }
}

/// One bar per day, or per month when there are more than about four months. [values] newest last; [label]
/// formats a value for the tooltip. [average]: a month shows the average of its days instead of the sum.
class DayBars extends StatelessWidget {
  final List<(DateTime, double)> values;
  final Color color;
  final String Function(double) label;
  final double height;
  final bool average;
  final void Function(DateTime day)? onTap;
  const DayBars({super.key, required this.values, required this.color, required this.label, this.height = 170, this.average = false, this.onTap});

  static List<(DateTime, double)> _months(List<(DateTime, double)> l, bool average) {
    final m = <DateTime, (double, int)>{};
    for (final v in l) {
      final k = DateTime(v.$1.year, v.$1.month);
      m[k] = ((m[k]?.$1 ?? 0) + v.$2, (m[k]?.$2 ?? 0) + (v.$2 == 0 && average ? 0 : 1));
    }
    return [for (final e in m.entries) (e.key, average ? (e.value.$2 == 0 ? 0 : e.value.$1 / e.value.$2) : e.value.$1)];
  }

  @override
  Widget build(BuildContext context) {
    final byMonth = this.values.length > 120;
    final values = byMonth ? _months(this.values, average) : this.values;
    String name(DateTime d) => byMonth ? '${_monthNames[d.month - 1]} ${d.year}' : '${d.day} ${_monthNames[d.month - 1]}';
    final top = values.fold<double>(0, (a, b) => math.max(a, b.$2));
    final every = (values.length / 7).ceil();
    return SizedBox(
      height: height,
      child: BarChart(BarChartData(
        maxY: top <= 0 ? 1 : top * 1.15,
        gridData: const FlGridData(show: false),
        borderData: FlBorderData(show: false),
        titlesData: FlTitlesData(
          topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
          rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
          leftTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
          bottomTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: 24,
              getTitlesWidget: (v, m) {
                final i = v.toInt();
                if (i < 0 || i >= values.length || (values.length - 1 - i) % every != 0) return const SizedBox();
                final d = values[i].$1;
                return Padding(padding: const EdgeInsets.only(top: 6), child: Text(name(d), style: T.small));
              },
            ),
          ),
        ),
        barTouchData: BarTouchData(
          touchCallback: onTap == null || byMonth
              ? null
              : (e, r) {
                  if (e is FlTapUpEvent && r?.spot != null) onTap!(values[r!.spot!.touchedBarGroupIndex].$1);
                },
          touchTooltipData: BarTouchTooltipData(
            getTooltipColor: (_) => const Color(0xFF1A2040),
            getTooltipItem: (g, gi, r, ri) {
              final d = values[g.x].$1;
              return BarTooltipItem('${label(r.toY)}\n${name(d)}', const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 12));
            },
          ),
        ),
        barGroups: [
          for (var i = 0; i < values.length; i++)
            BarChartGroupData(x: i, barRods: [
              BarChartRodData(
                toY: values[i].$2,
                width: (420 / values.length).clamp(3, 24).toDouble(),
                borderRadius: const BorderRadius.vertical(top: Radius.circular(4)),
                gradient: LinearGradient(begin: Alignment.bottomCenter, end: Alignment.topCenter, colors: [color.withValues(alpha: 0.55), color]),
              ),
            ]),
        ],
      )),
    );
  }
}
