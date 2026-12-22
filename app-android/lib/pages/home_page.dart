import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'tools/common.dart' show parseNum;

import '../core/api.dart';
import '../core/format.dart';
import '../core/guard.dart';
import '../core/nav.dart';
import '../core/profile.dart';
import '../core/store.dart';
import '../services/live.dart';
import '../ui/charts.dart';
import '../ui/glass.dart';
import '../ui/theme.dart';
import 'app_detail_page.dart';
import 'apps_page.dart';
import 'battery_page.dart';
import 'find_page.dart';
import 'phone_details_page.dart';
import 'security_page.dart';
import 'settings_page.dart';
import 'storage_page.dart';

class HomePage extends StatefulWidget {
  final bool active;
  const HomePage({super.key, required this.active});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> with WidgetsBindingObserver {
  final live = LiveController();
  Json? storage; // the phone's own storage
  Json? screen; // today's screen time, unlocks and apps
  int? yesterdayMs;
  Json? bat; // screen on/off since charging
  Json? dataToday;
  int tasksLeft = 0, tasksTotal = 0;
  Json? nextEvent;
  int? toFix; // privacy items worth fixing

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (widget.active) live.start();
    Profile.load();
    _storage();
    _today();
    Guard.changes.addListener(_today);
  }

  /// Screen time, data, tasks and the privacy check for the cards below the rings.
  Future<void> _today() async {
    Future<T?> safe<T>(Future<T> f) async {
      try {
        return await f;
      } catch (_) {
        return null;
      }
    }

    final r = await Future.wait<Object?>([
      safe(PhoneApi.screenActivity(0)),
      safe(PhoneApi.usageTrend(2)),
      safe(PhoneApi.batteryStats()),
      safe(PhoneApi.dataHistory(1)),
      safe<dynamic>(Store.json('tasks')),
      safe<dynamic>(Store.json('events')),
      safe(PhoneApi.phoneSafety()),
    ]);
    if (!mounted) return;
    final now = DateTime.now();
    final key = '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
    final tasks = r[4] is List ? asJsonList(r[4]) : <Json>[];
    final todays = tasks.where((t) => '${t['date']}' == key).toList();
    final events = r[5] is List ? asJsonList(r[5]) : <Json>[];
    bool occurs(Json e) {
      final st = DateTime.tryParse('${e['date']}');
      if (st == null || DateTime(now.year, now.month, now.day).isBefore(DateTime(st.year, st.month, st.day))) return false;
      return switch ('${e['repeat'] ?? 'none'}') {
        'weekly' => now.weekday == st.weekday,
        'monthly' => now.day == st.day,
        'yearly' => now.month == st.month && now.day == st.day,
        _ => now.year == st.year && now.month == st.month && now.day == st.day,
      };
    }

    final hm = '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';
    final evs = events.where(occurs).toList()..sort((a, b) => '${a['time'] ?? '99'}'.compareTo('${b['time'] ?? '99'}'));
    final trend = r[1] is List ? asJsonList(r[1]) : <Json>[];
    final data = r[3] is List ? asJsonList(r[3]) : <Json>[];
    setState(() {
      screen = r[0] as Json?;
      yesterdayMs = trend.length > 1 ? (trend[1]['screenMs'] as num?)?.toInt() : null;
      bat = r[2] as Json?;
      dataToday = data.isEmpty ? null : data.first;
      tasksTotal = todays.length;
      tasksLeft = todays.where((t) => t['done'] != true).length;
      nextEvent = evs.cast<Json?>().firstWhere((e) => '${e!['time'] ?? ''}'.isEmpty || '${e['time']}'.compareTo(hm) >= 0, orElse: () => null);
      toFix = r[6] == null ? null : safetyItems(r[6] as Json).where((e) => e.level == 1).length;
    });
  }

  Future<void> _storage() async {
    try {
      final v = await PhoneApi.storageVolumes();
      final p = v.firstWhere((e) => e['primary'] == true, orElse: () => v.isEmpty ? <String, dynamic>{} : v.first);
      if (mounted && p.isNotEmpty) setState(() => storage = p);
    } catch (_) {}
  }

  @override
  void didUpdateWidget(HomePage old) {
    super.didUpdateWidget(old);
    widget.active ? live.start() : live.stop();
    if (widget.active && !old.active) {
      _storage();
      _today();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.resumed && widget.active) {
      live.start();
      _storage();
      _today();
    } else if (s == AppLifecycleState.paused) {
      live.stop();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    Guard.changes.removeListener(_today);
    live.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([live, Profile.current]),
      builder: (context, _) {
        final m = live.data;
        final p = Profile.current.value;
        return GlassPage(
          title: 'Satas',
          actions: [
            IconButton(
              tooltip: 'Find',
              onPressed: () => SubPage.open(context, const FindPage()),
              icon: Icon(Icons.search_rounded, color: AppColors.text),
            ),
            IconButton(
              tooltip: 'Settings',
              onPressed: () => SubPage.open(context, const SettingsPage()),
              icon: Icon(Icons.tune_rounded, color: AppColors.text),
            ),
          ],
          subtitle: m == null ? null : '${m['model']} • Android ${m['android']}',
          children: [
            if (!p.isEmpty) _profileBar(p),
            _findBar(),
            if (m == null)
              live.error != null
                  ? EmptyHint(Icons.error_outline, 'Could not read the phone', live.error!)
                  : const Padding(padding: EdgeInsets.all(40), child: Center(child: CircularProgressIndicator()))
            else
              Row(children: [
                Expanded(child: _cpuRing(m)),
                const SizedBox(width: 10),
                Expanded(child: _ramRing(m)),
                const SizedBox(width: 10),
                Expanded(child: _storageRing()),
              ]),
            _toolsRow(),
            _screenCard(),
            if (m != null) _todayRow(m),
            _privacyCard(),
          ],
        );
      },
    );
  }

  // ---------------- profile ----------------

  Widget _profileBar(Profile p) => Glass(
        onTap: () => SubPage.open(context, const ProfilePage()),
        padding: const EdgeInsets.fromLTRB(14, 14, 16, 14),
        child: Row(children: [
          ProfilePhoto(p, size: 58),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (p.name.trim().isNotEmpty) Text(p.name.trim(), style: T.title.copyWith(fontSize: 19), maxLines: 1, overflow: TextOverflow.ellipsis),
              if (p.bio.trim().isNotEmpty) ...[
                const SizedBox(height: 2),
                Text(p.bio.trim(), style: T.sub, maxLines: 2, overflow: TextOverflow.ellipsis),
              ],
            ]),
          ),
        ]),
      );

  // ---------------- three rings ----------------

  Widget _ring({required double frac, required List<Color> colors, required String value, required String label, required String sub, required VoidCallback onTap}) => Glass(
        padding: const EdgeInsets.fromLTRB(6, 14, 6, 12),
        radius: 24,
        onTap: onTap,
        child: Column(children: [
          RingGauge(
            value: frac.clamp(0, 1),
            size: 92,
            stroke: 9,
            colors: colors,
            center: Column(mainAxisSize: MainAxisSize.min, children: [
              Text(value, style: T.big.copyWith(fontSize: 21)),
            ]),
          ),
          const SizedBox(height: 8),
          Text(label, style: T.title.copyWith(fontSize: 13.5), maxLines: 1, overflow: TextOverflow.ellipsis),
          const SizedBox(height: 1),
          Text(sub, style: T.small.copyWith(fontSize: 11), maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center),
        ]),
      );

  String _gb(double b) {
    final g = b / 1073741824;
    return g.toStringAsFixed(g >= 100 ? 0 : 1);
  }

  Widget _cpuRing(Json m) {
    final cpu = (m['cpuLoad'] as num).toDouble();
    final cores = m['cores'];
    return _ring(
      frac: cpu < 0 ? 0 : cpu / 100,
      colors: const [AppColors.green, AppColors.amber, AppColors.red],
      value: cpu < 0 ? '—' : '${cpu.toStringAsFixed(0)}%',
      label: 'CPU load',
      sub: cores == null ? 'Processor' : '$cores cores',
      onTap: () => SubPage.open(context, PhoneDetailsPage(live: live)),
    );
  }

  Widget _ramRing(Json m) {
    final mem = asJson(m['memory']);
    final total = (mem['total'] as num).toDouble();
    final used = total - (mem['avail'] as num).toDouble();
    return _ring(
      frac: total > 0 ? used / total : 0,
      colors: [AppColors.cyan, AppColors.violet],
      value: total > 0 ? '${(used * 100 / total).toStringAsFixed(0)}%' : '—',
      label: 'RAM used',
      onTap: () => SubPage.open(context, const AppsPage()),
      sub: '${_gb(used)} / ${_gb(total)} GB',
    );
  }

  Widget _storageRing() {
    final s = storage;
    final total = (s?['total'] as num?)?.toDouble() ?? 0;
    final used = total - ((s?['free'] as num?)?.toDouble() ?? 0);
    return _ring(
      onTap: () => SubPage.open(context, const StoragePage()),
      frac: total > 0 ? used / total : 0,
      colors: [AppColors.amber, AppColors.pink],
      value: total > 0 ? '${(used * 100 / total).toStringAsFixed(0)}%' : '—',
      label: 'Storage',
      sub: total > 0 ? '${_gb(used)} / ${_gb(total)} GB' : 'Reading…',
    );
  }

  // ---------------- screen time ----------------

  Widget _screenCard() {
    final s = screen;
    final b = bat;
    if (s == null && b == null) return const SizedBox.shrink();
    final ms = (s?['screenMs'] as num?)?.toInt() ?? (b?['screenOnToday'] as num?)?.toInt() ?? 0;
    final unlocks = (s?['unlocks'] as num?)?.toInt() ?? 0;
    final first = s?['firstUnlock'] == null ? null : DateTime.fromMillisecondsSinceEpoch((s!['firstUnlock'] as num).toInt());
    final offMs = (b?['screenOffToday'] as num?)?.toInt();
    final hourly = ((s?['hourlyScreenMs'] as List?) ?? const []).map((e) => (e as num).toDouble()).toList();
    final apps = asJsonList(s?['topApps']).take(3).toList();
    final y = yesterdayMs;
    Widget? compare;
    if (y != null && y > 60000) {
      // yesterday's whole day, so you can see how today is going
      compare = Pill('Yesterday ${fmtDuration(Duration(milliseconds: y))}', ms > y ? AppColors.amber : AppColors.violet);
    }
    final since = b?['screenOnSince'] != null;
    return Glass(
      onTap: () => goTab.value = 4,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          IconBadge(Icons.smartphone_rounded, AppColors.violet, size: 36),
          const SizedBox(width: 12),
          const Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Screen time', style: T.title),
              Text('Today • tap for details', style: T.small),
            ]),
          ),
          ?compare,
        ]),
        const SizedBox(height: 12),
        Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Text(fmtDuration(Duration(milliseconds: ms)), style: T.big),
          const SizedBox(width: 8),
          const Padding(padding: EdgeInsets.only(bottom: 4), child: Text('screen on', style: T.sub)),
        ]),
        if (hourly.length == 24) ...[
          const SizedBox(height: 12),
          _hourBars(hourly),
        ],
        const SizedBox(height: 12),
        Row(children: [
          Expanded(child: _mini(Icons.lock_open_rounded, AppColors.cyan, '$unlocks', 'Unlocks')),
          Expanded(child: _mini(Icons.wb_twilight_rounded, AppColors.amber, first == null ? '—' : fmtTime(first), 'First unlock')),
          Expanded(child: _mini(Icons.nightlight_round, AppColors.blue, offMs == null ? '—' : fmtDuration(Duration(milliseconds: offMs)), 'Screen off')),
        ]),
        if (since) ...[
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.05), borderRadius: BorderRadius.circular(14)),
            child: Row(children: [
              const Icon(Icons.power_off_rounded, size: 17, color: AppColors.green),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Since unplugged: on ${fmtDuration(Duration(milliseconds: ((b!['screenOnSince'] as num?) ?? 0).toInt()))}'
                  ' • off ${fmtDuration(Duration(milliseconds: ((b['screenOffSince'] as num?) ?? 0).toInt()))}',
                  style: T.sub.copyWith(fontSize: 12.5),
                ),
              ),
            ]),
          ),
        ],
        if (apps.isNotEmpty) ...[
          const SizedBox(height: 12),
          Row(children: [
            for (var i = 0; i < apps.length; i++) ...[
              if (i > 0) const SizedBox(width: 8),
              Expanded(child: _appChip(apps[i])),
            ],
          ]),
        ],
      ]),
    );
  }

  Widget _hourBars(List<double> h) {
    final maxV = h.fold<double>(60000, math.max);
    final now = DateTime.now().hour;
    return Column(children: [
      SizedBox(
        height: 38,
        child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          for (var i = 0; i < 24; i++)
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 1.2),
                child: TweenAnimationBuilder<double>(
                  tween: Tween(end: h[i] / maxV),
                  duration: Duration(milliseconds: 350 + i * 12),
                  curve: Curves.easeOutCubic,
                  builder: (_, v, __) => Container(
                    height: math.max(3, 38 * v),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(3),
                      gradient: i > now
                          ? null
                          : LinearGradient(
                              begin: Alignment.bottomCenter,
                              end: Alignment.topCenter,
                              colors: i == now ? [AppColors.cyan, AppColors.cyan] : [AppColors.violet, AppColors.cyan],
                            ),
                      color: i > now ? Colors.white.withValues(alpha: 0.06) : null,
                    ),
                  ),
                ),
              ),
            ),
        ]),
      ),
      const SizedBox(height: 4),
      const Row(children: [
        Expanded(child: Text('12 AM', style: T.small)),
        Expanded(child: Text('6 AM', style: T.small)),
        Expanded(child: Text('12 PM', style: T.small)),
        Expanded(child: Text('6 PM', style: T.small)),
      ]),
    ]);
  }

  Widget _mini(IconData i, Color c, String v, String k) => Row(children: [
        Icon(i, size: 17, color: c),
        const SizedBox(width: 6),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Text(v, style: T.num.copyWith(fontSize: 15))),
            Text(k, style: T.small.copyWith(fontSize: 10.5)),
          ]),
        ),
      ]);

  Widget _appChip(Json a) => Material(
        color: Colors.white.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: () => AppDetailPage.open(context, a),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
            child: Row(children: [
              AppIcon(a['icon'], '${a['name']}', size: 26),
              const SizedBox(width: 7),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${a['name']}', style: T.body.copyWith(fontSize: 12, fontWeight: FontWeight.w700), maxLines: 1, overflow: TextOverflow.ellipsis),
                  Text(fmtDuration(Duration(milliseconds: ((a['ms'] as num?) ?? 0).toInt())), style: T.small.copyWith(fontSize: 10.5)),
                ]),
              ),
            ]),
          ),
        ),
      );

  // ---------------- today at a glance ----------------

  Widget _todayRow(Json m) {
    final b = asJson(m['battery']);
    final level = (b['level'] as num?)?.toInt() ?? 0;
    final plugged = b['plugged'] == true;
    final bc = level <= 15 ? AppColors.red : level <= 30 ? AppColors.amber : AppColors.green;
    final d = dataToday;
    final wifi = ((d?['wifi'] as num?) ?? 0).toDouble();
    final mobile = ((d?['mobile'] as num?) ?? 0).toDouble();
    final ev = nextEvent;
    return IntrinsicHeight(
      child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Expanded(
          child: _glance(
            plugged ? Icons.battery_charging_full_rounded : Icons.battery_std_rounded,
            bc,
            '$level%',
            plugged ? 'Charging' : 'Battery',
            () => SubPage.open(context, const BatteryPage()),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: _glance(Icons.data_usage_rounded, AppColors.cyan, d == null ? '—' : fmtBytes(wifi + mobile), mobile > 0 ? '${fmtBytes(mobile)} mobile' : 'Data today',
              () => goTab.value = 1),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: _glance(
            ev != null ? Icons.event_rounded : Icons.task_alt_rounded,
            ev != null ? AppColors.pink : (tasksTotal > 0 && tasksLeft == 0 ? AppColors.green : AppColors.violet),
            ev != null ? ('${ev['time'] ?? ''}'.isEmpty ? 'Today' : '${ev['time']}') : (tasksTotal == 0 ? 'Free' : tasksLeft == 0 ? 'Done' : '$tasksLeft left'),
            ev != null ? '${ev['title']}' : (tasksTotal == 0 ? 'No tasks today' : '$tasksTotal tasks today'),
            () => goTab.value = 5,
          ),
        ),
      ]),
    );
  }

  Widget _glance(IconData i, Color c, String v, String k, VoidCallback f) => Glass(
        onTap: f,
        radius: 20,
        padding: const EdgeInsets.fromLTRB(12, 12, 10, 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(i, color: c, size: 22),
          const SizedBox(height: 8),
          FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Text(v, style: T.num.copyWith(fontSize: 18))),
          const SizedBox(height: 1),
          Text(k, style: T.small.copyWith(fontSize: 10.5), maxLines: 2, overflow: TextOverflow.ellipsis),
        ]),
      );

  // ---------------- privacy ----------------

  Widget _privacyCard() {
    final n = toFix;
    final c = n == null ? AppColors.cyan : n == 0 ? AppColors.green : AppColors.amber;
    return Glass(
      tint: c,
      onTap: () => SubPage.open(context, const SecurityPage()),
      child: Row(children: [
        IconBadge(n == 0 ? Icons.verified_user_rounded : Icons.shield_rounded, c, size: 40),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Privacy & security', style: T.title),
            const SizedBox(height: 2),
            Text(
              '${Guard.lockOn ? 'App lock on' : 'App lock off'} • ${n == null ? 'checking…' : n == 0 ? 'all checks passed' : '$n thing${n == 1 ? '' : 's'} to fix'}',
              style: T.small,
            ),
          ]),
        ),
        Icon(Icons.chevron_right_rounded, color: AppColors.sub),
      ]),
    );
  }

  // ---------------- search and shortcuts ----------------

  Widget _findBar() => Glass(
        onTap: () => SubPage.open(context, const FindPage()),
        radius: 22,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
        child: Row(children: [
          Icon(Icons.search_rounded, color: AppColors.sub),
          const SizedBox(width: 12),
          Expanded(child: Text('Find a tool, page or setting', style: T.sub)),
        ]),
      );

  /// The four places opened most (or the usual four until Satas learns).
  Widget _toolsRow() => ValueListenableBuilder<int>(
        valueListenable: Places.changed,
        builder: (_, __, ___) {
          final tools = Places.top(4);
          return Row(children: [
            for (var i = 0; i < tools.length; i++) ...[
              if (i > 0) const SizedBox(width: 8),
              Expanded(child: _tool(tools[i].icon, tools[i].color(), tools[i].title, () => tools[i].open(context))),
            ],
          ]);
        },
      );

  Widget _tool(IconData i, Color c, String t, VoidCallback f) => Glass(
        onTap: f,
        radius: 20,
        padding: const EdgeInsets.symmetric(vertical: 13),
        child: Column(children: [
          IconBadge(i, c, size: 38),
          const SizedBox(height: 7),
          FittedBox(fit: BoxFit.scaleDown, child: Text(t, style: T.title.copyWith(fontSize: 12.5))),
        ]),
      );
}

/// Round profile photo, or the first letter of the name.
class ProfilePhoto extends StatelessWidget {
  final Profile p;
  final double size;
  const ProfilePhoto(this.p, {super.key, this.size = 56});

  @override
  Widget build(BuildContext context) {
    final f = p.photo.isEmpty ? null : File(p.photo);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: LinearGradient(colors: [AppColors.cyan, AppColors.violet]),
        boxShadow: [BoxShadow(color: AppColors.cyan.withValues(alpha: 0.3), blurRadius: 14)],
      ),
      padding: const EdgeInsets.all(2),
      child: ClipOval(
        child: f != null && f.existsSync()
            ? Image.file(f, fit: BoxFit.cover, gaplessPlayback: true)
            : Container(
                color: Color.lerp(AppColors.bg0, AppColors.bg1, 0.5),
                alignment: Alignment.center,
                child: p.name.trim().isEmpty
                    ? Icon(Icons.person_rounded, color: AppColors.sub, size: size * 0.5)
                    : Text(p.name.trim().characters.first.toUpperCase(), style: T.big.copyWith(fontSize: size * 0.42)),
              ),
      ),
    );
  }
}

/// Edit your name, photo and bio (and the body details the health tools use).
class ProfilePage extends StatefulWidget {
  const ProfilePage({super.key});
  @override
  State<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage> {
  late Profile p = Profile.current.value;
  late final name = TextEditingController(text: p.name);
  late final bio = TextEditingController(text: p.bio);
  late final height = TextEditingController(text: p.heightCm == null ? '' : p.heightCm!.toStringAsFixed(0));

  @override
  void dispose() {
    name.dispose();
    bio.dispose();
    height.dispose();
    super.dispose();
  }

  bool skipSave = false;

  Future<void> _save() async {
    if (skipSave) return;
    await Profile.save(Profile(
      name: name.text.trim(),
      bio: bio.text.trim(),
      photo: p.photo,
      heightCm: parseNum(height.text.trim()),
      sex: p.sex,
      birthday: p.birthday,
    ));
  }

  Future<void> _pick() async {
    try {
      final path = await PhoneApi.pickImage();
      if (path != null) {
        setState(() => p = p.copy(photo: path));
        await _save();
      }
    } catch (e) {
      if (mounted) toast(context, 'Could not use that photo');
    }
  }

  InputDecoration _input(String hint) => InputDecoration(
        hintText: hint,
        hintStyle: T.sub,
        filled: true,
        fillColor: Colors.white.withValues(alpha: 0.06),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide.none),
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      );

  @override
  Widget build(BuildContext context) {
    return PopScope(
      onPopInvokedWithResult: (_, __) => _save(),
      child: GlassPage(
        title: 'Profile',
        subtitle: 'Optional • stays on this phone',
        back: true,
        children: [
          Glass(
            child: Column(children: [
              GestureDetector(onTap: _pick, child: ProfilePhoto(p.copy(name: name.text), size: 110)),
              const SizedBox(height: 12),
              Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                GlassButton(p.photo.isEmpty ? 'Add photo' : 'Change photo', icon: Icons.photo_camera_rounded, primary: false, onPressed: _pick),
                if (p.photo.isNotEmpty) ...[
                  const SizedBox(width: 10),
                  GlassButton('Remove', icon: Icons.delete_outline_rounded, primary: false, onPressed: () async {
                    setState(() => p = p.copy(clearPhoto: true));
                    await _save();
                  }),
                ],
              ]),
              const SizedBox(height: 18),
              TextField(enableIMEPersonalizedLearning: false, controller: name, style: T.title, decoration: _input('Your name'), onChanged: (_) => setState(() {})),
              const SizedBox(height: 10),
              TextField(enableIMEPersonalizedLearning: false, controller: bio, style: T.body, maxLines: 3, minLines: 1, decoration: _input('Bio (a line about you)')),
            ]),
          ),
          const SectionLabel('For the health tools'),
          Glass(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('Used for BMI, ideal weight and daily calories. Leave empty if you like.', style: T.small),
              const SizedBox(height: 12),
              TextField(enableIMEPersonalizedLearning: false, 
                controller: height,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                style: T.body,
                decoration: _input('Height in cm (e.g. 170)'),
              ),
              const SizedBox(height: 12),
              Segmented(
                options: const ['Male', 'Female'],
                selected: p.sex == 'f' ? 1 : 0,
                onChanged: (i) => setState(() => p = p.copy(sex: i == 1 ? 'f' : 'm')),
              ),
              const SizedBox(height: 12),
              GlassButton(
                p.birthday == null ? 'Set birthday' : 'Birthday: ${p.birthday}${p.age == null ? '' : '  (${p.age} years)'}',
                icon: Icons.cake_rounded,
                primary: false,
                expand: true,
                onPressed: () async {
                  final d = await showDatePicker(
                    context: context,
                    initialDate: DateTime.tryParse(p.birthday ?? '') ?? DateTime(2000),
                    firstDate: DateTime(1920),
                    lastDate: DateTime.now(),
                  );
                  if (d != null) {
                    setState(() => p = p.copy(birthday: '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}'));
                  }
                },
              ),
            ]),
          ),
          GlassButton('Save', icon: Icons.check_rounded, expand: true, onPressed: () async {
            await _save();
            if (context.mounted) Navigator.of(context).maybePop();
          }),
          if (!Profile.current.value.isEmpty)
            TextButton(
              onPressed: () async {
                skipSave = true;
                await Profile.save(Profile(heightCm: p.heightCm, sex: p.sex, birthday: p.birthday));
                if (context.mounted) Navigator.of(context).pop();
              },
              child: Text('Hide profile from Home (clear name, photo and bio)', style: T.small.copyWith(color: AppColors.red)),
            ),
        ],
      ),
    );
  }
}
