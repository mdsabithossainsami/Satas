import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/store.dart';
import '../ui/charts.dart';
import '../ui/glass.dart';
import '../ui/skin.dart' show rad;
import '../ui/theme.dart';

// ---------------------------------------------------------------- data

String _key(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

class ReelDay {
  final int n, secs;
  final Map<String, int> apps, appSecs;
  final List<int> hours;
  const ReelDay(this.n, this.secs, this.apps, this.appSecs, this.hours);
  static const empty = ReelDay(0, 0, {}, {}, []);

  factory ReelDay.from(Object? o) {
    if (o is! Map) return empty;
    Map<String, int> m(Object? x) => x is Map ? x.map((k, v) => MapEntry('$k', (v as num).toInt())) : {};
    return ReelDay(
      ((o['n'] ?? 0) as num).toInt(),
      ((o['s'] ?? 0) as num).toInt(),
      m(o['apps']),
      m(o['t']),
      o['h'] is List ? (o['h'] as List).map((e) => (e as num).toInt()).toList() : List.filled(24, 0),
    );
  }
}

/// Reel counter state read from the Android side, plus settings (Store key "reel_cfg").
class ReelData {
  Map<String, ReelDay> days = {};
  Map<String, dynamic> state = {};
  Map<String, String> apps = {};
  bool on = false;
  Map<String, dynamic> cfg = {};

  static Future<ReelData> load() async {
    final r = ReelData();
    final j = await PhoneApi.reelData();
    final d = jsonDecode('${j['days'] ?? '{}'}');
    if (d is Map && d['days'] is Map) {
      (d['days'] as Map).forEach((k, v) => r.days['$k'] = ReelDay.from(v));
    }
    try {
      r.state = Map<String, dynamic>.from(jsonDecode('${j['state'] ?? '{}'}') as Map);
    } catch (_) {}
    r.on = j['on'] == true;
    if (j['apps'] is Map) r.apps = (j['apps'] as Map).map((k, v) => MapEntry('$k', '$v'));
    final c = await Store.json('reel_cfg');
    if (c is Map) r.cfg = Map<String, dynamic>.from(c);
    return r;
  }

  ReelDay day(DateTime d) => days[_key(d)] ?? ReelDay.empty;
  ReelDay get today => day(DateTime.now());
  ReelDay get yesterday => day(DateTime.now().subtract(const Duration(days: 1)));
  int get limit => ((cfg['limit'] ?? 0) as num).toInt();

  /// Days in a row (before today) that stayed under the limit.
  int get streak {
    if (limit <= 0 || days.isEmpty) return 0;
    final first = days.keys.reduce((a, b) => a.compareTo(b) < 0 ? a : b);
    var s = 0;
    var d = DateTime.now().subtract(const Duration(days: 1));
    while (_key(d).compareTo(first) >= 0) {
      if (day(d).n > limit) break;
      s++;
      d = d.subtract(const Duration(days: 1));
    }
    return s;
  }

  /// Longest run of days under the limit, ever.
  int get bestStreak {
    if (limit <= 0 || days.isEmpty) return 0;
    final keys = days.keys.toList()..sort();
    var d = DateTime.parse(keys.first);
    final end = DateTime.now().subtract(const Duration(days: 1));
    var best = 0, run = 0;
    while (!d.isAfter(end)) {
      if (day(d).n > limit) { run = 0; } else { run++; if (run > best) best = run; }
      d = d.add(const Duration(days: 1));
    }
    return best;
  }

  int sumDays(int from, int count) {
    final now = DateTime.now();
    var t = 0;
    for (var i = from; i < from + count; i++) { t += day(now.subtract(Duration(days: i))).n; }
    return t;
  }

  int get lockUntil => ((state['lockUntil'] ?? 0) as num).toInt();
  int get pass => ((state['pass'] ?? 0) as num).toInt();

  static String appName(String pkg) => const {
        'com.instagram.android': 'Instagram',
        'com.instagram.lite': 'Instagram Lite',
        'com.google.android.youtube': 'YouTube',
        'com.facebook.katana': 'Facebook',
        'com.facebook.lite': 'Facebook Lite',
        'com.zhiliaoapp.musically': 'TikTok',
        'com.ss.android.ugc.trill': 'TikTok',
        'com.snapchat.android': 'Snapchat',
      }[pkg] ??
      pkg.split('.').last;

  static Color appColor(String pkg) => switch (pkg) {
        'com.instagram.android' || 'com.instagram.lite' => const Color(0xFFE1306C),
        'com.google.android.youtube' => const Color(0xFFFF4E45),
        'com.facebook.katana' || 'com.facebook.lite' => const Color(0xFF4C8DFF),
        'com.zhiliaoapp.musically' || 'com.ss.android.ugc.trill' => const Color(0xFF3EE6C8),
        _ => AppColors.amber,
      };
}

// ---------------------------------------------------------------- Activity card

class ReelsCard extends StatefulWidget {
  const ReelsCard({super.key});
  @override
  State<ReelsCard> createState() => _ReelsCardState();
}

class _ReelsCardState extends State<ReelsCard> with WidgetsBindingObserver {
  ReelData? d;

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
    try {
      final r = await ReelData.load();
      if (mounted) setState(() => d = r);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final r = d;
    final t = r?.today ?? ReelDay.empty;
    final y = r?.yesterday.n ?? 0;
    final limit = r?.limit ?? 0;
    return Glass(
      onTap: () async {
        await SubPage.open(context, const ReelsPage());
        _load();
      },
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        CardHeader(Icons.slow_motion_video_rounded, AppColors.pink, 'Reels',
            subtitle: r == null
                ? 'Loading…'
                : !r.on
                    ? 'Counting is off'
                    : 'Today in short-video apps',
            trailing: const Icon(Icons.chevron_right_rounded, color: AppColors.sub)),
        const SizedBox(height: 12),
        if (r != null && !r.on)
          Text('Turn on the reel counter to see how many reels and shorts you swipe, and lock them at a limit.', style: T.sub)
        else ...[
          Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Text('${t.n}', style: T.hero),
            const SizedBox(width: 8),
            Padding(padding: const EdgeInsets.only(bottom: 6), child: Text(limit > 0 ? '/ $limit reels' : 'reels', style: T.unit)),
            const Spacer(),
            Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
              Text(fmtDuration(Duration(seconds: t.secs)), style: T.num),
              const Text('in reels', style: T.small),
            ]),
          ]),
          if (limit > 0) ...[
            const SizedBox(height: 10),
            GlassBar((t.n / limit).clamp(0.0, 1.0), colors: t.n >= limit ? [AppColors.orange, AppColors.red] : null),
          ],
          const SizedBox(height: 8),
          Text(
            y == 0 ? 'Nothing counted yesterday' : (t.n < y ? '${y - t.n} fewer than yesterday ($y)' : 'Yesterday: $y'),
            style: T.small,
          ),
        ],
      ]),
    );
  }
}

// ---------------------------------------------------------------- page

class ReelsPage extends StatefulWidget {
  const ReelsPage({super.key});
  @override
  State<ReelsPage> createState() => _ReelsPageState();
}

class _ReelsPageState extends State<ReelsPage> with WidgetsBindingObserver {
  ReelData? d;
  Timer? _t;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
    _t = Timer.periodic(const Duration(seconds: 5), (_) => _load());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _t?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.resumed) _load();
  }

  Future<void> _load() async {
    final r = await ReelData.load();
    if (mounted) setState(() => d = r);
  }

  Future<void> _set(String k, Object? v) async {
    final r = d;
    if (r == null) return;
    setState(() => r.cfg[k] = v);
    await Store.setJson('reel_cfg', r.cfg);
    await PhoneApi.reelReload();
  }

  @override
  Widget build(BuildContext context) {
    final r = d;
    return GlassPage(
      back: true,
      title: 'Reels',
      subtitle: 'Count, limit and lock short videos',
      onRefresh: _load,
      children: r == null
          ? [const Center(child: Padding(padding: EdgeInsets.all(40), child: CircularProgressIndicator()))]
          : [
              if (!r.on) _offCard(),
              _todayCard(r),
              _hoursCard(r),
              _weekCard(r),
              if (r.limit > 0) _badgeCard(r),
              _limitCard(r),
              if (r.apps.isNotEmpty) _appsCard(r),
              _lockCard(r),
              _counterCard(r),
              _moreCard(r),
              GestureDetector(
                onLongPress: () {
                  final v = !(r.cfg['debug'] == true);
                  _set('debug', v);
                  toast(context, v ? 'Debug log on' : 'Debug log off');
                },
                child: const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 6),
                  child: Text(
                    'Private: the counter only watches short-video apps, never reads what you type, and everything stays on this phone (encrypted, and in your backups).',
                    style: T.small,
                  ),
                ),
              ),
            ],
    );
  }

  Widget _offCard() => Glass(
        tint: AppColors.red,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          CardHeader(Icons.visibility_off_rounded, AppColors.red, 'Counting is off', subtitle: 'Turn on "Satas reel counter"'),
          const SizedBox(height: 10),
          const Text(
            'Open Accessibility › Installed apps › Satas reel counter › turn it on. Satas uses it only to notice when you swipe to a new reel.',
            style: T.sub,
          ),
          const SizedBox(height: 12),
          GlassButton('Turn on', icon: Icons.toggle_on_rounded, expand: true, onPressed: PhoneApi.openReelSettings),
          const SizedBox(height: 8),
          const Text(
            'If Android says "Restricted setting": open App info › ⋮ (top right) › Allow restricted settings, then try again.',
            style: T.small,
          ),
          TextButton(onPressed: () => PhoneApi.openAppInfo('com.satas.phone'), child: const Text('Open App info')),
        ]),
      );

  Widget _todayCard(ReelData r) {
    final t = r.today;
    final y = r.yesterday.n;
    final limit = r.limit;
    final apps = t.apps.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    final peak = t.hours.isEmpty ? -1 : t.hours.indexOf(t.hours.reduce((a, b) => a > b ? a : b));
    final lockedUntil = r.lockUntil > DateTime.now().millisecondsSinceEpoch ? DateTime.fromMillisecondsSinceEpoch(r.lockUntil) : null;
    return Glass(
      tint: AppColors.pink,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('REELS SCROLLED TODAY', style: T.label),
        const SizedBox(height: 8),
        Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Text('${t.n}', style: T.hero.copyWith(fontSize: 56)),
          const SizedBox(width: 8),
          Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(limit > 0 ? '/ $limit' : 'reels', style: T.unit)),
          const Spacer(),
          if (lockedUntil != null) Pill('Locked till ${fmtTime(lockedUntil)}', AppColors.red, icon: Icons.lock_rounded),
          if (lockedUntil == null && r.pass > 0) Pill('${r.pass} unlocked', AppColors.amber, icon: Icons.lock_open_rounded),
        ]),
        if (limit > 0) ...[
          const SizedBox(height: 10),
          GlassBar((t.n / limit).clamp(0.0, 1.0), colors: t.n >= limit ? [AppColors.orange, AppColors.red] : null),
          const SizedBox(height: 6),
          Text(t.n >= limit ? 'You hit your limit. A new day starts at midnight.' : '${limit - t.n} reels left today', style: T.small),
        ],
        const SizedBox(height: 14),
        Row(children: [
          Expanded(child: Stat('Time', fmtDuration(Duration(seconds: t.secs)))),
          Expanded(child: Stat('Yesterday', '$y', color: y > 0 && t.n < y ? AppColors.green : null)),
          Expanded(child: Stat('Streak', '${r.streak} d', color: AppColors.amber)),
        ]),
        if (apps.isNotEmpty) ...[
          const SizedBox(height: 14),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final a in apps)
              Pill('${ReelData.appName(a.key)} ${a.value}${(t.appSecs[a.key] ?? 0) > 0 ? ' · ${fmtDuration(Duration(seconds: t.appSecs[a.key]!))}' : ''}',
                  ReelData.appColor(a.key)),
          ]),
        ],
        if (peak >= 0 && t.n > 0) ...[
          const SizedBox(height: 10),
          Text('Most reels at ${fmtHourRange(peak)}', style: T.small),
        ],
      ]),
    );
  }

  Widget _hoursCard(ReelData r) {
    final h = r.today.hours;
    if (h.isEmpty || r.today.n == 0) return const SizedBox.shrink();
    return Glass(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('BY HOUR', style: T.label),
        const SizedBox(height: 12),
        HourBars(h, color: AppColors.pink),
      ]),
    );
  }

  Widget _weekCard(ReelData r) {
    final now = DateTime.now();
    final list = [for (var i = 6; i >= 0; i--) now.subtract(Duration(days: i))];
    final vals = list.map((d) => r.day(d).n).toList();
    final maxV = vals.fold<int>(1, (a, b) => b > a ? b : a);
    final avg30 = () {
      var s = 0, n = 0;
      for (var i = 1; i <= 30; i++) {
        final k = _key(now.subtract(Duration(days: i)));
        if (r.days.containsKey(k)) {
          s += r.days[k]!.n;
          n++;
        }
      }
      return n == 0 ? 0 : (s / n).round();
    }();
    final limit = r.limit;
    const names = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    return Glass(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const Expanded(child: Text('LAST 7 DAYS', style: T.label)),
          if (avg30 > 0) Text('Average $avg30 a day', style: T.small),
        ]),
        Builder(builder: (_) {
          final a = r.sumDays(0, 7), b = r.sumDays(7, 7);
          if (b == 0) return const SizedBox.shrink();
          final pc = ((a - b) * 100 / b).round();
          final good = pc <= 0;
          return Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Row(children: [
              Icon(good ? Icons.trending_down_rounded : Icons.trending_up_rounded, size: 18, color: good ? AppColors.green : AppColors.orange),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                    'This week $a, last week $b · ${pc == 0 ? 'same as last week' : '${pc.abs()}% ${good ? 'less' : 'more'}'}',
                    style: T.small.copyWith(color: good ? AppColors.green : AppColors.orange)),
              ),
            ]),
          );
        }),
        const SizedBox(height: 14),
        SizedBox(
          height: 130,
          child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            for (var i = 0; i < 7; i++)
              Expanded(
                child: Column(mainAxisAlignment: MainAxisAlignment.end, children: [
                  Text('${vals[i]}', style: T.small.copyWith(color: i == 6 ? AppColors.text : null)),
                  const SizedBox(height: 4),
                  Container(
                    height: 4 + 86 * vals[i] / maxV,
                    margin: const EdgeInsets.symmetric(horizontal: 6),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(rad(6)),
                      gradient: LinearGradient(
                        begin: Alignment.bottomCenter,
                        end: Alignment.topCenter,
                        colors: limit > 0 && vals[i] > limit ? [AppColors.orange, AppColors.red] : [AppColors.violet, AppColors.pink],
                      ),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(i == 6 ? 'Today' : names[list[i].weekday - 1], style: T.small),
                ]),
              ),
          ]),
        ),
      ]),
    );
  }

  /// Badges for days in a row under the limit.
  Widget _badgeCard(ReelData r) {
    final best = r.bestStreak;
    final now = r.streak;
    const goals = [(3, '🌱', '3 days'), (7, '🔥', '1 week'), (14, '⚡', '2 weeks'), (30, '🏆', '1 month'), (60, '💎', '2 months'), (100, '👑', '100 days')];
    final next = goals.where((g) => g.$1 > now).map((g) => g.$1).firstOrNull;
    return Glass(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        CardHeader(Icons.military_tech_rounded, AppColors.amber, 'Streak badges',
            subtitle: next == null ? 'You have them all. Legend.' : '$now days under your limit · ${next - now} more for the next one'),
        const SizedBox(height: 12),
        Row(children: [
          for (final g in goals)
            Expanded(
              child: Opacity(
                opacity: best >= g.$1 ? 1 : 0.28,
                child: Column(children: [
                  Text(g.$2, style: const TextStyle(fontSize: 26)),
                  const SizedBox(height: 4),
                  Text(g.$3, style: T.small, textAlign: TextAlign.center),
                ]),
              ),
            ),
        ]),
        const SizedBox(height: 8),
        Text('Best run: $best days', style: T.small),
      ]),
    );
  }

  Widget _limitCard(ReelData r) {
    final limit = r.limit;
    return Glass(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        CardHeader(Icons.flag_rounded, AppColors.amber, 'Daily limit', subtitle: limit > 0 ? '$limit reels a day' : 'No limit'),
        const SizedBox(height: 12),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final v in [0, 20, 30, 50, 75, 100, 150])
            ChoiceChip(label: Text(v == 0 ? 'Off' : '$v'), selected: limit == v, onSelected: (_) => _set('limit', v)),
          ActionChip(
            avatar: const Icon(Icons.edit_rounded, size: 16),
            label: const Text('Other'),
            onPressed: () async {
              final c = TextEditingController(text: limit > 0 ? '$limit' : '');
              final v = await showDialog<int>(
                context: context,
                builder: (ctx) => AlertDialog(
                  title: const Text('Reels a day'),
                  content: TextField(controller: c, keyboardType: TextInputType.number, autofocus: true),
                  actions: [
                    TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
                    FilledButton(onPressed: () => Navigator.pop(ctx, int.tryParse(c.text.trim())), child: const Text('Set')),
                  ],
                ),
              );
              if (v != null && v >= 0) _set('limit', v);
            },
          ),
        ]),
        const SizedBox(height: 6),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Lock reels at the limit', style: T.body),
          subtitle: const Text('A lock screen covers reels until midnight', style: T.small),
          value: r.cfg['lockAtLimit'] == true,
          onChanged: limit > 0 ? (v) => _set('lockAtLimit', v) : null,
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Reminders', style: T.body),
          subtitle: const Text('A note when 5 are left and when you hit it', style: T.small),
          value: r.cfg['nudges'] != false,
          onChanged: limit > 0 ? (v) => _set('nudges', v) : null,
        ),
      ]),
    );
  }

  Map<String, dynamic> _mapCfg(ReelData r, String k) => r.cfg[k] is Map ? Map<String, dynamic>.from(r.cfg[k] as Map) : <String, dynamic>{};

  /** Each app: its own daily limit, or reels switched off while the app keeps working. */
  Widget _appsCard(ReelData r) {
    final block = _mapCfg(r, 'block');
    final limits = _mapCfg(r, 'appLimits');
    final today = r.day(DateTime.now()).apps;
    return Glass(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        CardHeader(Icons.tune_rounded, AppColors.violet, 'Each app', subtitle: 'Own limit, or no reels at all'),
        const SizedBox(height: 6),
        for (final e in r.apps.entries)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(e.value, style: T.body),
            subtitle: Text(
                block[e.key] == true
                    ? 'Reels off. The app still works.'
                    : (limits[e.key] ?? 0) > 0
                        ? '${today[e.key] ?? 0} of ${limits[e.key]} today'
                        : 'No own limit · ${today[e.key] ?? 0} today',
                style: T.small),
            trailing: Icon(block[e.key] == true ? Icons.block_rounded : Icons.chevron_right_rounded,
                color: block[e.key] == true ? AppColors.red : AppColors.sub),
            onTap: () => _appSheet(r, e.key, e.value),
          ),
      ]),
    );
  }

  void _appSheet(ReelData r, String pkg, String name) {
    // keep our own copy while the sheet is open (the page may load fresh data under us)
    var blocked = _mapCfg(r, 'block')[pkg] == true;
    var lim = ((_mapCfg(r, 'appLimits')[pkg] ?? 0) as num).toInt();
    Future<void> save() async {
      final cur = d ?? r;
      final block = _mapCfg(cur, 'block');
      final limits = _mapCfg(cur, 'appLimits');
      if (blocked) { block[pkg] = true; } else { block.remove(pkg); }
      if (lim > 0) { limits[pkg] = lim; } else { limits.remove(pkg); }
      cur.cfg['block'] = block;
      await _set('appLimits', limits);
    }

    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF101A2E),
      builder: (ctx) => StatefulBuilder(builder: (ctx, setS) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 20),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(name, style: T.title),
              const SizedBox(height: 8),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Turn off reels here', style: T.body),
                subtitle: const Text('Satas goes back as soon as the reels player opens. Chats, posts and videos still work.', style: T.small),
                value: blocked,
                onChanged: (v) {
                  setS(() => blocked = v);
                  save();
                },
              ),
              const SizedBox(height: 8),
              const Text('DAILY LIMIT FOR THIS APP', style: T.label),
              const SizedBox(height: 8),
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (final v in [0, 10, 20, 30, 50, 100])
                  ChoiceChip(
                    label: Text(v == 0 ? 'Off' : '$v'),
                    selected: lim == v,
                    onSelected: blocked
                        ? null
                        : (_) {
                            setS(() => lim = v);
                            save();
                          },
                  ),
              ]),
              const SizedBox(height: 6),
              const Text('At the limit, a lock screen covers this app\'s reels until midnight.', style: T.small),
            ]),
          ),
        );
      }),
    );
  }

  Widget _lockCard(ReelData r) {
    final now = DateTime.now().millisecondsSinceEpoch;
    final locked = r.lockUntil > now;
    final strict = r.cfg['strict'] == true;
    final night = r.cfg['night'] is Map ? Map<String, dynamic>.from(r.cfg['night'] as Map) : <String, dynamic>{'on': false, 'from': '23:00', 'to': '07:00'};
    final focus = r.cfg['focus'] is Map ? Map<String, dynamic>.from(r.cfg['focus'] as Map) : <String, dynamic>{'on': false, 'from': '09:00', 'to': '17:00'};
    final challenge = '${r.cfg['challenge'] ?? 'facedown'}';
    Future<void> pickTime(String which, [String key = 'night']) async {
      final m = key == 'focus' ? focus : night;
      final p = '${m[which] ?? (which == 'from' ? '23:00' : '07:00')}'.split(':');
      final t = await showTimePicker(context: context, initialTime: TimeOfDay(hour: int.parse(p[0]), minute: int.parse(p[1])));
      if (t == null) return;
      m[which] = '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
      _set(key, m);
    }

    return Glass(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        CardHeader(Icons.lock_rounded, AppColors.red, 'Lock reels',
            subtitle: locked ? 'Locked till ${fmtTime(DateTime.fromMillisecondsSinceEpoch(r.lockUntil))}' : 'Instagram, YouTube Shorts, Facebook, TikTok…'),
        const SizedBox(height: 12),
        if (!locked)
          Row(children: [
            Expanded(
              child: GlassButton('1 hour', icon: Icons.timer_rounded, primary: false, onPressed: () async {
                await PhoneApi.reelLock(60);
                _load();
                if (mounted) toast(context, 'Reels locked for 1 hour');
              }),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: GlassButton('Rest of day', icon: Icons.bedtime_rounded, primary: false, onPressed: () async {
                await PhoneApi.reelLock(-1);
                _load();
                if (mounted) toast(context, 'Reels locked till midnight');
              }),
            ),
          ])
        else
          GlassButton(strict ? 'Strict lock: can\'t end early' : 'End lock now', icon: Icons.lock_open_rounded, primary: false, expand: true,
              onPressed: strict
                  ? null
                  : () async {
                      await PhoneApi.reelEndLock();
                      _load();
                    }),
        const SizedBox(height: 6),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Night lock', style: T.body),
          subtitle: Text('Every night, ${night['from'] ?? '23:00'} to ${night['to'] ?? '07:00'}', style: T.small),
          value: night['on'] == true,
          onChanged: (v) {
            night['on'] = v;
            night['from'] ??= '23:00';
            night['to'] ??= '07:00';
            _set('night', night);
          },
        ),
        if (night['on'] == true)
          Row(children: [
            Expanded(child: OutlinedButton(onPressed: () => pickTime('from'), child: Text('From ${night['from'] ?? '23:00'}'))),
            const SizedBox(width: 10),
            Expanded(child: OutlinedButton(onPressed: () => pickTime('to'), child: Text('To ${night['to'] ?? '07:00'}'))),
          ]),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Focus hours', style: T.body),
          subtitle: Text('Every day, ${focus['from']} to ${focus['to']}. Good for study or work time.', style: T.small),
          value: focus['on'] == true,
          onChanged: (v) {
            focus['on'] = v;
            _set('focus', focus);
          },
        ),
        if (focus['on'] == true)
          Row(children: [
            Expanded(child: OutlinedButton(onPressed: () => pickTime('from', 'focus'), child: Text('From ${focus['from']}'))),
            const SizedBox(width: 10),
            Expanded(child: OutlinedButton(onPressed: () => pickTime('to', 'focus'), child: Text('To ${focus['to']}'))),
          ]),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Think first', style: T.body),
          subtitle: const Text('5 seconds to think each time reels open', style: T.small),
          value: r.cfg['pause'] == true,
          onChanged: (v) => _set('pause', v),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Strict lock', style: T.body),
          subtitle: const Text('No unlocking or ending early until the lock ends', style: T.small),
          value: strict,
          onChanged: locked && strict ? null : (v) => _set('strict', v),
        ),
        if (!strict) ...[
          const SizedBox(height: 6),
          const Text('TO UNLOCK A FEW REELS', style: T.label),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final (k, l, i) in [
              ('facedown', 'Phone face down 30 s', Icons.screen_rotation_alt_rounded),
              ('hold', 'Hold 2 fingers 20 s', Icons.touch_app_rounded),
              ('walk', 'Walk 40 steps', Icons.directions_walk_rounded),
              ('wait', 'Wait 2 min', Icons.hourglass_bottom_rounded),
              ('math', 'Solve 3 sums', Icons.calculate_rounded),
            ])
              ChoiceChip(
                avatar: Icon(i, size: 16),
                label: Text(l),
                selected: challenge == k,
                onSelected: (_) async {
                  if (k == 'walk' && !await PhoneApi.askSteps()) {
                    if (mounted) toast(context, 'Satas needs "Physical activity" to count steps');
                    return;
                  }
                  _set('challenge', k);
                },
              ),
          ]),
        ],
      ]),
    );
  }

  Widget _counterCard(ReelData r) {
    final on = r.cfg['bubble'] == true;
    final style = '${r.cfg['bubbleStyle'] ?? 'pill'}';
    final motion = '${r.cfg['bubbleMotion'] ?? 'pop'}';
    final size = '${r.cfg['bubbleSize'] ?? 'm'}';
    final limit = (r.cfg['limit'] as num?)?.toInt() ?? 0;
    return Glass(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          secondary: const Icon(Icons.bubble_chart_rounded, color: AppColors.sub),
          title: const Text('Live counter', style: T.body),
          subtitle: const Text('Floats over reels. Drag it anywhere, drop it on ✕ to hide, tap it for details.', style: T.small),
          value: on,
          onChanged: (v) => _set('bubble', v),
        ),
        AnimatedCrossFade(
          duration: const Duration(milliseconds: 250),
          crossFadeState: on ? CrossFadeState.showSecond : CrossFadeState.showFirst,
          firstChild: const SizedBox(width: double.infinity),
          secondChild: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const SizedBox(height: 6),
            const Text('LOOK', style: T.label),
            const SizedBox(height: 10),
            SizedBox(
              height: 118,
              child: ListView(
                scrollDirection: Axis.horizontal,
                physics: const BouncingScrollPhysics(),
                children: [
                  for (final (id, name) in counterStyles)
                    GestureDetector(
                      onTap: () => _set('bubbleStyle', id),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 180),
                        width: 112,
                        margin: const EdgeInsets.only(right: 10),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(rad(18)),
                          gradient: const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFF2A2140), Color(0xFF13233A)]),
                          border: Border.all(color: style == id ? AppColors.cyan : Colors.white.withValues(alpha: 0.1), width: style == id ? 2 : 1),
                        ),
                        child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                          SizedBox(height: 78, child: Center(child: CounterPreview(style: id, motion: motion, limit: limit, size: 's'))),
                          Text(name, style: T.small.copyWith(color: style == id ? AppColors.text : AppColors.faint)),
                        ]),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            const Text('MOTION ON EACH NEW REEL', style: T.label),
            const SizedBox(height: 10),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final (id, name, icon) in counterMotions)
                ChoiceChip(
                  showCheckmark: false,
                  avatar: Icon(icon, size: 16, color: motion == id ? AppColors.cyan : AppColors.sub),
                  label: Text(name),
                  selected: motion == id,
                  onSelected: (_) => _set('bubbleMotion', id),
                ),
            ]),
            const SizedBox(height: 16),
            const Text('SIZE', style: T.label),
            const SizedBox(height: 10),
            Segmented(
              options: const ['Small', 'Medium', 'Large'],
              selected: switch (size) { 's' => 0, 'l' => 2, _ => 1 },
              onChanged: (i) => _set('bubbleSize', ['s', 'm', 'l'][i]),
            ),
            const SizedBox(height: 14),
            Container(
              height: 120,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(rad(18)),
                gradient: const LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0xFF3B2A4F), Color(0xFF0E1B2E)]),
              ),
              child: Stack(children: [
                const Positioned(left: 14, bottom: 12, child: Text('Preview', style: T.small)),
                Positioned(right: 6, top: 6, child: CounterPreview(key: ValueKey('$style$motion$size$limit'), style: style, motion: motion, size: size, limit: limit)),
              ]),
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () async {
                  await PhoneApi.reelBubbleReset();
                  if (mounted) toast(context, 'Counter moved back to the top right');
                },
                icon: const Icon(Icons.restart_alt_rounded, size: 18),
                label: const Text('Move it back to the top right'),
              ),
            ),
          ]),
        ),
      ]),
    );
  }

  Widget _moreCard(ReelData r) => Glass(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.widgets_rounded, color: AppColors.sub),
            title: Text('Home screen widget', style: T.body),
            subtitle: Text('Long-press your home screen › Widgets › Satas › Satas reels', style: T.small),
          ),
          if (r.apps.isNotEmpty)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.apps_rounded, color: AppColors.sub),
              title: const Text('Counting in', style: T.body),
              subtitle: Text(r.apps.values.toSet().join(', '), style: T.small),
            ),
          if (r.on)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.power_settings_new_rounded, color: AppColors.sub),
              title: const Text('Turn the counter off', style: T.body),
              subtitle: const Text('In Accessibility settings', style: T.small),
              onTap: PhoneApi.openReelSettings,
            ),
        ]),
      );
}

// ---------------------------------------------------------------- live counter looks

const counterStyles = [
  ('pill', 'Pill'),
  ('ring', 'Ring'),
  ('neon', 'Neon'),
  ('bar', 'Bar'),
  ('minimal', 'Dot'),
  ('emoji', 'Mood'),
  ('timer', 'Timer'),
  ('graph', 'Graph'),
];

const counterMotions = [
  ('pop', 'Pop', Icons.bubble_chart_rounded),
  ('pulse', 'Pulse', Icons.radar_rounded),
  ('flip', 'Flip', Icons.flip_rounded),
  ('slide', 'Slide', Icons.swap_vert_rounded),
  ('bounce', 'Bounce', Icons.sports_basketball_rounded),
  ('none', 'Still', Icons.pause_circle_outline_rounded),
];

/// A moving preview of the floating counter: counts up every 1.8 s and plays the chosen motion,
/// drawn the same way as the real one over the reels.
class CounterPreview extends StatefulWidget {
  final String style, motion, size;
  final int limit;
  final bool selected;
  const CounterPreview({super.key, required this.style, required this.motion, this.size = 'm', this.limit = 30, this.selected = false});
  @override
  State<CounterPreview> createState() => _CounterPreviewState();
}

class _CounterPreviewState extends State<CounterPreview> with SingleTickerProviderStateMixin {
  late final AnimationController a = AnimationController(vsync: this, duration: const Duration(milliseconds: 650));
  Timer? t;
  int n = 12, old = 11;

  @override
  void initState() {
    super.initState();
    a.value = 1;
    t = Timer.periodic(const Duration(milliseconds: 1800), (_) {
      if (!mounted) return;
      setState(() {
        old = n;
        n = n >= (widget.limit > 0 ? widget.limit + 2 : 40) ? 12 : n + 1;
      });
      a.forward(from: 0);
    });
  }

  @override
  void dispose() {
    t?.cancel();
    a.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final sz = switch (widget.size) { 's' => 0.82, 'l' => 1.22, _ => 1.0 };
    return AnimatedBuilder(
      animation: a,
      builder: (_, _) {
        final v = a.value;
        var scale = 1.0, dy = 0.0, rot = 0.0;
        switch (widget.motion) {
          case 'pop':
            scale = v < 0.3 ? 1 + 0.28 * (v / 0.3) : 1 + 0.28 * Curves.elasticOut.transform(1 - (v - 0.3) / 0.7) * 0.6;
            if (v >= 1) scale = 1;
          case 'flip':
            rot = v < 0.4 ? (v / 0.4) * 1.5708 : -1.5708 * (1 - Curves.easeOut.transform((v - 0.4) / 0.6));
          case 'bounce':
            dy = -16 * (1 - Curves.bounceOut.transform(v));
        }
        return Transform.translate(
          offset: Offset(0, dy),
          child: Transform(
            alignment: Alignment.center,
            transform: Matrix4.identity()
              ..setEntry(3, 2, 0.002)
              ..rotateX(rot)
              ..scaleByDouble(scale, scale, 1, 1),
            child: CustomPaint(
              size: _CounterPainter.sizeFor(widget.style, sz, n, widget.limit),
              painter: _CounterPainter(
                style: widget.style,
                n: n,
                old: widget.motion == 'slide' ? old : -1,
                slide: widget.motion == 'slide' ? Curves.easeOut.transform(v) : 1,
                pulse: widget.motion == 'pulse' ? v : 1,
                limit: widget.limit,
                k: sz,
              ),
            ),
          ),
        );
      },
    );
  }
}

class _CounterPainter extends CustomPainter {
  final String style;
  final int n, old, limit;
  final double slide, pulse, k;
  _CounterPainter({required this.style, required this.n, required this.old, required this.slide, required this.pulse, required this.limit, required this.k});

  static const cyan = Color(0xFF3EE6C8), pink = Color(0xFFFF5FA2), amber = Color(0xFFFFC857), red = Color(0xFFFF5A6E);
  static const pad = 10.0;

  static String _mood(int v, int limit) {
    final x = limit > 0 ? v / limit : v / 100;
    return x < 0.25 ? '😊' : x < 0.5 ? '🙂' : x < 0.8 ? '😐' : x < 1 ? '😬' : '😵';
  }

  static String label(String style, int v, int limit) => switch (style) {
        'emoji' => limit > 0 ? '${_mood(v, limit)} $v / $limit' : '${_mood(v, limit)} $v',
        'timer' => '⏱ ${(v * 0.4).round()}m · $v', // the preview guesses ~25 s a reel
        _ => limit > 0 && (style == 'pill' || style == 'neon') ? '$v / $limit' : '$v',
      };

  /// pill and neon start with a small play triangle (drawn, so it never turns into an emoji)
  static double triW(String style, double fs) => style == 'pill' || style == 'neon' ? fs * 0.95 : 0;

  static double _textW(String s, double fs) {
    final tp = TextPainter(text: TextSpan(text: s, style: TextStyle(fontSize: fs, fontWeight: FontWeight.w700)), textDirection: TextDirection.ltr)..layout();
    return tp.width;
  }

  static Size sizeFor(String style, double k, int n, int limit) {
    final (w, h) = switch (style) {
      'ring' => (58.0 * k, 58.0 * k),
      'minimal' => (40.0 * k, 40.0 * k),
      'graph' => (84.0 * k, 52.0 * k),
      'bar' => ((_textW(label(style, n, limit), 18 * k) + 28 * k).clamp(64 * k, 400.0), 50.0 * k),
      _ => (_textW(label(style, n, limit), 14 * k) + triW(style, 14 * k) + 26 * k, 34.0 * k),
    };
    return Size(w + pad * 2, h + pad * 2);
  }

  @override
  void paint(Canvas c, Size s) {
    final r = Rect.fromLTRB(pad, pad, s.width - pad, s.height - pad);
    final ratio = limit > 0 ? n / limit : 0.0;
    final col = limit <= 0 ? cyan : (ratio >= 1 ? red : (ratio >= 0.8 ? amber : cyan));
    final corner = style == 'bar' ? 16 * k : style == 'graph' ? 14 * k : r.height / 2;
    final rr = RRect.fromRectAndRadius(r, Radius.circular(corner));
    if (pulse < 1) {
      final g = pulse * pad;
      c.drawRRect(RRect.fromRectAndRadius(r.inflate(g), Radius.circular(corner + g)),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.5
            ..color = col.withValues(alpha: (1 - pulse) * 0.8));
    }
    final bg = Paint()..color = const Color(0xE60B1430);
    switch (style) {
      case 'neon':
        c.drawRRect(rr, Paint()..color = const Color(0xB3060A1A));
        final sh = Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..shader = const LinearGradient(colors: [cyan, pink]).createShader(r);
        c.drawRRect(rr, Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 4
          ..color = cyan.withValues(alpha: 0.5)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6));
        c.drawRRect(rr, sh);
      case 'ring':
        c.drawOval(r, bg);
        final ring = r.deflate(4 * k);
        c.drawOval(ring, Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 4 * k
          ..color = Colors.white.withValues(alpha: 0.15));
        c.drawArc(
            ring,
            -1.5708,
            (limit > 0 ? ratio.clamp(0.0, 1.0) : 1.0) * 6.2832,
            false,
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = 4 * k
              ..strokeCap = StrokeCap.round
              ..color = limit > 0 ? col : col.withValues(alpha: 0.5));
      case 'minimal':
        c.drawOval(r, Paint()..color = const Color(0x8C000000));
      case 'graph':
        c.drawRRect(RRect.fromRectAndRadius(r, Radius.circular(14 * k)), bg);
        final week = [n * 0.6, n * 0.9, n * 0.5, n * 1.1, n * 0.7, n * 0.8, n * 1.0];
        final mx = week.reduce((a, b) => a > b ? a : b).clamp(1.0, double.infinity);
        final top = r.top + 26 * k, bottom = r.bottom - 7 * k, gap = 3 * k;
        final bw = (r.width - 16 * k - gap * 6) / 7;
        for (var i = 0; i < 7; i++) {
          final x = r.left + 8 * k + i * (bw + gap);
          final h = ((bottom - top) * week[i] / mx).clamp(2 * k, bottom - top);
          c.drawRRect(RRect.fromRectAndRadius(Rect.fromLTRB(x, bottom - h, x + bw, bottom), Radius.circular(1.5 * k)),
              Paint()..color = i == 6 ? col : Colors.white.withValues(alpha: 0.3));
        }
      case 'bar':
        c.drawRRect(rr, bg);
        c.drawRRect(rr, Paint()
          ..style = PaintingStyle.stroke
          ..color = Colors.white.withValues(alpha: 0.2));
        final bh = 4 * k;
        final track = Rect.fromLTWH(r.left + 10 * k, r.bottom - 10 * k, r.width - 20 * k, bh);
        c.drawRRect(RRect.fromRectAndRadius(track, Radius.circular(bh)), Paint()..color = Colors.white.withValues(alpha: 0.15));
        final f = limit > 0 ? ratio.clamp(0.0, 1.0) : 1.0;
        c.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(track.left, track.top, track.width * f, bh), Radius.circular(bh)),
            Paint()..color = limit > 0 ? col : col.withValues(alpha: 0.45));
      default:
        c.drawRRect(rr, bg);
        c.drawRRect(rr, Paint()
          ..style = PaintingStyle.stroke
          ..color = col.withValues(alpha: 0.55));
    }
    final fs = switch (style) { 'ring' => 19.0, 'minimal' => 15.0, 'bar' => 18.0, 'graph' => 13.0, _ => 14.0 } * k;
    void text(String t, double dy, double alpha) {
      final tp = TextPainter(
        text: TextSpan(text: t, style: TextStyle(fontSize: fs, fontWeight: FontWeight.w700, color: Colors.white.withValues(alpha: alpha))),
        textDirection: TextDirection.ltr,
      )..layout();
      var y = r.center.dy - tp.height / 2 + dy;
      if (style == 'ring' && limit > 0) y -= 5 * k;
      if (style == 'bar') y -= 4 * k;
      if (style == 'graph') y = r.top + 12 * k - tp.height / 2 + 6 * k + dy;
      final tw = triW(style, fs);
      final x = r.center.dx - (tp.width + tw) / 2;
      if (tw > 0) {
        final cy = y + tp.height / 2, h = fs * 0.62;
        c.drawPath(
            Path()
              ..moveTo(x, cy - h / 2)
              ..lineTo(x + h * 0.9, cy)
              ..lineTo(x, cy + h / 2)
              ..close(),
            Paint()..color = Colors.white.withValues(alpha: alpha));
      }
      tp.paint(c, Offset(x + tw, y));
    }

    c.save();
    c.clipRect(r);
    if (old >= 0 && slide < 1) {
      final shift = r.height * 0.6;
      text(label(style, old, limit), -shift * slide, 1 - slide);
      text(label(style, n, limit), shift * (1 - slide), slide);
    } else {
      text(label(style, n, limit), 0, 1);
    }
    c.restore();
    if (style == 'ring' && limit > 0) {
      final tp = TextPainter(
        text: TextSpan(text: '/ $limit', style: TextStyle(fontSize: 9.5 * k, fontWeight: FontWeight.w700, color: const Color(0xB8E6E9FF))),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(c, Offset(r.center.dx - tp.width / 2, r.center.dy + 6 * k));
    }
  }

  @override
  bool shouldRepaint(_CounterPainter o) => true;
}
