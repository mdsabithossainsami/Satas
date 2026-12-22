import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

/// Windows' own PowerShell by its full path, so nothing else with that name can take its place.
String get _powershell => '${Platform.environment['SystemRoot'] ?? r'C:\Windows'}\\System32\\WindowsPowerShell\\v1.0\\powershell.exe';

/// Exit code of an admin PowerShell that found another script than the one Satas wrote.
const _changed = 87;

/// A text as a PowerShell string. PowerShell takes the curly quotes for a quote too.
String psQuote(String s) => "'${s.replaceAllMapped(RegExp('[\'\u2018\u2019\u201a\u201b]'), (m) => '${m[0]}${m[0]}')}'";

/// What the admin PowerShell is told to do: read the script once, check that it is exactly [script], and run what was
/// read. The file is in a folder every program of this user can write to, so without this check another program could
/// swap it while Windows asks "Yes / No", and would then run as admin. PowerShell's modules come only from Windows' own
/// folder for the same reason.
/// One line without double quotes, and short: Windows' admin question takes about 2000 characters.
String checkedCommand(String path, List<int> script, Map<String, String> args) => [
      "\$ErrorActionPreference = 'Stop'",
      "\$env:PSModulePath = [IO.Path]::Combine(\$PSHOME, 'Modules')",
      '\$b = [IO.File]::ReadAllBytes(${psQuote(path)})',
      "\$h = [BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash(\$b)).Replace('-', '')",
      "if (\$h -ne '${sha256.convert(script).toString().toUpperCase()}') { exit $_changed }",
      '& ([ScriptBlock]::Create([Text.Encoding]::UTF8.GetString(\$b)))${[for (final a in args.entries) ' -${a.key} ${psQuote(a.value)}'].join()}',
    ].join('; ');

/// What the normal PowerShell is told to do: ask Windows to run [cmd] as admin, wait, and pass on "it was changed".
String elevateCommand(String cmd) =>
    "\$p = Start-Process -FilePath ${psQuote(_powershell)} -Verb RunAs -Wait -PassThru -WindowStyle Hidden "
    "-ArgumentList ${psQuote('-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -Command "$cmd"')} -ErrorAction Stop; "
    'if (\$p.ExitCode -eq $_changed) { exit $_changed }';

/// Saves [script] as [file] and runs it as admin with [args]. Returns null when Windows started it and it was the right
/// script, else what went wrong. What the script itself says is up to the script.
Future<String?> startAdmin(File file, String script, Map<String, String> args, {Duration? timeout}) async {
  final bytes = utf8.encode(script);
  file.writeAsBytesSync(bytes, flush: true);
  final cmd = checkedCommand(file.path, bytes, args);
  if (cmd.contains('"')) return 'A name with a double quote in it cannot be used here.';
  final run = Process.run(_powershell, ['-NoProfile', '-Command', elevateCommand(cmd)]);
  final r = await (timeout == null ? run : run.timeout(timeout));
  if (r.exitCode == _changed) return 'Another program changed the script on the way. Nothing was run. Scan this PC for viruses.';
  return r.exitCode == 0 ? null : 'Windows did not allow it (the admin question was closed).';
}

/// Runs a PowerShell script as admin. Windows shows its own "Yes / No" question (UAC);
/// Satas never answers it. Whatever the script writes with Write-Output comes back as text.
/// Returns (worked, text). worked = false when the question was closed or the script failed.
Future<(bool, String)> runAdmin(String body, {Duration timeout = const Duration(minutes: 10)}) async {
  final dir = Directory.systemTemp.createTempSync('satas_admin');
  final out = File('${dir.path}\\out.txt');
  final done = File('${dir.path}\\done.txt');
  try {
    final err = await startAdmin(File('${dir.path}\\run.ps1'), adminScript(body), {'out': out.path, 'done': done.path}, timeout: timeout);
    if (err != null) return (false, err);
    final text = out.existsSync() ? out.readAsStringSync().trim() : '';
    if (!done.existsSync()) return (false, text.isEmpty ? 'Windows did not allow it (the admin question was closed).' : text);
    return (done.readAsStringSync().trim() == 'ok', text);
  } catch (e) {
    return (false, '$e');
  } finally {
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
  }
}

/// [body], with everything it says written to one file and "ok" or "fail" to another.
String adminScript(String body) => '''
param([string]\$out, [string]\$done)
\$ErrorActionPreference = 'Continue'
try {
  & {
$body
  } *>&1 | Out-String -Width 400 | Set-Content -Encoding UTF8 \$out
  'ok' | Set-Content \$done
} catch { ('error: ' + \$_.Exception.Message) | Set-Content -Encoding UTF8 \$out; 'fail' | Set-Content \$done }
''';

/// Runs a PowerShell script without admin and returns its text output.
Future<String> runPs(String body, {Duration timeout = const Duration(seconds: 60)}) async {
  final r = await Process.run('powershell', ['-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-Command', body]).timeout(timeout);
  return '${r.stdout}${r.stderr}'.trim();
}
