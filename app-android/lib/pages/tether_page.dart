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

/// Internet this phone shared with other devices: per day, per session, and which devices were on it.
class TetherPage extends StatefulWidget {
  const TetherPage({super.key});
  @override
  State<TetherPage> createState() => _TetherPageState();
}

class _TetherPageState extends State<TetherPage> {
  Json? d;
  bool allDays = false;

  @override
  void initState() {
    super.initState();
    _load();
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
                  'Daily totals come from Android and include every way together. Devices are found by scanning the shared network every '
                  '5 minutes (names come from Windows/Bonjour replies). Android does not let apps read the other phone\'s model or Android version.',
                  style: T.small,
                ),
              ),
            ],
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
          Icon(
              '${c['type']}'.contains('PC') || '${c['type']}'.contains('Mac')
                  ? Icons.laptop_rounded
                  : '${c['type']}'.contains('iPhone')
                      ? Icons.phone_iphone_rounded
                      : Icons.smartphone_rounded,
              size: 18,
              color: AppColors.cyan),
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
