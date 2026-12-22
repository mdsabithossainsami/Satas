// Apps that start with Windows, and turning each one on or off (the same switch Task Manager uses).
import 'dart:convert';

import 'elevate.dart';
import 'ps.dart';

class StartupApp {
  final String name, command, place; // place: user, pc, pc32, folder, folderAll
  final bool on;
  const StartupApp(this.name, this.command, this.place, this.on);

  /// Started for every account: changing it needs the admin question.
  bool get needsAdmin => place != 'user' && place != 'folder';
}

const _approved = r'''
$ap = @{
  user = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run'
  pc = 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run'
  pc32 = 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run32'
  folder = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\StartupFolder'
  folderAll = 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\StartupFolder'
}
''';

Future<List<StartupApp>> startupApps() async {
  final l = listOf(await psJson('''
$_approved
''' r'''
function State($place, $name) { $k = Get-Item $ap[$place] -ErrorAction SilentlyContinue; $v = if ($k) { $k.GetValue($name) }; -not ($v -is [byte[]] -and $v.Length -gt 0 -and ($v[0] -band 1)) }
$runs = [ordered]@{ user = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'; pc = 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Run'; pc32 = 'HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Run' }
$out = @(
  foreach ($p in $runs.Keys) { $k = Get-Item $runs[$p] -ErrorAction SilentlyContinue; if ($k) { foreach ($n in $k.GetValueNames()) { if ($n) { [pscustomobject]@{ name = $n; cmd = "$($k.GetValue($n))"; place = $p; on = State $p $n } } } } }
  foreach ($p in 'folder', 'folderAll') { $d = [Environment]::GetFolderPath($(if ($p -eq 'folder') { 'Startup' } else { 'CommonStartup' })); Get-ChildItem $d -File | Where-Object Name -ne 'desktop.ini' | ForEach-Object { [pscustomobject]@{ name = $_.Name; cmd = $_.FullName; place = $p; on = State $p $_.Name } } }
)
'''));
  return [for (final e in l) StartupApp('${e['name']}', '${e['cmd']}', '${e['place']}', e['on'] == true)]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
}

/// Returns null when it worked, or what went wrong.
Future<String?> setStartup(StartupApp a, bool on) async {
  // The name travels as base64, so quotes or $ in it can never run as code.
  final body = '''
$_approved
\$n = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('${base64.encode(utf8.encode(a.name))}'))
\$k = \$ap['${a.place}']
if (-not (Test-Path \$k)) { New-Item \$k -Force | Out-Null }
\$v = New-Object byte[] 12
${on ? r'$v[0] = 2' : r'$v[0] = 3; [BitConverter]::GetBytes([DateTime]::Now.ToFileTime()).CopyTo($v, 4)'}
New-ItemProperty -Path \$k -Name \$n -PropertyType Binary -Value \$v -Force -ErrorAction Stop | Out-Null
''';
  if (a.needsAdmin) {
    final r = await runAdmin(body);
    return r.$1 ? null : r.$2;
  }
  final r = await psJson("$body\n\$out = 'ok'");
  return r == 'ok' ? null : 'Windows did not save the change.';
}
