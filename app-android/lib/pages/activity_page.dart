import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'reels_page.dart';
import '../core/api.dart';
import '../core/edition.dart';
import '../core/format.dart';
import '../core/store.dart';
import '../ui/charts.dart';
import '../ui/glass.dart';
import '../ui/theme.dart';
import 'app_detail_page.dart';

const _months = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];
const _mShort = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
const _wdShort = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

DateTime _dayOnly(DateTime d) => DateTime(d.year, d.month, d.day);
int _daysAgo(DateTime d) => _dayOnly(DateTime.now()).difference(_dayOnly(d)).inDays;
DateTime _fromAgo(int ago) => _dayOnly(DateTime.now()).subtract(Duration(days: ago));
String _dayName(int ago) {
  if (ago == 0) return 'Today';
  if (ago == 1) return 'Yesterday';
  final d = _fromAgo(ago);
  return '${_wdShort[d.weekday - 1]}, ${_mShort[d.month - 1]} ${d.day}';
}

typedef EventRowBuilder = Widget Function(Json e, {bool showDetail, bool showDate});

class ActivityPage extends StatefulWidget {
  final bool active;
  const ActivityPage({super.key, required this.active});
  @override
  State<ActivityPage> createState() => _ActivityPageState();
}

class _ActivityPageState extends State<ActivityPage> with WidgetsBindingObserver {
  int day = 0; // days ago
  bool? access;
  bool notifAccess = false;
  Json? screen;
  List<Json> trend = [];
  int trendDays = 14;
  List<Json> events = [];
  List<Json> usbLog = [];
  List<Json> calendar = [];
  DateTime calMonth = DateTime(DateTime.now().year, DateTime.now().month);
  Json? usb;
  Json? bt;
  Json limits = {};
  bool alertsCollapsed = false;
  List<Json> btDevices = [];
  bool showAllBt = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    Store.flag('alerts_collapsed').then((v) => mounted ? setState(() => alertsCollapsed = v) : null);
    if (widget.active) _load();
  }

  @override
  void didUpdateWidget(ActivityPage old) {
    super.didUpdateWidget(old);
    if (widget.active && !old.active) _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.resumed && widget.active) _load();
  }

  Future<void> _load() async {
    final ok = await PhoneApi.hasUsageAccess();
    final r = await Future.wait<Object?>([
      ok ? PhoneApi.screenActivity(day) : Future.value(null),
      ok ? PhoneApi.usageTrend(trendDays) : Future.value(<Json>[]),
      PhoneApi.events(day),
      PhoneApi.eventsRange(3650, ['USB', 'CHARGER']),
      PhoneApi.usbStatus(),
      PhoneApi.bluetooth(),
      PhoneApi.chargeCalendar(_daysAgo(calMonth) + 1),
      Store.json('limits'),
      PhoneApi.notifAccess(),
      PhoneApi.btHistory(),
    ]);
    if (!mounted) return;
    setState(() {
      access = ok;
      screen = r[0] as Json? ?? screen;
      trend = r[1] as List<Json>;
      events = r[2] as List<Json>;
      usbLog = r[3] as List<Json>;
      usb = r[4] as Json;
      bt = r[5] as Json;
      calendar = r[6] as List<Json>;
      limits = r[7] is Map ? asJson(r[7]) : {};
      notifAccess = r[8] as bool;
      btDevices = r[9] as List<Json>;
    });
  }

  void _setDay(int d) {
    setState(() => day = d);
    _load();
  }

  Future<void> _pickDay() async {
    final d = await showDatePicker(
      context: context,
      initialDate: _fromAgo(day),
      firstDate: DateTime.now().subtract(const Duration(days: 400)),
      lastDate: DateTime.now(),
    );
    if (d != null) _setDay(_daysAgo(d));
  }

  @override
  Widget build(BuildContext context) {
    return GlassPage(
      title: 'Activity',
      subtitle: 'Screen time, alerts, charging and logs',
      onRefresh: _load,
      actions: [
        IconButton(tooltip: 'Pick a day', onPressed: _pickDay, icon: Icon(Icons.calendar_month_rounded, color: AppColors.text)),
      ],
      children: [
        _dayStrip(),
        if (!kFamily) const ReelsCard(),
        if (access == false)
          EmptyHint(Icons.lock_open_rounded, 'Allow usage access', 'Unlock count and screen time need "Usage access" for Satas.',
              action: GlassButton('Open settings', icon: Icons.settings_rounded, onPressed: PhoneApi.openUsageAccess)),
        if (screen != null) _screenCard(screen!),
        if (trend.isNotEmpty) _trendCard(),
        _alertsCard(),
        ..._topRows(),
        _chargeCard(),
        _usbCard(),
        _btCard(),
      ],
    );
  }

  // ---------------- day picker ----------------

  Widget _dayStrip() => SizedBox(
        height: 44,
        child: ListView(
          scrollDirection: Axis.horizontal,
          physics: const BouncingScrollPhysics(),
          children: [
            for (var i = 0; i < 14; i++) Padding(padding: const EdgeInsets.only(right: 8), child: _dayChip(i)),
            if (day >= 14) Padding(padding: const EdgeInsets.only(right: 8), child: _dayChip(day)),
          ],
        ),
      );

  Widget _dayChip(int i) {
    final sel = i == day;
    return Jelly(
      depth: 0.07,
      child: GestureDetector(
        onTap: () => _setDay(i),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(30),
            gradient: sel ? LinearGradient(colors: [AppColors.cyan.withValues(alpha: 0.9), AppColors.violet.withValues(alpha: 0.9)]) : null,
            color: sel ? null : Colors.white.withValues(alpha: 0.07),
            border: Border.all(color: Colors.white.withValues(alpha: sel ? 0.3 : 0.12)),
          ),
          child: Text(_dayName(i), style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13, color: sel ? const Color(0xFF07101F) : AppColors.sub)),
        ),
      ),
    );
  }

  // ---------------- screen time ----------------

  Widget _screenCard(Json s) {
    final unlocks = (s['unlocks'] as num).toInt();
    final ons = (s['screenOns'] as num).toInt();
    final ms = (s['screenMs'] as num).toInt();
    final first = s['firstUnlock'] == null ? null : DateTime.fromMillisecondsSinceEpoch((s['firstUnlock'] as num).toInt());
    final hourly = (s['hourlyUnlocks'] as List).cast<num>();
    final limit = (limits['total'] as num?)?.toInt() ?? 0;
    final over = limit > 0 && ms ~/ 60000 >= limit;
    return Glass(
      tint: over ? AppColors.red : null,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Unlocked • ${_dayName(day)}', style: T.small),
              Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                AnimatedNumber(unlocks.toDouble(), format: (v) => v.toStringAsFixed(0), style: T.hero),
                Padding(padding: const EdgeInsets.only(bottom: 5, left: 6), child: Text(unlocks == 1 ? 'time' : 'times', style: T.unit)),
              ]),
            ]),
          ),
          IconBadge(Icons.lock_open_rounded, AppColors.cyan, size: 46),
        ]),
        const SizedBox(height: 14),
        Row(children: [
          Expanded(child: Stat('Screen time', fmtDuration(Duration(milliseconds: ms)), color: over ? AppColors.red : null)),
          Expanded(child: Stat('Screen turned on', '$ons', unit: ons == 1 ? 'time' : 'times')),
          Expanded(child: Stat('First unlock', first == null ? '—' : fmtTime(first))),
        ]),
        const SizedBox(height: 14),
        Jelly(
          depth: 0.03,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () async {
              final l = await editLimit(context, limits, null, 'your phone');
              if (l != null && mounted) setState(() => limits = l);
            },
            child: Row(children: [
              Icon(Icons.hourglass_bottom_rounded, size: 16, color: over ? AppColors.red : AppColors.amber),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  limit == 0 ? 'Set a daily screen-time limit' : (over ? 'Over your daily limit of ${minsLabel(limit)}' : 'Daily limit: ${minsLabel(limit)}'),
                  style: T.small.copyWith(color: over ? AppColors.red : AppColors.amber, fontWeight: FontWeight.w800),
                ),
              ),
              Icon(Icons.chevron_right_rounded, size: 18, color: AppColors.faint),
            ]),
          ),
        ),
        const SizedBox(height: 16),
        const Text('Unlocks by hour', style: T.small),
        const SizedBox(height: 8),
        HourBars(hourly),
      ]),
    );
  }


  /// Unlocks per day for the last 7 / 14 / 30 days. Tap a bar to open that day.
  Widget _trendCard() {
    var list = trend.reversed.toList(); // oldest first
    if (trendDays < 0) {
      // "All": start at the first day that has anything
      final first = list.indexWhere((d) => ((d['unlocks'] as num?) ?? 0) > 0 || ((d['screenMs'] as num?) ?? 0) > 0);
      if (first > 0) list = list.sublist(first);
    }
    final total = list.fold<int>(0, (a, b) => a + ((b['unlocks'] as num?)?.toInt() ?? 0));
    final withData = list.where((d) => ((d['screenMs'] as num?) ?? 0) > 0).length;
    final avgMs = withData == 0 ? 0 : list.fold<int>(0, (a, b) => a + ((b['screenMs'] as num?)?.toInt() ?? 0)) ~/ withData;
    return Glass(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        CardHeader(Icons.bar_chart_rounded, AppColors.violet, 'Unlocks per day',
            subtitle: '$total unlocks • ${fmtDuration(Duration(milliseconds: avgMs))} screen time a day'),
        const SizedBox(height: 12),
        Segmented(
          options: const ['7 days', '14 days', '30 days', 'All'],
          selected: const [7, 14, 30, -1].indexOf(trendDays),
          onChanged: (i) {
            setState(() => trendDays = const [7, 14, 30, -1][i]);
            _load();
          },
        ),
        const SizedBox(height: 14),
        _bars(list),
        const SizedBox(height: 6),
        Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          Text(list.isEmpty ? '' : _dayName((list.first['daysAgo'] as num).toInt()), style: T.small),
          Text(trendDays < 0 ? '${list.length} days • swipe the bars' : 'Today', style: T.small),
        ]),
      ]),
    );
  }

  /// Up to 30 days fill the width; longer ("All") scrolls sideways, starting at today.
  Widget _bars(List<Json> list) {
    final maxU = list.fold<int>(1, (a, b) => math.max(a, (b['unlocks'] as num?)?.toInt() ?? 0));
    final scroll = list.length > 30;
    Widget bar(Json d) => GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => _setDay((d['daysAgo'] as num).toInt()),
                  child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: list.length > 20 ? 1 : 3),
                    child: Column(mainAxisAlignment: MainAxisAlignment.end, children: [
                      if (list.length <= 14) Text('${(d['unlocks'] as num?)?.toInt() ?? 0}', style: T.small.copyWith(fontSize: 9.5)),
                      const SizedBox(height: 3),
                      TweenAnimationBuilder<double>(
                        tween: Tween(end: ((d['unlocks'] as num?)?.toDouble() ?? 0) / maxU),
                        duration: const Duration(milliseconds: 500),
                        curve: Curves.easeOutBack,
                        builder: (_, v, __) => Container(
                          height: math.max(4, v.clamp(0, 1.2) * 96),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(6),
                            gradient: LinearGradient(
                              begin: Alignment.bottomCenter,
                              end: Alignment.topCenter,
                              colors: (d['daysAgo'] as num).toInt() == day
                                  ? [AppColors.cyan, Colors.white]
                                  : [AppColors.violet.withValues(alpha: 0.5), AppColors.violet],
                            ),
                          ),
                        ),
                      ),
                    ]),
                  ),
                );
    if (!scroll) {
      return SizedBox(
        height: 130,
        child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [for (final d in list) Expanded(child: bar(d))]),
      );
    }
    return SizedBox(
      height: 130,
      child: ListView(
        scrollDirection: Axis.horizontal,
        reverse: true,
        physics: const BouncingScrollPhysics(),
        children: [for (final d in list.reversed) SizedBox(width: 12, child: bar(d))],
      ),
    );
  }

  // ---------------- alerts ----------------

  Widget _eventRow(Json e, {bool showDetail = true, bool showDate = false}) {
    final type = e['type'] as String;
    final (icon, color) = switch (type) {
      'CRITICAL' => (Icons.error_rounded, AppColors.red),
      'WARNING' => (Icons.warning_amber_rounded, AppColors.amber),
      'POWER' => (Icons.power_settings_new_rounded, AppColors.violet),
      'USB' => (Icons.usb_rounded, AppColors.blue),
      'CHARGER' => (Icons.power_rounded, AppColors.green),
      'BLUETOOTH' => (Icons.bluetooth_rounded, AppColors.cyan),
      _ => (Icons.info_outline_rounded, AppColors.sub),
    };
    final t = DateTime.fromMillisecondsSinceEpoch((e['t'] as num).toInt());
    final detail = (e['detail'] as String?) ?? '';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        IconBadge(icon, color, size: 32),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(e['title'] as String, style: T.body.copyWith(fontWeight: FontWeight.w700)),
            if (showDetail && detail.isNotEmpty) Text(detail, style: T.small),
          ]),
        ),
        Text(showDate ? '${_mShort[t.month - 1]} ${t.day}, ${fmtTime(t)}' : fmtTime(t), style: T.small),
      ]),
    );
  }

  Widget _alertsCard() {
    final list = events.where((e) => {'CRITICAL', 'WARNING', 'POWER', 'INFO'}.contains(e['type'])).toList();
    for (final p in asJsonList(screen?['power'])) {
      final t = (p['t'] as num).toInt();
      if (list.any((e) => e['type'] == 'POWER' && ((e['t'] as num).toInt() - t).abs() < 120000)) continue;
      list.add({'t': t, 'type': 'POWER', 'title': p['type'] == 'shutdown' ? 'Phone switched off' : 'Phone started', 'detail': ''});
    }
    list.sort((a, b) => (b['t'] as num).compareTo(a['t'] as num));
    final critical = list.where((e) => e['type'] == 'CRITICAL').length;
    final warnings = list.where((e) => e['type'] == 'WARNING').length;
    return Glass(
      tint: critical > 0 ? AppColors.red : null,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        CardHeader(
          critical > 0 ? Icons.gpp_maybe_rounded : Icons.verified_user_rounded,
          critical > 0 ? AppColors.red : AppColors.green,
          'Critical events',
          subtitle: list.isEmpty ? 'All clear: nothing critical happened' : '$critical critical • $warnings warnings • ${list.length} events',
          trailing: list.isEmpty
              ? null
              : IconButton(
                  tooltip: alertsCollapsed ? 'Show' : 'Minimize',
                  onPressed: () {
                    setState(() => alertsCollapsed = !alertsCollapsed);
                    Store.setFlag('alerts_collapsed', alertsCollapsed);
                  },
                  icon: AnimatedRotation(
                    turns: alertsCollapsed ? 0.5 : 0,
                    duration: const Duration(milliseconds: 250),
                    child: Icon(Icons.keyboard_arrow_up_rounded, color: AppColors.sub),
                  ),
                ),
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 320),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: alertsCollapsed || list.isEmpty
              ? const SizedBox(width: double.infinity)
              : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const SizedBox(height: 8),
                  for (final e in list.take(25)) _eventRow(e),
                  const SizedBox(height: 6),
                  const Text('Checks: overheating, hot or low battery, battery health, RAM running out, phone restarts.', style: T.small),
                ]),
        ),
      ]),
    );
  }

  // ---------------- top apps: used, opened, notifications ----------------

  /// Three swipeable rows: the 5 most used / opened / notifying apps, then "All" at the end.
  List<Widget> _topRows() {
    final apps = asJsonList(screen?['topApps']);
    final notifs = asJsonList(screen?['notificationApps']);
    final byOpens = [...apps.where((a) => ((a['opens'] as num?) ?? 0) > 0)]
      ..sort((a, b) => (b['opens'] as num).compareTo(a['opens'] as num));
    final rows = <Widget>[];
    if (apps.isNotEmpty) {
      rows.add(_appStrip('Most used', Icons.hourglass_bottom_rounded, AppColors.violet, apps,
          (a) => fmtDuration(Duration(milliseconds: (a['ms'] as num).toInt())), 'ms'));
    }
    if (byOpens.isNotEmpty) {
      rows.add(_appStrip('Most opened', Icons.touch_app_rounded, AppColors.cyan, byOpens, (a) => '${a['opens']}×', 'opens'));
    }
    if (kFamily) return rows;
    if (!notifAccess) {
      rows.add(Glass(
        child: Row(children: [
          IconBadge(Icons.notifications_active_rounded, AppColors.amber, size: 42),
          const SizedBox(width: 12),
          const Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Notifications & music', style: T.title),
              Text('Allow notification access to count notifications per app and track your music.', style: T.small),
            ]),
          ),
          GlassButton('Allow', onPressed: PhoneApi.openNotifAccess),
        ]),
      ));
    } else if (notifs.isNotEmpty) {
      rows.add(_appStrip('Most notifications', Icons.notifications_rounded, AppColors.amber, notifs, (a) => '${a['count']}', 'count'));
    }
    return rows;
  }

  Widget _appStrip(String title, IconData icon, Color c, List<Json> list, String Function(Json) value, String key) {
    final top = list.take(5).toList();
    return Glass(
      padding: const EdgeInsets.fromLTRB(16, 14, 0, 14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(
          padding: const EdgeInsets.only(right: 16),
          child: Row(children: [
            Icon(icon, size: 18, color: c),
            const SizedBox(width: 8),
            Expanded(child: Text('$title • ${_dayName(day)}', style: T.title)),
            Text('${list.length} apps', style: T.small),
          ]),
        ),
        const SizedBox(height: 12),
        SizedBox(
          height: 104,
          child: ListView(
            scrollDirection: Axis.horizontal,
            physics: const BouncingScrollPhysics(),
            padding: const EdgeInsets.only(right: 16),
            children: [
              for (var i = 0; i < top.length; i++) _appTile(top[i], value(top[i]), c, i + 1),
              _allTile(c, () => SubPage.open(context, _AllAppsPage(title: '$title • ${_dayName(day)}', apps: list, value: value, color: c))),
            ],
          ),
        ),
      ]),
    );
  }

  Widget _appTile(Json a, String v, Color c, int rank) => Padding(
        padding: const EdgeInsets.only(right: 10),
        child: Jelly(
          depth: 0.06,
          child: GestureDetector(
            onTap: () => AppDetailPage.open(context, a),
            child: Container(
              width: 82,
              padding: const EdgeInsets.fromLTRB(6, 10, 6, 8),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.05),
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
              ),
              child: Column(children: [
                Stack(clipBehavior: Clip.none, children: [
                  AppIcon(a['icon'], '${a['name']}', size: 40),
                  Positioned(
                    right: -6,
                    top: -6,
                    child: Container(
                      width: 18,
                      height: 18,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(color: c, shape: BoxShape.circle),
                      child: Text('$rank', style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w900, color: Color(0xFF07101F))),
                    ),
                  ),
                ]),
                const SizedBox(height: 6),
                Text('${a['name']}', style: T.small.copyWith(color: AppColors.text, fontWeight: FontWeight.w700), maxLines: 1, overflow: TextOverflow.ellipsis),
                Text(v, style: T.small.copyWith(fontSize: 11, color: c, fontWeight: FontWeight.w800), maxLines: 1),
              ]),
            ),
          ),
        ),
      );

  Widget _allTile(Color c, VoidCallback onTap) => Jelly(
        depth: 0.06,
        child: GestureDetector(
          onTap: onTap,
          child: Container(
            width: 82,
            decoration: BoxDecoration(
              color: c.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: c.withValues(alpha: 0.35)),
            ),
            child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              Icon(Icons.apps_rounded, color: c, size: 30),
              const SizedBox(height: 6),
              Text('All', style: T.title.copyWith(fontSize: 14)),
              Icon(Icons.arrow_forward_rounded, size: 14, color: c),
            ]),
          ),
        ),
      );

  // ---------------- charging calendar ----------------

  String _key(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  /// Two-colour scale: cool for a little charging, hot pink for a lot.
  Color _heat(double f) => Color.lerp(AppColors.cyan, AppColors.pink, f.clamp(0, 1))!.withValues(alpha: 0.35 + 0.65 * f.clamp(0, 1));

  Widget _chargeCard() {
    final byDay = {for (final c in calendar) c['day'] as String: c};
    final first = calMonth;
    final daysInMonth = DateTime(first.year, first.month + 1, 0).day;
    final lead = first.weekday - 1; // Monday first
    double maxMah = 1;
    for (final c in calendar) {
      maxMah = math.max(maxMah, (c['chargedMah'] as num?)?.toDouble() ?? 0);
    }
    final today = _dayOnly(DateTime.now());
    final todaySum = byDay[_key(today)];
    var monthMah = 0.0;
    for (var d = 1; d <= daysInMonth; d++) {
      monthMah += (byDay[_key(DateTime(first.year, first.month, d))]?['chargedMah'] as num?)?.toDouble() ?? 0;
    }
    return Glass(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        CardHeader(Icons.battery_charging_full_rounded, AppColors.green, 'Charging calendar', subtitle: 'Tap a day to see how much was charged'),
        const SizedBox(height: 12),
        if (todaySum != null && ((todaySum['samples'] as num?) ?? 0) > 0)
          Row(children: [
            Expanded(child: Stat('Today', ((todaySum['chargedMah'] as num?) ?? 0).toStringAsFixed(0), unit: 'mAh', color: AppColors.green)),
            Expanded(child: Stat('Gained', '${todaySum['chargedPct'] ?? 0}', unit: '%')),
            Expanded(child: Stat('Plugged in', '${todaySum['plugIns'] ?? 0}', unit: (todaySum['plugIns'] ?? 0) == 1 ? 'time' : 'times')),
          ]),
        const SizedBox(height: 14),
        Row(children: [
          IconButton(
            onPressed: () {
              setState(() => calMonth = DateTime(calMonth.year, calMonth.month - 1));
              _load();
            },
            icon: Icon(Icons.chevron_left_rounded, color: AppColors.text),
          ),
          Expanded(
            child: GestureDetector(
              onTap: _pickMonth,
              child: Column(children: [
                Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                  Text('${_months[first.month - 1]} ${first.year}', style: T.title, textAlign: TextAlign.center),
                  Icon(Icons.arrow_drop_down_rounded, color: AppColors.sub),
                ]),
                Text('${monthMah.toStringAsFixed(0)} mAh charged this month', style: T.small),
              ]),
            ),
          ),
          IconButton(
            onPressed: first.year == today.year && first.month == today.month
                ? null
                : () {
                    setState(() => calMonth = DateTime(calMonth.year, calMonth.month + 1));
                    _load();
                  },
            icon: Icon(Icons.chevron_right_rounded, color: AppColors.text),
          ),
        ]),
        const SizedBox(height: 6),
        Row(children: [for (final w in _wdShort) Expanded(child: Text(w.substring(0, 2), style: T.small, textAlign: TextAlign.center))]),
        const SizedBox(height: 6),
        // swipe left/right on the days to change the month
        GestureDetector(
          onHorizontalDragEnd: (d) {
            final v = d.primaryVelocity ?? 0;
            if (v.abs() < 200) return;
            _shiftMonth(v < 0 ? 1 : -1);
          },
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 280),
            transitionBuilder: (c, a) => FadeTransition(
              opacity: a,
              child: ScaleTransition(scale: Tween(begin: 0.96, end: 1.0).animate(a), child: c),
            ),
            child: GridView.count(
              key: ValueKey(first),
              crossAxisCount: 7,
              shrinkWrap: true,
              padding: EdgeInsets.zero,
              physics: const NeverScrollableScrollPhysics(),
              mainAxisSpacing: 6,
              crossAxisSpacing: 6,
              children: [
                for (var i = 0; i < lead; i++) const SizedBox.shrink(),
                for (var d = 1; d <= daysInMonth; d++) _calDay(DateTime(first.year, first.month, d), byDay, maxMah, today),
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),
        Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          const Text('Less  ', style: T.small),
          for (final f in [0.15, 0.4, 0.7, 1.0])
            Container(width: 14, height: 14, margin: const EdgeInsets.symmetric(horizontal: 3), decoration: BoxDecoration(shape: BoxShape.circle, color: _heat(f))),
          const Text('  More charging', style: T.small),
        ]),
      ]),
    );
  }

  void _shiftMonth(int by) {
    final now = DateTime.now();
    final next = DateTime(calMonth.year, calMonth.month + by);
    if (next.isAfter(DateTime(now.year, now.month))) return;
    HapticFeedback.selectionClick();
    setState(() => calMonth = next);
    _load();
  }

  Future<void> _pickMonth() async {
    final d = await showDatePicker(
      context: context,
      initialDate: calMonth,
      firstDate: DateTime(2020),
      lastDate: DateTime.now(),
      initialDatePickerMode: DatePickerMode.year,
      helpText: 'Pick any day of the month',
    );
    if (d != null && mounted) {
      setState(() => calMonth = DateTime(d.year, d.month));
      _load();
    }
  }

  Widget _calDay(DateTime d, Map<String, Json> byDay, double maxMah, DateTime today) {
    final c = byDay[_key(d)];
    final mah = (c?['chargedMah'] as num?)?.toDouble() ?? 0;
    final samples = (c?['samples'] as num?)?.toInt() ?? 0;
    final future = d.isAfter(today);
    final isToday = d == today;
    final f = mah / maxMah;
    return Jelly(
      depth: 0.12,
      child: GestureDetector(
        onTap: future ? null : () => _showDay(d, c),
        child: Container(
          alignment: Alignment.center,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: mah > 0 ? _heat(math.max(0.12, f)) : Colors.white.withValues(alpha: samples > 0 ? 0.08 : 0.03),
            border: Border.all(color: isToday ? Colors.white : Colors.white.withValues(alpha: samples > 0 ? 0.12 : 0.05), width: isToday ? 1.6 : 1),
          ),
          child: Text('${d.day}',
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w800,
                color: future ? AppColors.faint.withValues(alpha: 0.3) : (f > 0.55 ? const Color(0xFF07101F) : AppColors.text),
              )),
        ),
      ),
    );
  }

  void _showDay(DateTime d, Json? c) {
    final samples = (c?['samples'] as num?)?.toInt() ?? 0;
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('${_wdShort[d.weekday - 1]}, ${_months[d.month - 1]} ${d.day}'),
        content: samples == 0
            ? const Text('Nothing recorded this day. Charging is tracked while the background recorder is on.', style: T.sub)
            : Column(mainAxisSize: MainAxisSize.min, children: [
                KV('Charged', '${((c!['chargedMah'] as num?) ?? 0).toStringAsFixed(0)} mAh', color: AppColors.green),
                KV('Battery gained', '${c['chargedPct'] ?? 0}%'),
                KV('Battery used', '${c['usedPct'] ?? 0}%'),
                KV('Plugged in', '${c['plugIns'] ?? 0} times'),
                KV('Time on charger', fmtDuration(Duration(milliseconds: ((c['pluggedMs'] as num?) ?? 0).toInt()))),
                if (((c['maxBatteryTemp'] as num?) ?? -1) > 0) KV('Hottest battery', '${(c['maxBatteryTemp'] as num).toStringAsFixed(1)}°C'),
                if (((c['maxCpuTemp'] as num?) ?? -1) > 0) KV('Hottest processor', '${(c['maxCpuTemp'] as num).toStringAsFixed(1)}°C'),
              ]),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close'))],
      ),
    );
  }

  // ---------------- USB ----------------

  /// "Wall charger 30 times • Computer 12 times …" — only kinds that happened, flowing onto new lines as needed.
  Map<String, (int, IconData, Color)> _usbCounts() {
    final out = <String, (int, IconData, Color)>{};
    void add(String k, IconData i, Color c) => out[k] = ((out[k]?.$1 ?? 0) + 1, i, c);
    for (final e in usbLog) {
      final title = '${e['title']}';
      final detail = '${e['detail'] ?? ''}';
      if (title == 'Charger connected') {
        final kind = detail.split(' • ').first.toLowerCase();
        if (kind.contains('wireless')) {
          add('Wireless charger', Icons.charging_station_rounded, AppColors.green);
        } else if (kind.contains('usb')) {
          add('USB charging (PC/port)', Icons.usb_rounded, AppColors.cyan);
        } else if (kind.contains('dock')) {
          add('Dock', Icons.dock_rounded, AppColors.violet);
        } else {
          add('Wall charger', Icons.power_rounded, AppColors.green);
        }
      } else if (title == 'Connected to a computer') {
        add('Computer (data)', Icons.laptop_rounded, AppColors.blue);
      } else if (title.startsWith('USB device plugged in')) {
        add('USB device', Icons.usb_rounded, AppColors.amber);
      }
    }
    return out;
  }

  Widget _countChip(String label, int n, IconData i, Color c) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: c.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: c.withValues(alpha: 0.3)),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(i, size: 14, color: c),
          const SizedBox(width: 6),
          Text(label, style: T.small.copyWith(color: AppColors.text, fontWeight: FontWeight.w700)),
          Text('  $n×', style: T.small.copyWith(color: c, fontWeight: FontWeight.w900)),
        ]),
      );

  Widget _usbCard() {
    final u = usb ?? const {};
    final modes = (u['modes'] as List?)?.cast<String>() ?? const [];
    final otg = asJsonList(u['otg']);
    final connected = u['dataConnected'] == true;
    final power = (u['power'] as String?) ?? '';
    final inUse = connected || power.isNotEmpty || otg.isNotEmpty;
    final counts = _usbCounts();
    return Glass(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        CardHeader(Icons.usb_rounded, AppColors.blue, 'USB port history',
            subtitle: connected
                ? 'Now: connected to a computer${modes.isEmpty ? '' : ' • ${modes.join(', ')}'}'
                : power.isNotEmpty
                    ? 'Now: charging ($power)'
                    : otg.isNotEmpty
                        ? 'Now: device plugged in'
                        : 'Now: nothing connected',
            trailing: Pill(inUse ? 'In use' : 'Free', inUse ? AppColors.cyan : AppColors.faint)),
        if (counts.isNotEmpty) ...[
          const SizedBox(height: 12),
          Wrap(spacing: 6, runSpacing: 6, children: [for (final e in counts.entries) _countChip(e.key, e.value.$1, e.value.$2, e.value.$3)]),
        ],
        for (final d in otg) KV('Plugged-in device', '${d['maker'] ?? ''} ${d['name']}'.trim()),
        const SizedBox(height: 8),
        if (usbLog.isEmpty)
          const Text('No USB activity recorded yet. Cables, chargers, computers and USB devices will show up here.', style: T.small)
        else ...[
          for (final e in usbLog.take(8)) _eventRow(e, showDate: true),
          if (usbLog.length > 8)
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: () => SubPage.open(context, _UsbHistoryPage(usbLog, _eventRow)),
                child: Text('Show all ${usbLog.length}  ›', style: T.small.copyWith(color: AppColors.cyan)),
              ),
            ),
        ],
      ]),
    );
  }

  // ---------------- Bluetooth ----------------

  static IconData btIcon(String k) => switch (k) {
        'headphones' || 'audio' => Icons.headphones_rounded,
        'speaker' => Icons.speaker_rounded,
        'car' => Icons.directions_car_rounded,
        'tv' => Icons.tv_rounded,
        'phone' => Icons.smartphone_rounded,
        'tablet' => Icons.tablet_android_rounded,
        'computer' => Icons.laptop_rounded,
        'watch' => Icons.watch_rounded,
        'input' => Icons.keyboard_rounded,
        'printer' => Icons.print_rounded,
        'health' => Icons.monitor_heart_rounded,
        _ => Icons.bluetooth_rounded,
      };

  static String btKind(String k) => switch (k) {
        'headphones' || 'audio' => 'Headphones',
        'speaker' => 'Speaker',
        'car' => 'Car',
        'tv' => 'TV',
        'phone' => 'Phone',
        'tablet' => 'Tablet',
        'computer' => 'Computer',
        'watch' => 'Watch',
        'input' => 'Keyboard / mouse',
        'printer' => 'Printer',
        'health' => 'Health device',
        _ => 'Other',
      };

  Widget _btCard() {
    final b = bt ?? const {};
    final log = events.where((e) => e['type'] == 'BLUETOOTH').toList().reversed.toList();
    final byKind = <String, int>{};
    for (final d in btDevices) {
      final n = (d['count'] as num?)?.toInt() ?? 0;
      if (n > 0) byKind[btKind('${d['kind']}')] = (byKind[btKind('${d['kind']}')] ?? 0) + n;
    }
    final kindIcon = {for (final d in btDevices) btKind('${d['kind']}'): btIcon('${d['kind']}')};
    return Glass(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        CardHeader(Icons.bluetooth_rounded, AppColors.cyan, 'Bluetooth',
            subtitle: b['available'] == false
                ? 'Not available'
                : b['enabled'] == true
                    ? 'On${b['name'] != null ? ' • ${b['name']}' : ''}'
                    : 'Off • history is still kept',
            trailing: Pill(b['enabled'] == true ? 'On' : 'Off', b['enabled'] == true ? AppColors.cyan : AppColors.faint)),
        if (b['permission'] == false) ...[
          const SizedBox(height: 10),
          GlassButton('Allow Bluetooth access', icon: Icons.bluetooth_searching_rounded, primary: false, onPressed: () async {
            await PhoneApi.requestPermissions();
            _load();
          }),
        ],
        if (byKind.isNotEmpty) ...[
          const SizedBox(height: 12),
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final e in byKind.entries) _countChip(e.key, e.value, kindIcon[e.key] ?? Icons.bluetooth_rounded, AppColors.cyan),
          ]),
        ],
        const SizedBox(height: 12),
        Text('DEVICES (${btDevices.length})', style: T.label),
        const SizedBox(height: 4),
        if (btDevices.isEmpty) const Text('No Bluetooth device recorded yet.', style: T.small),
        for (final d in btDevices.take(showAllBt ? 200 : 6)) _btRow(d),
        if (btDevices.length > 6)
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: () => setState(() => showAllBt = !showAllBt),
              child: Text(showAllBt ? 'Show less' : 'Show all ${btDevices.length}', style: T.small.copyWith(color: AppColors.cyan)),
            ),
          ),
        const SizedBox(height: 8),
        Text('CONNECTIONS • ${_dayName(day).toUpperCase()}', style: T.label),
        const SizedBox(height: 4),
        if (log.isEmpty) const Text('No connections recorded this day.', style: T.small) else for (final e in log.take(30)) _eventRow(e, showDetail: false),
        const SizedBox(height: 10),
        const Text(
          'Devices stay here even after you unpair them or turn Bluetooth off. Android does not let apps read Bluetooth file-transfer '
          'history; files received over Bluetooth are in Download/Bluetooth.',
          style: T.small,
        ),
      ]),
    );
  }

  Widget _btRow(Json d) {
    final kind = '${d['kind']}';
    final count = (d['count'] as num?)?.toInt() ?? 0;
    final last = (d['last'] as num?)?.toInt();
    final ms = (d['ms'] as num?)?.toInt() ?? 0;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(children: [
        IconBadge(btIcon(kind), d['connected'] == true ? AppColors.cyan : AppColors.sub, size: 34),
        const SizedBox(width: 10),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${d['name'] ?? d['address']}', style: T.body.copyWith(fontWeight: FontWeight.w700), maxLines: 1, overflow: TextOverflow.ellipsis),
            Text(
              [
                btKind(kind),
                if (count > 0) '$count ${count == 1 ? 'time' : 'times'}',
                if (ms > 60000) fmtDuration(Duration(milliseconds: ms)),
                if (last != null) 'last ${_shortWhen(last)}',
                if (d['paired'] != true) 'unpaired',
              ].join(' • '),
              style: T.small,
              maxLines: 2,
            ),
          ]),
        ),
        if (d['connected'] == true) Pill('Connected', AppColors.cyan),
      ]),
    );
  }

  String _shortWhen(int ms) {
    final t = DateTime.fromMillisecondsSinceEpoch(ms);
    final ago = _daysAgo(t);
    return ago == 0 ? 'today ${fmtTime(t)}' : ago == 1 ? 'yesterday' : '${_mShort[t.month - 1]} ${t.day}';
  }
}

/// Every app of one top-list (used / opened / notifications) for the chosen day.
class _AllAppsPage extends StatelessWidget {
  final String title;
  final List<Json> apps;
  final String Function(Json) value;
  final Color color;
  const _AllAppsPage({required this.title, required this.apps, required this.value, required this.color});

  @override
  Widget build(BuildContext context) => GlassPage(
        title: title,
        subtitle: '${apps.length} apps • tap one for details',
        back: true,
        children: [
          Glass(
            padding: const EdgeInsets.fromLTRB(12, 8, 16, 8),
            child: Column(children: [
              for (var i = 0; i < apps.length; i++)
                InkWell(
                  borderRadius: BorderRadius.circular(14),
                  onTap: () => AppDetailPage.open(context, apps[i]),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 7),
                    child: Row(children: [
                      SizedBox(width: 26, child: Text('${i + 1}', style: T.small.copyWith(fontWeight: FontWeight.w800))),
                      AppIcon(apps[i]['icon'], '${apps[i]['name']}', size: 36),
                      const SizedBox(width: 12),
                      Expanded(child: Text('${apps[i]['name']}', style: T.body.copyWith(fontWeight: FontWeight.w700), maxLines: 1, overflow: TextOverflow.ellipsis)),
                      Text(value(apps[i]), style: T.num.copyWith(fontSize: 15, color: color)),
                    ]),
                  ),
                ),
            ]),
          ),
        ],
      );
}

class _UsbHistoryPage extends StatelessWidget {
  final List<Json> log;
  final EventRowBuilder row;
  const _UsbHistoryPage(this.log, this.row);

  @override
  Widget build(BuildContext context) {
    final byDay = <String, List<Json>>{};
    for (final e in log) {
      final t = DateTime.fromMillisecondsSinceEpoch((e['t'] as num).toInt());
      byDay.putIfAbsent(_dayName(_daysAgo(t)), () => []).add(e);
    }
    return GlassPage(
      title: 'USB history',
      subtitle: '${log.length} events in the last 60 days',
      back: true,
      children: [
        for (final entry in byDay.entries) ...[
          SectionLabel(entry.key),
          Glass(child: Column(children: [for (final e in entry.value) row(e)])),
        ],
      ],
    );
  }
}
