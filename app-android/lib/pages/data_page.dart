import 'package:flutter/material.dart';
import 'tools/common.dart' show parseNum;

import '../core/api.dart';
import '../core/edition.dart';
import '../core/format.dart';
import '../core/store.dart';
import '../ui/glass.dart';
import '../ui/theme.dart';
import 'app_detail_page.dart';
import 'data_history.dart';
import 'tether_page.dart';

class DataPage extends StatefulWidget {
  const DataPage({super.key});
  @override
  State<DataPage> createState() => _DataPageState();
}

class _DataPageState extends State<DataPage> with WidgetsBindingObserver {
  static const periods = ['today', 'yesterday', 'week', '30days', 'month', 'all'];
  static const periodLabels = ['Today', 'Yesterday', '7 days', '30 days', 'This month', 'All time'];
  int period = 0;
  int filter = 0; // 0 all, 1 wifi, 2 mobile, 3 history
  // What to show (and require) for each app. Several can be on at once; an app must have all of them.
  final metrics = <String>['data'];
  String sortBy = 'data';
  bool? access;
  Json? data;
  String? error;
  bool loading = false;

  // mobile data pack
  Json? plan;
  List<int>? planUsed;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.resumed) _load();
  }

  Future<void> _load() async {
    if (loading) return;
    setState(() => loading = true);
    try {
      final ok = await PhoneApi.hasUsageAccess();
      Json? d;
      if (ok) d = await PhoneApi.dataUsage(periods[period]);
      final p = await Store.json('plan');
      List<int>? used;
      if (ok && p is Map && p['start'] != null) {
        used = await PhoneApi.mobileSince(DateTime.fromMillisecondsSinceEpoch((p['start'] as num).toInt()));
      }
      if (!mounted) return;
      setState(() {
        access = ok;
        data = d;
        plan = p is Map ? asJson(p) : null;
        planUsed = used;
        error = null;
      });
    } catch (e) {
      if (mounted) setState(() => error = '$e');
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  int _n(Json r, String k) => (r[k] as num?)?.toInt() ?? 0;
  int _rx(Json r) => (filter != 2 ? _n(r, 'wifiRx') : 0) + (filter != 1 ? _n(r, 'mobileRx') : 0);
  int _tx(Json r) => (filter != 2 ? _n(r, 'wifiTx') : 0) + (filter != 1 ? _n(r, 'mobileTx') : 0);

  @override
  Widget build(BuildContext context) {
    final children = <Widget>[];
    if (error != null) {
      children.add(EmptyHint(Icons.error_outline, 'Something went wrong', error!));
    } else if (access == false) {
      children.add(EmptyHint(
        Icons.lock_open_rounded,
        'Allow usage access',
        'To count data per app, Android needs "Usage access" for Satas. Tap below, find Satas, turn it on and come back.',
        action: GlassButton('Open settings', icon: Icons.settings_rounded, onPressed: PhoneApi.openUsageAccess),
      ));
    } else if (data == null) {
      children.add(const Padding(padding: EdgeInsets.all(60), child: Center(child: CircularProgressIndicator())));
    } else {
      children.addAll(_content(data!));
    }

    return GlassPage(
      title: 'Data usage',
      subtitle: 'Same numbers as Settings › Data usage',
      onRefresh: _load,
      actions: [
        if (loading)
          const Padding(padding: EdgeInsets.all(18), child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))),
      ],
      children: [
        Segmented(
          options: periodLabels,
          selected: period,
          onChanged: (i) {
            setState(() => period = i);
            _load();
          },
        ),
        ...children,
      ],
    );
  }

  // ---------------- mobile data pack ----------------

  Widget _planCard() {
    if (access != true) return const SizedBox.shrink();
    final p = plan;
    if (p == null || p['mb'] == null) {
      return Glass(
        onTap: _editPlan,
        padding: const EdgeInsets.fromLTRB(14, 10, 12, 10),
        radius: 20,
        child: Row(children: [
          IconBadge(Icons.sim_card_rounded, AppColors.amber, size: 32),
          const SizedBox(width: 10),
          const Expanded(child: Text('Track a mobile data pack', style: T.title)),
          const Icon(Icons.add_circle_outline_rounded, color: AppColors.amber, size: 20),
        ]),
      );
    }
    final totalMb = (p['mb'] as num).toDouble() + ((p['extra'] as num?)?.toDouble() ?? 0);
    final start = DateTime.fromMillisecondsSinceEpoch((p['start'] as num).toInt());
    final days = (p['days'] as num?)?.toInt() ?? 30;
    final end = start.add(Duration(days: days));
    final measured = planUsed == null ? 0 : planUsed![0] + planUsed![1];
    final usedMb = (measured / 1048576 + ((p['adjust'] as num?)?.toDouble() ?? 0)).clamp(0.0, double.infinity);
    final usedB = (usedMb * 1048576).round();
    final frac = totalMb <= 0 ? 0.0 : (usedMb / totalMb).clamp(0.0, 1.0);
    final left = (totalMb - usedMb).clamp(0, double.infinity);
    final expired = DateTime.now().isAfter(end);
    final daysLeft = end.difference(DateTime.now()).inHours / 24;
    final c = frac >= 1 ? AppColors.red : frac >= 0.8 ? AppColors.orange : AppColors.green;
    return Glass(
      onTap: _planMenu,
      padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
      radius: 20,
      child: Row(children: [
        IconBadge(Icons.sim_card_rounded, AppColors.amber, size: 32),
        const SizedBox(width: 10),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              const Expanded(child: Text('Data pack', style: T.title)),
              Text(expired ? 'Expired' : '${_size(left.toDouble())} left', style: T.title.copyWith(fontSize: 14.5, color: c)),
            ]),
            const SizedBox(height: 5),
            GlassBar(frac, colors: [c.withValues(alpha: 0.6), c], height: 5),
            const SizedBox(height: 4),
            Text(
                expired
                    ? 'Ended ${_d(end)} • tap the pen to start a new pack'
                    : '${fmtBytes(usedB)} of ${_size(totalMb)} used • ${daysLeft.ceil()} days left',
                style: T.small.copyWith(fontSize: 11),
                maxLines: 1,
                overflow: TextOverflow.ellipsis),
          ]),
        ),
        IconButton(
          tooltip: 'Edit',
          visualDensity: VisualDensity.compact,
          onPressed: _planMenu,
          icon: const Icon(Icons.edit_rounded, size: 18, color: AppColors.amber),
        ),
      ]),
    );
  }

  /// Pen menu: fix the used amount, add data you bought, or change the pack.
  Future<void> _planMenu() async {
    final choice = await glassSheet<String>(context, (ctx) => Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('Mobile data pack', style: T.big.copyWith(fontSize: 22)),
          const SizedBox(height: 14),
          _menuItem(ctx, 'fix', Icons.tune_rounded, AppColors.cyan, 'Correct the used amount',
              'Your operator shows a different number? Type it and Satas matches it'),
          _menuItem(ctx, 'add', Icons.add_card_rounded, AppColors.green, 'Add data you bought', 'Extra MB or GB on top of the pack'),
          _menuItem(ctx, 'edit', Icons.edit_calendar_rounded, AppColors.amber, 'Change the pack', 'Size, days and start date'),
        ]));
    if (choice == 'edit') return _editPlan();
    if (choice == 'fix' || choice == 'add') return _amountSheet(choice!);
  }

  Widget _menuItem(BuildContext ctx, String id, IconData i, Color c, String t, String sub) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Glass(
          onTap: () => Navigator.pop(ctx, id),
          padding: const EdgeInsets.all(14),
          radius: 18,
          child: Row(children: [
            IconBadge(i, c, size: 38),
            const SizedBox(width: 12),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(t, style: T.title), Text(sub, style: T.small)])),
          ]),
        ),
      );

  Future<void> _amountSheet(String mode) async {
    final p = plan;
    if (p == null) return;
    final ctl = TextEditingController();
    var gb = mode == 'add';
    var asLeft = false; // "fix": type what is left instead of what is used
    final res = await glassSheet<bool>(context, (ctx) => StatefulBuilder(
          builder: (ctx, setS) => Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(mode == 'add' ? 'Add data you bought' : 'Correct the used amount', style: T.big.copyWith(fontSize: 22)),
            const SizedBox(height: 6),
            Text(
                mode == 'add'
                    ? 'It is added to your pack size. Example: you bought 2 GB more.'
                    : 'Check your balance (USSD code or operator app) and type the number here.',
                style: T.sub),
            if (mode == 'fix') ...[
              const SizedBox(height: 12),
              Segmented(options: const ['I have used', 'I have left'], selected: asLeft ? 1 : 0, onChanged: (i) => setS(() => asLeft = i == 1)),
            ],
            const SizedBox(height: 14),
            Row(children: [
              Expanded(
                child: TextField(enableIMEPersonalizedLearning: false, 
                  controller: ctl,
                  autofocus: true,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  style: T.num,
                  decoration: InputDecoration(
                    hintText: 'Amount',
                    hintStyle: T.sub,
                    filled: true,
                    fillColor: Colors.white.withValues(alpha: 0.06),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide.none),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Segmented(options: const ['MB', 'GB'], selected: gb ? 1 : 0, onChanged: (i) => setS(() => gb = i == 1)),
            ]),
            const SizedBox(height: 16),
            GlassButton('Save', icon: Icons.check_rounded, onPressed: () => Navigator.pop(ctx, true)),
          ]),
        ));
    if (res != true) return;
    final v = parseNum(ctl.text.trim());
    if (v == null || v < 0) return;
    final mb = gb ? v * 1024 : v;
    final np = Map<String, dynamic>.from(p);
    if (mode == 'add') {
      np['extra'] = ((p['extra'] as num?)?.toDouble() ?? 0) + mb;
    } else {
      final measured = planUsed == null ? 0.0 : (planUsed![0] + planUsed![1]) / 1048576;
      final total = (p['mb'] as num).toDouble() + ((p['extra'] as num?)?.toDouble() ?? 0);
      final wantUsed = asLeft ? (total - mb) : mb;
      np['adjust'] = wantUsed - measured;
    }
    await Store.setJson('plan', np);
    await PhoneApi.setPref('plan_alerts', '');
    PhoneApi.ensureService();
    _load();
  }

  String _size(double mb) => mb >= 1024 ? '${(mb / 1024).toStringAsFixed(mb % 1024 == 0 ? 0 : 1)} GB' : '${mb.toStringAsFixed(0)} MB';

  Future<void> _editPlan() async {
    final p = plan;
    final mb0 = (p?['mb'] as num?)?.toDouble();
    final sizeCtl = TextEditingController(
        text: mb0 == null ? '' : (mb0 >= 1024 ? (mb0 / 1024).toString() : mb0.toString()).replaceAll(RegExp(r'\.0$'), ''));
    var gb = mb0 == null || mb0 >= 1024;
    var start = p == null ? DateTime.now() : DateTime.fromMillisecondsSinceEpoch((p['start'] as num).toInt());
    var days = p == null ? 30 : (p['days'] as num).toInt();
    final result = await glassSheet<String>(context, (ctx) {
      return StatefulBuilder(builder: (ctx, setS) {
        return SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('Mobile data pack', style: T.big.copyWith(fontSize: 24)),
            const SizedBox(height: 6),
            const Text('Only mobile data counts (not Wi-Fi). You get a notification at 80% and when it runs out.', style: T.sub),
            const SizedBox(height: 16),
            Row(children: [
              Expanded(
                child: TextField(enableIMEPersonalizedLearning: false, 
                  controller: sizeCtl,
                  autofocus: p == null,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  style: T.num,
                  decoration: InputDecoration(
                    hintText: 'Pack size',
                    hintStyle: T.sub,
                    filled: true,
                    fillColor: Colors.white.withValues(alpha: 0.06),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide.none),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Segmented(options: const ['MB', 'GB'], selected: gb ? 1 : 0, onChanged: (i) => setS(() => gb = i == 1)),
            ]),
            const SizedBox(height: 16),
            const Text('Valid for', style: T.small),
            const SizedBox(height: 6),
            Segmented(
              options: const ['1 day', '3 days', '7 days', '15 days', '30 days'],
              selected: const [1, 3, 7, 15, 30].indexOf(days).clamp(0, 4),
              onChanged: (i) => setS(() => days = const [1, 3, 7, 15, 30][i]),
            ),
            const SizedBox(height: 16),
            GlassButton('Started: ${_d(start)}', icon: Icons.event_rounded, primary: false, onPressed: () async {
              final d = await showDatePicker(
                  context: ctx, initialDate: start, firstDate: DateTime.now().subtract(const Duration(days: 60)), lastDate: DateTime.now());
              if (d != null) setS(() => start = d);
            }),
            const SizedBox(height: 18),
            Row(children: [
              if (p != null) ...[
                Expanded(
                    child: GlassButton('Remove', primary: false, icon: Icons.delete_outline_rounded, onPressed: () => Navigator.pop(ctx, 'remove'))),
                const SizedBox(width: 10),
              ],
              Expanded(child: GlassButton('Save', icon: Icons.check_rounded, onPressed: () => Navigator.pop(ctx, 'save'))),
            ]),
          ]),
        );
      });
    });
    if (result == 'remove') {
      await Store.setJson('plan', null);
    } else if (result == 'save') {
      final v = parseNum(sizeCtl.text.trim());
      if (v == null || v <= 0) return;
      await Store.setJson('plan', {
        // same start day: keep your corrections and extra data
        if (p != null && (p['start'] as num?)?.toInt() == DateTime(start.year, start.month, start.day).millisecondsSinceEpoch) ...{
          if (p['adjust'] != null) 'adjust': p['adjust'],
          if (p['extra'] != null) 'extra': p['extra'],
        },
        'mb': gb ? v * 1024 : v,
        'start': DateTime(start.year, start.month, start.day).millisecondsSinceEpoch,
        'days': days,
      });
      await PhoneApi.setPref('plan_alerts', '');
    } else {
      return;
    }
    PhoneApi.ensureService();
    _load();
  }

  // ---------------- usage ----------------

  static const _metricNames = {'data': 'Data (MB)', 'time': 'Screen time', 'opens': 'Opens', if (!kFamily) 'notifs': 'Notifications'};

  int _metric(Json r, String m) => switch (m) {
        'time' => _n(r, 'ms'),
        'opens' => _n(r, 'opens'),
        'notifs' => _n(r, 'notifications'),
        _ => _rx(r) + _tx(r),
      };

  /// Wi-Fi or Mobile alone means "only apps that used that", so data counts as chosen.
  List<String> get _active => [if (filter == 1 || filter == 2 || metrics.contains('data')) 'data', ...metrics.where((m) => m != 'data')];

  List<Widget> _content(Json d) {
    final dev = asJson(d['device']);
    final wifi = _n(dev, 'wifiRx') + _n(dev, 'wifiTx');
    final mobile = _n(dev, 'mobileRx') + _n(dev, 'mobileTx');
    final down = _n(dev, 'wifiRx') + _n(dev, 'mobileRx');
    final up = _n(dev, 'wifiTx') + _n(dev, 'mobileTx');
    final total = wifi + mobile;
    final (tn, tu) = splitBytes(total);
    final from = DateTime.fromMillisecondsSinceEpoch((d['start'] as num).toInt());
    final to = DateTime.fromMillisecondsSinceEpoch((d['end'] as num).toInt());
    final tether = asJson(d['tether']);
    final tDown = _n(tether, 'wifiRx') + _n(tether, 'mobileRx');
    final tUp = _n(tether, 'wifiTx') + _n(tether, 'mobileTx');
    final tetherTotal = tDown + tUp;

    final active = _active;
    final sort = active.contains(sortBy) ? sortBy : active.first;
    final apps = asJsonList(d['apps']).where((r) => active.every((m) => _metric(r, m) > 0)).toList()
      ..sort((a, b) => _metric(b, sort).compareTo(_metric(a, sort)));
    final top = apps.isEmpty ? 1 : _metric(apps.first, sort);

    return [
      Glass(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Total used', style: T.small),
          const SizedBox(height: 4),
          Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Text(tn, style: T.hero),
            Padding(padding: const EdgeInsets.only(bottom: 5, left: 6), child: Text(tu, style: T.unit.copyWith(fontSize: 18))),
          ]),
          const SizedBox(height: 2),
          Text(
              period == 5
                  ? 'Everything Android still remembers, up to ${_d(to)}'
                  : '${_d(from)} ${fmtTime(from)}  →  ${_d(to)} ${fmtTime(to)}',
              style: T.small),
          const SizedBox(height: 16),
          Row(children: [
            Expanded(child: Stat('Download', fmtBytes(down), color: AppColors.cyan)),
            Expanded(child: Stat('Upload', fmtBytes(up), color: AppColors.pink)),
          ]),
          const SizedBox(height: 16),
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: SizedBox(
              height: 10,
              child: Row(children: [
                if (wifi > 0) Expanded(flex: wifi ~/ 1048576 + 1, child: Container(color: AppColors.blue)),
                if (mobile > 0) Expanded(flex: mobile ~/ 1048576 + 1, child: Container(color: AppColors.amber)),
                if (total == 0) Expanded(child: Container(color: Colors.white.withValues(alpha: 0.08))),
              ]),
            ),
          ),
          const SizedBox(height: 10),
          Row(children: [
            _legend(AppColors.blue, 'Wi-Fi', fmtBytes(wifi)),
            const SizedBox(width: 18),
            _legend(AppColors.amber, 'Mobile data', fmtBytes(mobile)),
          ]),
        ]),
      ),
      _planCard(),
      Glass(
        onTap: () => SubPage.open(context, const TetherPage()),
        child: Row(children: [
          IconBadge(Icons.cable_rounded, AppColors.violet, size: 42),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('Hotspot and sharing', style: T.title),
              const SizedBox(height: 2),
              Text(
                tetherTotal == 0 ? 'Nothing shared • tap for live speed and history' : '${fmtBytes(tetherTotal)} • ↓ ${fmtBytes(tDown)}  ↑ ${fmtBytes(tUp)}',
                style: T.small.copyWith(color: tetherTotal > 0 ? AppColors.violet : null),
              ),
            ]),
          ),
          Icon(Icons.chevron_right_rounded, color: AppColors.sub),
        ]),
      ),
      SectionLabel(filter == 3 ? 'Daily history' : '${apps.length} apps'),
      Segmented(
          options: const ['All apps', 'Wi-Fi', 'Mobile data', 'History'], selected: filter, onChanged: (i) => setState(() => filter = i)),
      if (filter != 3) _metricChips(),
      if (filter == 3) const DataHistoryView(),
      if (filter != 3 && apps.isEmpty)
        const EmptyHint(Icons.filter_alt_off_rounded, 'No app matches', 'No app has all of the chosen things in this period. Turn a filter off.'),
      if (filter != 3)
        for (final r in apps.take(150)) _appRow(r, top, sort),
      if (filter != 3)
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 8),
          child: Text(
            'Choose one or more: an app is listed only if it has all of them (for example Wi-Fi + Opens = apps you opened that used Wi-Fi). '
            'Data is counted by Android itself, background use included. Screen time and opens come from Usage access${kFamily ? '' : ', notification counts need Notification access (Settings)'}. '
            'Tap an app for its 14-day details.',
            style: T.small,
          ),
        ),
    ];
  }

  /// Small multi-choice row under the Wi-Fi/Mobile filter.
  Widget _metricChips() {
    final active = _active;
    final sort = active.contains(sortBy) ? sortBy : active.first;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        physics: const BouncingScrollPhysics(),
        child: Row(children: [
          for (final m in _metricNames.keys)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: _chip(
                {'data': Icons.swap_vert_rounded, 'time': Icons.hourglass_bottom_rounded, 'opens': Icons.touch_app_rounded, 'notifs': Icons.notifications_rounded}[m]!,
                _metricNames[m]!,
                active.contains(m),
                locked: m == 'data' && (filter == 1 || filter == 2),
                onTap: () => setState(() {
                  if (metrics.contains(m)) {
                    if (metrics.length > 1) metrics.remove(m);
                  } else {
                    metrics.add(m);
                    sortBy = m;
                  }
                }),
              ),
            ),
        ]),
      ),
      if (active.length > 1) ...[
        const SizedBox(height: 8),
        Row(children: [
          const Text('Sort by  ', style: T.small),
          for (final m in active)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: GestureDetector(
                onTap: () => setState(() => sortBy = m),
                child: Text(_metricNames[m]!.replaceAll(' (MB)', ''),
                    style: T.small.copyWith(
                      color: m == sort ? AppColors.cyan : AppColors.sub,
                      fontWeight: m == sort ? FontWeight.w800 : FontWeight.w600,
                      decoration: m == sort ? TextDecoration.underline : null,
                      decorationColor: AppColors.cyan,
                    )),
              ),
            ),
        ]),
      ],
    ]);
  }

  Widget _chip(IconData icon, String label, bool on, {bool locked = false, required VoidCallback onTap}) => Jelly(
        depth: 0.08,
        child: GestureDetector(
          onTap: locked ? null : onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(20),
              color: on ? AppColors.cyan.withValues(alpha: 0.18) : Colors.white.withValues(alpha: 0.05),
              border: Border.all(color: on ? AppColors.cyan.withValues(alpha: 0.6) : Colors.white.withValues(alpha: 0.1)),
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(on ? Icons.check_rounded : icon, size: 13, color: on ? AppColors.cyan : AppColors.sub),
              const SizedBox(width: 4),
              Text(label, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: on ? AppColors.text : AppColors.sub)),
            ]),
          ),
        ),
      );

  String _d(DateTime t) {
    const m = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    return '${m[t.month - 1]} ${t.day}';
  }

  Widget _legend(Color c, String label, String v) => Row(children: [
        Container(width: 9, height: 9, decoration: BoxDecoration(color: c, shape: BoxShape.circle)),
        const SizedBox(width: 6),
        Text('$label  ', style: T.small),
        Text(v, style: T.sub.copyWith(fontWeight: FontWeight.w700, color: AppColors.text)),
      ]);

  Widget _appRow(Json r, int top, String sort) {
    final active = _active;
    final rx = _rx(r), tx = _tx(r);
    final wifi = _n(r, 'wifiRx') + _n(r, 'wifiTx');
    final mobile = _n(r, 'mobileRx') + _n(r, 'mobileTx');
    String fmt(String m) => switch (m) {
          'time' => fmtDuration(Duration(milliseconds: _n(r, 'ms'))),
          'opens' => '${_n(r, 'opens')}',
          'notifs' => '${_n(r, 'notifications')}',
          _ => fmtBytes(rx + tx),
        };
    final v = _metric(r, sort);
    return Glass(
      padding: const EdgeInsets.fromLTRB(14, 12, 16, 12),
      radius: 22,
      onTap: () => AppDetailPage.open(context, r),
      child: Row(children: [
        AppIcon(r['icon'], r['name'] as String, size: 42),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(child: Text(r['name'] as String, style: T.title.copyWith(fontSize: 15), maxLines: 1, overflow: TextOverflow.ellipsis)),
              const SizedBox(width: 8),
              Text(sort == 'opens' ? '${fmt(sort)} opens' : sort == 'notifs' ? '${fmt(sort)} notifs' : fmt(sort), style: T.num.copyWith(fontSize: 15)),
            ]),
            const SizedBox(height: 6),
            GlassBar(top == 0 ? 0 : v / top, height: 5),
            const SizedBox(height: 6),
            Wrap(spacing: 10, runSpacing: 2, crossAxisAlignment: WrapCrossAlignment.center, children: [
              if (active.contains('data')) ...[
                _mini(Icons.south_rounded, AppColors.cyan, fmtBytes(rx)),
                _mini(Icons.north_rounded, AppColors.pink, fmtBytes(tx)),
                if (wifi > 0 && filter != 2) Icon(Icons.wifi_rounded, size: 13, color: AppColors.blue.withValues(alpha: 0.9)),
                if (mobile > 0 && filter != 1) Icon(Icons.signal_cellular_alt_rounded, size: 13, color: AppColors.amber.withValues(alpha: 0.9)),
              ],
              if (active.contains('time') && sort != 'time') _mini(Icons.hourglass_bottom_rounded, AppColors.violet, fmt('time')),
              if (active.contains('opens') && sort != 'opens') _mini(Icons.touch_app_rounded, AppColors.cyan, '${fmt('opens')} opens'),
              if (active.contains('notifs') && sort != 'notifs') _mini(Icons.notifications_rounded, AppColors.amber, fmt('notifs')),
              // a little extra context when only data is chosen
              if (active.length == 1 && active.first == 'data' && _n(r, 'ms') > 0)
                _mini(Icons.hourglass_bottom_rounded, AppColors.violet, fmt('time')),
            ]),
          ]),
        ),
      ]),
    );
  }

  Widget _mini(IconData i, Color c, String t) => Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(i, size: 12, color: c),
        Text(' $t', style: T.small),
      ]);
}

/// Tiny counter next to an app name: opens (tap icon) or notifications (bell).
class CountChip extends StatelessWidget {
  final IconData icon;
  final int value;
  final Color color;
  const CountChip(this.icon, this.value, this.color, {super.key});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(color: color.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(10)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 10, color: color),
          const SizedBox(width: 2),
          Text('$value', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: color)),
        ]),
      );
}
