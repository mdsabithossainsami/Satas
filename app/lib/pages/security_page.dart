import '../core/keep.dart';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';

import '../core/format.dart';
import '../ui/glass.dart';
import '../ui/parts.dart';
import '../ui/motion.dart';
import '../ui/summary.dart';
import '../ui/theme.dart';
import 'tools/common.dart';
import 'tools/safety.dart';

/// PC safety check, camera / mic / location log, apps that start with Windows, and the safety tools.
class SecurityPage extends StatefulWidget {
  const SecurityPage({super.key});
  @override
  State<SecurityPage> createState() => _SecurityPageState();
}

class _SecurityPageState extends State<SecurityPage> with PartsAware {
  Map<String, dynamic>? d = Keep.get('security');
  String? err;
  bool busy = false;

  // One PowerShell run that reads everything (no admin needed). Only reads, changes nothing.
  static const _ps = r'''
$ErrorActionPreference = 'SilentlyContinue'
function Get-Iso($v) { if ($v -and $v -gt 0) { [DateTime]::FromFileTimeUtc($v).ToString('o') } else { $null } }
$log = @()
foreach ($cap in 'webcam','microphone','location') {
  $base = "HKCU:\Software\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore\$cap"
  foreach ($k in (Get-ChildItem $base) + (Get-ChildItem "$base\NonPackaged")) {
    $p = Get-ItemProperty $k.PSPath
    if ($p.LastUsedTimeStart) { $log += @{ cap = $cap; app = $k.PSChildName; start = (Get-Iso $p.LastUsedTimeStart); stop = (Get-Iso $p.LastUsedTimeStop); live = ($p.LastUsedTimeStop -eq 0) } }
  }
}
$run = @()
foreach ($r in @(@('HKCU:\Software\Microsoft\Windows\CurrentVersion\Run','You'), @('HKLM:\Software\Microsoft\Windows\CurrentVersion\Run','All users'), @('HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Run','All users'))) {
  $p = Get-ItemProperty $r[0]
  if ($p) { foreach ($n in $p.PSObject.Properties) { if ($n.Name -notlike 'PS*') { $run += @{ name = $n.Name; cmd = "$($n.Value)"; who = $r[1] } } } }
}
foreach ($f in @([Environment]::GetFolderPath('Startup'), [Environment]::GetFolderPath('CommonStartup'))) { Get-ChildItem $f -File | Where-Object Name -ne 'desktop.ini' | ForEach-Object { $run += @{ name = $_.BaseName; cmd = $_.FullName; who = 'Startup folder' } } }
$off = @{}
foreach ($k in 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run','HKLM:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run','HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\StartupFolder') {
  $p = Get-ItemProperty $k; if ($p) { foreach ($n in $p.PSObject.Properties) { if ($n.Name -notlike 'PS*' -and $n.Value[0] % 2 -eq 1) { $off[$n.Name] = 1 } } }
}
$mp = Get-MpComputerStatus
$fw = @(Get-NetFirewallProfile | ForEach-Object { @{ name = $_.Name; on = [bool]$_.Enabled } })
$hf = Get-HotFix | Sort-Object InstalledOn -Descending | Select-Object -First 1
@{
  log = $log; run = $run; off = @($off.Keys)
  av = @{ on = [bool]$mp.AntivirusEnabled; rt = [bool]$mp.RealTimeProtectionEnabled; sigAge = $mp.AntivirusSignatureAge; tamper = [bool]$mp.IsTamperProtected; lastScan = if ($mp.QuickScanEndTime) { $mp.QuickScanEndTime.ToString('o') } else { $null } }
  fw = $fw
  uac = ((Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System').EnableLUA -eq 1)
  update = if ($hf.InstalledOn) { $hf.InstalledOn.ToString('o') } else { $null }
  rdp = ((Get-ItemProperty 'HKLM:\System\CurrentControlSet\Control\Terminal Server').fDenyTSConnections -eq 0)
  smb1 = ((Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\LanmanServer\Parameters').SMB1 -eq 1)
} | ConvertTo-Json -Depth 5 -Compress
''';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => busy = true);
    try {
      final r = await Process.run('powershell', ['-NoProfile', '-NonInteractive', '-Command', _ps], stdoutEncoding: utf8);
      d = Map<String, dynamic>.from(jsonDecode('${r.stdout}'.trim()) as Map);
      Keep.put('security', d, disk: true);
      err = null;
    } catch (e) {
      err = 'Could not read the security state: $e';
    }
    if (mounted) setState(() => busy = false);
  }

  int open = 0;

  List _list(String k) => d![k] is List ? d![k] as List : [if (d![k] != null) d![k]];

  @override
  Widget build(BuildContext context) => GlassPage(
        loading: busy && d != null,
        title: 'Security',
        parts: 'Security',
        subtitle: 'Is this PC safe, who used the camera, and tools for your passwords',
        onRefresh: _load,
        children: [
          if (err != null && d == null) EmptyHint(Icons.error_outline_rounded, 'Something went wrong', err!),
          if (d == null && err == null) const Skeleton(),
          if (d != null) Part('Is this PC safe?', _checks()),
          ...partTiles('Security', 'Tools', [for (final t in safetyTools) TileItem(t.$3, t.$4(), t.$1, t.$2, () => SubPage.open(context, t.$5()))]),
          if (d != null) ...[
            const Part('Camera, microphone and start with Windows', SectionLabel('What happens on this PC')),
            Part('Camera, microphone and start with Windows', Segmented(options: const ['Camera, mic, location', 'Starts with Windows'], selected: open, onChanged: (i) => setState(() => open = i))),
            Part('Camera, microphone and start with Windows', open == 0 ? _sensors() : _startup()),
            Part('Summary', _summary()),
          ],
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
    final run = [..._list('run')];
    final live = [for (final l in _list('log')) if ((l as Map)['live'] == true) l];
    return Builder(
      builder: (_) => SummaryCard(numbers: [
        ('Checks passed', '$_good of $_all'),
        ('Camera, mic, location', live.isEmpty ? 'Not in use' : '${live.length} in use now'),
        ('Start with Windows', '${run.length} known'),
      ], lines: [
        _good == _all ? 'Nothing to do.' : '${_all - _good} thing${_all - _good == 1 ? '' : 's'} at the top need${_all - _good == 1 ? 's' : ''} a look.',
      ]),
    );
  }

  Widget _checks() {
    final av = Map<String, dynamic>.from(d!['av'] as Map? ?? {});
    final fw = [for (final f in (d!['fw'] is List ? d!['fw'] as List : [d!['fw']])) if (f != null) Map<String, dynamic>.from(f as Map)];
    final upd = DateTime.tryParse('${d!['update']}');
    final updDays = upd == null ? null : DateTime.now().difference(upd).inDays;
    final sigAge = (av['sigAge'] as num?)?.toInt();
    final items = <(bool, String, String, bool)>[
      (av['on'] == true && av['rt'] == true, av['on'] == true ? (av['rt'] == true ? 'Virus protection is on' : 'Virus protection is on, but real-time scanning is off') : 'Microsoft Defender is off (another antivirus may be in charge)', av['tamper'] == true ? 'Tamper protection on' : 'Tamper protection off', false),
      (sigAge != null && sigAge <= 3, 'Virus definitions ${sigAge == null ? 'unknown' : sigAge > 3650 ? 'never downloaded' : sigAge == 0 ? 'updated today' : '$sigAge days old'}', 'Should be 3 days or less', true),
      (fw.isNotEmpty && fw.every((f) => f['on'] == true), fw.every((f) => f['on'] == true) ? 'Firewall is on for every network' : 'Firewall is off for: ${fw.where((f) => f['on'] != true).map((f) => f['name']).join(', ')}', '', false),
      (d!['uac'] == true, d!['uac'] == true ? 'Apps must ask before changing the system (UAC)' : 'UAC is off: apps can change Windows without asking', '', false),
      (updDays != null && updDays <= 40, updDays == null ? 'Last Windows update unknown' : 'Last Windows update ${niceDate(upd!)} ($updDays days ago)', 'Install updates at least monthly', true),
      (d!['rdp'] != true, d!['rdp'] == true ? 'Remote Desktop is on: others on the network can try to sign in' : 'Remote Desktop is off', '', true),
      (d!['smb1'] != true, d!['smb1'] == true ? 'Old file sharing (SMB1) is on, which is unsafe' : 'Old unsafe file sharing (SMB1) is off', '', false),
    ];
    // short name and the Windows page that fixes it, in the same order
    const more = <(String, IconData, String)>[
      ('Antivirus', Icons.shield_rounded, 'windowsdefender://threat'), ('Virus list', Icons.list_alt_rounded, 'windowsdefender://threat'), ('Firewall', Icons.local_fire_department_rounded, 'windowsdefender://network'), //
      ('Asks first', Icons.admin_panel_settings_rounded, 'UserAccountControlSettings.exe'), ('Windows updates', Icons.system_update_alt_rounded, 'ms-settings:windowsupdate'), //
      ('Remote Desktop', Icons.desktop_access_disabled_rounded, 'ms-settings:remotedesktop'), ('Old file sharing', Icons.folder_shared_rounded, 'OptionalFeatures.exe'),
    ];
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
              Text(bad == 0 ? 'This PC looks safe' : '$bad thing${bad == 1 ? '' : 's'} to look at', style: T.num),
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
                GlassButton('Fix it', icon: Icons.open_in_new_rounded, primary: false, onPressed: () => Process.run('cmd', ['/c', 'start', '', more[n].$3])),
              ]),
            ),
        const SizedBox(height: 14),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final (n, i) in items.indexed)
            if (i.$1) Tooltip(message: i.$2, child: Pill(more[n].$1, AppColors.green, icon: Icons.check_rounded)),
        ]),
      ]),
    );
  }

  Widget _sensors() {
    final log = [for (final l in (d!['log'] is List ? d!['log'] as List : [if (d!['log'] != null) d!['log']])) Map<String, dynamic>.from(l as Map)]
      ..sort((a, b) => '${b['start']}'.compareTo('${a['start']}'));
    String app(String a) {
      final p = a.split('#');
      final n = p.last;
      return n.contains('_') && !n.contains(' ') && p.length == 1 ? n.split('_').first : n.replaceAll(RegExp(r'\.exe$', caseSensitive: false), '');
    }

    IconData ic(String c) => c == 'webcam' ? Icons.videocam_rounded : c == 'microphone' ? Icons.mic_rounded : Icons.location_on_rounded;
    final live = log.where((l) => l['live'] == true).toList();
    return Glass(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        CardHeader(Icons.mic_external_on_rounded, live.isEmpty ? AppColors.violet : AppColors.red, live.isEmpty ? 'Camera, mic and location' : '${live.length} in use right now',
            subtitle: 'Which app used them last, as Windows records it'),
        const SizedBox(height: 8),
        if (log.isEmpty) const Text('No app has used them yet.', style: T.sub),
        for (final l in log.take(25))
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Row(children: [
              Icon(ic('${l['cap']}'), size: 18, color: l['live'] == true ? AppColors.red : AppColors.sub),
              const SizedBox(width: 10),
              Expanded(child: Text(app('${l['app']}'), style: T.body, maxLines: 1, overflow: TextOverflow.ellipsis)),
              Text(l['live'] == true ? 'IN USE NOW' : _when('${l['start']}', '${l['stop']}'), style: T.small.copyWith(color: l['live'] == true ? AppColors.red : null)),
            ]),
          ),
      ]),
    );
  }

  String _when(String s, String e) {
    final a = DateTime.tryParse(s)?.toLocal(), b = DateTime.tryParse(e)?.toLocal();
    if (a == null) return '';
    final len = b == null ? '' : ' • ${fmtDuration(b.difference(a))}';
    return '${niceDate(a)}, ${fmtTime(a)}$len';
  }

  Widget _startup() {
    final run = [for (final r in (d!['run'] is List ? d!['run'] as List : [if (d!['run'] != null) d!['run']])) Map<String, dynamic>.from(r as Map)];
    final off = {for (final o in (d!['off'] is List ? d!['off'] as List : [if (d!['off'] != null) d!['off']])) '$o'};
    return Glass(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        CardHeader(Icons.rocket_launch_rounded, AppColors.orange, 'Starts with Windows', subtitle: '${run.where((r) => !off.contains(r['name']) && !off.contains('${r['name']}.lnk')).length} on • fewer = faster start'),
        const SizedBox(height: 8),
        for (final r in run)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Row(children: [
              Icon(Icons.circle, size: 9, color: off.contains(r['name']) || off.contains('${r['name']}.lnk') ? AppColors.faint : AppColors.green),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${r['name']}', style: T.body),
                  Text('${r['cmd']}', style: T.small, maxLines: 1, overflow: TextOverflow.ellipsis),
                ]),
              ),
              Text(off.contains(r['name']) || off.contains('${r['name']}.lnk') ? 'Off' : '${r['who']}', style: T.small),
            ]),
          ),
        const SizedBox(height: 10),
        GlassButton('Turn apps on or off', icon: Icons.open_in_new_rounded, primary: false, onPressed: () => Process.run('cmd', ['/c', 'start', 'ms-settings:startupapps'])),
      ]),
    );
  }
}
