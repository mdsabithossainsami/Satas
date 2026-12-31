import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../ui/glass.dart';
import '../ui/theme.dart';

const _m = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
const _wd = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

String _when(num ms) {
  final t = DateTime.fromMillisecondsSinceEpoch(ms.toInt());
  return '${_m[t.month - 1]} ${t.day}, ${fmtTime(t)}';
}

IconData wayIcon(String w) => switch (w) {
      'USB' => Icons.usb_rounded,
      'Bluetooth' => Icons.bluetooth_rounded,
      _ => Icons.wifi_tethering_rounded,
    };

IconData deviceIcon(Object? type) => '$type'.contains('PC') || '$type'.contains('Mac')
    ? Icons.laptop_rounded
    : '$type'.contains('iPhone')
        ? Icons.phone_iphone_rounded
        : Icons.smartphone_rounded;

/// The speed of the last two minutes.
class _SpeedLine extends CustomPainter {
  final List<double> v;
  final Color color;
  const _SpeedLine(this.v, this.color);

  @override
  void paint(Canvas canvas, Size s) {
    final base = Paint()..color = Colors.white.withValues(alpha: 0.10);
    canvas.drawRect(Rect.fromLTWH(0, s.height - 1, s.width, 1), base);
    if (v.length < 2) return;
    final top = v.fold<double>(10240, math.max), step = s.width / 59;
    final x0 = s.width - (v.length - 1) * step;
    final line = Path();
    for (var i = 0; i < v.length; i++) {
      final x = x0 + i * step, y = s.height - 2 - (s.height - 6) * v[i] / top;
      i == 0 ? line.moveTo(x, y) : line.lineTo(x, y);
    }
    canvas.drawPath(
        Path.from(line)
          ..lineTo(s.width, s.height)
          ..lineTo(x0, s.height)
          ..close(),
        Paint()..color = color.withValues(alpha: 0.14));
    canvas.drawPath(
        line,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..strokeJoin = StrokeJoin.round);
  }

  @override
  bool shouldRepaint(_SpeedLine old) => true;
}

/// Internet this phone shared with other devices: per day, per session, and which devices were on it.
class TetherPage extends StatefulWidget {
  const TetherPage({super.key});
  @override
  State<TetherPage> createState() => _TetherPageState();
}

class _TetherPageState extends State<TetherPage> with WidgetsBindingObserver {
  Json? d;
  Json live = {};
  final speeds = <double>[]; // the last two minutes
  Timer? clock;
  bool asking = false;
  bool allDays = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
    _watch(true);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    clock?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) => _watch(s == AppLifecycleState.resumed);

  void _watch(bool on) {
    clock?.cancel();
    clock = null;
    if (!on) return;
    _live();
    clock = Timer.periodic(const Duration(seconds: 2), (_) => _live());
  }

  Future<void> _live() async {
    if (asking) return; // the last answer is still on its way
    asking = true;
    try {
      final r = await PhoneApi.hotspotLive();
      if (!mounted) return;
      setState(() {
        if (live['on'] == true && r['on'] != true) speeds.clear();
        live = r;
        final v = ((r['downNow'] as num?) ?? -1) + ((r['upNow'] as num?) ?? 0);
        if (v >= 0) speeds.add(v.toDouble());
        if (speeds.length > 60) speeds.removeAt(0);
      });
    } catch (_) {
    } finally {
      asking = false;
    }
  }

  Future<void> _load() async {
    final r = await PhoneApi.tetherHistory(90);
    if (mounted) setState(() => d = r);
  }

  @override
  Widget build(BuildContext context) {
    final data = d;
    final daily = asJsonList(data?['daily']).where((x) => ((x['down'] as num) + (x['up'] as num)) > 0).toList();
    final sessions = asJsonList(data?['sessions']);
    final active = (data?['active'] as List?)?.cast<String>() ?? const [];
    final total = daily.fold<int>(0, (a, x) => a + (x['down'] as num).toInt() + (x['up'] as num).toInt());
    final maxDay = daily.fold<int>(1, (a, x) => math.max(a, (x['down'] as num).toInt() + (x['up'] as num).toInt()));
    // every device ever seen while sharing
    final clients = <String, Json>{};
    for (final s in sessions) {
      for (final c in asJsonList(s['clients'])) {
        final key = '${c['name'] ?? c['mac'] ?? c['ip']}';
        final prev = clients[key];
        clients[key] = {...?prev, ...c, 'way': s['way'], 'times': ((prev?['times'] as int?) ?? 0) + 1};
      }
    }
    return GlassPage(
      title: 'Shared internet',
      subtitle: 'Hotspot, USB and Bluetooth tethering',
      back: true,
      onRefresh: _load,
      children: data == null
          ? [const Padding(padding: EdgeInsets.all(60), child: Center(child: CircularProgressIndicator()))]
          : [
              _liveCard(),
              Glass(
                tint: active.isNotEmpty ? AppColors.green : null,
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  CardHeader(Icons.cable_rounded, AppColors.violet, 'Last 90 days',
                      subtitle: active.isEmpty ? 'Not sharing right now' : 'Sharing now: ${active.join(', ')}',
                      trailing: active.isEmpty ? null : const Pill('On', AppColors.green)),
                  const SizedBox(height: 12),
                  Row(children: [
                    Expanded(child: Stat('Shared', fmtBytes(total), color: AppColors.violet)),
                    Expanded(child: Stat('Days used', '${daily.length}')),
                    Expanded(child: Stat('Devices seen', '${clients.length}')),
                  ]),
                ]),
              ),
              if (asJsonList(data['byDevice']).isNotEmpty) ...[
                const SectionLabel('Used by each device'),
                Glass(child: Column(children: [for (final c in asJsonList(data['byDevice']).take(30)) _useRow(c, asJsonList(data['byDevice']).first)])),
              ],
              if (clients.isNotEmpty) ...[
                const SectionLabel('Devices that used your internet'),
                Glass(
                  child: Column(children: [for (final c in clients.values) _clientRow(c, showWay: true)]),
                ),
              ],
              const SectionLabel('By day'),
              if (daily.isEmpty)
                const EmptyHint(Icons.cable_rounded, 'Nothing shared', 'Days when another device used this phone\'s internet show up here.')
              else
                Glass(
                  child: Column(children: [
                    for (final x in (allDays ? daily : daily.take(14))) _dayRow(x, maxDay),
                    if (daily.length > 14)
                      TextButton(
                        onPressed: () => setState(() => allDays = !allDays),
                        child: Text(allDays ? 'Show less' : 'Show all ${daily.length} days', style: T.small.copyWith(color: AppColors.cyan)),
                      ),
                  ]),
                ),
              const SectionLabel('Sharing sessions'),
              if (sessions.isEmpty)
                const EmptyHint(Icons.history_rounded, 'No sessions recorded yet',
                    'From now on Satas notes when sharing starts and stops, which way, how much, and the devices it finds on it.')
              else
                for (final s in sessions.take(60)) _sessionCard(s),
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 8),
                child: Text(
                  'Daily totals come from Android and include every way together. Devices are found by looking through the shared network '
                  '(names come from Windows/Bonjour replies). Android counts one total for everybody: a device has its exact number while it is the '
                  'only one connected; with more at once the total is split evenly and marked with "about". Android does not let apps read the other phone\'s model or Android version.',
                  style: T.small,
                ),
              ),
            ],
    );
  }

  static String _speed(num v) => v < 0 ? '…' : '${fmtBytes(v.round())}/s';

  Widget _liveCard() {
    if (live['on'] != true) {
      return Glass(
        child: Row(children: [
          IconBadge(Icons.wifi_tethering_off_rounded, AppColors.sub, size: 42),
          const SizedBox(width: 12),
          const Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Live', style: T.title),
              SizedBox(height: 2),
              Text('Turn on the hotspot. The speed and the devices then show up here by themselves.', style: T.small),
            ]),
          ),
        ]),
      );
    }
    final down = (live['downNow'] as num?) ?? -1, up = (live['upNow'] as num?) ?? -1;
    final list = asJsonList(live['devices']);
    return Glass(
      tint: AppColors.green,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        CardHeader(Icons.wifi_tethering_rounded, AppColors.green, 'Live',
            subtitle: '${list.length} ${list.length == 1 ? 'device' : 'devices'} connected • ${(live['ways'] as List?)?.join(', ') ?? ''}',
            trailing: const Pill('On', AppColors.green)),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(child: Stat('Download', _speed(down), color: AppColors.cyan)),
          Expanded(child: Stat('Upload', _speed(up), color: AppColors.pink)),
          Expanded(child: Stat('Today', fmtBytes(((live['todayDown'] as num?) ?? 0).toInt() + ((live['todayUp'] as num?) ?? 0).toInt()), color: AppColors.violet)),
        ]),
        const SizedBox(height: 12),
        SizedBox(height: 46, width: double.infinity, child: CustomPaint(painter: _SpeedLine(List.of(speeds), AppColors.cyan))),
        const SizedBox(height: 6),
        if (list.isEmpty)
          Text(live['searching'] == true ? 'Looking for devices…' : 'No device found yet.', style: T.small)
        else
          for (final c in list) _liveRow(c, down, up),
        if (list.any((c) => c['alone'] != true)) ...[
          const SizedBox(height: 4),
          const Text('Several devices are on: Android only gives their speed together, so each one shows its share as "about".', style: T.small),
        ],
      ]),
    );
  }

  Widget _liveRow(Json c, num down, num up) {
    final alone = c['alone'] == true;
    final used = ((c['down'] as num?) ?? 0).toInt() + ((c['up'] as num?) ?? 0).toInt();
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(children: [
        Icon(deviceIcon(c['type']), size: 22, color: AppColors.green),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${c['name'] ?? c['type'] ?? 'Device'}', maxLines: 1, overflow: TextOverflow.ellipsis, style: T.body.copyWith(fontWeight: FontWeight.w700)),
            Text('Since ${fmtTime(DateTime.fromMillisecondsSinceEpoch((c['first'] as num).toInt()))} • ${c['ip']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: T.small),
          ]),
        ),
        const SizedBox(width: 8),
        Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Text(alone ? '↓ ${_speed(down)}' : 'together', style: T.num.copyWith(fontSize: 15, color: alone ? AppColors.cyan : AppColors.sub)),
          Text('${((c['shared'] as num?) ?? 0) > 0 ? 'about ' : ''}${fmtBytes(used)} today', style: T.small),
        ]),
      ]),
    );
  }

  Widget _useRow(Json c, Json top) {
    int n(Json x, String k) => ((x[k] as num?) ?? 0).toInt();
    final used = n(c, 'down') + n(c, 'up'), most = math.max(1, n(top, 'down') + n(top, 'up'));
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(deviceIcon(c['type']), size: 18, color: AppColors.violet),
          const SizedBox(width: 10),
          Expanded(child: Text('${c['name']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: T.body.copyWith(fontWeight: FontWeight.w700))),
          Text('${n(c, 'shared') > 0 ? 'about ' : ''}${fmtBytes(used)}', style: T.num.copyWith(fontSize: 15)),
        ]),
        const SizedBox(height: 5),
        GlassBar(used / most, height: 5, colors: [AppColors.violet, AppColors.pink]),
        const SizedBox(height: 3),
        Text(
            '↓ ${fmtBytes(n(c, 'down'))}  ↑ ${fmtBytes(n(c, 'up'))} • ${n(c, 'days')} ${n(c, 'days') == 1 ? 'day' : 'days'} • connected ${fmtDuration(Duration(milliseconds: n(c, 'ms')))}',
            style: T.small),
      ]),
    );
  }

  Widget _dayRow(Json x, int maxDay) {
    final t = DateTime.parse('${x['day']}');
    final down = (x['down'] as num).toInt(), up = (x['up'] as num).toInt();
    final viaMobile = (x['viaMobile'] as num).toInt();
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Text('${_wd[t.weekday - 1]}, ${_m[t.month - 1]} ${t.day}', style: T.body.copyWith(fontWeight: FontWeight.w700)),
          const Spacer(),
          Text(fmtBytes(down + up), style: T.num.copyWith(fontSize: 15)),
        ]),
        const SizedBox(height: 4),
        GlassBar((down + up) / maxDay, height: 5, colors: [AppColors.violet, AppColors.pink]),
        const SizedBox(height: 3),
        Text('↓ ${fmtBytes(down)}  ↑ ${fmtBytes(up)}  •  from ${viaMobile > (down + up) / 2 ? 'mobile data' : 'Wi-Fi'}', style: T.small),
      ]),
    );
  }

  Widget _sessionCard(Json s) {
    final way = '${s['way']}';
    final clients = asJsonList(s['clients']);
    final ms = ((s['end'] as num) - (s['start'] as num)).toInt();
    return Glass(
      tint: s['active'] == true ? AppColors.green : null,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          IconBadge(wayIcon(way), AppColors.violet, size: 38),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(way == 'Hotspot' ? 'Wi-Fi hotspot' : '$way tethering', style: T.title),
              Text('${_when(s['start'] as num)} • ${s['active'] == true ? 'on now' : 'for ${fmtDuration(Duration(milliseconds: ms))}'}',
                  style: T.small),
            ]),
          ),
          Text(fmtBytes((s['bytes'] as num?)?.toInt() ?? 0), style: T.num.copyWith(fontSize: 15)),
        ]),
        if (clients.isNotEmpty) ...[
          const SizedBox(height: 8),
          for (final c in clients) _clientRow(c),
        ],
      ]),
    );
  }

  Widget _clientRow(Json c, {bool showWay = false}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(children: [
          Icon(deviceIcon(c['type']), size: 18, color: AppColors.cyan),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${c['name'] ?? c['type'] ?? 'Device'}', style: T.body.copyWith(fontWeight: FontWeight.w700)),
              Text(
                [
                  '${c['ip']}',
                  if (c['name'] != null && c['type'] != null) '${c['type']}',
                  if (c['mac'] != null) '${c['mac']}',
                  if (showWay) 'via ${c['way']}${(c['times'] as int? ?? 1) > 1 ? ' • ${c['times']} times' : ''}',
                ].join(' • '),
                style: T.small,
              ),
            ]),
          ),
          if (c['last'] != null) Text(_when(c['last'] as num).split(',').first, style: T.small),
        ]),
      );
}
