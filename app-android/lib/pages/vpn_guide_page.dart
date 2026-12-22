import 'package:flutter/material.dart';

import '../core/api.dart';
import '../ui/glass.dart';
import '../ui/theme.dart';

class FreeVpn {
  final String name, limit, best, bad, who, url;
  final List<String> good; // filter keys
  final bool inside; // gives free WireGuard files, so it can run in Satas
  const FreeVpn(this.name, this.limit, this.best, this.bad, this.who, this.url, this.good, {this.inside = false});
}

/// Limits were compared in December 2026. Companies change them, so the page says to check.
const freeVpns = [
  FreeVpn('Proton VPN Free', 'No data limit', 'Everyday use and public Wi-Fi. Open source, checked by outside auditors', 'Few countries, no torrents, streaming is not promised', 'Proton, Switzerland', 'https://account.protonvpn.com/downloads', ['wifi', 'private', 'nolimit'], inside: true),
  FreeVpn('Windscribe Free', '10 GB a month with a confirmed email, 2 GB without', 'Choosing a country. Blocks ads too, any number of devices', 'The data runs out', 'Windscribe, Canada', 'https://windscribe.com/download', ['country', 'wifi']),
  FreeVpn('hide.me Free', 'Reviews disagree: no limit, or slower after 10 GB', 'Quick use without making an account', 'You cannot pick the country, slower at busy times', 'hide.me, Malaysia', 'https://hide.me/en/download/android', ['wifi', 'nolimit']),
  FreeVpn('PrivadoVPN Free', '10 GB every 30 days', 'Several countries on the free plan', 'One device, the data runs out', 'PrivadoVPN, Iceland', 'https://privadovpn.com/freevpn/', ['country']),
  FreeVpn('TunnelBear Free', '2 GB a month', 'The easiest to understand, good for a short trip', 'Very little data', 'TunnelBear (McAfee), Canada', 'https://www.tunnelbear.com/download', ['wifi']),
  FreeVpn('Cloudflare WARP (1.1.1.1)', 'No data limit', 'Fast protection on public Wi-Fi', 'Does not hide you: sites still see your country', 'Cloudflare, USA', 'https://one.one.one.one/', ['wifi', 'nolimit']),
  FreeVpn('Psiphon', 'Free with ads', 'Opening blocked sites when other VPNs fail', 'Made for access, not for staying private', 'Psiphon, Canada', 'https://psiphon.ca/', ['blocked']),
  FreeVpn('Tor (Orbot)', 'No data limit', 'The strongest privacy: no single company sees everything', 'Slow. Not for video, calls or games', 'Tor Project & Guardian Project, non-profit', 'https://orbot.app/', ['private', 'blocked', 'nolimit']),
];

class VpnGuidePage extends StatefulWidget {
  const VpnGuidePage({super.key});
  @override
  State<VpnGuidePage> createState() => _VpnGuidePageState();
}

class _VpnGuidePageState extends State<VpnGuidePage> {
  static const uses = {'': 'All', 'wifi': 'Public Wi-Fi', 'private': 'Privacy', 'blocked': 'Blocked sites', 'country': 'Choose country', 'nolimit': 'No data limit'};
  String use = '';

  void _go(String u) {
    PhoneApi.onExternal?.call();
    PhoneApi.openLink(u);
  }

  Widget _line(IconData i, Color c, String t) => Padding(
        padding: const EdgeInsets.only(top: 7),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Icon(i, size: 17, color: c), const SizedBox(width: 9), Expanded(child: Text(t, style: T.sub))]),
      );

  @override
  Widget build(BuildContext context) => GlassPage(title: 'Free VPNs', subtitle: 'Which one is good for what', back: true, children: [
        Glass(
          tint: AppColors.green,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const CardHeader(Icons.star_rounded, AppColors.green, 'Use Proton Free inside Satas', subtitle: 'About 3 minutes, only once'),
            const SizedBox(height: 10),
            for (final (i, t) in const [
              (1, 'Make a free account on protonvpn.com'),
              (2, 'Open Downloads, then WireGuard configuration. Choose Android and a free server'),
              (3, 'Press Create, then download the file'),
              (4, 'Go back here and press + to add that file'),
            ])
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(children: [Pill('$i', AppColors.green), const SizedBox(width: 10), Expanded(child: Text(t, style: T.body))]),
              ),
            const SizedBox(height: 10),
            GlassButton('Open Proton', icon: Icons.open_in_new_rounded, expand: true, onPressed: () => _go(freeVpns.first.url)),
          ]),
        ),
        SizedBox(
          height: 42,
          child: ListView(scrollDirection: Axis.horizontal, children: [
            for (final u in uses.entries) Padding(padding: const EdgeInsets.only(right: 8), child: ChoiceChip(label: Text(u.value), selected: use == u.key, onSelected: (_) => setState(() => use = u.key))),
          ]),
        ),
        for (final v in freeVpns)
          if (use.isEmpty || v.good.contains(use))
            Glass(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Expanded(child: Text(v.name, style: T.title)),
                  Pill(v.inside ? 'Works in Satas' : 'Own app', v.inside ? AppColors.green : AppColors.sub),
                ]),
                Text(v.who, style: T.small),
                _line(Icons.data_usage_rounded, AppColors.cyan, v.limit),
                _line(Icons.thumb_up_rounded, AppColors.green, v.best),
                _line(Icons.thumb_down_rounded, AppColors.amber, v.bad),
                Align(alignment: Alignment.centerRight, child: TextButton(onPressed: () => _go(v.url), child: const Text('Open site'))),
              ]),
            ),
        const SectionLabel('Good to know'),
        Glass(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            _line(Icons.warning_amber_rounded, AppColors.red, 'Stay away from unknown "free unlimited VPN" apps. Many earn money by selling what you do online.'),
            _line(Icons.account_balance_rounded, AppColors.amber, 'Banking apps and bKash may stop working while a VPN is on. Switch it off for them, or put them outside the VPN.'),
            _line(Icons.sports_esports_rounded, AppColors.cyan, 'For games a VPN usually makes the ping worse. Choose the nearest server.'),
            _line(Icons.update_rounded, AppColors.sub, 'Free limits were compared in December 2026 and can change. Look at the site before you choose.'),
          ]),
        ),
      ]);
}
