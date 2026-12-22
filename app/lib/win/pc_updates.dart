// Everything on this PC that can be updated: every program from A to Z (through winget), Windows itself, drivers,
// the BIOS and the virus list. Reading needs no admin rights.
import 'dart:convert';
import 'dart:io';

import '../core/store.dart';
import 'elevate.dart';
import 'ps.dart';

/// One program on this PC.
class PcApp {
  final String name, id, have, latest, source; // latest empty = nothing newer known; source: winget, msstore or empty
  const PcApp(this.name, this.id, this.have, this.latest, this.source);
  bool get behind => latest.isNotEmpty;

  /// Windows can look up its newest version. The others came from their own installer and update themselves.
  bool get tracked => source.isNotEmpty;
  bool get store => source == 'msstore' || id.startsWith(r'MSIX\');
  factory PcApp.from(Map m) => PcApp('${m['n']}', '${m['i']}', '${m['h']}', '${m['l']}', '${m['s']}');
  Map<String, String> toJson() => {'n': name, 'i': id, 'h': have, 'l': latest, 's': source};
}

/// Reads winget's table. The columns stand where their headings stand, and "Available" is only there when needed.
List<PcApp> parseWinget(String text) {
  final lines = [for (final l in text.split(RegExp(r'\r?\n'))) l.split('\r').last];
  final out = <PcApp>[], seen = <String>{};
  for (var d = 1; d < lines.length; d++) {
    if (!RegExp(r'^-{10,}\s*$').hasMatch(lines[d])) continue;
    final heads = [for (final m in RegExp(r'\S+').allMatches(lines[d - 1])) (m[0]!, m.start)];
    if (heads.length < 3) continue;
    String cell(String l, int i) {
      if (i < 0 || i >= heads.length || l.length <= heads[i].$2) return '';
      return l.substring(heads[i].$2, i + 1 < heads.length ? heads[i + 1].$2.clamp(0, l.length) : l.length).trim();
    }

    final av = heads.indexWhere((h) => h.$1 == 'Available'), src = heads.indexWhere((h) => h.$1 == 'Source');
    for (final l in lines.skip(d + 1)) {
      if (l.trim().isEmpty || RegExp(r'^-{10,}').hasMatch(l)) break;
      if (RegExp(r'^\d+ (upgrades?|packages?)|^The following').hasMatch(l)) break;
      final a = PcApp(cell(l, 0), cell(l, 1), cell(l, 2), cell(l, av), cell(l, src));
      if (a.id.isNotEmpty && a.name.isNotEmpty && seen.add('${a.id}|${a.have}')) out.add(a);
    }
  }
  return out;
}

/// One update from Windows Update.
class WinUpdate {
  final String id, title, kind; // Windows, Security, Virus list, Driver, Firmware
  final int size;
  final bool needed; // drivers for things that may not even be plugged in are optional
  const WinUpdate(this.id, this.title, this.kind, this.size, this.needed);
}

class DriverInfo {
  final String name, maker, version, kind;
  final DateTime? date;
  const DriverInfo(this.name, this.maker, this.version, this.kind, this.date);
}

class PcState {
  final String windows, bios, model;
  final DateTime? biosDate, virusAt, windowsAt;
  final bool restart;
  final List<DriverInfo> drivers;
  const PcState(this.windows, this.bios, this.model, this.biosDate, this.virusAt, this.windowsAt, this.restart, this.drivers);
}

class PcUpdates {
  static const _wg = ['--accept-source-agreements', '--disable-interactivity'];

  /// Every program, from A to Z. Null = winget is not here.
  static Future<List<PcApp>?> apps() async {
    try {
      final r = await Process.run('winget', ['list', ..._wg], stdoutEncoding: utf8).timeout(const Duration(minutes: 2));
      final l = parseWinget('${r.stdout}');
      if (l.isEmpty) return null;
      return l..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    } catch (_) {
      return null;
    }
  }

  // ---------- programs you do not want to be updated
  static Set<String> get left => {...((Store.jsonOf('upd_left') as List?) ?? const []).cast<String>()};
  static void leave(String id, bool v) => Store.setJson('upd_left', (v ? (left..add(id)) : (left..remove(id))).toList());

  /// Updates one program and looks whether it worked. Null = it did.
  static Future<String?> updateApp(PcApp a) async {
    final r = await Process.run('winget', ['upgrade', '--id', a.id, '--exact', if (a.source.isNotEmpty) ...['--source', a.source], '--silent', '--accept-package-agreements', ..._wg], stdoutEncoding: utf8).timeout(const Duration(minutes: 20), onTimeout: () => ProcessResult(0, 1, 'It took longer than 20 minutes', ''));
    if (r.exitCode == 0) {
      log(a.name, a.have, a.latest);
      return null;
    }
    final said = '${r.stdout}'.toLowerCase();
    final code = r.exitCode & 0xFFFFFFFF;
    if (code == 0x8A15010B || said.contains('restart your pc')) {
      log(a.name, a.have, a.latest);
      return '${a.name} is updated. Restart the PC to finish.';
    }
    if (code == 0x8A150101 || code == 0x8A150066 || said.contains('in use') || said.contains('running')) return 'Close ${a.name} first, then try again.';
    if (code == 0x8A15010C || said.contains('cancel')) return 'The installer was closed.';
    if (said.contains('technology is different')) return '${a.name} changed its installer. Get the new version from its own website.';
    if (said.contains('hash')) return 'The download did not match its checksum, so nothing was installed. Try again tomorrow.';
    final last = '${r.stdout}'.trim().split('\n').last.trim();
    return '${a.name}: ${last.isEmpty ? 'it did not work (${code.toRadixString(16)})' : last}';
  }

  // ---------- Windows, drivers
  static const _wuPs = r'''
$s = (New-Object -ComObject Microsoft.Update.Session).CreateUpdateSearcher()
$out = @($s.Search('IsInstalled=0 and IsHidden=0').Updates | ForEach-Object {
  [pscustomobject]@{ id = $_.Identity.UpdateID; title = $_.Title; type = [int]$_.Type; cls = "$($_.DriverClass)"; size = [double]$_.MaxDownloadSize
    auto = [bool]$_.AutoSelectOnWebSites; opt = [bool]$_.BrowseOnly; cats = @($_.Categories | ForEach-Object { "$($_.Name)" }) -join ',' } })
''';

  static List<WinUpdate> parseWindows(Object? j) => [
        for (final u in listOf(j))
          () {
            final title = '${u['title']}', cats = '${u['cats']}', driver = u['type'] == 2;
            final firm = driver && ('${u['cls']}'.toLowerCase() == 'firmware' || title.toLowerCase().contains('firmware') || title.toLowerCase().contains('bios'));
            final kind = firm ? 'Firmware' : (driver ? 'Driver' : (cats.contains('Definition') || title.contains('Security Intelligence') ? 'Virus list' : (cats.contains('Security') ? 'Security' : 'Windows')));
            // the virus list says it is 1.7 GB; really a few MB come in
            return WinUpdate('${u['id']}', title, kind, kind == 'Virus list' ? 0 : (u['size'] as num? ?? 0).toInt(), !driver && u['opt'] != true || firm);
          }()
      ];

  static Future<List<WinUpdate>> windows() async => parseWindows(await psJson(_wuPs, timeout: const Duration(minutes: 4)));

  /// Installs what was chosen, through Windows Update itself. Windows asks "Yes / No" once.
  static Future<(bool, String)> installWindows(List<WinUpdate> l) async {
    final ids = l.map((u) => u.id).where((i) => RegExp(r'^[0-9a-fA-F-]{36}$').hasMatch(i)).map((i) => "'$i'").join(',');
    final r = await runAdmin('''
\$want = @($ids)
\$session = New-Object -ComObject Microsoft.Update.Session
\$found = \$session.CreateUpdateSearcher().Search('IsInstalled=0 and IsHidden=0').Updates
\$c = New-Object -ComObject Microsoft.Update.UpdateColl
foreach (\$u in \$found) { if (\$want -contains \$u.Identity.UpdateID) { if (-not \$u.EulaAccepted) { \$u.AcceptEula() }; [void]\$c.Add(\$u) } }
if (\$c.Count -eq 0) { Write-Output 'NONE'; return }
\$d = \$session.CreateUpdateDownloader(); \$d.Updates = \$c; [void]\$d.Download()
\$i = \$session.CreateUpdateInstaller(); \$i.Updates = \$c; \$r = \$i.Install()
for (\$n = 0; \$n -lt \$c.Count; \$n++) { Write-Output "RESULT|\$(\$r.GetUpdateResult(\$n).ResultCode)|\$(\$c.Item(\$n).Title)" }
if (\$r.RebootRequired) { Write-Output 'REBOOT' }
''', timeout: const Duration(minutes: 60));
    if (!r.$1) return r;
    var ok = 0;
    for (final m in RegExp(r'^RESULT\|(\d)\|(.+)$', multiLine: true).allMatches(r.$2)) {
      if (m[1] == '2' || m[1] == '3') {
        ok++;
        log(m[2]!.trim(), '', 'Windows Update');
      }
    }
    if (r.$2.contains('NONE')) return (true, 'Windows had already installed them.');
    return (ok > 0, '$ok of ${l.length} installed.${r.$2.contains('REBOOT') ? ' Restart the PC to finish.' : ''}');
  }

  static const _statePs = r'''
$cv = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
$b = Get-CimInstance Win32_BIOS; $c = Get-CimInstance Win32_ComputerSystemProduct; $m = Get-MpComputerStatus -ErrorAction SilentlyContinue
$out = [pscustomobject]@{
  win = "$((Get-CimInstance Win32_OperatingSystem).Caption) $($cv.DisplayVersion) ($($cv.CurrentBuild).$($cv.UBR))"
  bios = $b.SMBIOSBIOSVersion; biosAt = if ($b.ReleaseDate) { $b.ReleaseDate.ToString('o') }; model = "$($c.Vendor) $($c.Version) $($c.Name)"
  virus = if ($m.AntivirusSignatureLastUpdated) { $m.AntivirusSignatureLastUpdated.ToString('o') } else { $null }
  winAt = (Get-HotFix | Where-Object InstalledOn | Sort-Object InstalledOn -Descending | Select-Object -First 1 | ForEach-Object { $_.InstalledOn.ToString('o') })
  reboot = (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired')
  drivers = @(Get-CimInstance Win32_PnPSignedDriver | Where-Object { $_.DriverProviderName -and $_.DriverProviderName -notlike 'Microsoft*' -and $_.DeviceName } | ForEach-Object {
    [pscustomobject]@{ n = $_.DeviceName; m = $_.DriverProviderName; v = $_.DriverVersion; k = "$($_.DeviceClass)"; d = if ($_.DriverDate) { $_.DriverDate.ToString('o') } else { $null } } })
}
''';

  static Future<PcState> state() async {
    final j = await psJson(_statePs, timeout: const Duration(seconds: 90)) as Map;
    DateTime? t(Object? v) => DateTime.tryParse('$v')?.toLocal();
    final seen = <String>{};
    return PcState('${j['win']}', '${j['bios']}', '${j['model']}', t(j['biosAt']), t(j['virus']), t(j['winAt']), j['reboot'] == true, [
      for (final d in listOf(j['drivers']))
        if (seen.add('${d['n']}|${d['v']}')) DriverInfo('${d['n']}', '${d['m']}', '${d['v']}', '${d['k']}', t(d['d'])),
    ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase())));
  }

  /// The newest virus list, straight from Microsoft.
  static Future<String?> virusList() async {
    final r = await Process.run('${Platform.environment['ProgramFiles']}\\Windows Defender\\MpCmdRun.exe', ['-SignatureUpdate']).timeout(const Duration(minutes: 5));
    if (r.exitCode == 0) return null;
    final a = await runAdmin('Update-MpSignature');
    return a.$1 && !a.$2.toLowerCase().contains('error') ? null : 'Windows did not update the virus list: ${a.$2.split('\n').first}';
  }

  // ---------- what was updated, and when
  static File get _log => File('${dataDir.path}\\updates.jsonl');
  static void log(String what, String from, String to) {
    try {
      _log.writeAsStringSync('${jsonEncode({'t': DateTime.now().toIso8601String(), 'what': what, 'from': from, 'to': to})}\n', mode: FileMode.append, flush: true);
    } catch (_) {}
  }

  static List<Map> history() {
    try {
      return [for (final l in _log.readAsLinesSync().reversed.take(200)) jsonDecode(l) as Map];
    } catch (_) {
      return const [];
    }
  }
}
