import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../core/disk_history.dart';
import '../core/format.dart';
import '../core/keep.dart';
import '../core/nav.dart';
import '../core/store.dart';
import '../ui/charts.dart';
import '../ui/glass.dart';
import '../ui/parts.dart';
import '../ui/motion.dart';
import '../ui/theme.dart';
import '../win/calm.dart';
import '../win/clicks.dart';
import '../win/cyber/people.dart' show alertsNow;
import 'clean_page.dart';
import '../win/disk.dart';
import '../win/junk.dart';
import '../win/live.dart';
import '../win/mem_log.dart';
import '../win/powermode.dart';
import '../win/system.dart';
import '../win/wifi_log.dart';
import 'clicks_page.dart';
import 'cyber/alerts_page.dart';
import '../ui/summary.dart';
import '../win/electric.dart';
import 'disks_page.dart' as dp show fmtExact, healthColor, tempColor;
import 'heavy_apps.dart';
import 'history_page.dart' show DayRow, readDayRows;
import 'pc_details_page.dart';
import 'processor_page.dart';
import 'system_widgets.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key});
  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> with LiveState, PartsAware {
  Map<String, dynamic>? pc = Keep.get('pc_info');
  String? wifi = Keep.get('wifi_name');
  DayRow? day;
  ClickStats clicks = ClickStats.read();
  int unread = 0; // alerts
  Timer? slow;
  PowerMode mode = powerMode();
  PowerMode? switching;
  bool cpuBusy = false, ramBusy = false, junkBusy = false, boostBusy = false;

  @override
  void initState() {
    super.initState();
    PcInfo.load().then((v) {
      Keep.put('pc_info', v, disk: true);
      if (mounted) setState(() => pc = v);
    });
    _slow();
    slow = Timer.periodic(const Duration(seconds: 30), (_) => _slow());
    live.addListener(_second);
  }

  @override
  void dispose() {
    live.removeListener(_second);
    slow?.cancel();
    super.dispose();
  }

  void _second() => clicks = ClickStats.read();

  /// Things that change rarely: Wi-Fi name, power mode (the desktop or a key can change it too), disk history.
  Future<void> _slow() async {
    try {
      if (live.disks.isNotEmpty) DiskHistory.record(live.disks);
    } catch (_) {}
    if (switching == null) mode = await readPowerMode().catchError((_) => powerMode());
    unread = alertsNow().where((a) => !a.read).length;
    try {
      final key = dayOf(DateTime.now());
      day = readDayRows().where((d) => d.day == key).firstOrNull;
    } catch (_) {}
    final name = await WifiLog.current().catchError((_) => null);
    if (mounted) setState(() => wifi = name);
  }

  static String dur(Duration d) => d.inDays > 0 ? '${d.inDays} d ${d.inHours % 24} h' : '${d.inHours} h ${d.inMinutes % 60} min';

  @override
  Widget build(BuildContext context) {
    final real = live.disks.where((d) => d.bus != 'Virtual').toList();
    return GlassPage(
      title: pc?['name'] as String? ?? 'This PC',
      subtitle: pc == null ? 'Reading…' : '${[pc!['maker'] ?? '', pc!['model'] ?? ''].join(' ').trim().isEmpty ? 'Linux' : [pc!['maker'] ?? '', pc!['model'] ?? ''].join(' ').trim()} • on for ${dur(uptime())}',
      parts: 'Home',
      actions: [
        Padding(
          padding: const EdgeInsets.only(right: 6, top: 6),
          child: GlassButton('PC info', icon: Icons.laptop_windows_rounded, primary: false, onPressed: () => SubPage.open(context, const PcDetailsPage())),
        ),
      ],
      children: [
        Part('Is everything fine?', _hello(real)),
        Part('Processor, memory and battery', LayoutBuilder(builder: (_, c) {
          final cols = c.maxWidth > 820 ? 3 : 2;
          final w = (c.maxWidth - 12 * (cols - 1)) / cols;
          return Wrap(spacing: 12, runSpacing: 12, children: [SizedBox(width: w, child: _cpu()), SizedBox(width: w, child: _ram()), SizedBox(width: w, child: _battery())]);
        })),
        Part('Shortcuts', _shortcuts()),
        if (Parts.shown('Home', 'Heavy apps') && HeavyApps.find(cpu: true, ram: true).isNotEmpty) const Part('Heavy apps', HeavyApps(cpu: true, ram: true)),
        if (Parts.shown('Home', 'Drives') || Parts.shown('Home', 'Network')) SectionLabel(real.length == 1 ? 'Drive and network' : 'Drives and network'),
        for (final d in real) Part('Drives', _disk(d)),
        Part('Network', _network()),
        if (((clicks.all > 0 || ClickRecorder.whyNot == null) && Parts.shown('Home', 'Keys and clicks')) || Parts.shown('Home', 'Today so far')) const SectionLabel('Today'),
        if (clicks.all > 0 || ClickRecorder.whyNot == null) Part('Keys and clicks', _clicks()), // on Wayland only after a backup from elsewhere
        Part('Today so far', _today()),
      ],
    );
  }

  /// The first look: is everything fine, and if not, what.
  Widget _hello(List<DiskInfo> real) {
    final h = DateTime.now().hour;
    final hi = h < 5 ? 'Good night' : (h < 12 ? 'Good morning' : (h < 17 ? 'Good afternoon' : (h < 21 ? 'Good evening' : 'Good night')));
    final bad = <(String, IconData, Color, VoidCallback)>[], good = <(String, IconData)>[];
    void see(bool ok, String fine, String wrong, IconData i, Color c, VoidCallback go) => ok ? good.add((fine, i)) : bad.add((wrong, i, c, go));
    final cpu = Temps.cpu, b = live.battery;
    if (cpu != null) see(cpu < 88, 'Cool', 'The processor is hot: ${cpu.round()}°C', Icons.thermostat_rounded, AppColors.red, () => SubPage.open(context, const ProcessorPage()));
    final m = live.mem;
    if (m != null) see(m.used / m.total < 0.9, 'Memory is fine', 'Memory is almost full', Icons.memory_rounded, AppColors.amber, () => goTab.value = 'RAM');
    for (final d in real) {
      final s = d.health == null ? null : scoreOf(d.health!, warnC: d.limits?.warnC ?? 0);
      if (s != null) see(s.value >= 70, real.length == 1 ? 'Drive is healthy' : '${d.letters.join(' ')} is healthy', '${d.model} is at ${s.value}% health', Icons.storage_rounded, AppColors.red, () => goTab.value = 'Disks');
      for (final l in d.letters) {
        final f = freeSpace(l);
        if (f != null && f.$2 > 0 && f.$1 / f.$2 < 0.1) bad.add(('$l has only ${fmtBytes(f.$1)} free', Icons.pie_chart_rounded, AppColors.amber, () => goTab.value = 'Disks'));
      }
    }
    if (b.present && b.full > 0 && !b.ac && b.remain / b.full < 0.2) bad.add(('Battery is low', Icons.battery_alert_rounded, AppColors.red, () => goTab.value = 'Battery'));
    if (unread > 0) bad.add(('$unread new alert${unread == 1 ? '' : 's'}', Icons.notifications_active_rounded, AppColors.green, () async {
      await SubPage.open(context, const AlertsPage());
      if (mounted) setState(() => unread = alertsNow().where((a) => !a.read).length);
    }));
    return Glass(
      child: Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(hi, style: T.num.copyWith(fontSize: 26)),
            const SizedBox(height: 2),
            Text(bad.isEmpty ? 'Everything looks good on this PC.' : 'Worth a look:', style: T.sub),
          ]),
        ),
        const SizedBox(width: 16),
        Expanded(
          flex: 2,
          child: Wrap(alignment: WrapAlignment.end, spacing: 8, runSpacing: 8, children: [
            for (final x in bad) Jelly(child: GestureDetector(onTap: x.$4, child: Pill(x.$1, x.$3, icon: x.$2))),
            if (bad.length < 3) for (final x in good) Pill(x.$1, AppColors.sub, icon: x.$2),
          ]),
        ),
      ]),
    );
  }

  Widget _today() {
    final d = day;
    if (d == null) return const SizedBox();
    
    return Glass(
      tint: AppColors.violet,
      onTap: () => goTab.value = 'History',
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        CardHeader(Icons.summarize_rounded, AppColors.violet, 'Today so far', trailing: Icon(Icons.chevron_right_rounded, color: AppColors.sub)),
        const SizedBox(height: 14),
        InfoGrid([
          ('PC on', d.on == null ? '' : spanText(d.on!)),
          ('Screen time', d.screen == null ? '' : spanText(d.screen!)),
          ('Internet', d.data == null ? '' : fmtBytes(d.data!)),
          ('Disk written', d.written == null ? '' : fmtBytes(d.written!)),
          ('Electricity', d.wallWh == null ? '' : costText(d.wallWh!)),
          ('Processor heat', d.cpuTemp == null ? '' : 'average ${d.cpuTemp!.round()}°C'),
        ], minWidth: 150),
      ]),
    );
  }

  Widget _gauge({required String title, required String big, required String sub, required Widget bottom, required VoidCallback onTap, Widget? corner, Color? tint}) => Glass(
        onTap: onTap,
        tint: tint,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(height: 26, child: Row(children: [Text(title, style: T.sub), const Spacer(), corner ?? Icon(Icons.chevron_right_rounded, size: 20, color: AppColors.faint)])),
          const SizedBox(height: 4),
          RollingText(big, style: T.hero.copyWith(fontSize: 38)),
          Text(sub, style: T.small, maxLines: 1, overflow: TextOverflow.ellipsis),
          const SizedBox(height: 10),
          SizedBox(height: 56, child: bottom),
        ]),
      );

  Widget _cpu() {
    final t = Temps.cpu;
    final busy = live.apps.where((a) => !isSatas(a) && a.cpu >= 1).firstOrNull;
    return _gauge(
      title: 'Processor',
      big: '${live.cpu.round()}%',
      sub: busy == null ? (pc?['cpu'] as String? ?? '') : 'Busiest: ${busy.name} ${busy.cpu.toStringAsFixed(0)}%',
      corner: t == null ? null : Pill('${t.round()}°C', tempColor(t), icon: Icons.thermostat_rounded),
      bottom: Sparkline(series: [live.cpuHist], colors: [AppColors.cyan], height: 56, maxY: 100),
      onTap: () => SubPage.open(context, const ProcessorPage()),
    );
  }

  Widget _ram() {
    final m = live.mem;
    return _gauge(
      title: 'Memory',
      big: m == null ? '—' : '${(m.used / m.total * 100).round()}%',
      sub: m == null ? '' : '${fmtBytes(m.used)} of ${fmtBytes(m.total)} used',
      corner: Temps.ram == null ? null : Pill('${Temps.ram!.round()}°C', tempColor(Temps.ram!), icon: Icons.thermostat_rounded),
      bottom: Sparkline(series: [live.ramHist], colors: [AppColors.violet], height: 56, maxY: 100),
      onTap: () => goTab.value = 'RAM',
    );
  }

  Widget _battery() {
    final b = live.battery;
    if (!b.present || b.full == 0) {
      return _gauge(title: 'Power', big: 'Plugged in', sub: 'No battery in this PC', bottom: const SizedBox(), onTap: () => goTab.value = 'Battery');
    }
    final pct = (b.remain / b.full * 100).round().clamp(0, 100);
    final c = pct <= 20 ? AppColors.red : (pct <= 40 ? AppColors.amber : AppColors.green);
    final watts = '${(b.rate.abs() / 1000).toStringAsFixed(1)} W';
    return _gauge(
      title: 'Battery',
      tint: c,
      big: '$pct%',
      sub: b.charging ? 'Charging with $watts' : (b.ac ? 'Plugged in' : '${b.secs > 0 ? 'About ${dur(Duration(seconds: b.secs))} left' : 'On battery'} • using $watts'),
      bottom: Align(alignment: Alignment.bottomCenter, child: Padding(padding: const EdgeInsets.only(bottom: 8), child: GlassBar(pct / 100, colors: [c, c], height: 10))),
      onTap: () => goTab.value = 'Battery',
    );
  }

  /// One slim row: icon, name, then equal little numbers.
  Widget _row({required IconData icon, required Color color, required String title, required String sub, required List<(String, String, Color)> stats, required VoidCallback onTap, double? bar}) => Glass(
        onTap: onTap,
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
        child: Row(children: [
          IconBadge(icon, color, size: 44),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: T.title, maxLines: 1, overflow: TextOverflow.ellipsis),
              Text(sub, style: T.sub, maxLines: 1, overflow: TextOverflow.ellipsis),
              if (bar != null) Padding(padding: const EdgeInsets.only(top: 8, right: 24), child: GlassBar(bar, height: 6, colors: bar > 0.9 ? const [AppColors.amber, AppColors.red] : null)),
            ]),
          ),
          for (final s in stats)
            SizedBox(
              width: 98,
              child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                Text(s.$1, style: T.small),
                const SizedBox(height: 2),
                Text(s.$2, style: T.title.copyWith(color: s.$3, fontFeatures: const [FontFeature.tabularFigures()]), maxLines: 1),
              ]),
            ),
          const SizedBox(width: 10),
          Icon(Icons.chevron_right_rounded, color: AppColors.sub),
        ]),
      );

  Widget _disk(DiskInfo d) {
    final h = d.health;
    final s = h == null ? null : scoreOf(h, warnC: d.limits?.warnC ?? 0);
    final v = live.diskSpeed[d.number], t = DiskHistory.today(d);
    var free = 0, all = 0;
    for (final l in d.letters) {
      final f = freeSpace(l);
      free += f?.$1 ?? 0;
      all += f?.$2 ?? 0;
    }
    return _row(
      icon: Icons.storage_rounded,
      color: s == null ? AppColors.sub : dp.healthColor(s.value),
      title: d.model,
      sub: [if (d.letters.isNotEmpty) d.letters.map(placeName).join(' '), d.bus, all > 0 ? '${fmtBytes(free)} free of ${fmtBytes(all)}' : fmtBytes(d.size)].join(' • '),
      bar: all > 0 ? 1 - free / all : null,
      stats: [
        ('Reading', fmtRate(v?.read ?? 0), AppColors.cyan),
        ('Writing', fmtRate(v?.write ?? 0), AppColors.violet),
        ('Read today', dp.fmtExact(t.$1), AppColors.text),
        ('Written today', dp.fmtExact(t.$2), AppColors.text),
        ('Temperature', d.temp == null ? '—' : '${d.temp}°C', d.temp == null ? AppColors.sub : dp.tempColor(d.temp!, d.limits?.warnC ?? 0)),
        ('Health', s == null ? '—' : '${s.value}%', s == null ? AppColors.sub : dp.healthColor(s.value)),
      ],
      onTap: () => goTab.value = 'Disks',
    );
  }

  Widget _network() {
    final wireless = wifi != null || RegExp(r'^wl|wi-?fi|wireless', caseSensitive: false).hasMatch(live.netName);
    return _row(
      icon: wireless ? Icons.wifi_rounded : Icons.lan_rounded,
      color: AppColors.cyan,
      title: wireless ? (wifi ?? 'Wi-Fi') : (live.netName.isEmpty ? 'Network' : live.netName),
      sub: live.netApps.isEmpty ? 'No app is using much internet now' : 'Likely using it now: ${live.netApps.join(', ')}',
      stats: [
        ('Download', fmtSpeed(live.down), AppColors.green),
        ('Upload', fmtSpeed(live.up), AppColors.violet),
      ],
      onTap: () => goTab.value = 'Network',
    );
  }

  // ---------------------------------------------------------------- shortcuts

  void _say(String s) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(s), duration: const Duration(seconds: 4)));

  Future<void> _ramClear() async {
    setState(() => ramBusy = true);
    await clearRam(context);
    if (mounted) setState(() => ramBusy = false);
  }

  /// Temp files, caches, crash reports and old logs. Never the trash or Downloads.
  Future<void> _junk() async {
    setState(() => junkBusy = true);
    try {
      var size = 0;
      final files = <String>[];
      for (final c in junkCats().where((c) => c.selected)) {
        final r = await compute(scanJunk, (c.dirs, c.minAgeDays, c.id));
        size += r.$1;
        files.addAll(r.$3);
      }
      if (!mounted) return;
      if (files.isEmpty) return _say('No junk found');
      if (!Store.flagOf('junk_noask')) {
        var skip = false;
        final ok = await showDialog<bool>(
          context: context,
          builder: (c) => StatefulBuilder(
            builder: (c, set) => AlertDialog(
              title: Text('Clean ${fmtBytes(size)}?'),
              content: SizedBox(
                width: 420,
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Text('${files.length} temp files, app caches, crash reports and old logs will be deleted for good. Your own files, the trash and Downloads are not touched.'),
                  const SizedBox(height: 8),
                  CheckboxListTile(contentPadding: EdgeInsets.zero, value: skip, onChanged: (v) => set(() => skip = v == true), title: const Text('Next time clean without asking', style: T.body)),
                ]),
              ),
              actions: [
                TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
                FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Clean')),
              ],
            ),
          ),
        );
        if (ok != true) return;
        if (skip) Store.setFlag('junk_noask', true);
      }
      final freed = await compute(deleteFiles, files);
      if (mounted) _say('Freed ${fmtBytes(freed)}${freed < size ? '. Files in use were skipped' : ''}');
    } finally {
      if (mounted) setState(() => junkBusy = false);
    }
  }

  /// Memory back from background apps, busy background apps wait, and full speed.
  Future<void> _boost() async {
    setState(() => boostBusy = true);
    final r = await RamBoosts.run();
    await Calm.run(live.apps);
    await setPowerMode(PowerMode.max);
    if (!mounted) return;
    setState(() {
      boostBusy = false;
      mode = powerMode();
    });
    final heavy = live.apps.where((a) => !a.critical && !isSatas(a) && a.cpu > 10).firstOrNull;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        persist: false, duration: const Duration(seconds: 6),
        content: Text('Full speed on, ${fmtBytes(r.$1)} of memory freed${heavy == null ? '' : '. ${heavy.name} is using ${heavy.cpu.round()}% of the processor'}'),
        action: heavy == null ? null : SnackBarAction(label: 'See apps', onPressed: () => SubPage.open(context, const ProcessorPage())),
      ));
  }

  Future<void> _power(PowerMode m) async {
    if (switching != null || m == mode) return;
    setState(() => switching = m);
    final ok = await setPowerMode(m).catchError((_) => false);
    if (!mounted) return;
    setState(() {
      switching = null;
      mode = powerMode();
    });
    if (!ok) return _say('Linux did not change the power mode');
    if (m == PowerMode.ultra) _say('Ultra save: power saver on and the screen dimmed. Pick another mode to undo it all.');
  }

  Future<void> _cpuClear() async {
    setState(() => cpuBusy = true);
    await calmCpu(context);
    if (mounted) setState(() => cpuBusy = false);
  }

  Widget _shortcuts() {
    Widget tile(IconData i, Color c, String t, String s, bool busy, VoidCallback go) => Glass(
            radius: 20,
            onTap: busy ? null : go,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Row(children: [
              busy ? SizedBox(width: 38, height: 38, child: Padding(padding: const EdgeInsets.all(9), child: CircularProgressIndicator(strokeWidth: 2.4, color: c))) : IconBadge(i, c),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(t, style: T.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                  Text(s, style: T.small, maxLines: 1, overflow: TextOverflow.ellipsis),
                ]),
              ),
            ]),
          );
    final modes = [
      (PowerMode.ultra, Icons.battery_saver_rounded, 'Ultra save', 'Dim screen, best battery', AppColors.green),
      (PowerMode.saver, Icons.eco_rounded, 'Power save', 'Cooler and quieter', AppColors.green),
      (PowerMode.balanced, Icons.balance_rounded, 'Regular', 'What Linux chooses', AppColors.amber),
      (PowerMode.max, Icons.rocket_launch_rounded, 'Max power', 'Full speed', AppColors.red),
    ].where((m) => powerModes.contains(m.$1));
    return Glass(
      child: Column(children: [
        LayoutBuilder(builder: (_, c) {
          final cols = c.maxWidth >= 1180 ? 6 : (c.maxWidth >= 620 ? 3 : 2);
          return Wrap(spacing: 12, runSpacing: 12, children: [
            for (final t in [
              tile(Icons.speed_rounded, AppColors.cyan, 'Clear CPU', 'Background apps wait', cpuBusy, _cpuClear),
              tile(Icons.memory_rounded, AppColors.violet, 'Clear RAM', 'Free unused memory', ramBusy, _ramClear),
              tile(Icons.cleaning_services_rounded, AppColors.green, 'Clean junk', 'Temp files and caches', junkBusy, _junk),
              tile(Icons.bolt_rounded, AppColors.amber, 'Boost PC', 'Memory and full speed', boostBusy, _boost),
              tile(Icons.auto_fix_high_rounded, AppColors.blue, 'Deep clean', 'Choose what to remove', false, () => SubPage.open(context, const CleanPage(back: true))),
              tile(Icons.delete_sweep_rounded, AppColors.pink, 'Uninstall apps', 'Remove what you do not use', false, () => SubPage.open(context, const CleanPage(back: true, start: 1))),
            ])
              SizedBox(width: (c.maxWidth - 12 * (cols - 1)) / cols - 0.01, child: t),
          ]);
        }),
        if (powerWay.isNotEmpty) const SizedBox(height: 12),
        if (powerWay.isNotEmpty)
          Container(
          padding: const EdgeInsets.all(5),
          decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.22), borderRadius: BorderRadius.circular(18)),
          child: Row(children: [
            for (final m in modes)
              Expanded(
                child: Jelly(
                  depth: 0.05,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(14),
                    onTap: () => _power(m.$1),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 260),
                      height: 58,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(14),
                        color: mode == m.$1 ? m.$5.withValues(alpha: 0.22) : Colors.transparent,
                        border: Border.all(color: mode == m.$1 ? m.$5.withValues(alpha: 0.55) : Colors.transparent),
                      ),
                      child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                        if (switching == m.$1)
                          SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: m.$5))
                        else
                          Icon(m.$2, size: 18, color: mode == m.$1 ? m.$5 : AppColors.sub),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text(m.$3, maxLines: 1, overflow: TextOverflow.ellipsis, style: T.body.copyWith(fontWeight: FontWeight.w700, color: mode == m.$1 ? AppColors.text : AppColors.sub)),
                            Text(m.$4, maxLines: 1, overflow: TextOverflow.ellipsis, style: T.small),
                          ]),
                        ),
                      ]),
                    ),
                  ),
                ),
              ),
          ]),
        ),
        const CalmNote(),
      ]),
    );
  }

  Widget _clicks() {
    final s = clicks;
    return Glass(
      onTap: () => SubPage.open(context, const ClicksPage()),
      child: Row(children: [
        IconBadge(Icons.ads_click_rounded, AppColors.pink, size: 44),
        const SizedBox(width: 14),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Clicks and keys today', style: T.sub),
            FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: RollingText(grouped(s.allToday), style: T.big)),
            Text(s.counting ? '${grouped(s.all)} in all • open to see every key' : 'Counting is off', style: T.small),
          ]),
        ),
        for (final k in const [ClickKind.mouse, ClickKind.touchpad, ClickKind.laptopKeyboard, ClickKind.externalKeyboard])
          SizedBox(
            width: 112,
            child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
              Icon(clickIcon(k), size: 18, color: clickColor(k)),
              const SizedBox(height: 4),
              Text(grouped(s.today(k)), style: T.title.copyWith(fontFeatures: const [FontFeature.tabularFigures()]), maxLines: 1),
              Text(const {ClickKind.mouse: 'Mouse', ClickKind.touchpad: 'Touchpad', ClickKind.laptopKeyboard: 'Laptop keys', ClickKind.externalKeyboard: 'External keys'}[k]!, style: T.small),
            ]),
          ),
        const SizedBox(width: 10),
        Icon(Icons.chevron_right_rounded, color: AppColors.sub),
      ]),
    );
  }
}
