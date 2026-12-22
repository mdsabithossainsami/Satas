import 'package:flutter/material.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/store.dart';
import '../ui/glass.dart';
import '../ui/theme.dart';

const _m = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

String _date(num? ms, {bool time = true}) {
  if (ms == null || ms <= 0) return '—';
  final t = DateTime.fromMillisecondsSinceEpoch(ms.toInt());
  final now = DateTime.now();
  final y = t.year == now.year ? '' : ' ${t.year}';
  return '${_m[t.month - 1]} ${t.day}$y${time ? ', ${fmtTime(t)}' : ''}';
}

/// Every Wi-Fi the phone joined while Satas was recording: data, time, days and your own saved password.
class WifiHistoryPage extends StatefulWidget {
  const WifiHistoryPage({super.key});
  @override
  State<WifiHistoryPage> createState() => _WifiHistoryPageState();
}

class _WifiHistoryPageState extends State<WifiHistoryPage> {
  Json? data;
  Map<String, dynamic> passwords = {};
  final shown = <String>{};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final r = await Future.wait<Object?>([PhoneApi.wifiHistory(), Store.json('wifi_passwords')]);
    if (!mounted) return;
    setState(() {
      data = r[0] as Json;
      passwords = r[1] is Map ? Map<String, dynamic>.from(r[1] as Map) : {};
    });
  }

  Future<void> _editPassword(String ssid) async {
    final c = TextEditingController(text: '${passwords[ssid] ?? ''}');
    final res = await glassSheet<String>(context, (ctx) => Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('Password for $ssid', style: T.big.copyWith(fontSize: 22)),
          const SizedBox(height: 6),
          const Text(
              'Android does not let apps read saved Wi-Fi passwords. Type it here once to keep it; it stays only on this phone. '
              'Tip: Settings › Wi-Fi › ⚙ › QR code shows it.',
              style: T.sub),
          const SizedBox(height: 14),
          TextField(enableIMEPersonalizedLearning: false, 
            controller: c,
            autofocus: true,
            style: T.title,
            decoration: InputDecoration(
              hintText: 'Wi-Fi password',
              hintStyle: T.sub,
              filled: true,
              fillColor: Colors.white.withValues(alpha: 0.06),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide.none),
            ),
          ),
          const SizedBox(height: 14),
          Row(children: [
            if ((passwords[ssid] ?? '').toString().isNotEmpty) ...[
              Expanded(child: GlassButton('Remove', primary: false, icon: Icons.delete_outline_rounded, onPressed: () => Navigator.pop(ctx, ''))),
              const SizedBox(width: 10),
            ],
            Expanded(child: GlassButton('Save', icon: Icons.check_rounded, onPressed: () => Navigator.pop(ctx, c.text))),
          ]),
        ]));
    if (res == null) return;
    setState(() => res.isEmpty ? passwords.remove(ssid) : passwords[ssid] = res);
    await Store.setJson('wifi_passwords', passwords);
  }

  @override
  Widget build(BuildContext context) {
    final d = data;
    final nets = asJsonList(d?['networks']);
    final total = nets.fold<int>(0, (a, n) => a + ((n['bytes'] as num?)?.toInt() ?? 0));
    return GlassPage(
      title: 'Wi-Fi history',
      subtitle: 'Every network you joined',
      back: true,
      onRefresh: _load,
      children: d == null
          ? [const Padding(padding: EdgeInsets.all(60), child: Center(child: CircularProgressIndicator()))]
          : [
              Glass(
                child: Row(children: [
                  Expanded(child: Stat('Networks', '${nets.length}', color: AppColors.cyan)),
                  Expanded(child: Stat('Data on Wi-Fi', fmtBytes(total))),
                  Expanded(child: Stat('Connections', '${nets.fold<int>(0, (a, n) => a + ((n['connects'] as num?)?.toInt() ?? 0))}')),
                ]),
              ),
              if (nets.isEmpty)
                const EmptyHint(Icons.wifi_rounded, 'Nothing recorded yet',
                    'From now on, every Wi-Fi you connect to is saved here (the background recorder checks once a minute).'),
              for (final n in nets) _netCard(n),
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 8),
                child: Text(
                  'Recorded since Satas started tracking Wi-Fi. Data = everything used on Wi-Fi while connected to that network. '
                  '"Unknown Wi-Fi" means Android hid the name while the app was closed; open Satas once while connected to fix it.',
                  style: T.small,
                ),
              ),
            ],
    );
  }

  Widget _netCard(Json n) {
    final ssid = '${n['ssid']}';
    final current = n['current'] == true;
    final pw = '${passwords[ssid] ?? ''}';
    final show = shown.contains(ssid);
    return Glass(
      tint: current ? AppColors.green : null,
      onTap: () => SubPage.open(context, _WifiSessions(ssid, asJsonList(data?['sessions']).where((s) => s['ssid'] == ssid).toList())),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          IconBadge(Icons.wifi_rounded, current ? AppColors.green : AppColors.blue, size: 40),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(ssid, style: T.title, maxLines: 1, overflow: TextOverflow.ellipsis),
              Text(current ? 'Connected now • since ${_date(n['since'] as num?)}' : 'Last connected ${_date(n['last'] as num?)}',
                  style: T.small.copyWith(color: current ? AppColors.green : null)),
            ]),
          ),
          Text(fmtBytes((n['bytes'] as num?)?.toInt() ?? 0), style: T.num.copyWith(fontSize: 16)),
        ]),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(child: Stat('Connected', '${n['connects'] ?? 0}', unit: (n['connects'] ?? 0) == 1 ? 'time' : 'times')),
          Expanded(child: Stat('On it for', fmtDuration(Duration(milliseconds: (n['ms'] as num?)?.toInt() ?? 0)))),
          Expanded(child: Stat('Days', '${n['days'] ?? 0}')),
        ]),
        const SizedBox(height: 8),
        Text(
          ['First: ${_date(n['first'] as num?)}', if (n['band'] != null) '${n['band']}'].join(' • '),
          style: T.small,
        ),
        const SizedBox(height: 8),
        Container(
          padding: const EdgeInsets.fromLTRB(12, 4, 4, 4),
          decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.05), borderRadius: BorderRadius.circular(14)),
          child: Row(children: [
            const Icon(Icons.key_rounded, size: 16, color: AppColors.amber),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                pw.isEmpty ? 'No password saved' : (show ? pw : '•' * pw.length.clamp(6, 14)),
                style: pw.isEmpty ? T.small : T.body.copyWith(fontWeight: FontWeight.w700, letterSpacing: show ? 0 : 2),
              ),
            ),
            if (pw.isNotEmpty) ...[
              IconButton(
                visualDensity: VisualDensity.compact,
                onPressed: () => setState(() => show ? shown.remove(ssid) : shown.add(ssid)),
                icon: Icon(show ? Icons.visibility_off_rounded : Icons.visibility_rounded, size: 18, color: AppColors.sub),
              ),
              IconButton(
                visualDensity: VisualDensity.compact,
                onPressed: () {
                  // hidden from clipboard previews and cleared after a minute
                  PhoneApi.copySecret(pw);
                  toast(context, 'Password copied • clears in 1 minute');
                },
                icon: const Icon(Icons.copy_rounded, size: 17, color: AppColors.sub),
              ),
            ],
            IconButton(
              visualDensity: VisualDensity.compact,
              onPressed: () => _editPassword(ssid),
              icon: Icon(pw.isEmpty ? Icons.add_rounded : Icons.edit_rounded, size: 18, color: AppColors.cyan),
            ),
          ]),
        ),
      ]),
    );
  }
}

class _WifiSessions extends StatelessWidget {
  final String ssid;
  final List<Json> sessions;
  const _WifiSessions(this.ssid, this.sessions);

  @override
  Widget build(BuildContext context) => GlassPage(
        title: ssid,
        subtitle: '${sessions.length} saved connections',
        back: true,
        children: [
          if (sessions.isEmpty) const EmptyHint(Icons.history_rounded, 'Still connected', 'Finished connections show up here.'),
          if (sessions.isNotEmpty)
            Glass(
              child: Column(children: [
                for (final s in sessions)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 7),
                    child: Row(children: [
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(_date(s['start'] as num?), style: T.body.copyWith(fontWeight: FontWeight.w700)),
                          Text(
                              'for ${fmtDuration(Duration(milliseconds: ((s['end'] as num) - (s['start'] as num)).toInt()))} • until ${_date(s['end'] as num?)}',
                              style: T.small),
                        ]),
                      ),
                      Text(fmtBytes((s['bytes'] as num?)?.toInt() ?? 0), style: T.num.copyWith(fontSize: 15)),
                    ]),
                  ),
              ]),
            ),
        ],
      );
}
