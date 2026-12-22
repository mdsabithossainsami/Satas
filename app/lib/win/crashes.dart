// Crashes and freezes from Windows' own event log (no admin).
import 'ps.dart';

enum CrashKind { app, hang, pc, memory }

class Crash {
  final DateTime at;
  final CrashKind kind;
  final String title, detail;
  const Crash(this.at, this.kind, this.title, this.detail);
}

Future<List<Crash>> readCrashes({int days = 90}) async {
  final l = listOf(await psJson('\$since = (Get-Date).AddDays(-$days)\n' r'''
function P($e, $i) { if ($e.Properties.Count -gt $i) { "$($e.Properties[$i].Value)".Trim() } else { '' } }
$app = Get-WinEvent -FilterHashtable @{ LogName = 'Application'; ProviderName = 'Application Error'; Id = 1000; StartTime = $since } -MaxEvents 300
$hang = Get-WinEvent -FilterHashtable @{ LogName = 'Application'; ProviderName = 'Application Hang'; Id = 1002; StartTime = $since } -MaxEvents 200
$blue = Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-WER-SystemErrorReporting'; Id = 1001; StartTime = $since } -MaxEvents 50
$off = Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-Kernel-Power'; Id = 41; StartTime = $since } -MaxEvents 50
$low = Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-Resource-Exhaustion-Detector'; Id = 2004; StartTime = $since } -MaxEvents 100
$test = Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-MemoryDiagnostics-Results'; StartTime = $since } -MaxEvents 20
$hw = Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-WHEA-Logger'; Level = 1, 2, 3; StartTime = $since } -MaxEvents 100
$out = @(
  $app | Where-Object { $_ } | ForEach-Object { [pscustomobject]@{ t = $_.TimeCreated.ToString('o'); k = 'app'; a = (P $_ 0); b = (P $_ 3); c = (P $_ 6) } }
  $hang | Where-Object { $_ } | ForEach-Object { [pscustomobject]@{ t = $_.TimeCreated.ToString('o'); k = 'hang'; a = (P $_ 0); b = ''; c = '' } }
  $blue | Where-Object { $_ } | ForEach-Object { [pscustomobject]@{ t = $_.TimeCreated.ToString('o'); k = 'blue'; a = (P $_ 0); b = ''; c = '' } }
  $off | Where-Object { $_ } | ForEach-Object { [pscustomobject]@{ t = $_.TimeCreated.ToString('o'); k = 'off'; a = (P $_ 0); b = ''; c = '' } }
  $low | Where-Object { $_ } | ForEach-Object { [pscustomobject]@{ t = $_.TimeCreated.ToString('o'); k = 'low'; a = "$($_.Message)"; b = ''; c = '' } }
  $test | Where-Object { $_ } | ForEach-Object { [pscustomobject]@{ t = $_.TimeCreated.ToString('o'); k = 'test'; a = "$($_.Message)"; b = ''; c = '' } }
  $hw | Where-Object { $_ } | ForEach-Object { [pscustomobject]@{ t = $_.TimeCreated.ToString('o'); k = 'hw'; a = "$($_.Message)"; b = ''; c = '' } }
)
''', timeout: const Duration(seconds: 60)));
  return crashesFrom(l);
}

/// Windows error numbers in plain words.
const _codes = {
  'c0000005': 'it touched memory it may not use', 'c0000409': 'it found a broken part of its memory and stopped', 'c00000fd': 'it ran out of stack memory', //
  'c0000374': 'its memory was damaged', 'c0000017': 'there was not enough memory', 'e0434352': '.NET error inside the app', 'c000041d': 'an error inside a window message',
  '80000003': 'it stopped itself', 'c0000006': 'a file could not be read from the disk', 'c0000094': 'it divided by zero', 'c000001d': 'it ran a broken instruction',
};

List<Crash> crashesFrom(List<Map<String, dynamic>> l) {
  final out = <Crash>[];
  for (final e in l) {
    final t = DateTime.tryParse('${e['t']}')?.toLocal();
    if (t == null) continue;
    final a = '${e['a'] ?? ''}', b = '${e['b'] ?? ''}', c = '${e['c'] ?? ''}'.toLowerCase().replaceFirst('0x', '');
    String line(String s) => s.split('\n').first.trim();
    out.add(switch ('${e['k']}') {
      'app' => Crash(t, CrashKind.app, '$a crashed', [_codes[c] ?? (c.isEmpty ? '' : 'error $c'), if (b.isNotEmpty && b != a) 'in $b'].where((s) => s.isNotEmpty).join(' • ')),
      'hang' => Crash(t, CrashKind.hang, '$a froze', 'It stopped answering and was closed'),
      'blue' => Crash(t, CrashKind.pc, 'Blue screen', line(a)),
      'off' => Crash(t, CrashKind.pc, 'The PC switched off without shutting down', a == '0' || a.isEmpty ? 'Power cut, empty battery, or the power button was held' : 'Stop code $a'),
      'low' => Crash(t, CrashKind.memory, 'Windows ran low on memory', line(a)),
      'test' => Crash(t, CrashKind.memory, 'Memory test result', line(a)),
      _ => Crash(t, CrashKind.pc, 'Hardware error', line(a)),
    });
  }
  return out..sort((x, y) => y.at.compareTo(x.at));
}
