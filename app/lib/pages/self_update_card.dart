import 'dart:io';

import 'package:flutter/material.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../ui/glass.dart';
import '../ui/theme.dart';
import '../win/self_update.dart';
import '../win/ytdlp.dart';

/// Gets the new Satas if needed, then lets it take the place of this one.
/// [tell]: shows at the bottom how far it is, for places without the card.
Future<void> updateSatasNow(BuildContext context, {bool tell = false}) async {
  final u = SelfUpdate.i, bar = ScaffoldMessenger.of(context);
  if (tell && u.file == null) bar.showSnackBar(SnackBar(duration: const Duration(minutes: 30), content: ListenableBuilder(listenable: u, builder: (_, __) => Text(u.say))));
  final got = await u.get();
  if (tell) bar.hideCurrentSnackBar();
  if (!got && tell && u.error != null) bar.showSnackBar(SnackBar(content: Text(u.error!)));
  if (!got || !context.mounted) return;
  final n = DlManager.i.active;
  final yes = await showDialog<bool>(
    context: context,
    builder: (x) => AlertDialog(
      title: Text('Update to Satas ${u.next!.version}?'),
      content: Text('Satas closes, the new one takes its place and opens by itself. It takes about half a minute. Your data stays as it is.'
          '${n > 0 ? '\n\n$n download${n == 1 ? ' is' : 's are'} still running and would stop.' : ''}'),
      actions: [TextButton(onPressed: () => Navigator.pop(x, false), child: const Text('Later')), FilledButton(onPressed: () => Navigator.pop(x, true), child: const Text('Update'))],
    ),
  );
  if (yes == true && await u.run(open: true)) {
    await Future<void>.delayed(const Duration(milliseconds: 300));
    exit(0);
  }
}

/// Satas itself: which version this is, whether there is a newer one, and how it comes here.
class SelfUpdateCard extends StatefulWidget {
  const SelfUpdateCard({super.key});
  @override
  State<SelfUpdateCard> createState() => _SelfUpdateCardState();
}

class _SelfUpdateCardState extends State<SelfUpdateCard> {
  final u = SelfUpdate.i;

  Widget _switch(IconData i, Color c, String title, String sub, bool v, ValueChanged<bool>? on) => Row(children: [
        IconBadge(i, c, size: 36),
        const SizedBox(width: 12),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(title, style: T.title), const SizedBox(height: 2), Text(sub, style: T.small)])),
        const SizedBox(width: 12),
        Switch(value: v, onChanged: on),
      ]);

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: u,
        builder: (context, _) {
          final n = u.next, here = SelfUpdate.installed;
          final sub = u.busy
              ? u.say
              : u.file != null
                  ? 'Satas ${n!.version} is ready${SelfUpdate.byItself ? '. It is put in place when you close Satas' : ''}'
                  : n != null
                      ? 'Satas ${n.version} is here${n.size > 0 ? ' (${fmtBytes(n.size)})' : ''}'
                      : u.asked
                          ? 'This is the newest one'
                          : 'Press "Check now" to ask GitHub';
          return Glass(
            tint: n == null ? null : AppColors.cyan,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              CardHeader(Icons.auto_awesome_rounded, AppColors.cyan, 'Satas ${SelfUpdate.version}', subtitle: sub),
              if (u.busy) ...[const SizedBox(height: 12), const LinearProgressIndicator()],
              if (u.error != null) ...[const SizedBox(height: 10), Text(u.error!, style: T.sub.copyWith(color: AppColors.red))],
              const SizedBox(height: 14),
              Wrap(spacing: 10, runSpacing: 10, children: [
                if (n != null && here) GlassButton('Update to ${n.version}', icon: Icons.system_update_alt_rounded, busy: u.busy, onPressed: u.busy ? null : () => updateSatasNow(context)),
                GlassButton('Check now', icon: Icons.refresh_rounded, primary: false, onPressed: u.busy ? null : u.check),
                GlassButton(n == null ? 'GitHub page' : 'What is new', icon: Icons.open_in_new_rounded, primary: false,
                    onPressed: () => PhoneApi.openLink(n == null || n.page.isEmpty ? SelfUpdate.page : n.page)),
              ]),
              if (here) ...[
                const Divider(height: 28),
                _switch(Icons.notifications_rounded, AppColors.pink, 'Look for a new Satas', 'Asks GitHub once a day, when Satas opens, and tells you', SelfUpdate.look, (v) => setState(() => SelfUpdate.look = v)),
                const SizedBox(height: 14),
                _switch(Icons.download_done_rounded, AppColors.green, 'Update by itself', 'Gets the new one in the background and puts it in place when you close Satas', SelfUpdate.look && SelfUpdate.byItself,
                    SelfUpdate.look ? (v) {
                          setState(() => SelfUpdate.byItself = v);
                          if (v) u.now();
                        }
                      : null),
              ],
              const SizedBox(height: 10),
              Text(
                  here
                      ? 'It comes from the GitHub page of Satas and is checked before it is used. Your data stays as it is.'
                      : 'This copy was not put here by the setup file, so it cannot update itself. Get the newest one from the GitHub page.',
                  style: T.small),
            ]),
          );
        },
      );
}
