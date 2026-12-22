import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';

import '../../core/store.dart';
import '../alerts.dart';
import '../elevate.dart';
import '../ps.dart';
import 'tools.dart';

// Everything here only reads this PC. Nothing is sent anywhere.

// ---------------------------------------------------------------- processes + connections

const _procPs = r'''
$sig = @{}
function S($p) {
  if (-not $p) { return '' }
  if ($sig.ContainsKey($p)) { return $sig[$p] }
  $s = Get-AuthenticodeSignature -LiteralPath $p -ErrorAction SilentlyContinue
  $v = if ($s.Status -eq 'Valid') { 'ok:' + ($s.SignerCertificate.Subject -replace '^CN="?([^,"]+).*$','$1') } elseif ($s) { "$($s.Status)" } else { 'unknown' }
  $sig[$p] = $v; $v
}
$procs = @(Get-CimInstance Win32_Process | ForEach-Object {
  @{ pid = [int]$_.ProcessId; ppid = [int]$_.ParentProcessId; name = $_.Name; path = $_.ExecutablePath; sig = (S $_.ExecutablePath)
     cmd = if ($_.CommandLine) { $_.CommandLine.Substring(0, [Math]::Min(400, $_.CommandLine.Length)) } else { '' }
     start = if ($_.CreationDate) { $_.CreationDate.ToString('o') } else { $null } } })
$tcp = @(Get-NetTCPConnection -State Established, Listen, SynSent -ErrorAction SilentlyContinue | ForEach-Object {
  @{ pid = [int]$_.OwningProcess; state = "$($_.State)"; la = $_.LocalAddress; lp = [int]$_.LocalPort; ra = $_.RemoteAddress; rp = [int]$_.RemotePort; proto = 'TCP' } })
$udp = @(Get-NetUDPEndpoint -ErrorAction SilentlyContinue | Where-Object { $_.LocalAddress -in '0.0.0.0','::' } | ForEach-Object {
  @{ pid = [int]$_.OwningProcess; state = 'Listen'; la = $_.LocalAddress; lp = [int]$_.LocalPort; ra = ''; rp = 0; proto = 'UDP' } })
$out = @{ procs = $procs; conns = $tcp + $udp }
''';

class Proc {
  final int pid, ppid;
  final String name, path, cmd, sig;
  final DateTime? start;
  final List<String> flags = [];
  int level = 0; // 0 fine, 1 look at it, 2 suspicious
  Proc(Map<String, dynamic> m)
      : pid = (m['pid'] as num?)?.toInt() ?? 0,
        ppid = (m['ppid'] as num?)?.toInt() ?? 0,
        name = '${m['name'] ?? ''}',
        path = '${m['path'] ?? ''}',
        cmd = '${m['cmd'] ?? ''}',
        sig = '${m['sig'] ?? ''}',
        start = DateTime.tryParse('${m['start']}')?.toLocal();
  bool get signed => sig.startsWith('ok:');
  String get signer => signed ? sig.substring(3) : (sig.isEmpty ? 'No file path (system)' : 'Not signed ($sig)');
  Map<String, dynamic> toJson() => {'pid': pid, 'ppid': ppid, 'name': name, 'path': path, 'cmd': cmd, 'sig': sig, 'start': start?.toIso8601String()};
}

class Conn {
  final int pid, lp, rp;
  final String state, la, ra, proto;
  Conn(Map<String, dynamic> m)
      : pid = (m['pid'] as num?)?.toInt() ?? 0,
        lp = (m['lp'] as num?)?.toInt() ?? 0,
        rp = (m['rp'] as num?)?.toInt() ?? 0,
        state = '${m['state'] ?? ''}',
        la = '${m['la'] ?? ''}',
        ra = '${m['ra'] ?? ''}',
        proto = '${m['proto'] ?? 'TCP'}';
  bool get listening => state == 'Listen';
  bool get open => la == '0.0.0.0' || la == '::';
  bool get local => ra.startsWith('127.') || ra == '::1';
  Map<String, dynamic> toJson() => {'pid': pid, 'lp': lp, 'rp': rp, 'state': state, 'la': la, 'ra': ra, 'proto': proto};
}

const _systemNames = {
  'svchost.exe', 'lsass.exe', 'csrss.exe', 'winlogon.exe', 'services.exe', 'smss.exe', 'wininit.exe', 'spoolsv.exe', 'taskhostw.exe', 'dllhost.exe', //
  'conhost.exe', 'lsaiso.exe', 'fontdrvhost.exe', 'dwm.exe', 'sihost.exe', 'ctfmon.exe', 'runtimebroker.exe', 'searchindexer.exe', 'explorer.exe', 'rundll32.exe',
};
const _lolbins = {'powershell.exe', 'pwsh.exe', 'cmd.exe', 'mshta.exe', 'rundll32.exe', 'regsvr32.exe', 'certutil.exe', 'bitsadmin.exe', 'wscript.exe', 'cscript.exe', 'msbuild.exe', 'installutil.exe'};
const badPorts = {4444: 'Metasploit default', 1337: 'often used by hacking tools', 31337: '"elite" backdoor port', 6667: 'IRC (old botnets)', 6666: 'IRC', 5555: 'Android debug', 12345: 'NetBus trojan', 9001: 'Tor relay', 9050: 'Tor', 3389: 'Remote Desktop', 5900: 'VNC remote control', 23: 'Telnet (no encryption)'};

int _dist(String a, String b) {
  if ((a.length - b.length).abs() > 1) return 9;
  final d = List.generate(a.length + 1, (i) => List.filled(b.length + 1, 0));
  for (var i = 0; i <= a.length; i++) {
    d[i][0] = i;
  }
  for (var j = 0; j <= b.length; j++) {
    d[0][j] = j;
  }
  for (var i = 1; i <= a.length; i++) {
    for (var j = 1; j <= b.length; j++) {
      d[i][j] = [d[i - 1][j] + 1, d[i][j - 1] + 1, d[i - 1][j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1)].reduce(min);
    }
  }
  return d[a.length][b.length];
}

/// Marks what looks odd: system names in the wrong folder, look-alike names, unsigned programs,
/// programs running from Temp/Downloads, scripting tools talking to the internet, known bad ports.
void flagProcs(List<Proc> ps, List<Conn> cs) {
  final win = (Platform.environment['SystemRoot'] ?? r'C:\Windows').toLowerCase();
  final byPid = <int, List<Conn>>{};
  for (final c in cs) {
    byPid.putIfAbsent(c.pid, () => []).add(c);
  }
  final names = {for (final p in ps) p.pid: p.name.toLowerCase()};
  for (final p in ps) {
    // Satas itself and the helpers it starts are known; don't alarm about them.
    if (p.pid == pid || names[p.ppid] == 'satas.exe' && p.name.toLowerCase() != 'satas.exe') continue;
    final n = p.name.toLowerCase(), path = p.path.toLowerCase().replaceFirst(RegExp(r'^\\\\[?.]\\'), '');
    void f(String why, int lvl) {
      p.flags.add(why);
      p.level = max(p.level, lvl);
    }

    if (_systemNames.contains(n) && path.isNotEmpty && !path.startsWith(win)) f('Has a Windows name but runs from outside the Windows folder', 2);
    for (final s in _systemNames) {
      if (n != s && _dist(n, s) == 1 && n.length > 6) f('Name looks like "$s" but is spelled differently', 2);
    }
    if (RegExp(r'\\(temp|downloads|users\\public|\$recycle\.bin)\\').hasMatch(path) || RegExp(r'\\appdata\\local\\temp\\').hasMatch(path)) {
      f('Runs from a Temp / Downloads / Public folder', 1);
    }
    if (path.isNotEmpty && !p.signed && !(n == 'satas.exe' && (path == Platform.resolvedExecutable.toLowerCase() || path.endsWith(r'\satas\satas.exe')))) f('Not signed by its maker', 1);
    final net = (byPid[p.pid] ?? []).where((c) => !c.listening && !c.local && c.ra.isNotEmpty).toList();
    if (_lolbins.contains(n) && net.isNotEmpty) f('A Windows scripting tool that is talking to the internet (attackers use these)', 2);
    if (net.isNotEmpty && path.isNotEmpty && !p.signed) f('Unsigned and talking to the internet', 2);
    for (final c in net) {
      if (badPorts.containsKey(c.rp) && c.rp != 3389) f('Connected to port ${c.rp} (${badPorts[c.rp]})', 2);
    }
    if (n == 'powershell.exe' && RegExp(r'-e(nc|ncodedcommand)?\s|downloadstring|iex|frombase64', caseSensitive: false).hasMatch(p.cmd) && !p.cmd.contains('satas')) {
      f('PowerShell started with hidden/encoded commands', 1);
    }
  }
}

Future<(List<Proc>, List<Conn>)> readProcs() async {
  final j = await psJson(_procPs, timeout: const Duration(seconds: 120));
  if (j is! Map) throw Exception('Could not read the running programs.');
  final ps = [for (final m in listOf(j['procs'])) Proc(m)];
  final cs = [for (final m in listOf(j['conns'])) Conn(m)];
  flagProcs(ps, cs);
  return (ps, cs);
}

/// Address kind for a remote IP, in plain words.
String ipKind(String ip) {
  if (ip.startsWith('127.') || ip == '::1') return 'this PC';
  if (RegExp(r'^(10\.|192\.168\.|172\.(1[6-9]|2\d|3[01])\.|169\.254\.|fe80:|fd)').hasMatch(ip)) return 'your network';
  return 'internet';
}

// ---------------------------------------------------------------- things that start by themselves

const _persistPs = r'''
$items = @()
foreach ($r in 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run','HKCU:\Software\Microsoft\Windows\CurrentVersion\RunOnce','HKLM:\Software\Microsoft\Windows\CurrentVersion\Run','HKLM:\Software\Microsoft\Windows\CurrentVersion\RunOnce','HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Run') {
  $p = Get-ItemProperty $r -ErrorAction SilentlyContinue
  if ($p) { foreach ($n in $p.PSObject.Properties) { if ($n.Name -notlike 'PS*') { $items += @{ kind = 'Starts at sign-in'; name = $n.Name; cmd = "$($n.Value)"; where = ($r -replace 'HKCU:','You:' -replace 'HKLM:','All users:') } } } }
}
foreach ($f in [Environment]::GetFolderPath('Startup'), [Environment]::GetFolderPath('CommonStartup')) {
  Get-ChildItem $f -File -ErrorAction SilentlyContinue | Where-Object Name -ne 'desktop.ini' | ForEach-Object {
    $t = $_.FullName; if ($_.Extension -eq '.lnk') { try { $t = (New-Object -ComObject WScript.Shell).CreateShortcut($_.FullName).TargetPath } catch {} }
    $items += @{ kind = 'Startup folder'; name = $_.BaseName; cmd = $t; where = $f } }
}
Get-CimInstance Win32_Service | Where-Object { $_.StartMode -eq 'Auto' -and $_.PathName -and $_.PathName -notmatch 'svchost\.exe' } | ForEach-Object {
  $items += @{ kind = 'Service'; name = $_.DisplayName; cmd = $_.PathName; where = "$($_.State)" } }
Get-ScheduledTask -ErrorAction SilentlyContinue | Where-Object { $_.TaskPath -notlike '\Microsoft\*' -and $_.State -ne 'Disabled' } | ForEach-Object {
  $a = $_.Actions | Select-Object -First 1
  $items += @{ kind = 'Scheduled task'; name = $_.TaskName; cmd = "$($a.Execute) $($a.Arguments)".Trim(); where = $_.TaskPath } }
Get-CimInstance -Namespace root\subscription -ClassName __EventConsumer -ErrorAction SilentlyContinue | ForEach-Object {
  $items += @{ kind = 'WMI trigger'; name = $_.Name; cmd = "$($_.CommandLineTemplate)$($_.ScriptText)"; where = 'root\subscription' } }
$w = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon'
if ($w.Shell -and $w.Shell -ne 'explorer.exe') { $items += @{ kind = 'Sign-in hijack'; name = 'Winlogon Shell'; cmd = $w.Shell; where = 'Winlogon' } }
if ($w.Userinit -and $w.Userinit.TrimEnd(',').ToLower() -ne 'c:\windows\system32\userinit.exe') { $items += @{ kind = 'Sign-in hijack'; name = 'Winlogon Userinit'; cmd = $w.Userinit; where = 'Winlogon' } }
Get-ChildItem 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Image File Execution Options' -ErrorAction SilentlyContinue | ForEach-Object {
  $d = (Get-ItemProperty $_.PSPath).Debugger; if ($d) { $items += @{ kind = 'Program hijack'; name = $_.PSChildName; cmd = $d; where = 'Image File Execution Options' } } }
$sig = @{}
foreach ($i in $items) {
  $c = "$($i.cmd)".Trim(); $f = $null
  if ($c -match '^"([^"]+)"') { $f = $Matches[1] } elseif ($c -match '^(.+?\.(exe|dll|bat|cmd|ps1|vbs|js))\b') { $f = $Matches[1] } else { $f = ($c -split ' ')[0] }
  $f = [Environment]::ExpandEnvironmentVariables($f)
  if ($f -and -not (Test-Path $f) -and (Test-Path "$env:SystemRoot\System32\$f")) { $f = "$env:SystemRoot\System32\$f" }
  $i.file = $f; $i.exists = [bool]($f -and (Test-Path -LiteralPath $f -ErrorAction SilentlyContinue))
  if ($i.exists) {
    if (-not $sig.ContainsKey($f)) { $s = Get-AuthenticodeSignature -LiteralPath $f -ErrorAction SilentlyContinue; $sig[$f] = if ($s.Status -eq 'Valid') { 'ok:' + ($s.SignerCertificate.Subject -replace '^CN="?([^,"]+).*$','$1') } else { "$($s.Status)" } }
    $i.sig = $sig[$f]
  } else { $i.sig = 'missing' }
}
$out = $items
''';

Future<List<Map<String, dynamic>>> readPersistence() async => listOf(await psJson(_persistPs, timeout: const Duration(seconds: 120)));

/// 0 fine, 1 look, 2 suspicious.
int persistLevel(Map<String, dynamic> i) {
  final sig = '${i['sig']}', f = '${i['file']}'.toLowerCase(), kind = '${i['kind']}';
  // Built into Windows / our own entries.
  if (kind == 'WMI trigger' && '${i['name']}' == 'SCM Event Log Consumer') return 0;
  if (f.endsWith(r'\satas.exe') && '${i['name']}'.startsWith('Satas')) return 0;
  if (kind.contains('hijack') || kind == 'WMI trigger') return 2;
  if (RegExp(r'\\(temp|downloads|users\\public)\\').hasMatch(f) || f.contains(r'\appdata\local\temp\')) return 2;
  if (RegExp(r'(powershell|mshta|wscript|cscript|rundll32|regsvr32)', caseSensitive: false).hasMatch(f) &&
      RegExp(r'(http|-enc|frombase64|\.vbs|\.js|\.hta)', caseSensitive: false).hasMatch('${i['cmd']}')) {
    return 2;
  }
  if (!sig.startsWith('ok:')) return 1;
  return 0;
}

bool isMicrosoft(Map<String, dynamic> i) => '${i['sig']}'.startsWith('ok:Microsoft');

// ---------------------------------------------------------------- event timeline

const _eventsPs = r'''
$since = (Get-Date).AddDays(-30)
$q = @(
  @{ LogName = 'System'; Id = 7045; what = 'New service installed'; lvl = 1 },
  @{ LogName = 'System'; Id = 104; what = 'A Windows log was cleared'; lvl = 2 },
  @{ LogName = 'Microsoft-Windows-Windows Defender/Operational'; Id = 1116, 1117; what = 'Defender found a threat'; lvl = 2 },
  @{ LogName = 'Microsoft-Windows-Windows Defender/Operational'; Id = 5001; what = 'Real-time protection was turned off'; lvl = 2 },
  @{ LogName = 'Microsoft-Windows-Windows Defender/Operational'; Id = 5007; what = 'Defender settings changed'; lvl = 0 },
  @{ LogName = 'Microsoft-Windows-PowerShell/Operational'; Id = 4104; Level = 3; what = 'Suspicious PowerShell script'; lvl = 2 },
  @{ LogName = 'Microsoft-Windows-TaskScheduler/Operational'; Id = 106; what = 'New scheduled task'; lvl = 1 },
  @{ LogName = 'Microsoft-Windows-TerminalServices-RemoteConnectionManager/Operational'; Id = 1149; what = 'Remote Desktop sign-in'; lvl = 2 },
  @{ LogName = 'Microsoft-Windows-Windows Firewall With Advanced Security/Firewall'; Id = 2003, 2097; what = 'Firewall setting changed'; lvl = 0 }
)
$out = @()
foreach ($x in $q) {
  $f = @{ LogName = $x.LogName; Id = $x.Id; StartTime = $since }; if ($x.Level) { $f.Level = $x.Level }
  try { Get-WinEvent -FilterHashtable $f -MaxEvents 80 -ErrorAction Stop | ForEach-Object {
    $m = "$($_.Message)"; $m = $m.Substring(0, [Math]::Min(600, $m.Length))
    $out += @{ t = $_.TimeCreated.ToString('o'); id = $_.Id; what = $x.what; lvl = $x.lvl; msg = $m } } } catch {}
}
''';

// Security log needs admin; runs only when the user presses the button.
const _securityPs = r'''
$since = (Get-Date).AddDays(-30)
$names = @{ 4625 = 'Wrong password sign-in'; 4720 = 'New user account created'; 4732 = 'Someone was added to a group'; 1102 = 'Security log was cleared'; 4740 = 'Account locked out'; 4624 = 'Remote / network sign-in' }
$all = @()
try { Get-WinEvent -FilterHashtable @{ LogName = 'Security'; Id = 4625, 4720, 4732, 1102, 4740; StartTime = $since } -MaxEvents 300 -ErrorAction Stop | ForEach-Object {
  $m = "$($_.Message)"; $all += @{ t = $_.TimeCreated.ToString('o'); id = $_.Id; what = $names[$_.Id]; lvl = $(if ($_.Id -eq 4625 -or $_.Id -eq 4740) { 1 } else { 2 }); msg = $m.Substring(0, [Math]::Min(600, $m.Length)) } } } catch {}
try { Get-WinEvent -FilterHashtable @{ LogName = 'Security'; Id = 4624; StartTime = $since } -MaxEvents 3000 -ErrorAction Stop | Where-Object { $_.Properties[8].Value -in 3, 10 -and "$($_.Properties[18].Value)" -notin '-', '::1', '127.0.0.1', '' } | Select-Object -First 100 | ForEach-Object {
  $all += @{ t = $_.TimeCreated.ToString('o'); id = 4624; what = $(if ($_.Properties[8].Value -eq 10) { 'Remote Desktop sign-in' } else { 'Network sign-in' }); lvl = 1; msg = "User: $($_.Properties[5].Value)  From: $($_.Properties[18].Value)" } } } catch {}
Write-Output ('JSON:' + ($all | ConvertTo-Json -Depth 3 -Compress))
''';

Future<List<Map<String, dynamic>>> readEvents() async => listOf(await psJson(_eventsPs, timeout: const Duration(seconds: 120)));

Future<(bool, List<Map<String, dynamic>>, String)> readSecurityLog() async {
  final r = await runAdmin(_securityPs);
  final i = r.$2.indexOf('JSON:');
  if (i < 0) return (false, <Map<String, dynamic>>[], r.$2);
  try {
    final s = r.$2.substring(i + 5).replaceAll(RegExp(r'\s*\n\s*'), '');
    return (true, s.isEmpty ? <Map<String, dynamic>>[] : listOf(jsonDecode(s)), '');
  } catch (e) {
    return (false, <Map<String, dynamic>>[], '$e');
  }
}

// ---------------------------------------------------------------- USB history

const _usbPs = r'''
$out = @(Get-PnpDevice -ErrorAction SilentlyContinue | Where-Object { $_.InstanceId -like 'USBSTOR\*' -or $_.Class -in 'WPD', 'Image', 'Camera' -and $_.InstanceId -like '*USB*' } | ForEach-Object {
  $p = Get-PnpDeviceProperty -InstanceId $_.InstanceId -KeyName DEVPKEY_Device_LastArrivalDate, DEVPKEY_Device_FirstInstallDate -ErrorAction SilentlyContinue
  $last = ($p | Where-Object KeyName -eq 'DEVPKEY_Device_LastArrivalDate').Data; $first = ($p | Where-Object KeyName -eq 'DEVPKEY_Device_FirstInstallDate').Data
  @{ name = $_.FriendlyName; kind = "$($_.Class)"; id = $_.InstanceId; now = ($_.Status -eq 'OK'); first = $(if ($first) { $first.ToString('o') }); last = $(if ($last) { $last.ToString('o') }) } })
''';

Future<List<Map<String, dynamic>>> readUsb() async => listOf(await psJson(_usbPs, timeout: const Duration(seconds: 90)));

// ---------------------------------------------------------------- trust (certificates, hosts, proxy)

const _trustPs = r'''
$roots = @(Get-ChildItem Cert:\CurrentUser\Root, Cert:\LocalMachine\Root -ErrorAction SilentlyContinue | ForEach-Object {
  @{ store = $(if ($_.PSParentPath -like '*CurrentUser*') { 'You' } else { 'All users' }); subject = $_.Subject; issuer = $_.Issuer; from = $_.NotBefore.ToString('o'); to = $_.NotAfter.ToString('o'); thumb = $_.Thumbprint } })
$hosts = @(Get-Content "$env:SystemRoot\System32\drivers\etc\hosts" -ErrorAction SilentlyContinue | Where-Object { $_.Trim() -and -not $_.Trim().StartsWith('#') })
$i = Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings'
$out = @{ roots = $roots; hosts = $hosts; proxyOn = [bool]$i.ProxyEnable; proxy = $i.ProxyServer; pac = $i.AutoConfigURL; winhttp = ((netsh winhttp show proxy) -join ' ') }
''';

Future<Map<String, dynamic>> readTrust() async => ((await psJson(_trustPs, timeout: const Duration(seconds: 60))) as Map).cast<String, dynamic>();

final _mitm = RegExp(r'fiddler|charles|mitmproxy|portswigger|burp|superfish|edellroot|komodia|privdog|netfilter|zscaler|netskope|fortinet|sophos|kaspersky|eset|avast|avg|bitdefender|norton|mcafee|umbrella|proxy|do_not_trust',
    caseSensitive: false);

/// Why a root certificate is worth a look, or null.
String? rootNote(Map<String, dynamic> r) {
  final s = '${r['subject']}';
  if (_mitm.hasMatch(s)) return 'Can read inside your HTTPS traffic (antivirus, school/work filter or a debugging proxy). Fine only if you put it there.';
  final from = DateTime.tryParse('${r['from']}');
  if (r['store'] == 'You') return 'Added only for your account; Windows itself puts very few here.';
  if (from != null && DateTime.now().difference(from).inDays < 120) return 'Made recently (${from.toLocal().toString().substring(0, 10)}).';
  return null;
}

// ---------------------------------------------------------------- honeypot (bait) files

Directory get cyberDir => Directory('${dataDir.path}\\cyber')..createSync(recursive: true);

List<Map<String, dynamic>> baitFiles() => ((Store.jsonOf('bait_files') as List?) ?? []).whereType<Map>().map((e) => e.cast<String, dynamic>()).toList();

String _sha(File f) => sha256.convert(f.readAsBytesSync()).toString();

/// Puts tempting-looking fake files where ransomware and snoops look first.
List<String> placeBait() {
  final home = Platform.environment['USERPROFILE'] ?? '';
  final spots = {
    '$home\\Documents\\Passwords backup.txt': 'Gmail password: Example#2024\nFacebook: same as Gmail\nBank PIN: 4417\nWi-Fi: Home_5G  /  example1234\n',
    '$home\\Desktop\\bank details.txt': 'Account: 0000 1234 5678 000\nBranch: Main\nInternet banking user: example.user\nPass: Example@1988\n',
    '$home\\Pictures\\private\\IMG_0417.txt': 'Private photos moved to cloud. Login password: Example@1988\n',
  };
  final made = <Map<String, dynamic>>[];
  for (final e in spots.entries) {
    try {
      final f = File(e.key);
      f.parent.createSync(recursive: true);
      if (!f.existsSync()) f.writeAsStringSync('${e.value}\n(Satas bait file: everything here is fake.)\n');
      made.add({'path': f.path, 'sha': _sha(f), 'at': DateTime.now().toIso8601String()});
    } catch (_) {}
  }
  Store.setJson('bait_files', made);
  return [for (final m in made) '${m['path']}'];
}

void removeBait() {
  for (final b in baitFiles()) {
    try {
      final f = File('${b['path']}');
      if (f.existsSync() && f.readAsStringSync().contains('Satas bait file')) f.deleteSync();
      final dir = f.parent;
      if (dir.path.endsWith('\\private') && dir.listSync().isEmpty) dir.deleteSync();
    } catch (_) {}
  }
  Store.put('bait_files', null);
}

/// Returns what happened to each bait file that is no longer the same.
List<String> checkBait() {
  final bad = <String>[];
  for (final b in baitFiles()) {
    final f = File('${b['path']}');
    if (!f.existsSync()) {
      bad.add('${f.path} was deleted or renamed');
    } else {
      try {
        if (_sha(f) != b['sha']) bad.add('${f.path} was changed');
      } catch (_) {
        bad.add('${f.path} is locked by another program');
      }
    }
  }
  return bad;
}

// ---------------------------------------------------------------- Wi-Fi guard

const _guardPs = r'''
$w = (netsh wlan show interfaces) -join "`n"
$ssid = if ($w -match '(?m)^\s*SSID\s*:\s*(.+)$') { $Matches[1].Trim() } else { '' }
$bssid = if ($w -match '(?m)^\s*(AP )?BSSID\s*:\s*(.+)$') { $Matches[2].Trim() } else { '' }
$auth = if ($w -match '(?m)^\s*Authentication\s*:\s*(.+)$') { $Matches[1].Trim() } else { '' }
$r = Get-NetRoute -DestinationPrefix '0.0.0.0/0' -ErrorAction SilentlyContinue | Sort-Object RouteMetric | Select-Object -First 1
$gw = $r.NextHop; $if = $r.InterfaceIndex
$ip = (Get-NetIPAddress -InterfaceIndex $if -AddressFamily IPv4 -ErrorAction SilentlyContinue | Select-Object -First 1)
$nb = @(Get-NetNeighbor -InterfaceIndex $if -AddressFamily IPv4 -ErrorAction SilentlyContinue | Where-Object { $_.LinkLayerAddress -and $_.LinkLayerAddress -notmatch '^(00-00-00-00-00-00|FF-FF-FF-FF-FF-FF|01-00-5E)' -and $_.State -ne 'Unreachable' -and $_.IPAddress -notmatch '^(224|239|255)\.' -and $_.IPAddress -notlike '*.255' } |
  ForEach-Object { @{ ip = $_.IPAddress; mac = $_.LinkLayerAddress; state = "$($_.State)" } })
$nets = (netsh wlan show networks mode=bssid) -join "`n"
$out = @{ ssid = $ssid; bssid = $bssid; auth = $auth; gw = $gw; me = $ip.IPAddress; prefix = $ip.PrefixLength; neigh = $nb; nets = $nets }
''';

File get _guardFile => File('${cyberDir.path}\\guard.json');

Map<String, dynamic> guardData() {
  try {
    return (jsonDecode(_guardFile.readAsStringSync()) as Map).cast<String, dynamic>();
  } catch (_) {
    return {'nets': <String, dynamic>{}, 'alerts': <dynamic>[]};
  }
}

void saveGuard(Map<String, dynamic> d) {
  try {
    final t = File('${_guardFile.path}.tmp')..writeAsStringSync(jsonEncode(d));
    t.renameSync(_guardFile.path);
  } catch (_) {}
}

bool isRandomMac(String mac) {
  final b = int.tryParse(mac.replaceAll(':', '-').split('-').first, radix: 16) ?? 0;
  return b & 2 == 2;
}

/// Wi-Fi networks around with the same name as ours but different security (a possible fake twin).
List<String> evilTwins(String nets, String ssid, String auth) {
  if (ssid.isEmpty) return [];
  final out = <String>[];
  for (final block in nets.split(RegExp(r'\n(?=SSID \d+ :)'))) {
    final name = RegExp(r'^SSID \d+ :\s*(.*)$', multiLine: true).firstMatch(block)?.group(1)?.trim();
    if (name != ssid) continue;
    final a = RegExp(r'Authentication\s*:\s*(.+)$', multiLine: true).firstMatch(block)?.group(1)?.trim() ?? '';
    if (a.isNotEmpty && auth.isNotEmpty && a.toLowerCase() != auth.toLowerCase()) out.add('"$ssid" is also on the air with "$a" security (yours uses "$auth")');
  }
  return out;
}

/// One look at the network: router hardware address, new devices, fake twins.
/// Returns new alerts (also saved and, when [notify], shown as Windows notifications).
Future<List<String>> guardTick({bool notify = true, List<Map<String, dynamic>>? extra}) async {
  final j = await psJson(_guardPs, timeout: const Duration(seconds: 60));
  if (j is! Map) return [];
  final ssid = '${j['ssid'] ?? ''}'.isEmpty ? 'Wired network' : '${j['ssid']}';
  final gw = '${j['gw'] ?? ''}';
  final neigh = [...listOf(j['neigh']), ...?extra];
  final d = guardData();
  final nets = (d['nets'] as Map? ?? {}).cast<String, dynamic>();
  final n = (nets[ssid] as Map? ?? {}).cast<String, dynamic>();
  final devices = (n['devices'] as Map? ?? {}).cast<String, dynamic>();
  // The first look, and the first full Nmap sweep of a network, only learn what is normal (no alerts).
  final first = devices.isEmpty || ((extra?.isNotEmpty ?? false) && n['swept'] != true);
  if (extra?.isNotEmpty ?? false) n['swept'] = true;
  final now = DateTime.now().toIso8601String();
  final alerts = <String>[];
  final vendors = await macVendors();

  String? gwMac;
  final macIps = <String, Set<String>>{};
  for (final e in neigh) {
    final mac = '${e['mac']}'.toUpperCase().replaceAll(':', '-');
    final ip = '${e['ip']}';
    if (mac.isEmpty || ip.isEmpty) continue;
    macIps.putIfAbsent(mac, () => {}).add(ip);
    if (ip == gw) gwMac = mac;
    final old = (devices[mac] as Map?)?.cast<String, dynamic>();
    if (old == null) {
      final v = vendorOf(mac, vendors);
      devices[mac] = {'ip': ip, 'first': now, 'last': now, 'vendor': v, 'name': e['name'] ?? ''};
      if (!first && ip != gw) alerts.add('New device on $ssid: $ip${v.isEmpty ? '' : ' ($v)'}${isRandomMac(mac) ? ', private MAC (likely a phone)' : ''}');
    } else {
      old['ip'] = ip;
      old['last'] = now;
      if ('${e['name'] ?? ''}'.isNotEmpty) old['name'] = e['name'];
    }
  }
  if (gwMac != null) {
    final known = '${n['gwMac'] ?? ''}';
    if (known.isEmpty) {
      n['gwMac'] = gwMac;
      n['gw'] = gw;
    } else if (known != gwMac && n['gw'] == gw && isRandomMac(known) && isRandomMac(gwMac)) {
      n['gwMac'] = gwMac; // a phone hotspot: it takes a new hidden address each time
    } else if (known != gwMac && n['gw'] == gw) {
      alerts.add('Router address on $ssid changed from $known to $gwMac. Someone may be pretending to be the router (ARP spoofing).');
      n['gwMacNew'] = gwMac;
    }
    final same = macIps[gwMac]!.where((ip) => ip != gw).toList();
    if (same.isNotEmpty) alerts.add('Device ${same.join(', ')} uses the router\'s hardware address $gwMac. This is how ARP spoofing looks.');
  }
  alerts.addAll(evilTwins('${j['nets'] ?? ''}', '${j['ssid'] ?? ''}', '${j['auth'] ?? ''}'));
  n['devices'] = devices;
  n['last'] = now;
  n['me'] = j['me'];
  n['prefix'] = j['prefix'];
  n['gw'] = gw;
  n['bssid'] = j['bssid'];
  n['auth'] = j['auth'];
  nets[ssid] = n;
  d['nets'] = nets;
  d['current'] = ssid;
  final log = (d['alerts'] as List? ?? []).toList();
  // Do not repeat the same alert within 6 hours.
  final fresh = alerts.where((a) => !log.any((l) => l is Map && l['text'] == a && DateTime.now().difference(DateTime.tryParse('${l['t']}') ?? DateTime(2000)).inHours < 6)).toList();
  for (final a in fresh) {
    log.insert(0, {'t': now, 'text': a, 'net': ssid});
  }
  d['alerts'] = log.take(300).toList();
  saveGuard(d);
  if (notify && fresh.isNotEmpty && Store.flagOf('guard_alerts', def: true)) {
    await showToast('Satas Wi-Fi guard', fresh.take(3).join('\n'));
  }
  return fresh;
}

/// Background run (from the screen-time tracker): every 2 minutes, plus an Nmap sweep every 20 minutes if allowed.
int _guardRuns = 0;
Future<void> guardBackground() async {
  if (!Store.flagOf('guard_on', def: true)) return;
  List<Map<String, dynamic>>? extra;
  if (_guardRuns++ % 10 == 0 && Store.flagOf('guard_nmap') && nmapExe() != null) {
    try {
      final d = guardData();
      final n = ((d['nets'] as Map?)?[d['current']] as Map?) ?? {};
      if (n['me'] != null) {
        final hosts = await nmapScan(['-sn', '-T4', '${n['me']}/${n['prefix'] ?? 24}'], timeout: const Duration(minutes: 4));
        extra = [for (final h in hosts) if (h.mac.isNotEmpty) {'ip': h.ip, 'mac': h.mac, 'name': h.name}];
      }
    } catch (_) {}
  }
  try {
    await guardTick(extra: extra);
  } catch (_) {}
  final bait = checkBait();
  if (bait.isNotEmpty) {
    final d = guardData();
    final log = (d['alerts'] as List? ?? []).toList();
    final now = DateTime.now().toIso8601String();
    final fresh = bait.where((b) => !log.any((l) => l is Map && l['text'] == 'Bait file touched: $b')).toList();
    for (final b in fresh) {
      log.insert(0, {'t': now, 'text': 'Bait file touched: $b', 'net': 'This PC'});
    }
    d['alerts'] = log.take(300).toList();
    saveGuard(d);
    if (fresh.isNotEmpty) await showToast('Satas: bait file touched!', '${fresh.join('\n')}\nRansomware or someone may be going through your files.');
  }
}
