import '../core/keep.dart';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/store.dart';
import '../ui/glass.dart';
import '../ui/summary.dart';
import '../ui/theme.dart';
import '../win/junk.dart';
import '../win/ps.dart';

/// Junk cleaner (like CleanMyMac) + app uninstaller.
class CleanPage extends StatefulWidget {
  final bool back;
  final int start; // 0 smart clean, 1 uninstall apps
  const CleanPage({super.key, this.back = false, this.start = 0});
  @override
  State<CleanPage> createState() => _CleanPageState();
}

class _CleanPageState extends State<CleanPage> {
  late int view = widget.start;
  final cats = junkCats();
  final found = <String, (int, int, List<String>)>{};
  final pick = <String>{};
  bool scanning = false, cleaning = false;
  String? msg;
  num? free, total, bin;
  DateTime? lastScan;
  // uninstaller
  List<Map<String, dynamic>>? apps = Keep.get('installed_apps');
  bool appsBusy = false, _appsFresh = false;
  String q = '';
  int sort = 0;

  @override
  void initState() {
    super.initState();
    pick.addAll(cats.where((c) => c.selected).map((c) => c.id));
    _disk();
    if (view == 1) _loadApps();
  }

  Future<void> _disk() async {
    final j = await psJson(r'''
$v = Get-Volume -DriveLetter ($env:SystemDrive.Substring(0,1)); $s = 0
foreach ($i in (New-Object -ComObject Shell.Application).NameSpace(10).Items()) { $s += $i.Size }
$out = [pscustomobject]@{ free = $v.SizeRemaining; size = $v.Size; bin = $s }''').catchError((_) => null);
    if (j is Map && mounted) setState(() { free = numOf(j['free']); total = numOf(j['size']); bin = numOf(j['bin']); });
  }

  Future<void> _scan() async {
    setState(() {
      scanning = true;
      msg = null;
      found.clear();
    });
    for (final c in cats) {
      final r = await compute(scanJunk, (c.dirs, c.minAgeDays, c.id));
      if (!mounted) return;
      setState(() => found[c.id] = r);
    }
    await _disk();
    if (mounted) setState(() { scanning = false; lastScan = DateTime.now(); });
  }

  int get _selSize => pick.fold(0, (a, id) => a + (found[id]?.$1 ?? 0)) + (pick.contains('bin') ? (bin ?? 0).toInt() : 0);

  Future<void> _clean() async {
    final ok = await showDialog<bool>(
          context: context,
          builder: (c) => AlertDialog(
            title: const Text('Clean now?'),
            content: Text('About ${fmtBytes(_selSize)} will be deleted for good (not moved to the Recycle Bin). Files that are open right now are skipped.'),
            actions: [
              TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
              FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Clean')),
            ],
          ),
        ) ??
        false;
    if (!ok) return;
    setState(() => cleaning = true);
    var freed = 0;
    for (final id in pick) {
      final f = found[id];
      if (f != null) freed += await compute(deleteFiles, f.$3);
    }
    if (pick.contains('bin') && (bin ?? 0) > 0) {
      await Process.run('powershell', ['-NoProfile', '-Command', 'Clear-RecycleBin -Force -ErrorAction SilentlyContinue']);
      freed += (bin ?? 0).toInt();
    }
    Store.setJson('clean_freed', ((Store.jsonOf('clean_freed') as num?) ?? 0) + freed);
    if (!mounted) return;
    setState(() {
      cleaning = false;
      msg = 'Freed ${fmtBytes(freed)}. Some files were in use and were skipped.';
    });
    _scan();
  }

  @override
  Widget build(BuildContext context) {
    return GlassPage(
      loading: appsBusy && apps != null,
      title: 'Clean',
      back: widget.back,
      subtitle: 'Free up space and remove apps you don\'t use',
      children: [
        Segmented(options: const ['Smart clean', 'Uninstall apps'], selected: view, onChanged: (i) {
          setState(() => view = i);
          if (i == 1 && !_appsFresh) _loadApps();
        }),
        if (view == 0) ..._cleaner() else ..._uninstaller(),
      ],
    );
  }

  List<Widget> _cleaner() {
    final used = (total ?? 0) - (free ?? 0);
    final all = found.values.fold<int>(0, (a, b) => a + b.$1) + (bin ?? 0).toInt();
    return [
      Glass(
        padding: EdgeInsets.zero,
        child: Container(
          padding: const EdgeInsets.all(26),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(26),
            gradient: LinearGradient(
              colors: [AppColors.green.withValues(alpha: 0.28), AppColors.cyan.withValues(alpha: 0.12), Colors.transparent],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
          ),
          child: Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${Platform.environment['SystemDrive'] ?? 'C:'} drive', style: T.sub),
                const SizedBox(height: 6),
                Text.rich(TextSpan(children: [
                  TextSpan(text: free == null ? '—' : fmtBytes(free!), style: T.hero),
                  TextSpan(text: '  free', style: T.unit),
                ])),
                const SizedBox(height: 12),
                SizedBox(width: 380, child: GlassBar(total == null || total == 0 ? 0 : (used / total!).toDouble(), height: 8)),
                const SizedBox(height: 6),
                Text(total == null ? '' : '${(used * 100 / total!).round()}% used • ${fmtBytes(total!)} total', style: T.small),
                const SizedBox(height: 18),
                Row(children: [
                  GlassButton(scanning ? 'Scanning…' : 'Start smart scan', icon: Icons.center_focus_strong_rounded, busy: scanning, onPressed: cleaning ? null : _scan),
                  const SizedBox(width: 10),
                  if (found.isNotEmpty)
                    GlassButton(cleaning ? 'Cleaning…' : 'Clean ${fmtBytes(_selSize)}', icon: Icons.cleaning_services_rounded, primary: false, busy: cleaning, onPressed: scanning || _selSize == 0 ? null : _clean),
                ]),
              ]),
            ),
            Icon(Icons.landscape_rounded, size: 150, color: AppColors.green.withValues(alpha: 0.35)),
          ]),
        ),
      ),
      if (msg != null) Glass(tint: AppColors.green, child: Text(msg!, style: T.title)),
      Row(children: [
        Expanded(child: Text('Scan by category', style: T.title)),
        if (lastScan != null) Text('Last scan ${TimeOfDay.fromDateTime(lastScan!).format(context)} • ${fmtBytes(all)} found', style: T.small),
      ]),
      LayoutBuilder(builder: (context, c) {
        final cols = (c.maxWidth / 240).floor().clamp(1, 6);
        final w = (c.maxWidth - (cols - 1) * 12) / cols;
        final items = [
          for (final cat in cats) (cat.id, cat.icon, cat.color, cat.title, cat.sub),
          ('bin', Icons.delete_rounded, AppColors.orange, 'Recycle Bin', 'Deleted files waiting'),
        ];
        return Wrap(spacing: 12, runSpacing: 12, children: [
          for (final it in items)
            SizedBox(
              width: w,
              height: 150,
              child: Glass(
                radius: 22,
                onTap: () => setState(() => pick.contains(it.$1) ? pick.remove(it.$1) : pick.add(it.$1)),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    IconBadge(it.$2, it.$3),
                    const Spacer(),
                    Icon(pick.contains(it.$1) ? Icons.check_circle_rounded : Icons.circle_outlined, color: pick.contains(it.$1) ? AppColors.green : AppColors.faint),
                  ]),
                  const Spacer(),
                  Text(it.$4, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
                  const SizedBox(height: 2),
                  Text(
                      it.$1 == 'bin'
                          ? (bin == null ? it.$5 : fmtBytes(bin!))
                          : (found[it.$1] == null ? it.$5 : '${fmtBytes(found[it.$1]!.$1)} • ${found[it.$1]!.$2} files'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: T.small),
                ]),
              ),
            ),
        ]);
      }),
      Text('Satas only deletes what you tick. Caches and temp files come back as apps need them; nothing personal is touched.', style: T.small),
      if (found.isNotEmpty)
        SummaryCard(numbers: [
          ('Can be freed', fmtBytes(all)),
          ('Ticked now', fmtBytes(_selSize)),
          if (total != null && free != null) ('Free after cleaning', fmtBytes(free! + _selSize)),
          ('Freed with Satas so far', fmtBytes((Store.jsonOf('clean_freed') as num?) ?? 0)),
        ]),
    ];
  }

  // ---------- Uninstaller ----------
  Future<void> _loadApps() async {
    _appsFresh = true;
    setState(() => appsBusy = true);
    const ps = r'''
$keys = 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*','HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*','HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*'
$out = @(Get-ItemProperty $keys | Where-Object { $_.DisplayName -and -not $_.SystemComponent -and -not $_.ParentKeyName -and $_.UninstallString } | ForEach-Object {
  [pscustomobject]@{ name = $_.DisplayName; by = $_.Publisher; ver = $_.DisplayVersion; date = $_.InstallDate; size = $_.EstimatedSize; un = $_.UninstallString; quiet = $_.QuietUninstallString; loc = $_.InstallLocation; store = $false }
} | Sort-Object name -Unique)
$out += @(Get-AppxPackage | Where-Object { -not $_.IsFramework -and $_.SignatureKind -eq 'Store' -and -not $_.NonRemovable } | ForEach-Object {
  [pscustomobject]@{ name = $_.Name; by = ($_.Publisher -replace '^CN=([^,]+).*$', '$1'); ver = "$($_.Version)"; date = $null; size = $null; un = $_.PackageFullName; loc = $_.InstallLocation; store = $true }
})
''';
    try {
      final l = listOf(await psJson(ps, timeout: const Duration(seconds: 60)));
      Keep.put('installed_apps', l, disk: true);
      if (mounted) setState(() { apps = l; appsBusy = false; });
    } catch (e) {
      if (mounted) setState(() { apps ??= []; msg = errText(e); appsBusy = false; });
    }
  }

  Future<void> _uninstall(Map<String, dynamic> a) async {
    final ok = await showDialog<bool>(
          context: context,
          builder: (c) => AlertDialog(
            title: Text('Uninstall ${a['name']}?'),
            content: Text(a['store'] == true
                ? 'The app and its data will be removed for your account.'
                : 'Its own uninstaller will open. Windows may ask for permission.'),
            actions: [
              TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
              FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Uninstall')),
            ],
          ),
        ) ??
        false;
    if (!ok) return;
    if (a['store'] == true) {
      final r = await psFile(r'Remove-AppxPackage -Package $env:SATAS_ARG -ErrorAction Stop', '${a['un']}');
      if (r != null && mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Windows did not remove it: $r')));
    } else {
      // The uninstall command comes from Windows' own list of installed programs.
      await Process.start('${a['un']}', [], runInShell: true, mode: ProcessStartMode.detached);
    }
    Future.delayed(const Duration(seconds: 6), _loadApps);
  }

  static String _nice(Map a) {
    final n = '${a['name']}';
    if (a['store'] != true || !n.contains('.')) return n;
    return n.split('.').last.replaceAllMapped(RegExp(r'([a-z])([A-Z])'), (m) => '${m[1]} ${m[2]}');
  }

  List<Widget> _uninstaller() {
    if (apps == null) return [const Loader(busy: true)];
    var l = apps!.where((a) => '${_nice(a)} ${a['name']} ${a['by']}'.toLowerCase().contains(q.toLowerCase())).toList();
    l.sort(switch (sort) {
      1 => (a, b) => ((numOf(b['size']) ?? 0)).compareTo(numOf(a['size']) ?? 0),
      2 => (a, b) => '${b['date'] ?? ''}'.compareTo('${a['date'] ?? ''}'),
      _ => (a, b) => _nice(a).toLowerCase().compareTo(_nice(b).toLowerCase()),
    });
    final totalKb = apps!.fold<num>(0, (s, a) => s + (numOf(a['size']) ?? 0));
    return [
      BigStats([
        ('Apps', '${apps!.where((a) => a['store'] != true).length}', AppColors.cyan),
        ('Store apps', '${apps!.where((a) => a['store'] == true).length}', AppColors.violet),
        ('Size (reported)', fmtBytes(totalKb * 1024), AppColors.amber),
      ]),
      Row(children: [
        Expanded(child: TextField(decoration: const InputDecoration(hintText: 'Search apps', isDense: true, prefixIcon: Icon(Icons.search_rounded, size: 18)), onChanged: (v) => setState(() => q = v))),
        const SizedBox(width: 12),
        Segmented(options: const ['A–Z', 'Biggest', 'Newest'], selected: sort, onChanged: (i) => setState(() => sort = i)),
      ]),
      Glass(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Column(children: [
          for (final a in l)
            ListTile(
              leading: IconBadge(a['store'] == true ? Icons.storefront_rounded : Icons.apps_rounded, a['store'] == true ? AppColors.violet : AppColors.cyan, size: 34),
              title: Text(_nice(a), maxLines: 1, overflow: TextOverflow.ellipsis, style: T.title),
              subtitle: Text(
                  [
                    if ('${a['by'] ?? ''}'.isNotEmpty && !RegExp(r'^[0-9A-F-]{30,}$', caseSensitive: false).hasMatch('${a['by']}')) '${a['by']}',
                    if ('${a['ver'] ?? ''}'.isNotEmpty) 'v${a['ver']}',
                    if (RegExp(r'^\d{8}$').hasMatch('${a['date']}')) 'installed ${'${a['date']}'.substring(6)}/${'${a['date']}'.substring(4, 6)}/${'${a['date']}'.substring(0, 4)}',
                  ].join(' • '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: T.sub),
              trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                if (numOf(a['size']) != null) Text(fmtBytes(numOf(a['size'])! * 1024), style: T.sub),
                const SizedBox(width: 10),
                if ('${a['loc'] ?? ''}'.isNotEmpty && a['store'] != true)
                  IconButton(icon: const Icon(Icons.folder_open_rounded, size: 20), tooltip: 'Open folder', onPressed: () => Process.run('explorer', ['${a['loc']}'])),
                GlassButton('Uninstall', primary: false, onPressed: () => _uninstall(a)),
              ]),
            ),
        ]),
      ),
      Row(children: [
        GlassButton('Windows app settings', icon: Icons.open_in_new_rounded, primary: false, onPressed: () => PhoneApi.openSettingsPage('appsfeatures')),
      ]),
    ];
  }
}
