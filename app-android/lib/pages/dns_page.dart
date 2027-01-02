import 'package:flutter/material.dart';

import '../core/api.dart';
import '../core/store.dart';
import '../ui/dns_icon.dart';
import '../ui/glass.dart';
import '../ui/theme.dart';
import 'tools/common.dart' show glassInput;

class DnsServer {
  final String name, host, best, who;
  final String kind; // ads, safe, family, fast
  const DnsServer(this.name, this.host, this.kind, this.best, this.who);
}

/// Private DNS servers (DNS-over-TLS) that work in Android's "Private DNS" setting.
const dnsServers = [
  DnsServer('AdGuard', 'dns.adguard-dns.com', 'ads', 'Blocks ads and trackers in every app and game', 'AdGuard, Cyprus'),
  DnsServer('AdGuard (old address)', 'dns.adguard.com', 'ads', 'The same AdGuard server under its older name', 'AdGuard, Cyprus'),
  DnsServer('Mullvad ad block', 'adblock.dns.mullvad.net', 'ads', 'Blocks ads and trackers, keeps no logs', 'Mullvad, Sweden'),
  DnsServer('Control D ads + malware', 'p2.freedns.controld.com', 'ads', 'Blocks ads, trackers and harmful sites', 'Control D, Canada'),
  DnsServer('LibreDNS no ads', 'noads.libredns.gr', 'ads', 'Small community server that blocks ads, no logs', 'LibreOps, Greece'),
  DnsServer('Control D ads + social', 'p3.freedns.controld.com', 'ads', 'Blocks ads, harmful sites and social networks. Good for studying', 'Control D, Canada'),
  DnsServer('DNS4EU no ads', 'noads.joindns4.eu', 'ads', 'Blocks ads and harmful sites under EU privacy rules', 'DNS4EU, Europe'),
  DnsServer('Quad9', 'dns.quad9.net', 'safe', 'Blocks virus and phishing sites. Good for banking and everyday use', 'Quad9, Switzerland (non-profit)'),
  DnsServer('Cloudflare security', 'security.cloudflare-dns.com', 'safe', 'Fast, and blocks harmful sites', 'Cloudflare, USA'),
  DnsServer('Mullvad base', 'base.dns.mullvad.net', 'safe', 'Blocks ads, trackers and malware with strong privacy', 'Mullvad, Sweden'),
  DnsServer('CleanBrowsing security', 'security-filter-dns.cleanbrowsing.org', 'safe', 'Blocks malware and phishing only', 'CleanBrowsing, USA'),
  DnsServer('Control D malware', 'p1.freedns.controld.com', 'safe', 'Blocks harmful sites only', 'Control D, Canada'),
  DnsServer('DNS4EU protective', 'protective.joindns4.eu', 'safe', 'Blocks scam and virus sites under EU privacy rules', 'DNS4EU, Europe'),
  DnsServer('Quad9 fast routes', 'dns11.quad9.net', 'safe', 'Quad9 that finds nearer video servers, but shares part of your address', 'Quad9, Switzerland (non-profit)'),
  DnsServer('CIRA protected', 'protected.canadianshield.cira.ca', 'safe', 'Blocks virus and phishing sites', 'CIRA, Canada (non-profit)'),
  DnsServer('Yandex safe', 'safe.dot.dns.yandex.net', 'safe', 'Blocks harmful sites, but run by a Russian company', 'Yandex, Russia'),
  DnsServer('Gcore', 'gcoredns.com', 'fast', 'No filter, many servers around the world', 'Gcore, Luxembourg'),
  DnsServer('OpenDNS', 'dns.opendns.com', 'fast', 'Old and stable, run by Cisco. Blocks known phishing sites', 'Cisco, USA'),
  DnsServer('AliDNS', 'dns.alidns.com', 'fast', 'Fast in Asia, but run by a Chinese company', 'Alibaba, China'),
  DnsServer('Yandex', 'common.dot.dns.yandex.net', 'fast', 'No filter, but run by a Russian company', 'Yandex, Russia'),
  DnsServer('Cloudflare', 'one.one.one.one', 'fast', 'Usually the fastest. Good for gaming and streaming, blocks nothing', 'Cloudflare, USA'),
  DnsServer('Google', 'dns.google', 'fast', 'Very reliable on slow networks, but Google runs it', 'Google, USA'),
  DnsServer('Mullvad', 'dns.mullvad.net', 'fast', 'No filter, no logs. Best for privacy without blocking', 'Mullvad, Sweden'),
  DnsServer('AdGuard unfiltered', 'unfiltered.adguard-dns.com', 'fast', 'AdGuard without blocking, when a site or app breaks', 'AdGuard, Cyprus'),
  DnsServer('DNS.SB', 'dot.sb', 'fast', 'No logs, servers in Asia too', 'DNS.SB, Germany'),
  DnsServer('Tiarap', 'dot.tiar.app', 'fast', 'Small server in Singapore', 'Tiarap, Singapore'),
  DnsServer('NextDNS', 'dns.nextdns.io', 'fast', 'No filter here. Make a free account to build your own filter', 'NextDNS, USA'),
  DnsServer('Control D', 'p0.freedns.controld.com', 'fast', 'No filter, many servers', 'Control D, Canada'),
  DnsServer('Quad9 unfiltered', 'dns10.quad9.net', 'fast', 'Quad9 without blocking', 'Quad9, Switzerland (non-profit)'),
  DnsServer('DNS4EU unfiltered', 'unfiltered.joindns4.eu', 'fast', 'No filter, EU privacy rules', 'DNS4EU, Europe'),
  DnsServer('Wikimedia', 'wikimedia-dns.org', 'fast', 'Made to open Wikipedia where it is blocked', 'Wikimedia Foundation (non-profit)'),
  DnsServer('Digitale Gesellschaft', 'dns.digitale-gesellschaft.ch', 'fast', 'Strong privacy, no logs, but far away', 'Digitale Gesellschaft, Switzerland (non-profit)'),
  DnsServer('UncensoredDNS', 'anycast.uncensoreddns.org', 'fast', 'No blocking and no logs', 'UncensoredDNS, Denmark'),
  DnsServer('Control D family', 'family.freedns.controld.com', 'family', 'Blocks ads, harmful and adult sites', 'Control D, Canada'),
  DnsServer('CleanBrowsing adult', 'adult-filter-dns.cleanbrowsing.org', 'family', 'Blocks adult sites, leaves the rest alone', 'CleanBrowsing, USA'),
  DnsServer('DNS4EU child', 'child.joindns4.eu', 'family', 'Child protection filter under EU privacy rules', 'DNS4EU, Europe'),
  DnsServer('CIRA family', 'family.canadianshield.cira.ca', 'family', 'Blocks harmful and adult sites', 'CIRA, Canada (non-profit)'),
  DnsServer('AdGuard family', 'family.adguard-dns.com', 'family', 'Blocks ads and adult sites, safe search on', 'AdGuard, Cyprus'),
  DnsServer('Cloudflare family', 'family.cloudflare-dns.com', 'family', 'Fast, blocks malware and adult sites', 'Cloudflare, USA'),
  DnsServer('OpenDNS FamilyShield', 'familyshield.opendns.com', 'family', 'Blocks adult sites, nothing to set up', 'Cisco, USA'),
  DnsServer('Yandex family', 'family.dot.dns.yandex.net', 'family', 'Blocks harmful and adult sites, but run by a Russian company', 'Yandex, Russia'),
  DnsServer('CleanBrowsing family', 'family-filter-dns.cleanbrowsing.org', 'family', 'The strictest, good for a child\'s phone', 'CleanBrowsing, USA'),
];

const _kinds = {'all': 'All', 'ads': 'Block ads', 'safe': 'Safety', 'fast': 'Fast', 'family': 'Family'};

class DnsPage extends StatefulWidget {
  const DnsPage({super.key});
  @override
  State<DnsPage> createState() => _DnsPageState();
}

class _DnsPageState extends State<DnsPage> with WidgetsBindingObserver {
  Json now = {};
  final ping = <String, int>{}; // ms, -1 no answer
  final busy = <String>{};
  List<String> mine = [];
  int kind = 0;
  bool testing = false;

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

  String? get current => now['host'] as String? ?? (now['mode'] == 'hostname' ? now['wanted'] as String? : null);

  Future<void> _load() async {
    final own = ((await Store.json('dns_mine')) as List? ?? const []).map((e) => '$e').toList();
    final n = asJson(await PhoneApi.call('dnsNow'));
    if (!mounted) return;
    setState(() {
      now = n;
      mine = own;
    });
    final c = current;
    if (c != null && !ping.containsKey(c)) _ping(c);
  }

  Future<void> _ping(String h) async {
    if (!busy.add(h)) return;
    if (mounted) setState(() {});
    final v = await PhoneApi.call<int>('dnsPing', {'host': h}).catchError((_) => -1) ?? -1;
    busy.remove(h);
    if (mounted) setState(() => ping[h] = v);
  }

  /// A few at a time, so they don't slow each other down.
  Future<void> _testAll() async {
    setState(() => testing = true);
    final q = [...mine, ...dnsServers.map((d) => d.host)];
    await Future.wait(List.generate(3, (_) async {
      while (q.isNotEmpty && mounted) {
        await _ping(q.removeAt(0));
      }
    }));
    if (mounted) setState(() => testing = false);
  }

  Future<void> _use(String? host) async {
    if (now['canSet'] == true) {
      final ok = await PhoneApi.call<bool>('dnsSet', {'host': host}) ?? false;
      await Future<void>.delayed(const Duration(milliseconds: 900));
      await _load();
      if (mounted) toast(context, ok ? (host == null ? 'DNS set to automatic' : 'Now using $host') : 'Android did not allow it');
      return;
    }
    if (host != null) copyText(context, host);
    await showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(host == null ? 'Turn off Private DNS' : 'Use this DNS'),
        content: Text(
          '${host == null ? '' : '"$host" is copied.\n\n'}'
          '1. Tap Open settings\n2. Open "More connection settings"\n3. Tap "Private DNS"\n'
          '${host == null ? '4. Choose Automatic' : '4. Choose "Private DNS provider hostname", paste, then Save'}',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancel')),
          FilledButton(
            onPressed: () {
              Navigator.pop(c);
              PhoneApi.call('dnsSettings');
            },
            child: const Text('Open settings'),
          ),
        ],
      ),
    );
  }

  Future<void> _add() async {
    final c = TextEditingController();
    final h = await showDialog<String>(
      context: context,
      builder: (x) => AlertDialog(
        title: const Text('Add a DNS'),
        content: TextField(controller: c, autofocus: true, keyboardType: TextInputType.url, decoration: glassInput('abc123.dns.nextdns.io')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(x), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(x, c.text), child: const Text('Add')),
        ],
      ),
    );
    final v = h?.trim().toLowerCase().replaceFirst(RegExp(r'^(https?|tls)://'), '').split('/').first ?? '';
    if (v.isEmpty || !mounted) return;
    if (!RegExp(r'^[a-z0-9][a-z0-9.-]+\.[a-z]{2,}$').hasMatch(v)) return toast(context, 'That is not a DNS host name');
    if (mine.contains(v)) return;
    setState(() => mine = [...mine, v]);
    Store.setJson('dns_mine', mine);
    _ping(v);
  }

  Color _c(int ms) => ms < 0 ? AppColors.red : ms < 60 ? AppColors.green : ms < 150 ? AppColors.amber : AppColors.orange;

  Widget _pingPill(String h) {
    if (busy.contains(h)) return const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2));
    final v = ping[h];
    if (v == null) return const SizedBox.shrink();
    return Pill(v < 0 ? 'No answer' : '$v ms', _c(v));
  }

  @override
  Widget build(BuildContext context) {
    final k = _kinds.keys.elementAt(kind);
    final l = dnsServers.where((d) => k == 'all' || d.kind == k).toList();
    int rank(String h) => (ping[h] ?? 9999) < 0 ? 99999 : ping[h] ?? 9999;
    if (!testing && ping.length > 3) l.sort((a, b) => rank(a.host).compareTo(rank(b.host)));
    final servers = ((now['servers'] as List?) ?? const []).join('\n');
    final c = current;
    final known = dnsServers.where((d) => d.host == c).firstOrNull;
    return GlassPage(
      title: 'DNS',
      subtitle: 'Who looks up website names for you',
      back: true,
      onRefresh: _load,
      children: [
        Glass(
          tint: AppColors.cyan,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            CardHeader(Icons.dns_rounded, AppColors.cyan, 'In use now', trailing: c == null ? null : _pingPill(c)),
            const SizedBox(height: 12),
            Row(children: [
              if (c != null) ...[DnsIcon(known?.name ?? c, size: 34), const SizedBox(width: 10)],
              Expanded(child: Text(c ?? (now['active'] == true ? 'Automatic, encrypted' : 'Your network\'s DNS'), style: T.num)),
            ]),
            const SizedBox(height: 4),
            Text(
              known?.best ?? (c != null || now['active'] == true ? 'Encrypted, so your internet company can\'t read the names' : 'Not encrypted: your internet company can see every site name'),
              style: T.sub,
            ),
            if (servers.isNotEmpty && c == null) ...[const SizedBox(height: 10), KV('Server address', servers)],
            const SizedBox(height: 12),
            Wrap(spacing: 10, runSpacing: 10, children: [
              GlassButton('Test all', icon: Icons.network_ping_rounded, busy: testing, onPressed: _testAll),
              if (c != null) GlassButton('Turn off', icon: Icons.power_settings_new_rounded, primary: false, onPressed: () => _use(null)),
            ]),
          ]),
        ),
        Segmented(options: _kinds.values.toList(), selected: kind, onChanged: (i) => setState(() => kind = i)),
        if (mine.isNotEmpty) ...[
          const SectionLabel('My DNS'),
          for (final h in mine)
            _tile(DnsServer(h.split('.').first, h, 'mine', 'Added by you', ''), remove: () {
              setState(() => mine = mine.where((x) => x != h).toList());
              Store.setJson('dns_mine', mine);
            }),
        ],
        SectionLabel(_kinds[k] == 'All' ? 'Safe choices' : _kinds[k]!),
        for (final d in l) _tile(d),
        GlassButton('Add your own', icon: Icons.add_rounded, primary: false, expand: true, onPressed: _add),
        if (now['canSet'] != true)
          Glass(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              CardHeader(Icons.bolt_rounded, AppColors.amber, 'One-tap switching'),
              const SizedBox(height: 8),
              const Text('Android lets an app change the DNS only after you allow it once from a computer. Without it, Satas copies the name and opens settings for you.', style: T.sub),
              const SizedBox(height: 10),
              GlassButton('Copy the command', icon: Icons.copy_rounded, primary: false,
                  onPressed: () => copyText(context, 'adb shell pm grant com.satas.phone android.permission.WRITE_SECURE_SETTINGS')),
            ]),
          ),
        const Text('Comodo, Verisign and Alternate DNS are missing here on purpose: they do not offer the encrypted DNS that Android needs. Satas on a PC has them.', style: T.small, textAlign: TextAlign.center),
        const Text('Testing contacts each server once. A VPN can use its own DNS instead of this one.', style: T.small, textAlign: TextAlign.center),
      ],
    );
  }

  Widget _tile(DnsServer d, {VoidCallback? remove}) {
    final on = current == d.host;
    return Glass(
      onTap: on ? null : () => _use(d.host),
      tint: on ? AppColors.green : null,
      padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
      child: Row(children: [
        DnsIcon(d.name),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Flexible(child: Text(d.name, style: T.title, maxLines: 1, overflow: TextOverflow.ellipsis)),
              if (on) ...[const SizedBox(width: 8), const Pill('In use', AppColors.green)],
            ]),
            const SizedBox(height: 3),
            Text(d.best, style: T.sub),
            const SizedBox(height: 3),
            Text(d.who.isEmpty ? d.host : '${d.host} · ${d.who}', style: T.small, maxLines: 2, overflow: TextOverflow.ellipsis),
          ]),
        ),
        const SizedBox(width: 8),
        GestureDetector(behavior: HitTestBehavior.opaque, onTap: () => _ping(d.host), child: Padding(padding: const EdgeInsets.all(4), child: ping[d.host] == null && !busy.contains(d.host) ? const Icon(Icons.network_ping_rounded, color: AppColors.faint, size: 20) : _pingPill(d.host))),
        if (remove != null) IconButton(icon: const Icon(Icons.close_rounded, color: AppColors.faint, size: 20), onPressed: remove),
      ]),
    );
  }
}
