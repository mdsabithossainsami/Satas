import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../ui/glass.dart';
import '../ui/theme.dart';

const _mShort = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/// Day-by-day mobile + Wi-Fi history (like Internet Speed Meter), with a 6-month chart.
class DataHistoryView extends StatefulWidget {
  const DataHistoryView({super.key});
  @override
  State<DataHistoryView> createState() => _DataHistoryViewState();
}

class _Day {
  final DateTime d;
  final int mobile, wifi;
  _Day(this.d, this.mobile, this.wifi);
  int get total => mobile + wifi;
}

class _DataHistoryViewState extends State<DataHistoryView> {
  List<_Day>? days; // newest first
  String? error;
  int? openMonth; // index into months, for the daily chart
  int rows = 40;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await PhoneApi.dataHistory(186);
      var list = [
        for (final j in r) _Day(DateTime.parse(j['day'] as String), (j['mobile'] as num).toInt(), (j['wifi'] as num).toInt()),
      ];
      // drop the empty days before the first day Android has numbers for
      final lastWithData = list.lastIndexWhere((d) => d.total > 0);
      if (lastWithData >= 0) list = list.sublist(0, lastWithData + 1);
      if (mounted) setState(() => days = list);
    } catch (e) {
      if (mounted) setState(() => error = '$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    if (error != null) return EmptyHint(Icons.error_outline, 'Could not read the history', error!);
    final list = days;
    if (list == null) {
      return const Glass(
        child: Column(children: [
          SizedBox(height: 10),
          CircularProgressIndicator(),
          SizedBox(height: 14),
          Text('Reading up to 6 months of history… the first time takes a few seconds', style: T.sub, textAlign: TextAlign.center),
        ]),
      );
    }
    final now = DateTime.now();
    final months = [for (var i = 5; i >= 0; i--) DateTime(now.year, now.month - i)];
    _Day sum(Iterable<_Day> it) => _Day(now, it.fold(0, (a, b) => a + b.mobile), it.fold(0, (a, b) => a + b.wifi));
    final perMonth = [for (final m in months) sum(list.where((d) => d.d.year == m.year && d.d.month == m.month))];
    final sel = openMonth ?? 5;
    final monthDays = list.where((d) => d.d.year == months[sel].year && d.d.month == months[sel].month).toList().reversed.toList();

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Glass(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          CardHeader(Icons.stacked_bar_chart_rounded, AppColors.blue, 'Last 6 months',
              subtitle: 'Tap a month to see its days • ${fmtBytes(perMonth.fold<int>(0, (a, b) => a + b.total))} in total'),
          const SizedBox(height: 16),
          _bars(
            [for (final m in perMonth) m],
            [for (final m in months) _mShort[m.month - 1]],
            selected: sel,
            onTap: (i) => setState(() => openMonth = i),
            height: 150,
          ),
          const SizedBox(height: 18),
          Row(children: [
            Text('${_mShort[months[sel].month - 1]} ${months[sel].year}', style: T.title),
            const Spacer(),
            Text(fmtBytes(perMonth[sel].total), style: T.num.copyWith(fontSize: 16)),
          ]),
          const SizedBox(height: 10),
          if (monthDays.isEmpty)
            const Text('No data for this month (Android keeps about 3 months; Satas keeps every day from now on).', style: T.small)
          else
            _bars(monthDays, [for (final d in monthDays) '${d.d.day}'], height: 110, thin: true),
          const SizedBox(height: 12),
          Row(children: [
            _legend(AppColors.amber, 'Mobile'),
            const SizedBox(width: 16),
            _legend(AppColors.blue, 'Wi-Fi'),
          ]),
        ]),
      ),
      const SizedBox(height: 14),
      Glass(
        padding: const EdgeInsets.fromLTRB(14, 14, 14, 10),
        child: Column(children: [
          _row('', 'Mobile', 'Wi-Fi', 'Total', header: true),
          _sumRow('Last 7 days', sum(list.take(7))),
          _sumRow('Last 30 days', sum(list.take(30))),
          _sumRow('This month', sum(list.where((d) => d.d.year == now.year && d.d.month == now.month))),
          _sumRow('6 months', sum(list)),
        ]),
      ),
      const SizedBox(height: 14),
      Glass(
        padding: const EdgeInsets.fromLTRB(14, 14, 14, 10),
        child: Column(children: [
          _row('Date', 'Mobile', 'Wi-Fi', 'Total', header: true),
          for (final d in list.take(rows)) _dayRow(d, list),
          if (list.length > rows)
            TextButton(
              onPressed: () => setState(() => rows += 60),
              child: Text('Show ${math.min(60, list.length - rows)} more days', style: T.small.copyWith(color: AppColors.cyan)),
            ),
        ]),
      ),
      const SizedBox(height: 10),
      const Padding(
        padding: EdgeInsets.symmetric(horizontal: 8),
        child: Text(
          'Android keeps about 3 months of data history. Satas saves every finished day, so this list keeps growing from today on.',
          style: T.small,
        ),
      ),
    ]);
  }

  Widget _legend(Color c, String t) => Row(children: [
        Container(width: 10, height: 10, decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(3))),
        const SizedBox(width: 6),
        Text(t, style: T.small),
      ]);

  /// Stacked bars: mobile at the bottom, Wi-Fi on top.
  Widget _bars(List<_Day> data, List<String> labels, {int? selected, ValueChanged<int>? onTap, double height = 140, bool thin = false}) {
    final maxV = data.fold<int>(1, (a, b) => math.max(a, b.total));
    return SizedBox(
      height: height + 22,
      child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
        for (var i = 0; i < data.length; i++)
          Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onTap == null ? null : () => onTap(i),
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: thin ? 1 : 6),
                child: Column(mainAxisAlignment: MainAxisAlignment.end, children: [
                  if (!thin) Text(_short(data[i].total), style: T.small.copyWith(fontSize: 9.5)),
                  const SizedBox(height: 3),
                  TweenAnimationBuilder<double>(
                    tween: Tween(end: data[i].total / maxV),
                    duration: const Duration(milliseconds: 550),
                    curve: Curves.easeOutBack,
                    builder: (_, v, __) {
                      final h = math.max(3.0, v.clamp(0.0, 1.15) * (height - 16));
                      final mFrac = data[i].total == 0 ? 0.0 : data[i].mobile / data[i].total;
                      final dim = selected != null && selected != i;
                      return Opacity(
                        opacity: dim ? 0.45 : 1,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(thin ? 3 : 8),
                          child: SizedBox(
                            height: h,
                            child: Column(children: [
                              Expanded(flex: math.max(1, ((1 - mFrac) * 1000).round()), child: Container(color: AppColors.blue)),
                              if (mFrac > 0) Expanded(flex: math.max(1, (mFrac * 1000).round()), child: Container(color: AppColors.amber)),
                            ]),
                          ),
                        ),
                      );
                    },
                  ),
                  const SizedBox(height: 4),
                  if (!thin || data.length <= 12 || i % 5 == 0 || i == data.length - 1)
                    Text(labels[i], style: T.small.copyWith(fontSize: thin ? 9 : 11, color: selected == i ? AppColors.text : null))
                  else
                    const Text('', style: TextStyle(fontSize: 9)),
                ]),
              ),
            ),
          ),
      ]),
    );
  }

  String _short(int b) {
    if (b >= 1 << 30) return '${(b / (1 << 30)).toStringAsFixed(b >= 10 << 30 ? 0 : 1)}G';
    if (b >= 1 << 20) return '${(b / (1 << 20)).toStringAsFixed(0)}M';
    return b == 0 ? '0' : '<1M';
  }

  Widget _row(String a, String b, String c, String d, {bool header = false, Color? color}) {
    final st = header
        ? T.small.copyWith(fontWeight: FontWeight.w800, color: AppColors.cyan)
        : T.sub.copyWith(color: color ?? AppColors.text, fontSize: 12.5, letterSpacing: -0.2);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(children: [
        Expanded(flex: 9, child: Text(a, style: st, maxLines: 1, overflow: TextOverflow.ellipsis)),
        Expanded(flex: 8, child: Text(b, style: st, textAlign: TextAlign.right, maxLines: 1)),
        Expanded(flex: 9, child: Text(c, style: st, textAlign: TextAlign.right, maxLines: 1)),
        Expanded(flex: 9, child: Text(d, style: st.copyWith(fontWeight: FontWeight.w800), textAlign: TextAlign.right, maxLines: 1)),
      ]),
    );
  }

  Widget _sumRow(String label, _Day s) => _row(label, fmtBytes(s.mobile), fmtBytes(s.wifi), fmtBytes(s.total));

  Widget _dayRow(_Day d, List<_Day> all) {
    final today = DateTime.now();
    final isToday = d.d.year == today.year && d.d.month == today.month && d.d.day == today.day;
    final label = isToday ? 'Today' : '${_mShort[d.d.month - 1]} ${d.d.day}${d.d.year == today.year ? '' : ', ${d.d.year}'}';
    final maxT = all.fold<int>(1, (a, b) => math.max(a, b.total));
    return Stack(children: [
      // soft heat bar behind the row, like the green shading in Internet Speed Meter
      Positioned.fill(
        child: FractionallySizedBox(
          alignment: Alignment.centerRight,
          widthFactor: (d.total / maxT).clamp(0.0, 1.0) * 0.5,
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(8),
              gradient: LinearGradient(colors: [AppColors.cyan.withValues(alpha: 0), AppColors.cyan.withValues(alpha: 0.14)]),
            ),
          ),
        ),
      ),
      _row(label, fmtBytes(d.mobile), fmtBytes(d.wifi), fmtBytes(d.total), color: d.total == 0 ? AppColors.faint : null),
    ]);
  }
}
