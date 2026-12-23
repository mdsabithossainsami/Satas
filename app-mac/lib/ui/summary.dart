// Pieces shared by the tabs: which stretch of time to show, plain bars, and the small summary at the bottom.
import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'glass.dart';
import 'theme.dart';

/// Colours for things that stand side by side in one chart. Fixed order; picked so that colour-blind people can
/// tell neighbours apart too. A thing keeps its colour whatever its rank.
const seriesColors = [Color(0xFF338CED), Color(0xFFE76624), Color(0xFF00A888), Color(0xFFD28E05), Color(0xFFE24D8B), Color(0xFF0AAC23), Color(0xFF9887EF), Color(0xFFEB6263)];
const otherColor = Color(0xFF7C86A6);

const rangeNames = ['7 days', '30 days', '90 days', '1 year', 'All'];
const rangeDays = [7, 30, 90, 365, 0]; // 0 = everything there is

class RangePicker extends StatelessWidget {
  final int selected;
  final ValueChanged<int> onChanged;
  const RangePicker(this.selected, this.onChanged, {super.key});
  @override
  Widget build(BuildContext context) => Segmented(options: rangeNames, selected: selected, onChanged: onChanged);
}

/// Every day of the last [days] (0 = since the first one) until today, with gaps as 0, ready for DayBars.
List<(DateTime, double)> fillDays(Map<String, num> byDay, int days) {
  final now = DateTime.now();
  var n = days;
  if (days == 0) {
    final first = byDay.keys.isEmpty ? null : DateTime.tryParse(byDay.keys.reduce((a, b) => a.compareTo(b) < 0 ? a : b));
    n = first == null ? 7 : math.max(7, DateTime.utc(now.year, now.month, now.day).difference(DateTime.utc(first.year, first.month, first.day)).inDays + 1);
  }
  return [
    for (var i = n - 1; i >= 0; i--)
      () {
        final d = DateTime(now.year, now.month, now.day - i);
        return (d, (byDay['${d.year}-${'${d.month}'.padLeft(2, '0')}-${'${d.day}'.padLeft(2, '0')}'] ?? 0).toDouble());
      }(),
  ];
}

const _mon = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
const _week = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

/// "Today", "Yesterday", "Sat, 20 Dec", "20 Dec 2025"
String dayName(DateTime d) {
  final n = DateTime.now();
  final ago = DateTime.utc(n.year, n.month, n.day).difference(DateTime.utc(d.year, d.month, d.day)).inDays;
  if (ago == 0) return 'Today';
  if (ago == 1) return 'Yesterday';
  return d.year == n.year ? '${_week[d.weekday - 1]}, ${d.day} ${_mon[d.month - 1]}' : '${d.day} ${_mon[d.month - 1]} ${d.year}';
}

/// "3 h 20 m"
String spanText(num seconds) {
  final s = seconds.round();
  return s < 60 ? '$s s' : (s < 3600 ? '${s ~/ 60} m' : '${s ~/ 3600} h ${(s % 3600) ~/ 60} m');
}

/// Name, bar, number. The bars share one scale.
class NameBars extends StatelessWidget {
  final List<(String, double, String, Color)> items;
  final double nameWidth;
  final void Function(int i)? onTap;
  const NameBars(this.items, {super.key, this.nameWidth = 170, this.onTap});
  @override
  Widget build(BuildContext context) {
    final top = items.fold<double>(0, (a, e) => math.max(a, e.$2));
    return Column(children: [
      for (final (i, e) in items.indexed)
        InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: onTap == null ? null : () => onTap!(i),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Row(children: [
              SizedBox(width: nameWidth, child: Text(e.$1, style: T.sub, maxLines: 1, overflow: TextOverflow.ellipsis)),
              const SizedBox(width: 8),
              Expanded(
                child: LayoutBuilder(
                  builder: (_, c) => Align(
                    alignment: Alignment.centerLeft,
                    child: Container(
                      width: e.$2 <= 0 || top <= 0 ? 0 : math.max(3, c.maxWidth * e.$2 / top),
                      height: 12,
                      decoration: BoxDecoration(color: e.$4, borderRadius: const BorderRadius.horizontal(right: Radius.circular(4))),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              ConstrainedBox(constraints: const BoxConstraints(minWidth: 70), child: Text(e.$3, textAlign: TextAlign.right, style: T.body.copyWith(fontWeight: FontWeight.w700))),
            ]),
          ),
        ),
    ]);
  }
}

/// The last card of a tab: the few things worth knowing.
class SummaryCard extends StatelessWidget {
  final List<String> lines;
  final List<(String, String)> numbers;
  final Widget? chart;
  const SummaryCard({super.key, this.lines = const [], this.numbers = const [], this.chart});

  @override
  Widget build(BuildContext context) {
    final l = lines.where((x) => x.isNotEmpty).toList(), n = numbers.where((x) => x.$2.isNotEmpty).toList();
    if (l.isEmpty && n.isEmpty && chart == null) return const SizedBox();
    return Glass(
      tint: AppColors.violet,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        CardHeader(Icons.summarize_rounded, AppColors.violet, 'Summary'),
        if (n.isNotEmpty) ...[const SizedBox(height: 14), InfoGrid(n, minWidth: 170)],
        if (chart != null) ...[const SizedBox(height: 14), chart!],
        if (l.isNotEmpty) const SizedBox(height: 10),
        for (final x in l)
          Padding(
            padding: const EdgeInsets.only(top: 5),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Padding(padding: const EdgeInsets.only(top: 7, right: 10), child: Container(width: 5, height: 5, decoration: BoxDecoration(shape: BoxShape.circle, color: AppColors.violet))),
              Expanded(child: Text(x, style: T.sub.copyWith(height: 1.45))),
            ]),
          ),
      ]),
    );
  }
}

/// Cards next to each other, or below each other when the window is narrow.
class SideBySide extends StatelessWidget {
  final List<Widget> children;
  const SideBySide(this.children, {super.key});
  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (_, c) => c.maxWidth < 380 * children.length
            ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [for (final (i, x) in children.indexed) ...[if (i > 0) const SizedBox(height: 12), x]])
            : Row(crossAxisAlignment: CrossAxisAlignment.start, children: [for (final (i, x) in children.indexed) ...[if (i > 0) const SizedBox(width: 12), Expanded(child: x)]]),
      );
}
