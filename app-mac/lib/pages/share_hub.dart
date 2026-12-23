import 'package:flutter/material.dart';

import '../services/localsend.dart';
import '../ui/glass.dart';
import '../ui/parts.dart';
import '../ui/theme.dart';
import '../win/transfers.dart';
import '../win/wormhole.dart';
import 'share_page.dart';
import 'transfers_page.dart';
import 'vpn_page.dart';
import 'wormhole_page.dart';

/// Share files near and far, what was shared, and VPN.
class ShareHub extends StatefulWidget {
  const ShareHub({super.key});
  @override
  State<ShareHub> createState() => _ShareHubState();
}

class _ShareHubState extends State<ShareHub> with PartsAware {
  Future<void> _open(Widget w) async {
    await SubPage.open(context, w);
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([LocalSend.instance, Wormhole.i]),
        builder: (context, _) {
          final l = Transfers.all(), ls = LocalSend.instance;
          return GlassPage(title: 'Share', parts: 'Share', subtitle: 'Send files near and far, and see what was shared', onRefresh: () async => setState(() {}), children: [
            TileGrid([
              TileItem(Icons.wifi_tethering_rounded, AppColors.cyan, 'LocalSend', ls.started ? 'On • ${ls.peers.length} nearby' : 'Same Wi-Fi, the fastest way', () => _open(const SharePage(back: true))),
              TileItem(Icons.cyclone_rounded, AppColors.violet, 'Wormhole', Wormhole.i.busy ? Wormhole.i.status : 'Anyone, anywhere, with a code', () => _open(const WormholePage())),
              TileItem(Icons.vpn_lock_rounded, AppColors.green, 'VPN', 'Free ones, with ping', () => _open(const VpnPage())),
              TileItem(Icons.history_rounded, AppColors.amber, 'Transfer history', 'USB, Wi-Fi and Wormhole', () => _open(const TransfersPage())),
            ], parts: 'Share'),
            if (l.isEmpty)
              const EmptyHint(Icons.swap_vert_rounded, 'Nothing shared yet', 'Copy files to a USB drive, or send some with LocalSend or Wormhole. Satas writes down how much, how fast and to which device.')
            else ...[
              Part('Last transfers', Glass(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  CardHeader(Icons.swap_vert_rounded, AppColors.cyan, 'Last transfers', trailing: TextButton(onPressed: () => _open(const TransfersPage()), child: const Text('See all'))),
                  const SizedBox(height: 6),
                  for (final s in l.take(6)) SharedRow(s),
                ]),
              )),
              Part('Summary', ShareSummary(l)),
            ],
          ]);
        },
      );
}
