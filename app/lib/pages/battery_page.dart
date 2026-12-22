import '../core/keep.dart';
import 'dart:async';

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../ui/charts.dart';
import '../ui/glass.dart';
import '../ui/parts.dart';
import '../ui/theme.dart';
import '../ui/time_chart.dart';
import '../ui/summary.dart';
import '../win/charging.dart';
import '../win/electric.dart';
import '../win/live.dart' show LiveState, readBattery;
import '../win/power_log.dart';
import '../win/ps.dart';
import '../win/system.dart' show PcInfo;
import 'battery_cost.dart';
import 'clicks_page.dart' show grouped;
import 'system_widgets.dart' show Section;

/// Power of any PC: what it costs, what is in it and, when it has a battery, all about that: health (wear), cycles, live power in watts, capacity history and recent use.
class BatteryPage extends StatefulWidget {
  final bool back;
  const BatteryPage({super.key, this.back = false});
  @override
  State<BatteryPage> createState() => _BatteryPageState();
}

class _BatteryPageState extends State<BatteryPage> with LiveState, PartsAware {
  Map<String, dynamic>? rep = Keep.get('battery_report');
  num? volt;
  int view = 0; // one of [_views]
  Map<String, dynamic>? pc = PcInfo.cached ?? Keep.get('pc_info');

  static const _views = ['Now', 'Charging', 'Electricity cost', 'Health', 'History', 'This PC'];
  String? err;
  bool busy = true;
  Timer? t;

  static const _spans = [1, ...rangeDays];
  int range = 0;
  int trip = 12;
  List<PowerDay> days = PowerDay.last(1), all = [];

  static const _report = r'''
$f = "$env:TEMP\satas_bat.xml"; powercfg /batteryreport /xml /output $f | Out-Null; [xml]$x = Get-Content $f; Remove-Item $f
$b = @($x.BatteryReport.Batteries.Battery)[0]
if ($b) {
$out = [pscustomobject]@{
  id = $b.Id; maker = $b.Manufacturer; chem = $b.Chemistry; design = [double]$b.DesignCapacity; full = [double]$b.FullChargeCapacity; cycles = [int]$b.CycleCount
  pc = $x.BatteryReport.SystemInformation.SystemProductName; plan = ((powercfg /getactivescheme) -replace '^.*\((.*)\).*$', '$1')
  history = @($x.BatteryReport.History.HistoryEntry | ForEach-Object { [pscustomobject]@{ d = $_.LocalEndDate; full = [double]$_.FullChargeCapacity; cycles = [int]$_.CycleCount; dc = $_.ActiveDcTime; dcE = [double]$_.ActiveDcEnergy; est = $_.EstimatedFullChargeActiveTime; estD = $_.EstimatedDesignActiveTime } })
  usage = @($x.BatteryReport.RecentUsage.UsageEntry | ForEach-Object { [pscustomobject]@{ t = $_.LocalTimestamp; ac = [int]$_.Ac; type = $_.EntryType; cap = [double]$_.ChargeCapacity; full = [double]$_.FullChargeCapacity } })
}}
''';

  @override
  void initState() {
    super.initState();
    _load();
    _tick();
    PcInfo.load().then((v) => mounted ? setState(() => pc = v) : null);
    t = Timer.periodic(const Duration(seconds: 60), (_) => _tick());
  }

  @override
  void dispose() {
    t?.cancel();
    super.dispose();
  }

  Future<void> _tick() async {
    _days();
    final j = await psJson(r'$out = Get-CimInstance -Namespace root\wmi -ClassName BatteryStatus | Select-Object -First 1 Voltage').catchError((_) => null);
    if (j is Map && mounted) setState(() => volt = numOf(j['Voltage']));
  }

  Future<void> _days() async {
    final r = range;
    final l = await PowerDay.load(_spans[r]);
    final a = await PowerDay.load(90);
    if (mounted) {
      setState(() {
        if (r == range) days = l;
        all = a;
      });
    }
  }

  Future<void> _load() async {
    setState(() => busy = true);
    try {
      final j = await psJson(_report, timeout: const Duration(seconds: 60));
      if (j == null && live.battery.present) throw Exception('Windows gave no battery report.');
      rep = (j as Map?)?.cast<String, dynamic>();
      Keep.put('battery_report', rep, disk: true);
      err = null;
    } catch (e) {
      err = errText(e);
    }
    if (mounted) setState(() => busy = false);
  }

  /// "PT4H1M23S" -> Duration
  static Duration iso(String? s) {
    final m = RegExp(r'P(?:(\d+)D)?T?(?:(\d+)H)?(?:(\d+)M)?(?:(\d+)S)?').firstMatch(s ?? '');
    if (m == null) return Duration.zero;
    int g(int i) => int.tryParse(m.group(i) ?? '') ?? 0;
    return Duration(days: g(1), hours: g(2), minutes: g(3), seconds: g(4));
  }

  static String hm(Duration d) => d.inMinutes <= 0 ? '—' : '${d.inHours} h ${d.inMinutes % 60} m';
  static String wh(num? mwh) => mwh == null ? '—' : '${(mwh / 1000).toStringAsFixed(1)} Wh';

  Widget _pick() => Segmented(
        options: const ['Today', ...rangeNames],
        selected: range,
        onChanged: (i) {
          setState(() => range = i);
          _days();
        },
      );

  /// What goes in and out right now, in watts, with the milliamps a phone would show.
  Widget _live(double use, double into, double wall, num remain, num full, Mah mah) {
    final v = volt == null || volt! < 3000 ? mah.nominal : volt! / 1000, on = live.battery.ac;
    String ma(double w) => '${grouped((w / v * 1000).round())} mA';
    Widget one(IconData i, Color c, String t, String big, String small) => Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [Icon(i, size: 18, color: c), const SizedBox(width: 6), Flexible(child: Text(t, style: T.sub, maxLines: 1, overflow: TextOverflow.ellipsis))]),
            const SizedBox(height: 4),
            FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Text(big, style: T.big.copyWith(color: c, fontFeatures: const [FontFeature.tabularFigures()]))),
            Text(small, style: T.small, maxLines: 1, overflow: TextOverflow.ellipsis),
          ]),
        );
    return Glass(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          one(Icons.laptop_rounded, AppColors.violet, 'This PC uses', '${use.toStringAsFixed(1)} W', on ? 'estimate • ${ma(use)}' : 'measured • ${ma(use)}'),
          one(Icons.battery_charging_full_rounded, AppColors.green, 'Into the battery', on ? '${into.toStringAsFixed(1)} W' : '0 W', on ? (into > 0.3 ? 'measured • ${ma(into)}' : 'not charging now') : 'no charger'),
          one(Icons.power_rounded, AppColors.amber, 'From the socket', '${wall.toStringAsFixed(1)} W', on ? 'with the loss in the charger' : 'no charger'),
          one(Icons.battery_std_rounded, AppColors.cyan, 'In the battery', '${(remain / 1000).toStringAsFixed(1)} Wh', '${grouped(mah.of(remain))} of ${grouped(mah.of(full))} mAh'),
        ]),
        const SizedBox(height: 10),
        Text('A PC battery has more volts than a phone\'s. This one, full, holds as much as a phone battery of ${grouped(Mah.phone(full))} mAh; now ${grouped(Mah.phone(remain))} mAh.', style: T.small),
      ]),
    );
  }

  int runRows = 10, dayRows = 14;
  List<Widget> _charging() {
    final runs = chargeRuns(all), dd = chargeDays(runs).reversed.toList();
    final now = DateTime.now();
    final today = dd.where((d) => d.day == DateTime(now.year, now.month, now.day)).firstOrNull;
    final timed = dd.where((d) => d.sec > 0).toList();
    final sec = timed.fold<double>(0, (a, d) => a + d.sec), avg = sec == 0 ? 0.0 : timed.fold<double>(0, (a, d) => a + d.wSum) / sec;
    Widget c(String t, [TextStyle? s, int flex = 2]) => Expanded(flex: flex, child: Text(t, textAlign: TextAlign.right, style: s ?? T.body, maxLines: 1, overflow: TextOverflow.ellipsis));
    String w(double v) => v <= 0 ? '—' : '${v.toStringAsFixed(1)} W';
    String speed(double? v) => v == null ? '—' : '${v.round()}% an hour';
    Future<void> port(ChargeRun r) async {
      final p = await showDialog<String>(
        context: context,
        builder: (x) => SimpleDialog(title: const Text('Where was the charger?'), children: [for (final p in ports) SimpleDialogOption(onPressed: () => Navigator.pop(x, p), child: Text(p, style: T.body))]),
      );
      if (p != null && mounted) setState(() => r.setPort(p));
    }

    return [
      BigStats([
        ('Charged today', '${(today?.added ?? 0).round()}%', AppColors.green),
        ('Charger connected today', '${today?.times ?? 0} times', AppColors.cyan),
        ('Average charging power', w(avg), AppColors.amber),
        ('Highest seen', w(dd.fold<double>(0, (a, d) => a > d.maxW ? a : d.maxW)), AppColors.violet),
      ]),
      Section(Icons.calendar_month_rounded, AppColors.green, 'Day by day', subtitle: 'All the % charged in a day added up: 60% twice is 120%', children: [
        if (dd.isEmpty) const Text('Nothing yet. Plug the charger in and it shows here.', style: T.sub),
        if (dd.isNotEmpty) Row(children: [const Expanded(flex: 3, child: Text('Day', style: T.small)), c('Charged', T.small), c('Connected', T.small), c('Average power', T.small), c('Speed', T.small), c('Port', T.small)]),
        for (final d in dd.take(dayRows))
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 7),
            child: Row(children: [
              Expanded(flex: 3, child: Text(dayName(d.day), style: T.body)),
              c('${d.added.round()}%', T.title),
              c('${d.times}×'),
              c(w(d.avgW)),
              c(speed(d.perHour)),
              c(d.ports.isEmpty ? '—' : d.ports.join(', '), T.sub),
            ]),
          ),
        if (dd.length > dayRows) TextButton(onPressed: () => setState(() => dayRows += 60), child: Text('Show more (${dd.length - dayRows} days)')),
      ]),
      Section(Icons.power_rounded, AppColors.cyan, 'Each time on the charger', subtitle: 'Click one to say which port it was. Windows does not tell apps that', children: [
        for (final r in runs.reversed.take(runRows))
          InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: () => port(r),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Row(children: [
                Expanded(flex: 4, child: Text('${dayName(r.from)}, ${fmtTime(r.from)} – ${fmtTime(r.to)}', style: T.body, maxLines: 1, overflow: TextOverflow.ellipsis)),
                c('${r.startPct.round()}% → ${r.endPct.round()}%', T.title),
                c(r.off ? 'PC was off' : w(r.avgW)),
                c(speed(r.perHour)),
                c(r.port.isEmpty ? 'Which port?' : r.port, T.sub),
              ]),
            ),
          ),
        if (runs.length > runRows) TextButton(onPressed: () => setState(() => runRows += 40), child: Text('Show more (${runs.length - runRows})')),
      ]),
    ];
  }

  /// At most about 400 points, so a whole month still draws fast.
  static List<BatPoint> _thin(List<BatPoint> l) {
    final step = (l.length / 400).ceil().clamp(1, 1000);
    return [for (var i = 0; i < l.length; i += step) l[i]];
  }

  List<Widget> _users() {
    final top = topApps(days, onBattery: true);
    if (top.isEmpty) return const [Text('Nothing yet. Use the PC without the charger for a few minutes.', style: T.sub)];
    final all = top.fold<double>(0, (a, e) => a + e.$2);
    return [
      for (final e in top.take(10))
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 5),
          child: Row(children: [
            SizedBox(width: 220, child: Text(e.$1, style: T.body, maxLines: 1, overflow: TextOverflow.ellipsis)),
            Expanded(child: GlassBar(e.$2 / top.first.$2, colors: const [AppColors.amber, AppColors.orange], height: 7)),
            SizedBox(width: 70, child: Text('${(e.$2 / all * 100).toStringAsFixed(0)}%', textAlign: TextAlign.right, style: T.sub)),
          ]),
        ),
    ];
  }

  /// Second opinion on the health: the energy that really came out, per % that the level fell.
  (double, double)? _measured(num design) {
    var wh = 0.0, fell = 0.0;
    for (final d in all) {
      for (final s in batSessions([d])) {
        if (s.used < 10 || s.avgW <= 0) continue;
        wh += s.avgW * s.length.inSeconds / 3600;
        fell += s.used;
      }
    }
    if (fell < 30 || design <= 0) return null;
    return (wh / (fell / 100) * 1000 / design * 100, wh);
  }

  /// Health in words, and how long it should last: from the wear per charge this battery really had.
  Widget _life(num design, num reported, num cycles) {
    final now = readBattery();
    final cap = now.full > 0 ? now.full : reported;
    if (design <= 0 || cap <= 0) return const SizedBox.shrink();
    final health = (cap / design * 100).clamp(0, 120).toDouble();
    final wear = cycles > 20 ? (100 - health) / cycles : 0.0; // % lost per full charge
    final left = wear > 0.002 && health > 60 ? ((health - 60) / wear).round() : null;
    // Full charges used per day, from the days Satas watched.
    final seen = all.where((d) => d.bat.length > 30).toList();
    final used = seen.expand((d) => batSessions([d])).fold<double>(0, (a, s) => a + (s.used > 0 ? s.used : 0));
    final perDay = seen.length >= 3 ? used / 100 / seen.length : 0.0;
    final (word, color) = health >= 85
        ? ('Good', AppColors.green)
        : (health >= 70 ? ('Worn, still fine', AppColors.amber) : (health >= 60 ? ('Weak', AppColors.orange) : ('Replace it soon', AppColors.red)));
    final m = _measured(design);
    const wait = 'Known after 3 days';
    return Section(Icons.favorite_rounded, color, 'Health and lifespan', subtitle: 'Worked out from this battery\'s own wear', children: [
      Row(children: [
        Text('${health.toStringAsFixed(1)}%', style: T.hero.copyWith(color: color)),
        const SizedBox(width: 16),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(word, style: T.title), const SizedBox(height: 6), GlassBar(health / 100, colors: [color, color])]),
        ),
      ]),
      const SizedBox(height: 14),
      InfoGrid([
        ('Full charges so far', '$cycles'),
        ('Lost per 100 charges', wear > 0 ? '${(wear * 100).toStringAsFixed(1)}%' : 'Too early to say'),
        ('Charges left until 60%', left == null ? 'Too early to say' : 'About $left'),
        ('You use per day', perDay > 0 ? '${perDay.toStringAsFixed(2)} of a full charge' : wait),
        ('Time left until 60%', left == null || perDay <= 0.02 ? wait : _years(left / perDay)),
        ('A full charge holds', '${wh(cap)} of ${wh(design)}'),
        ('Says the battery chip', '${health.toStringAsFixed(1)}%'),
        ('Says Windows\' report', reported > 0 ? '${(reported / design * 100).toStringAsFixed(1)}%' : '—'),
        ('Measured from your use', m == null ? 'After more use on battery' : '${m.$1.toStringAsFixed(0)}% (from ${m.$2.toStringAsFixed(0)} Wh used)'),
      ]),
      if (m != null && (m.$1 - health).abs() > 8) ...[
        const SizedBox(height: 10),
        const Text('The measured value is far from what the chip says. Let it go from 100% down to about 7% once and then charge it full without a break: the chip then learns its real size again.', style: T.sub),
      ],
      const SizedBox(height: 10),
      const Text('To make it last: keep it between 20% and 80% when you can, and away from heat.', style: T.small),
    ]);
  }

  static String _years(double d) => d > 3650 ? 'More than 10 years' : (d >= 365 ? 'About ${(d / 365).toStringAsFixed(1)} years' : 'About ${(d / 30).round()} months');

  /// What this PC is, read from Windows itself, so it is right on any PC.
  Widget _thisPc(Map<String, dynamic>? r) {
    final p = pc, b = live.battery;
    final gpus = p?['gpu'] is List ? (p!['gpu'] as List).join('\n') : '${p?['gpu'] ?? ''}';
    final ram = numOf(p?['ram']);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Section(b.present ? Icons.laptop_windows_rounded : Icons.desktop_windows_rounded, AppColors.cyan, 'This PC', subtitle: 'Read from Windows on this PC. Nothing is sent anywhere.', children: [
        if (p == null) const Loader(busy: true),
        if (p != null)
          InfoGrid([
            ('Kind', b.present ? 'With a battery (laptop or tablet)' : 'Without a battery (desktop or mini PC)'),
            ('Made by', '${p['maker'] ?? ''}'),
            ('Model', '${p['model'] ?? ''}'),
            ('Processor', '${p['cpu'] ?? ''}'),
            if (p['cores'] != null) ('Cores and threads', '${p['cores']} cores, ${p['threads']} threads'),
            ('Graphics', gpus),
            if (ram != null) ('Memory', fmtBytes(ram)),
            ('Windows', '${p['os'] ?? ''} ${p['version'] ?? ''}'.replaceFirst('Microsoft ', '').trim()),
          ], minWidth: 300),
      ]),
      const SizedBox(height: 14),
      Section(Icons.power_rounded, AppColors.amber, 'Its power', subtitle: b.present ? 'Measured by the battery' : 'An estimate, see Electricity cost', children: [
        InfoGrid([
          ('Takes now', '≈ ${wattsNow().$1.round()} W'),
          ('Power', b.ac ? 'Plugged in' : 'On battery'),
          if (b.present && b.full > 0) ('Battery', '${(b.remain / b.full * 100).round().clamp(0, 100)}% of ${wh(b.full)}'),
          if (r != null) ('Battery made by', '${r['maker']}'),
          if ('${r?['plan'] ?? ''}'.trim().isNotEmpty) ('Power plan', '${r!['plan']}'.trim()),
        ]),
        const SizedBox(height: 12),
        GlassButton('Power settings', icon: Icons.open_in_new_rounded, primary: false, onPressed: () => PhoneApi.openSettingsPage('powersleep')),
      ]),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final points = _thin(days.expand((d) => d.bat).toList()), trips = batSessions(days);
    final r = rep, b = live.battery;
    final design = numOf(r?['design']) ?? 0;
    final num full = b.full > 0 ? b.full : (numOf(r?['full']) ?? 0);
    final health = design > 0 ? full / design * 100 : null;
    final pct = b.full > 0 ? (b.remain / b.full * 100).round().clamp(0, 100) : null;
    final rate = b.rate > 0 ? b.rate : 0, drain = b.rate < 0 ? -b.rate : 0;
    final num remain = b.remain;
    final charging = b.charging, online = b.ac;
    final cost = CostSum.read(), wall = wattsNow().$2;
    Duration? time;
    String left = '—';
    if (charging && rate > 0) {
      time = TimeLeft.fullIn(remain, full, live.rateHist, all);
      if (time != null) left = '${hm(time)} to full';
    } else if (!online && drain > 0) {
      time = TimeLeft.empty(remain, full, live.rateHist, days);
      if (time != null) left = '${hm(time)} left';
    }
    final mah = Mah.of(volt), use = wattsNow().$1;
    final hist = listOf(r?['history']);
    final usage = listOf(r?['usage']).where((u) => numOf(u['full']) != null && numOf(u['full'])! > 0).toList();
    final has = b.present || r != null; // a desktop has none: then only the cost and the PC itself are shown
    final names = has ? _views : const ['Electricity cost', 'This PC'];
    final view = _views.indexOf(names[Parts.view('Battery', names, has ? this.view : (this.view == 5 ? 1 : 0))]);
    return GlassPage(
      loading: busy && r != null,
      title: has ? 'Battery' : 'Power',
      parts: 'Battery',
      subtitle: r == null ? (has ? 'Health, power and history' : 'This PC has no battery: here is what it costs and what is in it') : '${r['maker']} ${r['chem']} • ${r['cycles']} cycles',
      back: widget.back,
      actions: [IconButton(onPressed: _load, icon: const Icon(Icons.refresh_rounded))],
      children: [
        PartTabs('Battery', options: names, selected: names.indexOf(_views[view]), onChanged: (i) => setState(() => this.view = _views.indexOf(names[i]))),
        if (view == 2) const CostView(),
        if (view == 5) _thisPc(r),
        if (has && view != 2 && view != 5) Loader(busy: busy && r == null, error: r == null ? err : null, retry: _load),
        if (r != null) ...[
          if (view == 0) Glass(
            child: Row(children: [
              RingGauge(
                value: ((pct ?? 0) / 100).toDouble(),
                size: 150,
                colors: [AppColors.green, AppColors.cyan],
                center: Column(mainAxisSize: MainAxisSize.min, children: [
                  Text('${pct ?? '—'}%', style: T.big),
                  Text(charging ? 'Charging' : (online ? 'Plugged in' : 'On battery'), style: T.sub),
                ]),
              ),
              const SizedBox(width: 24),
              Expanded(
                child: BigStats([
                  ('Health', health == null ? '—' : '${health.toStringAsFixed(1)}%', (health ?? 100) > 80 ? AppColors.green : AppColors.amber),
                  ('Power now', '${((rate - drain) / 1000).toStringAsFixed(1)} W', rate > 0 ? AppColors.green : AppColors.violet),
                  ('Time', left, AppColors.cyan),
                  online ? (Price.own == null ? 'Takes an hour' : 'Costs an hour', costText(wall), AppColors.amber) : ('Electricity today', costText(cost.todayWh), AppColors.amber),
                ]),
              ),
            ]),
          ),
          if (view == 0) _live(use, rate / 1000, wall, remain, full, mah),
          if (view == 1) ..._charging(),
          if (view == 0) Glass(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              CardHeader(Icons.bolt_rounded, AppColors.green, 'Live power', subtitle: 'Watts going in (charging) or out (on battery), every second'),
              const SizedBox(height: 10),
              Sparkline(series: [live.wattHist], colors: [AppColors.green], height: 90, capacity: 120),
            ]),
          ),
          if (view == 3) _life(design, numOf(r['full']) ?? 0, numOf(r['cycles']) ?? 0),
          if (view == 3) Glass(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              CardHeader(Icons.battery_full_rounded, AppColors.cyan, 'Details'),
              const SizedBox(height: 12),
              InfoGrid([
                ('Made by', '${r['maker']}'),
                ('Type', '${r['chem']}' == 'LiP' ? 'Lithium polymer' : ('${r['chem']}' == 'LiI' ? 'Lithium ion' : '${r['chem']}')),
                ('Battery ID', '${r['id']}'),
                ('Made for', '${r['pc'] ?? ''}'),
                ('Capacity when new', '${wh(design)} • ${grouped(mah.of(design))} mAh'),
                ('Capacity now', '${wh(full)} • ${grouped(mah.of(full))} mAh'),
                ('Same as a phone battery of', '${grouped(Mah.phone(full))} mAh'),
                ('Lost to wear', health == null ? '—' : '${(100 - health).toStringAsFixed(1)}% (${wh(design - full)})'),
                ('Charge left', wh(remain)),
                ('Voltage', volt == null ? '—' : '${(volt! / 1000).toStringAsFixed(2)} V'),
                ('Charging speed', rate > 0 ? '${(rate / 1000).toStringAsFixed(1)} W' : '—'),
                ('Using', drain > 0 ? '${(drain / 1000).toStringAsFixed(1)} W' : '—'),
                ('Charge cycles', '${r['cycles']}'),
                ('Power plan', '${r['plan'] ?? ''}'.trim()),
              ]),
              const SizedBox(height: 12),
              Row(children: [
                GlassButton('Power settings', icon: Icons.open_in_new_rounded, primary: false, onPressed: () => PhoneApi.openSettingsPage('powersleep')),
                const SizedBox(width: 10),
                GlassButton('Battery saver', icon: Icons.eco_rounded, primary: false, onPressed: () => PhoneApi.openSettingsPage('batterysaver')),
              ]),
            ]),
          ),
          if (view == 4) Section(
            Icons.apps_rounded,
            AppColors.amber,
            'Uses the battery most',
            subtitle: 'Share of processor work while unplugged, counted once a minute. An estimate: the screen and Wi-Fi are not in it.',
            children: [_pick(), const SizedBox(height: 12), ..._users()],
          ),
          if (view == 4) Section(Icons.battery_charging_full_rounded, AppColors.green, 'Charge level', subtitle: 'One point a minute while the PC is on', children: [
            _pick(),
            const SizedBox(height: 12),
            if (points.length < 2)
              const Text('Nothing recorded yet. The line starts after a few minutes.', style: T.sub)
            else
              TimeLine(
                spots: [for (final p in points) FlSpot(p.at.millisecondsSinceEpoch.toDouble(), p.pct)],
                color: AppColors.green,
                unit: '%',
                minY: 0,
                maxY: 100,
              ),
          ]),
          if (view == 4) Section(Icons.timelapse_rounded, AppColors.cyan, 'Times on battery', subtitle: 'Each time you used the PC without the charger', children: [
            _pick(),
            const SizedBox(height: 12),
            if (trips.isEmpty) const Text('None recorded yet in this time.', style: T.sub),
            for (final s in trips.take(trip))
              KV('${s.from.day}/${s.from.month}  ${fmtTime(s.from)} – ${fmtTime(s.to)}',
                  '${s.startPct.round()}% → ${s.endPct.round()}%  •  ${hm(s.length)}${s.avgW > 0 ? '  •  ${s.avgW.toStringAsFixed(1)} W' : ''}'),
            if (trips.length > trip) TextButton(onPressed: () => setState(() => trip += 40), child: Text('Show more (${trips.length - trip})')),
          ]),
          if (view == 3 && hist.length > 1)
            Glass(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                CardHeader(Icons.trending_down_rounded, AppColors.amber, 'Capacity over time', subtitle: 'How much a full charge holds, week by week'),
                const SizedBox(height: 12),
                TimeLine(
                  spots: [
                    for (final h in hist)
                      if (DateTime.tryParse('${h['d']}') != null && design > 0) FlSpot(DateTime.parse('${h['d']}').millisecondsSinceEpoch.toDouble(), (numOf(h['full'])! / design * 100).toDouble())
                  ],
                  color: AppColors.amber,
                  unit: '%',
                ),
                const SizedBox(height: 12),
                InfoGrid([
                  for (final h in hist.reversed.take(4))
                    ('Week to ${'${h['d']}'.split('T').first}', 'On battery ${hm(iso(h['dc']))} • full charge lasts ~${hm(iso(h['est']))}'),
                ], minWidth: 300),
              ]),
            ),
          if (view == 4 && usage.length > 1)
            Glass(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                CardHeader(Icons.history_rounded, AppColors.violet, 'Last 3 days', subtitle: 'Charge level each time the PC slept, woke or was plugged'),
                const SizedBox(height: 12),
                TimeLine(
                  spots: [
                    for (final u in usage)
                      if (DateTime.tryParse('${u['t']}') != null) FlSpot(DateTime.parse('${u['t']}').millisecondsSinceEpoch.toDouble(), (numOf(u['cap'])! / numOf(u['full'])! * 100).clamp(0, 100).toDouble())
                  ]..sort((a, b) => a.x.compareTo(b.x)), // the clock can jump back when the time zone changes
                  color: AppColors.violet,
                  unit: '%',
                  minY: 0,
                  maxY: 100,
                ),
              ]),
            ),
          Part('Summary', SummaryCard(numbers: [
            ('Level', '${pct ?? '—'}%'),
            if (health != null) ('Health', '${health.toStringAsFixed(1)}%'),
            ('Full charges', '${r['cycles']}'),
            ('Electricity today', costText(cost.todayWh)),
            if (cost.monthEnd != null) ('This month, estimated', costText(cost.monthEnd!)),
          ], lines: [
            if (health != null) health >= 85 ? 'The battery is in good shape.' : (health >= 70 ? 'The battery is worn but still fine.' : 'The battery is weak; think about a new one.'),
            if (cost.perDay != null) Price.own == null ? 'An average day takes about ${units(cost.perDay!)} of electricity.' : 'An average day costs about ${costText(cost.perDay!)} of electricity (${units(cost.perDay!)}).',
          ])),
        ],
      ],
    );
  }
}
