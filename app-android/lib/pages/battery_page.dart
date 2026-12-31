import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/store.dart';
import '../core/summary.dart';
import '../ui/charts.dart';
import '../ui/glass.dart';
import '../ui/theme.dart';

const _mShort = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

String _when(num? ms) {
  if (ms == null || ms <= 0) return '—';
  final t = DateTime.fromMillisecondsSinceEpoch(ms.toInt());
  final now = DateTime.now();
  final d0 = DateTime(now.year, now.month, now.day);
  final d1 = DateTime(t.year, t.month, t.day);
  final diff = d0.difference(d1).inDays;
  final day = diff == 0 ? 'Today' : diff == 1 ? 'Yesterday' : '${_mShort[t.month - 1]} ${t.day}';
  return '$day, ${fmtTime(t)}';
}

/// Everything about the battery: live values, charging habits, records, alerts and errors.
class BatteryPage extends StatefulWidget {
  const BatteryPage({super.key});
  @override
  State<BatteryPage> createState() => _BatteryPageState();
}

class _BatteryPageState extends State<BatteryPage> {
  Json? live;
  Json? stats;
  List<Sample> today = [];
  Json alerts = {'chargeLimit': 0, 'lowBattery': 0, 'tempLimit': 0};
  Timer? timer;

  @override
  void initState() {
    super.initState();
    _load();
    timer = Timer.periodic(const Duration(seconds: 2), (_) => _live());
  }

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  // live temperature lines (one point every 2 s)
  final phoneHist = <double>[];
  final cpuHist = <double>[];

  void _push(Json l) {
    final p = (l['phoneTemp'] as num?)?.toDouble();
    final c = (asJson(l['temps'])['CPU'] as num?)?.toDouble();
    if (p != null) phoneHist.add(p);
    if (c != null) cpuHist.add(c);
    if (phoneHist.length > 60) phoneHist.removeAt(0);
    if (cpuHist.length > 60) cpuHist.removeAt(0);
  }

  Future<void> _live() async {
    final l = await PhoneApi.live();
    _push(l);
    if (mounted) setState(() => live = l);
  }

  Future<void> _load() async {
    final r = await Future.wait<Object?>([PhoneApi.live(), PhoneApi.batteryStats(), PhoneApi.history(0), Store.json('bat_alerts')]);
    if (!mounted) return;
    _push(r[0] as Json);
    setState(() {
      live = r[0] as Json;
      stats = r[1] as Json;
      today = (r[2] as List<String>).map(Sample.parse).whereType<Sample>().toList();
      if (r[3] is Map) alerts = {...alerts, ...asJson(r[3])};
    });
  }

  @override
  Widget build(BuildContext context) {
    final l = live, s = stats;
    return GlassPage(
      title: 'Battery',
      subtitle: 'Charging habits, records and alerts',
      back: true,
      onRefresh: _load,
      children: l == null || s == null || asJson(l['battery'])['level'] == null
          ? [const Padding(padding: EdgeInsets.all(60), child: Center(child: CircularProgressIndicator()))]
          : [
              _levelCard(asJson(l['battery']), s),
              _alertsCard(),
              _tempCard(l),
              _electricCard(asJson(l['battery'])),
              _screenCard(s),
              _minMaxCard(asJson(s['minmax'])),
              _chargingStats(s),
              _lifeCard(asJson(l['batteryHealth'])),
              _errorsCard(asJson(s['errors'])),
              _sessionsCard(asJsonList(s['sessions'])),
            ],
    );
  }

  Widget _levelCard(Json b, Json s) {
    final level = (b['level'] as num).toInt();
    final plugged = b['plugged'] == true;
    final c = level <= 15 ? AppColors.red : level <= 30 ? AppColors.amber : AppColors.green;
    final last = s['last'] == null ? null : asJson(s['last']);
    final charging = s['charging'] == null ? null : asJson(s['charging']);
    String line1, line2;
    if (plugged && charging != null) {
      final mins = DateTime.now().difference(DateTime.fromMillisecondsSinceEpoch((charging['start'] as num).toInt())).inMinutes;
      final gained = level - (charging['from'] as num).toInt();
      line1 = 'Charging for ${fmtDuration(Duration(minutes: mins))}';
      line2 = 'From ${charging['from']}% to $level%  (+$gained%${mins > 5 ? ', ~${(gained * 60 / mins).toStringAsFixed(0)}%/h' : ''})';
    } else if (last != null) {
      final mins = ((last['end'] as num) - (last['start'] as num)) / 60000;
      final gained = (last['to'] as num) - (last['from'] as num);
      line1 = '${fmtDuration(Duration(minutes: mins.round()))} charged • ${_when(last['end'] as num)}';
      line2 = 'From ${last['from']}% to ${last['to']}%  (+$gained%${mins > 5 ? ', ~${(gained * 60 / mins).toStringAsFixed(0)}%/h' : ''})';
    } else {
      line1 = 'No charge recorded yet';
      line2 = 'Your next charge will show up here';
    }
    return Glass(
      child: Row(children: [
        RingGauge(
          value: level / 100,
          size: 130,
          colors: [c.withValues(alpha: 0.6), c],
          center: Column(mainAxisSize: MainAxisSize.min, children: [
            Text('$level%', style: T.big.copyWith(fontSize: 32)),
            Text(plugged ? (b['plugType'] as String? ?? 'Charging') : 'On battery', style: T.small),
          ]),
        ),
        const SizedBox(width: 16),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Icon(plugged ? Icons.power_rounded : Icons.power_off_rounded, size: 18, color: plugged ? AppColors.green : AppColors.sub),
              const SizedBox(width: 6),
              Expanded(child: Text(line1, style: T.body.copyWith(fontWeight: FontWeight.w700))),
            ]),
            const SizedBox(height: 10),
            Row(children: [
              Icon(Icons.battery_charging_full_rounded, size: 18, color: AppColors.cyan),
              const SizedBox(width: 6),
              Expanded(child: Text(line2, style: T.small)),
            ]),
          ]),
        ),
      ]),
    );
  }

  // ---------------- alerts ----------------

  Future<void> _setAlert(String key, int v) async {
    setState(() => alerts = {...alerts, key: v});
    await Store.setJson('bat_alerts', alerts);
    PhoneApi.ensureService();
  }

  Widget _alertsCard() => Glass(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const CardHeader(Icons.notifications_active_rounded, AppColors.amber, 'Battery alerts', subtitle: 'A notification when it matters'),
          const SizedBox(height: 8),
          _alertRow('chargeLimit', Icons.battery_full_rounded, 'Charging limit', 'Tell me to unplug at', '%', 80, 50, 100),
          _alertRow('lowBattery', Icons.battery_alert_rounded, 'Low battery', 'Warn me at', '%', 20, 5, 50),
          _alertRow('tempLimit', Icons.thermostat_rounded, 'Temperature', 'Warn me above', '°C', 42, 35, 50),
        ]),
      );

  Widget _alertRow(String key, IconData icon, String title, String sub, String unit, int def, int min, int max) {
    final v = (alerts[key] as num?)?.toInt() ?? 0;
    final on = v > 0;
    return Column(children: [
      Row(children: [
        Icon(icon, size: 20, color: on ? AppColors.cyan : AppColors.faint),
        const SizedBox(width: 10),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: T.body.copyWith(fontWeight: FontWeight.w700)),
            Text(on ? '$sub $v$unit' : 'Off', style: T.small),
          ]),
        ),
        Switch(value: on, onChanged: (x) => _setAlert(key, x ? def : 0)),
      ]),
      if (on)
        Slider(
          value: v.toDouble().clamp(min.toDouble(), max.toDouble()),
          min: min.toDouble(),
          max: max.toDouble(),
          divisions: max - min,
          label: '$v$unit',
          activeColor: AppColors.cyan,
          onChanged: (x) => setState(() => alerts = {...alerts, key: x.round()}),
          onChangeEnd: (x) => _setAlert(key, x.round()),
        ),
    ]);
  }

  // ---------------- temperature ----------------

  Color _tc(double c) => c >= 45 ? AppColors.red : c >= 40 ? AppColors.orange : c >= 35 ? AppColors.amber : AppColors.green;

  Widget _tempCard(Json l) {
    final phone = (l['phoneTemp'] as num?)?.toDouble() ?? (asJson(l['battery'])['tempC'] as num).toDouble();
    final sensors = asJson(l['temps']);
    final cpu = (sensors['CPU'] as num?)?.toDouble();
    final temps = today.map((x) => x.tempC).where((t) => t > 0).toList();
    final lo = temps.isEmpty ? null : temps.reduce(math.min);
    final hi = temps.isEmpty ? null : temps.reduce(math.max);
    final c = phone >= 43 ? AppColors.red : phone >= 40 ? AppColors.orange : phone >= 36 ? AppColors.amber : AppColors.green;
    final thermal = (l['thermal'] as num?)?.toInt() ?? -1;
    final headroom = (l['headroom'] as num?)?.toDouble() ?? -1;
    final others = sensors.entries.where((e) => e.key != 'CPU').toList();
    final statusColor = thermal >= 3 ? AppColors.red : thermal >= 2 ? AppColors.orange : thermal == 1 ? AppColors.amber : AppColors.green;
    return Glass(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        CardHeader(Icons.thermostat_rounded, AppColors.orange, 'Live temperature',
            subtitle: 'Updated every 2 seconds',
            trailing: Pill(thermal < 0 ? 'Unknown' : thermalLabels[thermal.clamp(0, 6)], statusColor)),
        const SizedBox(height: 14),
        Row(children: [
          RingGauge(
            value: ((phone - 15) / 35).clamp(0.0, 1.0),
            size: 124,
            colors: [AppColors.cyan, AppColors.green, AppColors.amber, AppColors.red],
            center: Column(mainAxisSize: MainAxisSize.min, children: [
              Text('${phone.toStringAsFixed(1)}°', style: T.big.copyWith(fontSize: 29, color: c)),
              const Text('Phone', style: T.small),
            ]),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              _mini(Icons.ac_unit_rounded, AppColors.cyan, 'Coolest battery today', lo == null ? '—' : '${lo.toStringAsFixed(1)}°C'),
              const SizedBox(height: 8),
              _mini(Icons.local_fire_department_rounded, AppColors.orange, 'Hottest battery today', hi == null ? '—' : '${hi.toStringAsFixed(1)}°C'),
              const SizedBox(height: 8),
              if (cpu != null) _mini(Icons.memory_rounded, AppColors.violet, 'Processor', '${cpu.toStringAsFixed(0)}°C'),
            ]),
          ),
        ]),
        if (phoneHist.length > 1) ...[
          const SizedBox(height: 12),
          Sparkline(series: [phoneHist, cpuHist], colors: [AppColors.orange, AppColors.violet], height: 46),
          const SizedBox(height: 4),
          Row(children: [
            Container(width: 8, height: 8, decoration: const BoxDecoration(color: AppColors.orange, shape: BoxShape.circle)),
            const Text('  Phone    ', style: T.small),
            Container(width: 8, height: 8, decoration: BoxDecoration(color: AppColors.violet, shape: BoxShape.circle)),
            const Text('  Processor', style: T.small),
          ]),
        ],
        if (others.isNotEmpty) ...[
          const SizedBox(height: 12),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final e in others)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.06),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
                ),
                child: Text.rich(TextSpan(children: [
                  TextSpan(text: '${e.key}  ', style: T.small),
                  TextSpan(
                      text: '${(e.value as num).toStringAsFixed(1)}°',
                      style: T.body.copyWith(fontWeight: FontWeight.w800, color: _tc((e.value as num).toDouble()))),
                ])),
              ),
          ]),
        ],
        if (headroom >= 0) ...[
          const SizedBox(height: 14),
          Row(children: [
            const Text('Heat limit used', style: T.sub),
            const Spacer(),
            Text('${(headroom * 100).clamp(0, 999).toStringAsFixed(0)}%', style: T.body.copyWith(fontWeight: FontWeight.w800)),
          ]),
          const SizedBox(height: 6),
          GlassBar(headroom, colors: const [AppColors.green, AppColors.amber, AppColors.red]),
          const SizedBox(height: 4),
          const Text('At 100% Android starts slowing the phone down to cool it', style: T.small),
        ],
      ]),
    );
  }

  Widget _mini(IconData i, Color c, String k, String v) => Row(children: [
        Icon(i, size: 16, color: c),
        const SizedBox(width: 6),
        Expanded(child: Text(k, style: T.small, maxLines: 2)),
        const SizedBox(width: 6),
        Text(v, style: T.body.copyWith(fontWeight: FontWeight.w800)),
      ]);

  // ---------------- voltage / power / current ----------------

  Widget _electricCard(Json b) {
    final ma = ((b['currentMa'] as num?) ?? 0).toDouble();
    final v = ((b['voltageMv'] as num?) ?? 0) / 1000;
    final w = ma / 1000 * v;
    final hour = today.where((x) => DateTime.now().difference(x.t).inMinutes <= 60).map((x) => x.currentMa).toList();
    final avg = hour.isEmpty ? null : hour.reduce((a, b) => a + b) / hour.length;
    return Glass(
      child: Row(children: [
        Expanded(child: _bigStat(Icons.bolt_rounded, AppColors.amber, 'Voltage', '${v.toStringAsFixed(3)} V')),
        Expanded(child: _bigStat(Icons.power_rounded, AppColors.pink, 'Power', '${w.toStringAsFixed(2)} W')),
        Expanded(
          child: _bigStat(Icons.electric_meter_rounded, AppColors.cyan, 'Current', '${ma.toStringAsFixed(0)} mA',
              sub: avg == null ? null : 'Avg 1h ${avg.toStringAsFixed(0)} mA'),
        ),
      ]),
    );
  }

  Widget _bigStat(IconData i, Color c, String k, String v, {String? sub}) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        IconBadge(i, c, size: 34),
        const SizedBox(height: 8),
        Text(k, style: T.small),
        Text(v, style: T.num.copyWith(fontSize: 16)),
        if (sub != null) Text(sub, style: T.small.copyWith(fontSize: 10.5)),
      ]);

  // ---------------- screen time ----------------

  Widget _screenCard(Json s) {
    Duration d(String k) => Duration(milliseconds: ((s[k] as num?) ?? 0).toInt());
    final hasSince = s['screenOnSince'] != null;
    return Glass(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        CardHeader(Icons.smartphone_rounded, AppColors.violet, 'Screen time',
            subtitle: hasSince ? 'Since you unplugged: ${_when(s['lastUnplug'] as num?)}' : 'Since charging shows after your next unplug'),
        const SizedBox(height: 14),
        Row(children: [
          const SizedBox(width: 90),
          Expanded(child: Text('Today', style: T.small, textAlign: TextAlign.center)),
          Expanded(child: Text('Since charging', style: T.small, textAlign: TextAlign.center)),
        ]),
        const SizedBox(height: 6),
        _screenRow(Icons.wb_sunny_rounded, AppColors.amber, 'Screen on', fmtDuration(d('screenOnToday')), hasSince ? fmtDuration(d('screenOnSince')) : '—'),
        _screenRow(Icons.nightlight_round, AppColors.blue, 'Screen off', fmtDuration(d('screenOffToday')), hasSince ? fmtDuration(d('screenOffSince')) : '—'),
      ]),
    );
  }

  Widget _screenRow(IconData i, Color c, String k, String a, String b) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(children: [
          SizedBox(width: 90, child: Row(children: [Icon(i, size: 16, color: c), const SizedBox(width: 6), Text(k, style: T.small)])),
          Expanded(child: Text(a, style: T.num.copyWith(fontSize: 16), textAlign: TextAlign.center)),
          Expanded(child: Text(b, style: T.num.copyWith(fontSize: 16), textAlign: TextAlign.center)),
        ]),
      );

  // ---------------- records ----------------

  Widget _minMaxCard(Json mm) {
    String f(String k, String unit, int dec) {
      final o = mm[k] == null ? null : asJson(mm[k]);
      if (o == null) return '—';
      return '${(o['v'] as num).toStringAsFixed(dec)}$unit';
    }

    String t(String k) => mm[k] == null ? '' : _when(asJson(mm[k])['t'] as num?);
    final rows = [
      (Icons.thermostat_rounded, 'Temperature', 'temp', '°C', 1),
      (Icons.battery_std_rounded, 'Battery', 'level', '%', 0),
      (Icons.bolt_rounded, 'Voltage', 'voltage', ' V', 3),
      (Icons.electric_meter_rounded, 'Current', 'current', ' mA', 0),
      (Icons.power_rounded, 'Power', 'power', ' W', 2),
    ];
    return Glass(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const CardHeader(Icons.leaderboard_rounded, AppColors.green, 'Records', subtitle: 'Lowest and highest values seen'),
        const SizedBox(height: 10),
        for (final r in rows)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(children: [
              Icon(r.$1, size: 18, color: AppColors.sub),
              const SizedBox(width: 8),
              SizedBox(width: 86, child: Text(r.$2, style: T.small)),
              Expanded(child: _rec(Icons.south_rounded, AppColors.cyan, f('${r.$3}_min', r.$4, r.$5), t('${r.$3}_min'))),
              Expanded(child: _rec(Icons.north_rounded, AppColors.orange, f('${r.$3}_max', r.$4, r.$5), t('${r.$3}_max'))),
            ]),
          ),
      ]),
    );
  }

  Widget _rec(IconData i, Color c, String v, String t) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [Icon(i, size: 13, color: c), const SizedBox(width: 3), Text(v, style: T.body.copyWith(fontWeight: FontWeight.w800))]),
        Text(t, style: T.small.copyWith(fontSize: 10), maxLines: 1, overflow: TextOverflow.ellipsis),
      ]);

  // ---------------- charging statistics ----------------

  Widget _chargingStats(Json s) {
    String pct(String k) => s[k] == null ? '—' : '${(s[k] as num).toStringAsFixed(0)}%';
    final last90 = s['last90'] == null ? null : asJson(s['last90']);
    return Glass(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        CardHeader(Icons.ev_station_rounded, AppColors.green, 'Charging',
            subtitle: 'Tracked since ${_when(s['since'] as num?).split(',').first}'),
        const SizedBox(height: 12),
        _statRow(Icons.power_rounded, '${s['chargerConnected']}  (${((s['perDay'] as num?) ?? 0).toStringAsFixed(1)} per day)', 'Charger connected'),
        _statRow(Icons.autorenew_rounded, ((s['cycles'] as num?) ?? 0).toStringAsFixed(1), 'Charging cycles (100% charged = 1 cycle)'),
        _statRow(Icons.battery_full_rounded, last90 == null ? 'Not yet' : _when(last90['t'] as num), 'Last charged to 90% or more${last90 == null ? '' : '  (${last90['level']}%)'}'),
        const SizedBox(height: 10),
        const Center(child: Text('Average charging', style: T.title)),
        const SizedBox(height: 10),
        Row(children: [
          Expanded(child: _avg(Icons.speed_rounded, s['avgSpeed'] == null ? '—' : '${(s['avgSpeed'] as num).toStringAsFixed(0)}%/h', 'Speed')),
          Expanded(child: _avg(Icons.add_circle_outline_rounded, pct('avgAmount'), 'Amount')),
        ]),
        const SizedBox(height: 10),
        Row(children: [
          Expanded(child: _avg(Icons.play_arrow_rounded, pct('avgStart'), 'Start')),
          Expanded(child: _avg(Icons.stop_rounded, pct('avgStop'), 'Stop')),
        ]),
        const SizedBox(height: 10),
        const Text('Charges that added less than 5% are left out of these averages.', style: T.small),
      ]),
    );
  }

  Widget _statRow(IconData i, String v, String k) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(children: [
          IconBadge(i, AppColors.green, size: 34),
          const SizedBox(width: 12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(v, style: T.title), Text(k, style: T.small)])),
        ]),
      );

  Widget _avg(IconData i, String v, String k) => Row(children: [
        IconBadge(i, AppColors.blue, size: 36),
        const SizedBox(width: 10),
        Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(v, style: T.num.copyWith(fontSize: 17)), Text(k, style: T.small)]),
      ]);

  Widget _lifeCard(Json h) {
    final pct = (h['percent'] as num?)?.toDouble() ?? -1;
    final cycles = (h['cycles'] as num?)?.toInt() ?? -1;
    final c = pct >= 85 ? AppColors.green : pct >= 75 ? AppColors.amber : AppColors.red;
    return Glass(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        CardHeader(Icons.favorite_rounded, c, 'Battery health', subtitle: 'Android says: ${h['status'] ?? 'Unknown'}'),
        const SizedBox(height: 14),
        Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Text(pct < 0 ? '—' : '${pct.toStringAsFixed(0)}%', style: T.hero.copyWith(color: pct < 0 ? null : c)),
          const SizedBox(width: 10),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text(
                [
                  if (((h['fullMah'] as num?) ?? -1) > 0 && ((h['designMah'] as num?) ?? -1) > 0)
                    'Holds ${(h['fullMah'] as num).toStringAsFixed(0)} of ${(h['designMah'] as num).toStringAsFixed(0)} mAh',
                  if (cycles > 0) '$cycles cycles (phone count)',
                ].join('\n'),
                style: T.small,
              ),
            ),
          ),
        ]),
        const SizedBox(height: 10),
        GlassBar(pct < 0 ? 0 : pct / 100, colors: [c.withValues(alpha: 0.6), c], height: 10),
        const SizedBox(height: 6),
        const Text('Estimated from how much charge the battery reports when full. Gets steadier after a few charges.', style: T.small),
      ]),
    );
  }

  Widget _errorsCard(Json e) {
    final rows = [
      (Icons.ac_unit_rounded, 'Cold', 'cold'),
      (Icons.local_fire_department_rounded, 'Overheat', 'overheat'),
      (Icons.flash_on_rounded, 'Over voltage', 'overVoltage'),
      (Icons.error_outline_rounded, 'Unspecified failure', 'failure'),
      (Icons.battery_alert_rounded, 'Dead', 'dead'),
    ];
    final total = rows.fold<int>(0, (a, r) => a + ((e[r.$3] as num?)?.toInt() ?? 0));
    return Glass(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        CardHeader(Icons.report_rounded, total > 0 ? AppColors.red : AppColors.green, 'Battery errors',
            subtitle: total == 0 ? 'None so far: your battery is fine' : '$total times Android reported a problem'),
        const SizedBox(height: 8),
        GridView.count(
          crossAxisCount: 2,
          shrinkWrap: true,
          padding: EdgeInsets.zero,
          physics: const NeverScrollableScrollPhysics(),
          mainAxisSpacing: 10,
          crossAxisSpacing: 10,
          childAspectRatio: 2.5,
          children: [
            for (final r in rows)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(16),
                  color: Colors.white.withValues(alpha: 0.05),
                  border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
                ),
                child: Row(children: [
                  Icon(r.$1, size: 20, color: ((e[r.$3] as num?) ?? 0) > 0 ? AppColors.red : AppColors.faint),
                  const SizedBox(width: 8),
                  Expanded(child: Text(r.$2, style: T.small, maxLines: 2)),
                  Text('${(e[r.$3] as num?) ?? 0}', style: T.num.copyWith(fontSize: 16)),
                ]),
              ),
          ],
        ),
      ]),
    );
  }

  Widget _sessionsCard(List<Json> list) => Glass(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          CardHeader(Icons.history_rounded, AppColors.cyan, 'Recent charges', subtitle: list.isEmpty ? 'None recorded yet' : 'Last ${list.length}'),
          const SizedBox(height: 8),
          for (final x in list.take(15))
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('${x['from']}% → ${x['to']}%', style: T.body.copyWith(fontWeight: FontWeight.w800)),
                    Text(_when(x['start'] as num), style: T.small),
                  ]),
                ),
                Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                  Text(fmtDuration(Duration(milliseconds: ((x['end'] as num) - (x['start'] as num)).toInt())), style: T.sub),
                  if (((x['mah'] as num?) ?? 0) > 0) Text('${(x['mah'] as num).toStringAsFixed(0)} mAh', style: T.small),
                ]),
              ]),
            ),
        ]),
      );
}
