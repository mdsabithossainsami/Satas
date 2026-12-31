// DockFinder and Dhaal inside Satas: what they do, how to get them, and how many ads Dhaal has blocked.
import 'dart:async';

import 'package:flutter/material.dart';

import '../core/api.dart';
import '../ui/glass.dart';
import '../ui/motion.dart';
import '../ui/theme.dart';
import '../win/friends.dart';
import 'clicks_page.dart' show grouped;

/// "Install now" and "Get it from GitHub"; once it is here, "Open".
class FriendButtons extends StatelessWidget {
  final Friend f;
  final Widget? extra;
  const FriendButtons(this.f, {super.key, this.extra});

  Future<void> _install(BuildContext context) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Install ${f.name}?'),
        content: SizedBox(
          width: 440,
          child: Text('It is free. Satas gets the newest version from github.com/${Friend.maker}/${f.repo} and checks that the file is the real one. '
              '${f == Friend.dhaal ? 'Then its installer opens, and you follow its steps.' : 'Then it goes into your own programs folder and the Start menu.'}'),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Not now')), FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Install'))],
      ),
    );
    if (yes != true) return;
    final ok = await f.install();
    if (ok && context.mounted) toast(context, '${f.name} is ready');
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: f,
        builder: (context, _) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Wrap(spacing: 10, runSpacing: 10, crossAxisAlignment: WrapCrossAlignment.center, children: [
            if (f.here && !f.busy)
              GlassButton('Open ${f.name}', icon: Icons.open_in_new_rounded, onPressed: f.open)
            else
              GlassButton('Install now', icon: Icons.download_rounded, busy: f.busy || !f.looked, onPressed: f.busy || !f.looked ? null : () => _install(context)),
            GlassButton(f.here ? 'GitHub page' : 'Get it from GitHub', icon: Icons.code_rounded, primary: false, onPressed: () => PhoneApi.openLink(f.page)),
            ?extra,
          ]),
          if (f.busy) ...[
            const SizedBox(height: 12),
            LinearProgressIndicator(value: f.part, minHeight: 4, borderRadius: BorderRadius.circular(2)),
            const SizedBox(height: 6),
            Text(f.say, style: T.small),
          ],
          if (f.error != null && !f.busy) Padding(padding: const EdgeInsets.only(top: 10), child: Text(f.error!, style: T.small.copyWith(color: AppColors.red))),
        ]),
      );
}

/// The two free programs in Settings.
class FriendCards extends StatefulWidget {
  const FriendCards({super.key});
  @override
  State<FriendCards> createState() => _FriendCardsState();
}

class _FriendCardsState extends State<FriendCards> {
  @override
  void initState() {
    super.initState();
    Friend.dock.find();
    Friend.dhaal.find();
  }

  Widget _card(Friend f, IconData i, Color c, String sub, String text) => Glass(
        tint: c,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          CardHeader(i, c, f.name, subtitle: sub, trailing: const Pill('Free', AppColors.green, icon: Icons.favorite_rounded)),
          const SizedBox(height: 12),
          Text(text, style: T.sub),
          const SizedBox(height: 14),
          FriendButtons(f),
        ]),
      );

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _card(Friend.dock, Icons.dock_rounded, AppColors.blue, 'A Mac-like menu bar and Dock for Windows',
            'The bar at the top of the screen now has its own app: a menu bar with Wi-Fi, sound, battery, drive temperature and blocked ads, a Dock that swells under the pointer, Launchpad and Control Centre. No account, no ads, and its code is open for everyone to read.'),
        const SizedBox(height: 12),
        _card(Friend.dhaal, Icons.shield_rounded, AppColors.green, 'No ads and no trackers on the whole PC',
            'Blocks ads and trackers in every browser and app, YouTube too. It works only on this PC and needs no account. Once it runs, Satas shows on Home how much it has blocked: right now, today and in total.'),
      ]);
}

/// Home: ads and trackers blocked right now, today and in total. Without Dhaal: how to get it.
class ShieldCard extends StatefulWidget {
  const ShieldCard({super.key});
  @override
  State<ShieldCard> createState() => _ShieldCardState();
}

class _ShieldCardState extends State<ShieldCard> {
  Timer? timer;
  bool seen = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Asks only while this card can be seen.
    final now = TickerMode.valuesOf(context).enabled;
    if (now == seen) return;
    seen = now;
    timer?.cancel();
    if (!now) return;
    _ask();
    timer = Timer.periodic(const Duration(seconds: 3), (_) => _ask());
  }

  int _turn = 0;
  Future<void> _ask() async {
    final away = Shield.i.state == ShieldState.away;
    if (away && _turn++ % 5 != 0) return; // nobody answers: every 15 seconds is enough
    await Shield.i.read();
    if (mounted && Shield.i.state == ShieldState.away && !Friend.dhaal.here && !Friend.dhaal.busy) await Friend.dhaal.find();
  }

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  Widget _number(String name, int n, Color c) => Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(name, style: T.small),
          const SizedBox(height: 2),
          FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: RollingText(grouped(n), style: T.num.copyWith(fontSize: 26, color: c))),
        ]),
      );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([Shield.i, Friend.dhaal]),
        builder: (context, _) {
          final s = Shield.i, d = Friend.dhaal;
          final on = s.state == ShieldState.on, counts = on || s.state == ShieldState.off;
          if (s.state == ShieldState.unknown || (!counts && s.state != ShieldState.old && !d.looked)) {
            return const Glass(child: CardHeader(Icons.shield_rounded, AppColors.green, 'Ads blocked', subtitle: 'Asking Dhaal…'));
          }
          if (!counts) {
            final old = s.state == ShieldState.old;
            return Glass(
              tint: AppColors.green,
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                CardHeader(Icons.shield_rounded, AppColors.green, 'Ads blocked',
                    subtitle: old ? 'This version of Dhaal has no counter yet' : d.here ? 'Dhaal is not running' : 'See here how many ads are blocked: right now, today and in total',
                    trailing: d.here ? null : const Pill('Free', AppColors.green, icon: Icons.favorite_rounded)),
                const SizedBox(height: 10),
                Text(old ? 'Update Dhaal to see its numbers here.' : d.here ? 'Open it to block ads again and to see its numbers here.' : 'For this you need Dhaal, a free app that blocks ads and trackers in every browser and app, YouTube too. It works only on this PC.', style: T.sub),
                const SizedBox(height: 14),
                FriendButtons(d),
              ]),
            );
          }
          return Glass(
            tint: on ? AppColors.green : null,
            onTap: () async {
              if (await d.find()) return d.open();
              PhoneApi.openLink(d.page);
            },
            child: Column(children: [
              CardHeader(Icons.shield_rounded, on ? AppColors.green : AppColors.amber, 'Ads and trackers blocked',
                  subtitle: on ? 'Dhaal is on' : 'Dhaal is switched off, so nothing is blocked now', trailing: Icon(Icons.chevron_right_rounded, color: AppColors.sub)),
              const SizedBox(height: 14),
              Row(children: [_number('Right now (last minute)', s.now, AppColors.cyan), _number('Today', s.today, AppColors.green), _number('In total', s.ever, AppColors.text)]),
            ]),
          );
        },
      );
}

/// The last card in Settings: how to reach the maker.
class ContactCard extends StatelessWidget {
  static const mail = 'mr.sabit.hosen.sami@proton.me';
  const ContactCard({super.key});

  @override
  Widget build(BuildContext context) => Glass(
        tint: AppColors.cyan,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          CardHeader(Icons.mail_rounded, AppColors.cyan, 'Write to me', subtitle: 'I read every mail'),
          const SizedBox(height: 12),
          Text('An update you are waiting for, a problem, an idea for a new feature, or anything else you want to tell or ask me: send me a mail.', style: T.sub),
          const SizedBox(height: 12),
          SelectableText(mail, style: T.title),
          const SizedBox(height: 14),
          Wrap(spacing: 10, runSpacing: 10, children: [
            GlassButton('Write a mail', icon: Icons.edit_rounded, onPressed: () => PhoneApi.openLink('mailto:$mail?subject=Satas')),
            GlassButton('Copy the address', icon: Icons.copy_rounded, primary: false, onPressed: () => copyText(context, mail)),
          ]),
        ]),
      );
}
