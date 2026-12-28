import 'package:flutter/material.dart';

import '../core/api.dart';
import '../ui/glass.dart';
import '../ui/theme.dart';
import '../win/self_update.dart';

/// The last card in Settings: how to reach the maker.
class ContactCard extends StatelessWidget {
  const ContactCard({super.key});

  @override
  Widget build(BuildContext context) => Glass(
        tint: AppColors.cyan,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          CardHeader(Icons.forum_rounded, AppColors.cyan, 'Tell me', subtitle: 'On the GitHub page of Satas'),
          const SizedBox(height: 12),
          Text('An update you are waiting for, a problem, or an idea for a new feature: write it there. What you write is public, so leave out anything private.', style: T.sub),
          const SizedBox(height: 14),
          Wrap(spacing: 10, runSpacing: 10, children: [
            GlassButton('Write', icon: Icons.edit_rounded, onPressed: () => PhoneApi.openLink('https://github.com/${SelfUpdate.repo}/issues/new')),
            GlassButton('GitHub page', icon: Icons.open_in_new_rounded, primary: false, onPressed: () => PhoneApi.openLink('https://github.com/${SelfUpdate.repo}')),
          ]),
        ]),
      );
}
