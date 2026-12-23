import 'package:flutter/material.dart';

import '../core/keep.dart';
import '../core/nav.dart' show goTab;
import '../ui/glass.dart';
import '../ui/parts.dart';
import '../ui/motion.dart';
import '../ui/summary.dart';
import '../ui/theme.dart';
import '../win/cyber/audit.dart';
import '../win/sensors.dart';
import 'cyber/audit_page.dart';
import 'system_widgets.dart' show StartupCard;
import 'tools/safety.dart';

/// PC safety check, who uses the camera and the microphone, apps that start by themselves, and the safety tools.
class SecurityPage extends StatefulWidget {
  const SecurityPage({super.key});
  @override
  State<SecurityPage> createState() => _SecurityPageState();
}

class _SecurityPageState extends State<SecurityPage> with PartsAware {
  List<AuditCheck>? checks;
  List<Map<String, String>>? using;
  String? err;
  bool busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => busy = true);
    try {
      final s = await sensorsNow().catchError((_) => <Map<String, String>>[]);
      if (mounted) setState(() => using = s);
      final all = await runAudit();
      Keep.put('audit', all);
      const main = ['update', 'fw', 'lsm', 'lock', 'autologin', 'ssh', 'wifi_open', 'crypt', 'uid0'];
      checks = [for (final id in main) for (final c in all) if (c.id == id && (c.ok != null || c.id == 'ssh')) c];
      err = null;
    } catch (e) {
      err = 'Could not read the security state: $e';
    }
    if (mounted) setState(() => busy = false);
  }

  int open = 0;

  @override
  Widget build(BuildContext context) => GlassPage(
        loading: busy && checks != null,
        title: 'Security',
        parts: 'Security',
        subtitle: 'Is this Mac safe, who uses the camera, and tools for your passwords',
        onRefresh: _load,
        children: [
          if (err != null && checks == null) EmptyHint(Icons.error_outline_rounded, 'Something went wrong', err!),
          if (checks == null && err == null) const Skeleton(),
          if (checks != null) Part('Is this Mac safe?', _checks()),
          ...partTiles('Security', 'Tools', [for (final t in safetyTools) TileItem(t.$3, t.$4(), t.$1, t.$2, () => SubPage.open(context, t.$5()))]),
          const Part('Camera, microphone and start at sign-in', SectionLabel('What happens on this Mac')),
          Part('Camera, microphone and start at sign-in', Segmented(options: const ['Camera and microphone', 'Starts by itself'], selected: open, onChanged: (i) => setState(() => open = i))),
          Part('Camera, microphone and start at sign-in', open == 0 ? _sensors() : const StartupCard()),
          if (checks != null) Part('Summary', _summary()),
        ],
      );

  Widget _row(bool ok, String title, String sub, {bool warnOnly = false}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(ok ? Icons.check_circle_rounded : (warnOnly ? Icons.info_rounded : Icons.error_rounded), size: 20, color: ok ? AppColors.green : (warnOnly ? AppColors.amber : AppColors.red)),
          const SizedBox(width: 12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(title, style: T.body), if (sub.isNotEmpty) Text(sub, style: T.small)])),
        ]),
      );

  int _good = 0, _all = 0;

  Widget _summary() {
    final live = using ?? const [];
    return Builder(
      builder: (_) => SummaryCard(numbers: [
        ('Checks passed', '$_good of $_all'),
        ('Camera and microphone', live.isEmpty ? 'Not in use' : '${live.length} in use now'),
      ], lines: [
        _good == _all ? 'Nothing to do.' : '${_all - _good} thing${_all - _good == 1 ? '' : 's'} at the top need${_all - _good == 1 ? 's' : ''} a look.',
      ]),
    );
  }

  Widget _checks() {
    final items = <(bool, String, String, bool)>[for (final c in checks!) (c.ok == true, '${c.title}: ${c.detail}', c.why, c.weight < 3)];
    const more = {
      'update': 'Updates', 'fw': 'Firewall', 'lsm': 'Guard', 'lock': 'Screen lock', 'autologin': 'Password at start', 'ssh': 'Remote sign-in', 'wifi_open': 'Open Wi-Fi', 'crypt': 'Encryption', 'uid0': 'One root',
    };
    final bad = items.where((i) => !i.$1).length;
    _all = items.length;
    _good = items.length - bad;
    final c = bad == 0 ? AppColors.green : (items.any((i) => !i.$1 && !i.$4) ? AppColors.red : AppColors.amber);
    return Glass(
      tint: c,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          IconBadge(bad == 0 ? Icons.verified_user_rounded : Icons.gpp_maybe_rounded, c, size: 52),
          const SizedBox(width: 16),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(bad == 0 ? 'This Mac looks safe' : '$bad thing${bad == 1 ? '' : 's'} to look at', style: T.num),
              Text('$_good of $_all checks are fine', style: T.sub),
            ]),
          ),
        ]),
        for (final (n, i) in items.indexed)
          if (!i.$1)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Row(children: [
                Expanded(child: _row(false, i.$2, i.$3, warnOnly: i.$4)),
                GlassButton('Fix it', icon: Icons.build_rounded, primary: false, onPressed: () => checks![n].id == 'update' ? goTab.value = 'Updates' : SubPage.open(context, const AuditPage())),
              ]),
            ),
        const SizedBox(height: 14),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final (n, i) in items.indexed)
            if (i.$1) Tooltip(message: i.$2, child: Pill(more[checks![n].id]!, AppColors.green, icon: Icons.check_rounded)),
        ]),
      ]),
    );
  }

  Widget _sensors() {
    final live = using ?? const <Map<String, String>>[];
    return Glass(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        CardHeader(Icons.mic_external_on_rounded, live.isEmpty ? AppColors.violet : AppColors.red, live.isEmpty ? 'Camera and microphone' : '${live.length} in use right now',
            subtitle: 'Which app uses them at this moment. macOS keeps no list of the past'),
        const SizedBox(height: 8),
        if (live.isEmpty) Text(using == null ? 'Looking…' : 'No app uses them now.', style: T.sub),
        for (final l in live)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Row(children: [
              Icon(l['cap'] == 'webcam' ? Icons.videocam_rounded : Icons.mic_rounded, size: 18, color: AppColors.red),
              const SizedBox(width: 10),
              Expanded(child: Text('${l['app']}', style: T.body, maxLines: 1, overflow: TextOverflow.ellipsis)),
              Text('IN USE NOW', style: T.small.copyWith(color: AppColors.red)),
            ]),
          ),
      ]),
    );
  }

}
