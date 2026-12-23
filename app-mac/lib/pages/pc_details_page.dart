import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/keep.dart';
import '../ui/glass.dart';
import '../ui/theme.dart';
import '../win/live.dart';
import '../win/pcinfo.dart';
import '../win/system.dart' show uptime;

/// Everything about this Mac: live processor, then every part of the hardware and macOS.
class PcDetailsPage extends StatefulWidget {
  final bool back;
  const PcDetailsPage({super.key, this.back = true});
  @override
  State<PcDetailsPage> createState() => _PcDetailsPageState();
}

class _PcDetailsPageState extends State<PcDetailsPage> with LiveState {
  Map<String, dynamic>? d = Keep.get('pc_details');
  bool busy = true;
  String? err;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await pcDetails();
      Keep.put('pc_details', r, disk: true);
      if (!mounted) return;
      setState(() {
        d = r;
        err = null;
        busy = false;
      });
    } catch (e) {
      if (mounted) setState(() { err = errText(e); busy = false; });
    }  }

  Map _m(String k) => (d?[k] as Map?) ?? {};
  List _l(String k) => (d?[k] as List?) ?? [];
  String _s(Object? v) => v == null || '$v'.trim().isEmpty ? '—' : '$v'.trim();

  List<(String, List<(String, String)>)> _sections() {
    final sys = _m('system'), win = _m('windows'), cpu = _m('cpu'), sec = _m('security'), more = _m('more');
    final volumes = (more['volumes'] as List?) ?? const [];
    final ram = _l('ram');
    final ramTotal = ram.fold<num>(0, (a, r) => a + ((r['size'] as num?) ?? 0));
    return [
      ('This Mac', [
        ('Name', _s(sys['name'])),
        ('Maker', _s(sys['maker'])),
        ('Model', sys['family'] == sys['model'] ? _s(sys['model']) : '${_s(sys['family'])} (${_s(sys['model'])})'),
        ('Type', _s(sys['type'])),
        ('Motherboard', _s(sys['board'])),
        ('BIOS', '${_s(sys['bios'])} • ${_s(sys['biosDate'])}'),
        ('Firmware', _s(sys['firmware'])),
        ('Signed in as', _s(sys['user'])),
        ('Product code', _s(more['sku'])),
      ]),
      ('macOS', [
        ('Name', _s(win['name'])),
        ('Version', _s(win['version'])),
        ('Kernel', _s(win['build'])),
        ('Desktop', _s(win['desktop'])),
        ('Type', _s(win['arch'])),
        ('Installed', _s(win['installed'])),
        ('Last start', _s(win['boot'])),
        ('Language', _s(win['lang'])),
        ('Time zone', _s(win['tz'])),
        ('Started by', _s(win['init'])),
      ]),
      ('Processor', [
        ('Name', _s(cpu['name'])),
        ('Cores / threads', '${_s(cpu['cores'])} cores, ${_s(cpu['threads'])} threads'),
        ('Top speed', '${(((cpu['mhz'] as num?) ?? 0) / 1000).toStringAsFixed(2)} GHz'),
        ('Cache', 'L2 ${fmtBytes(((cpu['l2'] as num?) ?? 0) * 1024)} • L3 ${fmtBytes(((cpu['l3'] as num?) ?? 0) * 1024)}'),
        ('Socket', _s(cpu['socket'])),
        ('Virtualization', cpu['virt'] == true ? 'On' : 'Off (turn on in BIOS for VMs)'),
        ('Family', _s(cpu['id'])),
      ]),
      ('Memory (RAM)', [
        ('Installed', fmtBytes(ramTotal > 0 ? ramTotal : (d?['ramAll'] as num?) ?? 0)),
        if (ram.isNotEmpty) ('Slots', '${ram.length} used of ${_s(d?['ramSlots'])}'),
        if (((d?['ramMax'] as num?) ?? 0) > 0) ('Most it can take', fmtBytes((d!['ramMax'] as num) * 1024)),
        ('Swap', ((more['pageFile'] as num?) ?? 0) == 0 ? 'None' : '${fmtBytes((more['pageUsed'] as num?) ?? 0)} used of ${fmtBytes(more['pageFile'] as num)}'),
        for (final r in ram)
          ('${r['slot']}', '${fmtBytes((r['size'] as num?) ?? 0)} ${_s(r['type'])} ${r['form'] ?? ''} • ${r['run']} of ${r['speed']} MT/s • ${_s(r['maker'])} ${_s(r['part'])}'),
      ]),
      ('Graphics and screen', [
        for (final g in _l('gpus')) ...[
          ('Graphics', _s(g['name'])),
          if (((g['mem'] as num?) ?? 0) > 0) ('Video memory', fmtBytes(g['mem'] as num)),
          ('Driver', _s(g['driver'])),
        ],
        for (final m in _l('monitors')) ('Screen', ['${m['maker']} ${m['name'] ?? ''}'.trim(), '${m['res']}', if ('${m['year']}'.isNotEmpty) 'made ${m['year']}'].where((x) => x.trim().isNotEmpty).join(' • ')),
      ]),
      ('Storage', [
        for (final x in _l('disks')) (_s(x['name']), '${fmtBytes((x['size'] as num?) ?? 0)} • ${_s(x['media'])} • ${_s(x['bus'])}'),
        for (final v in volumes) ('Files at ${v['l']}', '${fmtBytes((v['free'] as num?) ?? 0)} free of ${fmtBytes((v['size'] as num?) ?? 0)} • ${_s(v['fs'])}'),
      ]),
      if (live.battery.present)
        ('Battery', [
          ('Charge', '${(live.battery.remain / 1000).toStringAsFixed(1)} of ${(live.battery.full / 1000).toStringAsFixed(1)} Wh'),
          ('State', live.battery.charging ? 'Charging' : (live.battery.ac ? 'Plugged in' : 'On battery')),
          ('Power now', '${(live.battery.rate / 1000).toStringAsFixed(1)} W'),
        ]),
      ('Network', [for (final n in _l('nics')) (_s(n['name']), '${_s(n['desc'])} • ${_s(n['speed'])} • ${_s(n['status'])} • MAC ${_s(n['mac'])}')]),
      ('Sound, camera and USB', [
        for (final a in _l('audio')) ('Sound', _s(a)),
        for (final c in _l('cams')) ('Camera', _s(c)),
        for (final u in _l('usb')) ('USB / built-in', _s(u)),
        for (final b in _l('bt')) ('Bluetooth device', '${_s(b['name'])}${b['on'] == true ? ' • connected' : ''}'),
      ]),
      ('Protection', [
        ('Firewall', _s(sec['firewall'])),
        ('Guards that limit programs', _s(sec['lsm'])),
        ('Kernel lockdown', _s(sec['lockdown'])),
        ('Secure Boot', _s(more['secureBoot'])),
        ('Security chip (TPM)', _s(more['tpm'])),
      ]),
      if (_l('problems').isNotEmpty) ('Errors since the last start', [for (final p in _l('problems')) (_s(p['name']), '${_s(p['status'])} • ${_s(p['cls'])}')]),
    ];
  }

  static String _up(Duration t) => t.inDays > 0 ? '${t.inDays} d ${t.inHours % 24} h' : '${t.inHours} h ${t.inMinutes % 60} m';

  String _report() => [
        for (final s in _sections()) ['== ${s.$1} ==', for (final r in s.$2) '${r.$1}: ${r.$2}'].join('\n'),
      ].join('\n\n');

  @override
  Widget build(BuildContext context) {
    final cpu = _m('cpu');
    return GlassPage(
      loading: busy && d != null,
      title: 'Mac details',
      subtitle: d == null ? 'Reading every part…' : '${_s(_m('system')['maker'])} ${_s(_m('system')['family'])}',
      back: widget.back,
      actions: [
        if (d != null)
          IconButton(
            tooltip: 'Copy as text',
            icon: const Icon(Icons.copy_rounded),
            onPressed: () {
              Clipboard.setData(ClipboardData(text: _report()));
              ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Copied')));
            },
          ),
        IconButton(onPressed: _load, icon: const Icon(Icons.refresh_rounded), tooltip: 'Read again'),
      ],
      children: [
        Loader(busy: d == null && err == null, error: d == null ? err : null, retry: _load),
        if (d != null) ...[
          Glass(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              CardHeader(Icons.memory_rounded, AppColors.cyan, _s(cpu['name']), subtitle: 'Live, every second'),
              const SizedBox(height: 12),
              BigStats([
                ('Processor', '${live.cpu.round()}%', AppColors.cyan),
                ('Speed now', live.ghz > 0 ? '${live.ghz.toStringAsFixed(2)} GHz' : '—', AppColors.violet),
                ('Memory', live.mem == null ? '—' : '${(live.mem!.used / live.mem!.total * 100).round()}%', AppColors.pink),
                if (live.gpuKnown) ('Graphics', '${live.gpu.round()}%', AppColors.amber),
                ('On for', _up(uptime()), AppColors.green),
              ]),
              const SizedBox(height: 14),
              LayoutBuilder(builder: (_, c) {
                final n = live.cores.length;
                final w = n == 0 ? 0.0 : ((c.maxWidth - (n - 1) * 8) / n).clamp(12.0, 60.0);
                return Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                  for (var i = 0; i < n; i++)
                    Padding(
                      padding: EdgeInsets.only(right: i == n - 1 ? 0 : 8),
                      child: Column(children: [
                        Container(
                          width: w,
                          height: 90,
                          alignment: Alignment.bottomCenter,
                          decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.06), borderRadius: BorderRadius.circular(8)),
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 600),
                            curve: Curves.easeOutCubic,
                            width: w,
                            height: 90 * live.cores[i] / 100,
                            decoration: BoxDecoration(borderRadius: BorderRadius.circular(8), gradient: LinearGradient(begin: Alignment.bottomCenter, end: Alignment.topCenter, colors: [AppColors.cyan, live.cores[i] > 80 ? AppColors.red : AppColors.violet])),
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text('${live.cores[i].round()}', style: T.small),
                      ]),
                    ),
                ]);
              }),
            ]),
          ),
          for (final s in _sections())
            if (s.$2.isNotEmpty)
              Glass(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(s.$1, style: T.title.copyWith(fontSize: 17)),
                  const SizedBox(height: 10),
                  InfoGrid(s.$2, minWidth: 260),
                ]),
              ),
        ],
      ],
    );
  }
}
