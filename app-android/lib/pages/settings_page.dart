import 'package:flutter/material.dart';

import 'find_page.dart';
import '../core/api.dart';
import '../core/edition.dart';
import '../core/profile.dart';
import '../core/ui_prefs.dart';
import 'home_page.dart' show ProfilePage, ProfilePhoto;
import 'security_page.dart';
import 'self_update_card.dart';
import '../ui/glass.dart';
import '../ui/skin.dart';
import 'backup_page.dart';
import '../ui/theme.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  /// Set when a new look is picked, so Settings opens again after the app redraws.
  static bool reopen = false;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> with WidgetsBindingObserver {
  bool meter = false, recording = true, notifAccess = false, battery = true;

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

  Future<void> _load() async {
    final r = await Future.wait([PhoneApi.meterOn(), PhoneApi.monitorRunning(), PhoneApi.notifAccess(), PhoneApi.ignoringBatteryOpt()]);
    if (mounted) {
      setState(() {
        meter = r[0];
        recording = r[1];
        notifAccess = r[2];
        battery = r[3];
      });
    }
  }

  void _pick(Skin s) {
    if (s.id == Skin.current.id) return;
    PhoneApi.setPref('skin', s.id);
    SettingsPage.reopen = true;
    Skin.use(s.id);
  }

  @override
  Widget build(BuildContext context) {
    return GlassPage(
      title: 'Settings',
      subtitle: 'Look, permissions and privacy',
      back: true,
      children: [
        ValueListenableBuilder<Profile>(
          valueListenable: Profile.current,
          builder: (_, p, __) => Glass(
            onTap: () => SubPage.open(context, const ProfilePage()),
            child: Row(children: [
              ProfilePhoto(p, size: 50),
              const SizedBox(width: 14),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(p.name.trim().isEmpty ? 'Add your profile' : p.name.trim(), style: T.title),
                  Text(p.isEmpty ? 'Name, photo and bio on Home (optional)' : (p.bio.trim().isEmpty ? 'Tap to edit' : p.bio.trim()),
                      style: T.small, maxLines: 1, overflow: TextOverflow.ellipsis),
                ]),
              ),
              Icon(Icons.chevron_right_rounded, color: AppColors.sub),
            ]),
          ),
        ),
        Glass(
          tint: AppColors.green,
          onTap: () => SubPage.open(context, const SecurityPage()),
          child: Row(children: [
            const IconBadge(Icons.shield_rounded, AppColors.green, size: 40),
            const SizedBox(width: 14),
            const Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Privacy & security', style: T.title),
                Text('App lock, screenshots, encryption, phone check and app permissions', style: T.small),
              ]),
            ),
            Icon(Icons.chevron_right_rounded, color: AppColors.sub),
          ]),
        ),
        Glass(
          tint: AppColors.cyan,
          onTap: () => SubPage.open(context, const BackupPage()),
          child: Row(children: [
            IconBadge(Icons.cloud_sync_rounded, AppColors.cyan, size: 40),
            const SizedBox(width: 14),
            const Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Backup & restore', style: T.title),
                Text('Save all your data to a password-locked file and bring it back after a reinstall', style: T.small),
              ]),
            ),
            Icon(Icons.chevron_right_rounded, color: AppColors.sub),
          ]),
        ),
        const SectionLabel('Update Satas'),
        const SelfUpdateCard(),
        const SectionLabel('Style'),
        SizedBox(
          height: 132,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            physics: const BouncingScrollPhysics(),
            itemCount: Look.all.length,
            separatorBuilder: (_, __) => const SizedBox(width: 10),
            itemBuilder: (_, i) => _lookTile(Look.all[i]),
          ),
        ),
        const SectionLabel('Colour theme'),
        GridView.count(
          crossAxisCount: 2,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          mainAxisSpacing: 12,
          crossAxisSpacing: 12,
          childAspectRatio: 1.05,
          children: [for (final s in Skin.all) _skinTile(s)],
        ),
        Glass(
          child: Column(children: [
            ValueListenableBuilder<bool>(
              valueListenable: UiPrefs.swipeTabs,
              builder: (_, v, __) => _switch(Icons.swipe_rounded, AppColors.violet, 'Swipe between tabs',
                  'Slide left or right to change the bottom tab', v, (on) => UiPrefs.setSwipe(on)),
            ),
            _divider(),
            ValueListenableBuilder<double>(
              valueListenable: UiPrefs.textScale,
              builder: (_, v, __) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  IconBadge(Icons.format_size_rounded, AppColors.blue, size: 34),
                  const SizedBox(width: 12),
                  const Expanded(child: Text('Text size', style: T.title)),
                ]),
                const SizedBox(height: 10),
                Segmented(
                  options: const ['Small', 'Normal', 'Large'],
                  selected: v < 0.97 ? 0 : (v > 1.03 ? 2 : 1),
                  onChanged: (i) => UiPrefs.setTextScale(const [0.92, 1.0, 1.1][i]),
                ),
              ]),
            ),
          ]),
        ),
        const SectionLabel('Features'),
        Glass(
          child: Column(children: [
            _switch(Icons.speed_rounded, AppColors.green, 'Status bar speed meter', 'Live speed next to the clock', meter, (v) async {
              setState(() => meter = v);
              await PhoneApi.setMeter(v);
            }),
            _divider(),
            _switch(Icons.fiber_manual_record_rounded, AppColors.red, 'Recording in background', 'Battery, temperature, USB, Bluetooth, Wi-Fi and alerts • one reading a minute', recording,
                (v) async {
              setState(() => recording = v);
              v ? await PhoneApi.startMonitor() : await PhoneApi.stopMonitor();
            }),
            _divider(),
            _switch(Icons.auto_awesome_rounded, AppColors.violet, 'Smart shortcuts',
                'Home and Find show the pages you open most. Kept only on this phone. Off forgets it.', Places.smart, (v) async {
              await Places.setSmart(v);
              if (mounted) setState(() {});
            }),
          ]),
        ),
        const SectionLabel('Permissions'),
        Glass(
          child: Column(children: [
            if (!kFamily) ...[
              _perm(Icons.notifications_active_rounded, AppColors.violet, 'Notification access',
                  'Counts notifications per app and tracks the music you play. Nothing leaves your phone.', notifAccess,
                  PhoneApi.openNotifAccess),
              _divider(),
            ],
            _perm(Icons.query_stats_rounded, AppColors.cyan, 'Usage access', 'Screen time, unlocks and data per app', true,
                PhoneApi.openUsageAccess),
            _divider(),
            _perm(Icons.battery_saver_rounded, AppColors.amber, 'Run in background', 'Stops Samsung from closing the recorder', battery,
                PhoneApi.requestIgnoreBatteryOpt),
          ]),
        ),
        Glass(
          tint: AppColors.green,
          child: const Row(children: [
            Icon(Icons.lock_rounded, color: AppColors.green),
            SizedBox(width: 12),
            Expanded(
              child: Text(
                'Privacy: Satas has no account, no ads and no tracking. Everything it records stays on this phone, what you type is '
                'encrypted, and nothing goes into cloud backups. The internet is used only when you use a feature that needs it, like the downloader, music, '
                'lyrics, link check, speed test or LocalSend, and only to talk to that service. Once a day Satas asks GitHub for a newer version, unless you turn that off above.',
                style: T.sub,
              ),
            ),
          ]),
        ),
        Glass(
          onTap: () => showLicensePage(context: context, applicationName: 'Satas', applicationVersion: '1.3.0', applicationLegalese: 'Free to use, not for sale. Made with the help of AI and of the projects below.'),
          child: Row(children: [
            IconBadge(Icons.favorite_rounded, AppColors.pink, size: 34),
            const SizedBox(width: 12),
            const Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Thanks and licences', style: T.title),
              Text('The open-source projects Satas is built on', style: T.small),
            ])),
            const Icon(Icons.chevron_right_rounded, color: AppColors.sub),
          ]),
        ),
      ],
    );
  }

  Widget _divider() => Divider(color: Colors.white.withValues(alpha: 0.07), height: 22);

  Widget _switch(IconData icon, Color c, String title, String sub, bool v, ValueChanged<bool> on) => Row(children: [
        IconBadge(icon, c, size: 34),
        const SizedBox(width: 12),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(title, style: T.title), Text(sub, style: T.small)])),
        Switch(value: v, onChanged: on),
      ]);

  Widget _perm(IconData icon, Color c, String title, String sub, bool ok, Future<void> Function() open) => Row(children: [
        IconBadge(icon, c, size: 34),
        const SizedBox(width: 12),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(title, style: T.title), Text(sub, style: T.small)])),
        const SizedBox(width: 8),
        ok ? const Pill('On', AppColors.green, icon: Icons.check_rounded) : GlassButton('Allow', primary: true, onPressed: open),
      ]);

  void _pickLook(Look l) {
    if (l.id == Look.current.id) return;
    PhoneApi.setPref('look', l.id);
    SettingsPage.reopen = true;
    Look.use(l.id);
  }

  /// Small preview of a style, drawn in the current colours.
  Widget _lookTile(Look l) {
    final selected = l.id == Look.current.id;
    final s = Skin.current;
    final r = 18 * l.round;
    BoxDecoration card() => switch (l.card) {
          CardKind.glass => BoxDecoration(
              borderRadius: BorderRadius.circular(r * 0.6),
              gradient: LinearGradient(colors: [Colors.white.withValues(alpha: 0.16), Colors.white.withValues(alpha: 0.05)]),
              border: Border.all(color: Colors.white.withValues(alpha: 0.22))),
          CardKind.solid => BoxDecoration(
              borderRadius: BorderRadius.circular(r * 0.6), color: Color.lerp(Color.lerp(s.bg[1], s.bg[0], 0.55), Colors.white, 0.08)),
          CardKind.outline => BoxDecoration(borderRadius: BorderRadius.circular(r * 0.6), border: Border.all(color: s.a1.withValues(alpha: 0.5))),
          CardKind.neon => BoxDecoration(
              borderRadius: BorderRadius.circular(r * 0.6),
              color: s.bg[1],
              border: Border.all(color: s.a1, width: 1.4),
              boxShadow: [BoxShadow(color: s.a1.withValues(alpha: 0.45), blurRadius: 10)]),
        };
    return Jelly(
      depth: 0.05,
      child: GestureDetector(
        onTap: () => _pickLook(l),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 250),
          width: 128,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(r),
            gradient: l.gradient ? LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: s.bg) : null,
            color: l.gradient ? null : Color.lerp(s.bg[1], s.bg[0], 0.35),
            border: Border.all(color: selected ? s.a1 : Colors.white.withValues(alpha: 0.14), width: selected ? 2 : 1),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Container(
              height: 34,
              decoration: card(),
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Row(children: [
                Container(
                  width: 14,
                  height: 14,
                  decoration: BoxDecoration(borderRadius: BorderRadius.circular(7 * l.round), gradient: LinearGradient(colors: [s.a1, s.a2])),
                ),
                const SizedBox(width: 6),
                Expanded(child: Container(height: 5, decoration: BoxDecoration(borderRadius: BorderRadius.circular(5), color: Colors.white38))),
              ]),
            ),
            const Spacer(),
            Row(children: [
              Expanded(child: Text(l.name, style: T.title)),
              if (selected) Icon(Icons.check_circle_rounded, color: s.a1, size: 18),
            ]),
            Text(l.mood, style: T.small, maxLines: 2, overflow: TextOverflow.ellipsis),
          ]),
        ),
      ),
    );
  }

  Widget _skinTile(Skin s) {
    final selected = s.id == Skin.current.id;
    return Jelly(
      depth: 0.05,
      child: GestureDetector(
        onTap: () => _pick(s),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 250),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(24),
            gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: s.bg),
            border: Border.all(color: selected ? s.a1 : Colors.white.withValues(alpha: 0.14), width: selected ? 2 : 1),
            boxShadow: selected ? [BoxShadow(color: s.a1.withValues(alpha: 0.35), blurRadius: 18)] : null,
          ),
          child: Stack(children: [
            // glows
            Positioned(left: -20, top: -20, child: _blob(s.glows[0], 110)),
            Positioned(right: -30, bottom: -10, child: _blob(s.glows[1], 110)),
            Padding(
              padding: const EdgeInsets.all(14),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                // mini glass card
                Container(
                  height: 46,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(14),
                    gradient: LinearGradient(colors: [Colors.white.withValues(alpha: s.glass), Colors.white.withValues(alpha: s.glass * 0.3)]),
                    border: Border.all(color: Colors.white.withValues(alpha: s.border)),
                  ),
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  child: Row(children: [
                    Container(
                      width: 22,
                      height: 22,
                      decoration: BoxDecoration(shape: BoxShape.circle, gradient: LinearGradient(colors: [s.a1, s.a2])),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Container(
                        height: 6,
                        decoration: BoxDecoration(borderRadius: BorderRadius.circular(6), gradient: LinearGradient(colors: [s.a1, s.a2])),
                      ),
                    ),
                  ]),
                ),
                const Spacer(),
                Row(children: [
                  Expanded(child: Text(s.name, style: T.title)),
                  if (selected) Icon(Icons.check_circle_rounded, color: s.a1, size: 20),
                ]),
                Text(s.mood, style: T.small, maxLines: 1, overflow: TextOverflow.ellipsis),
              ]),
            ),
          ]),
        ),
      ),
    );
  }

  Widget _blob(Color c, double size) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(shape: BoxShape.circle, gradient: RadialGradient(colors: [c, c.withValues(alpha: 0)])),
      );
}
