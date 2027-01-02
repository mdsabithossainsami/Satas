import 'package:flutter/material.dart';

import '../core/api.dart';
import '../core/self_update.dart';
import '../ui/glass.dart';
import '../ui/theme.dart';

/// Satas itself: which version this is, whether there is a newer one, and how it comes here.
class SelfUpdateCard extends StatefulWidget {
  const SelfUpdateCard({super.key});
  @override
  State<SelfUpdateCard> createState() => _SelfUpdateCardState();
}

class _SelfUpdateCardState extends State<SelfUpdateCard> {
  final u = SelfUpdate.i;

  @override
  void initState() {
    super.initState();
    u.load();
  }

  Widget _switch(IconData icon, Color c, String title, String sub, bool v, ValueChanged<bool>? on) => Row(children: [
        IconBadge(icon, c, size: 34),
        const SizedBox(width: 12),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(title, style: T.title), Text(sub, style: T.small)])),
        Switch(value: v, onChanged: on),
      ]);

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: u,
        builder: (context, _) {
          final n = u.next;
          final sub = u.busy
              ? u.say
              : u.file != null
                  ? 'Satas ${n!.version} is ready to install'
                  : n != null
                      ? 'Satas ${n.version} is here (${(n.size / 1048576).round()} MB)'
                      : u.asked
                          ? 'This is the newest one'
                          : 'Tap "Check now" to ask GitHub';
          return Glass(
            tint: n == null ? null : AppColors.cyan,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              CardHeader(Icons.system_update_rounded, AppColors.cyan, 'Satas ${u.version}', subtitle: sub),
              if (u.busy) ...[const SizedBox(height: 12), LinearProgressIndicator(value: u.part)],
              if (u.error != null) ...[const SizedBox(height: 10), Text(u.error!, style: T.sub.copyWith(color: AppColors.red))],
              const SizedBox(height: 14),
              Wrap(spacing: 10, runSpacing: 10, children: [
                if (n != null) GlassButton(u.file != null ? 'Install ${n.version}' : 'Update to ${n.version}', icon: Icons.system_update_alt_rounded, busy: u.busy, onPressed: u.busy ? null : u.install),
                GlassButton('Check now', icon: Icons.refresh_rounded, primary: false, onPressed: u.busy ? null : u.check),
                GlassButton(n == null ? 'GitHub page' : 'What is new', icon: Icons.open_in_new_rounded, primary: false,
                    onPressed: () => PhoneApi.openLink(n == null || n.page.isEmpty ? SelfUpdate.page : n.page)),
              ]),
              Divider(color: Colors.white.withValues(alpha: 0.07), height: 28),
              _switch(Icons.notifications_rounded, AppColors.pink, 'Look for a new Satas', 'Asks GitHub once a day, when Satas opens, and tells you', u.look, u.setLook),
              const SizedBox(height: 12),
              _switch(Icons.download_done_rounded, AppColors.green, 'Get it by itself', 'On Wi-Fi, in the background. Then one tap installs it', u.look && u.byItself, u.look ? u.setByItself : null),
              const SizedBox(height: 10),
              const Text('It comes from the GitHub page of Satas and is checked before it is used. Android always asks you before it installs. Your data stays as it is.', style: T.small),
            ]),
          );
        },
      );
}
