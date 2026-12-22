// Connects the user's own copy of LibreHardwareMonitor: the only way to the real processor temperature, because
// Windows gives it to nobody without a driver. Satas downloads nothing; it only finds and sets up what is there.
import 'dart:io';

import 'elevate.dart';

/// The program's folder: installed by Satas, or where the user unpacked it.
Future<String?> findLhm() async {
  const exe = 'LibreHardwareMonitor.exe';
  final home = Platform.environment['USERPROFILE'] ?? '';
  final pf = Platform.environment['ProgramFiles'] ?? r'C:\Program Files';
  for (final d in ['$pf\\LibreHardwareMonitor', for (final x in ['Downloads', 'Desktop', 'Documents']) '$home\\$x\\LibreHardwareMonitor']) {
    if (File('$d\\$exe').existsSync()) return d;
  }
  for (final x in ['Downloads', 'Desktop', 'Documents']) {
    try {
      for (final d in Directory('$home\\$x').listSync().whereType<Directory>()) {
        if (File('${d.path}\\$exe').existsSync()) return d.path;
        if (!d.path.toLowerCase().contains('hardware')) continue;
        for (final e in d.listSync().whereType<Directory>()) {
          if (File('${e.path}\\$exe').existsSync()) return e.path;
        }
      }
    } catch (_) {}
  }
  return null;
}

/// Turns on its web server, lets it start hidden, and starts it. The program answers on every address of the PC
/// (it ignores listenerIp 127.0.0.1), so a firewall rule keeps other devices out. With [always] also
/// at every sign-in. Windows asks once for admin. Returns null when done, or why it did not work.
Future<String?> connectLhm(String from, {required bool always}) async {
  String q(String s) => "'${s.replaceAll("'", "''")}'";
  final (ok, text) = await runAdmin('''
\$ErrorActionPreference = 'Stop'
\$from = ${q(from)}
\$to = Join-Path \$env:ProgramFiles 'LibreHardwareMonitor'
\$running = @(Get-Process LibreHardwareMonitor -ErrorAction SilentlyContinue)
foreach (\$p in \$running) { \$null = \$p.CloseMainWindow() }
if (\$running) { \$running | Wait-Process -Timeout 6 -ErrorAction SilentlyContinue }
Get-Process LibreHardwareMonitor -ErrorAction SilentlyContinue | Stop-Process -Force
Start-Sleep -Milliseconds 800
# Program Files: only an admin can change the file that will run as admin at every sign-in.
if (\$from -ne \$to) {
  New-Item -ItemType Directory -Force \$to | Out-Null
  Copy-Item (Join-Path \$from '*') \$to -Recurse -Force
}
Get-ChildItem \$to -Recurse -File | Unblock-File
\$cfg = Join-Path \$to 'LibreHardwareMonitor.config'
[xml]\$x = '<?xml version="1.0" encoding="utf-8"?><configuration><appSettings></appSettings></configuration>'
if (Test-Path \$cfg) { try { [xml]\$x = Get-Content \$cfg -Raw } catch {} }
\$app = \$x.SelectSingleNode('/configuration/appSettings')
foreach (\$kv in @(@('runWebServerMenuItem','true'), @('listenerIp','127.0.0.1'), @('listenerPort','8085'), @('startMinMenuItem','true'), @('minTrayMenuItem','true'), @('minCloseMenuItem','true'))) {
  \$n = \$app.SelectSingleNode("add[@key='\$(\$kv[0])']")
  if (-not \$n) { \$n = \$x.CreateElement('add'); \$n.SetAttribute('key', \$kv[0]); \$null = \$app.AppendChild(\$n) }
  \$n.SetAttribute('value', \$kv[1])
}
\$x.Save(\$cfg)
\$rule = 'Satas temperature helper: this PC only'
Get-NetFirewallRule -DisplayName \$rule -ErrorAction SilentlyContinue | Remove-NetFirewallRule
New-NetFirewallRule -DisplayName \$rule -Direction Inbound -Protocol TCP -LocalPort 8085 -Action Block -Profile Any | Out-Null
\$exe = Join-Path \$to 'LibreHardwareMonitor.exe'
\$name = 'Satas temperature helper'
if (${always ? r'$true' : r'$false'}) {
  \$who = [Security.Principal.WindowsIdentity]::GetCurrent().Name
  \$a = New-ScheduledTaskAction -Execute \$exe -WorkingDirectory \$to
  \$t = New-ScheduledTaskTrigger -AtLogOn -User \$who
  \$s = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit ([TimeSpan]::Zero)
  \$pr = New-ScheduledTaskPrincipal -UserId \$who -LogonType Interactive -RunLevel Highest
  Register-ScheduledTask -TaskName \$name -Action \$a -Trigger \$t -Settings \$s -Principal \$pr -Force | Out-Null
  Start-ScheduledTask -TaskName \$name
} else { Start-Process \$exe -WorkingDirectory \$to }
''');
  if (!ok) return text.isEmpty ? 'It did not finish.' : text;
  // give it time to open its sensors
  final c = HttpClient()..connectionTimeout = const Duration(seconds: 1);
  try {
    for (var i = 0; i < 25; i++) {
      await Future<void>.delayed(const Duration(seconds: 1));
      try {
        final r = await (await c.getUrl(Uri.parse('http://127.0.0.1:8085/data.json'))).close().timeout(const Duration(seconds: 2));
        await r.drain<void>();
        if (r.statusCode == 200) return null;
      } catch (_) {}
    }
  } finally {
    c.close(force: true);
  }
  return 'It runs, but does not answer yet. Open it from the tray and check Options > Remote web server > Run.';
}
