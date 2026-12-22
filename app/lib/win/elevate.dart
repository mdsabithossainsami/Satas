import 'dart:io';

/// Runs a PowerShell script as admin. Windows shows its own "Yes / No" question (UAC);
/// Satas never answers it. Whatever the script writes with Write-Output comes back as text.
/// Returns (worked, text). worked = false when the question was closed or the script failed.
Future<(bool, String)> runAdmin(String body, {Duration timeout = const Duration(minutes: 10)}) async {
  final dir = Directory.systemTemp.createTempSync('satas_admin');
  final script = File('${dir.path}\\run.ps1');
  final out = File('${dir.path}\\out.txt');
  final done = File('${dir.path}\\done.txt');
  script.writeAsStringSync('''
param([string]\$out, [string]\$done)
\$ErrorActionPreference = 'Continue'
try {
  & {
$body
  } *>&1 | Out-String -Width 400 | Set-Content -Encoding UTF8 \$out
  'ok' | Set-Content \$done
} catch { ('error: ' + \$_.Exception.Message) | Set-Content -Encoding UTF8 \$out; 'fail' | Set-Content \$done }
''');
  final args = '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "${script.path}" -out "${out.path}" -done "${done.path}"';
  try {
    final r = await Process.run('powershell', [
      '-NoProfile',
      '-Command',
      "Start-Process powershell -Verb RunAs -Wait -WindowStyle Hidden -ArgumentList '${args.replaceAll("'", "''")}'",
    ]).timeout(timeout);
    final text = out.existsSync() ? out.readAsStringSync().trim() : '';
    if (r.exitCode != 0 || !done.existsSync()) return (false, text.isEmpty ? 'Windows did not allow it (the admin question was closed).' : text);
    return (done.readAsStringSync().trim() == 'ok', text);
  } catch (e) {
    return (false, '$e');
  } finally {
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
  }
}

/// Runs a PowerShell script without admin and returns its text output.
Future<String> runPs(String body, {Duration timeout = const Duration(seconds: 60)}) async {
  final r = await Process.run('powershell', ['-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-Command', body]).timeout(timeout);
  return '${r.stdout}${r.stderr}'.trim();
}
