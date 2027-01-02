import '../core/keep.dart';
import 'package:flutter/material.dart';

import '../core/store.dart';
import '../ui/dns_icon.dart';
import '../ui/glass.dart';
import '../ui/theme.dart';
import '../win/dns.dart';

/// Private DNS: see what the PC uses, ping every public DNS, and set one (encrypted) for the whole PC.
class DnsPage extends StatefulWidget {
  final bool back;
  const DnsPage({super.key, this.back = true});
  @override
  State<DnsPage> createState() => _DnsPageState();
}

class _DnsPageState extends State<DnsPage> {
  Map<String, dynamic>? now = Keep.get('dns_now');
  final ping = Keep.get<Map<String, (int?, String)>>('dns_ping') ?? <String, (int?, String)>{};
  final testing = <String>{};
  int kind = 0;
  bool byPing = false, busy = false;
  String? msg;
  bool msgBad = false;

  @override
  void initState() {
    super.initState();
    Keep.put('dns_ping', ping);
    _load();
    _testAll();
  }

  Future<void> _load() async {
    try {
      final n = await dnsNow();
      Keep.put('dns_now', n, disk: true);
      if (mounted) setState(() => now = n);
    } catch (_) {
      if (mounted) setState(() => now = {});
    }
  }

  Future<void> _test(DnsServer s) async {
    if (!mounted) return;
    setState(() => testing.add(s.name));
    final r = await dnsPing(s);
    if (mounted) {
      setState(() {
        ping[s.name] = r;
        testing.remove(s.name);
      });
    }
  }

  Future<void> _testAll() async {
    final list = [...dnsServers];
    // 4 at a time so the results stay fair.
    for (var i = 0; i < list.length && mounted; i += 4) {
      await Future.wait([for (final s in list.skip(i).take(4)) _test(s)]);
    }
  }

  List<String> get _current => [
        for (final a in (now?['adapters'] as List?) ?? const [])
          for (final s in ((a as Map)['servers'] as List?) ?? const []) '$s',
      ];

  bool get _encrypted {
    final l = (now?['adapters'] as List?) ?? const [];
    return l.isNotEmpty && l.every((a) => ((a as Map)['enc'] as List?)?.isNotEmpty == true);
  }

  Color _col(int? ms) => ms == null ? AppColors.red : (ms < 40 ? AppColors.green : (ms < 100 ? AppColors.amber : AppColors.red));

  Future<void> _use(DnsServer? s) async {
    final strict = Store.flagOf('dns_strict');
    if (s != null && strict && !s.secret) {
      return setState(() {
        msgBad = true;
        msg = '${s.name} has no encryption. Turn off "Encrypted only" to use it.';
      });
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (x) => AlertDialog(
        title: Text(s == null ? 'Go back to automatic DNS?' : 'Use ${s.name} on this PC?'),
        content: Text(s == null
            ? 'Your router / internet provider will answer name lookups again, not encrypted.\n\nLinux will ask for your password.'
            : !s.secret
            ? 'Every app on this PC will use ${s.name} (${s.ips.join(', ')}).\n\nIt is not encrypted: your internet provider can see every site name you open.\n\nLinux will ask for your password.'
            : 'Every app on this PC will use ${s.name} (${s.ips.join(', ')}), encrypted with DNS-over-TLS${resolvedHere ? '' : ' where this Linux can do that (it needs systemd-resolved)'}.\n'
                '${strict ? 'Encrypted only is on: if the server is down, sites will not open until you go back to automatic.' : 'If the encrypted way fails, Linux falls back to normal DNS so the internet keeps working.'}\n\n'
                'Linux will ask for your password.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(x, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(x, true), child: const Text('Continue')),
        ],
      ),
    );
    if (ok != true) return;
    setState(() {
      busy = true;
      msg = null;
    });
    final err = await dnsApply(s, strict: strict);
    await _load();
    if (!mounted) return;
    setState(() {
      busy = false;
      msgBad = err != null;
      msg = err ?? (s == null ? 'Back to automatic DNS.' : '${s.name} is now used by this PC.${_encrypted ? ' Encrypted.' : ''}');
    });
  }

  @override
  Widget build(BuildContext context) {
    final k = dnsKinds.keys.elementAt(kind);
    var list = dnsServers.where((s) => k == 'all' || s.kind == k).toList();
    if (byPing) {
      int v(DnsServer s) => ping[s.name]?.$1 ?? 99999;
      list.sort((a, b) => v(a).compareTo(v(b)));
    }
    final cur = _current;
    final using = cur.isEmpty ? null : dnsByIp(cur.first);
    // "fastest" means within the chosen kind; on All, family filters are left out
    final answered = list.where((s) => s.secret && ping[s.name]?.$1 != null && (k != 'all' || s.kind != 'family')).toList()..sort((a, b) => ping[a.name]!.$1!.compareTo(ping[b.name]!.$1!));
    return GlassPage(
      loading: testing.isNotEmpty && ping.isNotEmpty,
      title: 'Private DNS',
      subtitle: 'Who turns website names into addresses for this PC',
      back: widget.back,
      actions: [IconButton(onPressed: testing.isEmpty ? _testAll : null, icon: const Icon(Icons.speed_rounded), tooltip: 'Ping all again')],
      children: [
        Glass(
          tint: using != null ? AppColors.green : null,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            CardHeader(Icons.dns_rounded, using != null ? AppColors.green : AppColors.amber, now == null ? 'Reading…' : (using?.name ?? (cur.isEmpty ? 'Not connected' : 'Automatic (router / internet provider)')),
                subtitle: now == null
                    ? null
                    : '${cur.isEmpty ? '' : cur.join(', ')}${_encrypted ? ' • encrypted (DNS-over-TLS)' : ' • not encrypted: your internet provider can see every site name you open'}'),
            const SizedBox(height: 12),
            Wrap(spacing: 10, runSpacing: 10, crossAxisAlignment: WrapCrossAlignment.center, children: [
              if (answered.isNotEmpty) GlassButton('Use the fastest${k == 'all' ? '' : ' (${dnsKinds[k]})'}: ${answered.first.name} (${ping[answered.first.name]!.$1} ms)', icon: Icons.bolt_rounded, busy: busy, onPressed: busy ? null : () => _use(answered.first)),
              GlassButton('Back to automatic', icon: Icons.restart_alt_rounded, primary: false, onPressed: busy ? null : () => _use(null)),
            ]),
            if (msg != null) Padding(padding: const EdgeInsets.only(top: 10), child: Text(msg!, style: T.title.copyWith(color: msgBad ? AppColors.red : AppColors.green))),
            const SizedBox(height: 6),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: Store.flagOf('dns_strict'),
              onChanged: (v) => setState(() => Store.setFlag('dns_strict', v)),
              title: const Text('Encrypted only'),
              subtitle: Text('Off: if encryption fails Linux uses normal DNS (safe default). On: never falls back, most private. Applies next time you pick a server.', style: T.sub),
            ),
          ]),
        ),
        Row(children: [
          Expanded(child: Segmented(options: dnsKinds.values.toList(), selected: kind, onChanged: (i) => setState(() => kind = i))),
          const SizedBox(width: 10),
          Segmented(options: const ['A–Z', 'Fastest'], selected: byPing ? 1 : 0, onChanged: (i) => setState(() => byPing = i == 1)),
        ]),
        Text('Ping = time for one name lookup from this PC (lower is better). Green under 40 ms, amber under 100 ms.', style: T.small),
        for (final s in list) _card(s, cur),
      ],
    );
  }

  Widget _card(DnsServer s, List<String> cur) {
    final p = ping[s.name];
    final on = cur.isNotEmpty && s.ips.contains(cur.first);
    return Glass(
      tint: on ? AppColors.green : null,
      child: Row(children: [
        DnsIcon(s.name, size: 44),
        const SizedBox(width: 14),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Flexible(child: Text(s.name, style: T.title)),
              const SizedBox(width: 8),
              Pill(dnsKinds[s.kind]!, AppColors.cyan),
              if (!s.secret) ...[const SizedBox(width: 6), Pill('Not encrypted', AppColors.amber)],
              if (on) ...[const SizedBox(width: 6), Pill('In use', AppColors.green, icon: Icons.check_rounded)],
            ]),
            const SizedBox(height: 4),
            Text(s.best, style: T.sub),
            Text('${s.who} • ${s.ips.join(', ')}', style: T.small),
          ]),
        ),
        const SizedBox(width: 12),
        SizedBox(
          width: 110,
          child: testing.contains(s.name)
              ? const Center(child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)))
              : Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                  Text(p == null ? '—' : (p.$1 == null ? 'No answer' : '${p.$1} ms'), style: T.num.copyWith(fontSize: 18, color: p == null ? null : _col(p.$1))),
                  if (p?.$2 == 'https' && p?.$1 != null) Text('encrypted port', style: T.small),
                ]),
        ),
        const SizedBox(width: 12),
        SizedBox(
          width: 120,
          child: GlassButton(on ? 'In use' : 'Use', icon: on ? Icons.check_rounded : Icons.swap_horiz_rounded, primary: false, expand: true, onPressed: on || busy ? null : () => _use(s)),
        ),
      ]),
    );
  }
}
