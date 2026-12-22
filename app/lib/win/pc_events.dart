// When the PC started, slept, woke and shut down. Windows forgets its log after some weeks; Satas keeps every
// entry in %LOCALAPPDATA%\Satas\usage\pc_events.json.
import 'dart:convert';
import 'dart:io';

import 'ps.dart';
import 'tracker.dart' show usageDir;

class PcEvents {
  static File get _file => File('${usageDir.path}\\pc_events.json');

  /// Oldest first: {t: time, what: text}.
  static List<Map<String, dynamic>> all() {
    try {
      return [for (final e in jsonDecode(_file.readAsStringSync()) as List) (e as Map).cast<String, dynamic>()];
    } catch (_) {
      return [];
    }
  }

  static Future<List<Map<String, dynamic>>> sync() async {
    final have = all();
    final days = have.isEmpty ? 365 : 30;
    final l = listOf(await psJson('\$since = (Get-Date).AddDays(-$days)\n' r'''
$names = @{ 12 = 'Started'; 13 = 'Shut down'; 42 = 'Sleep'; 1 = 'Woke up'; 7001 = 'Signed in'; 7002 = 'Signed out'; 6008 = 'Crashed / power cut' }
$out = @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; Id = 12, 13, 42, 1, 7001, 7002, 6008; StartTime = $since } -MaxEvents 5000 |
  Where-Object { $_.Id -ne 1 -or $_.ProviderName -eq 'Microsoft-Windows-Power-Troubleshooter' } |
  Where-Object { ($_.Id -ne 12 -and $_.Id -ne 13) -or $_.ProviderName -eq 'Microsoft-Windows-Kernel-General' } |
  ForEach-Object { [pscustomobject]@{ t = $_.TimeCreated.ToString('o'); what = $names[$_.Id] } })
''', timeout: const Duration(seconds: 60)));
    if (l.isEmpty) return have;
    final m = {for (final e in have) '${e['t']}${e['what']}': e, for (final e in l) '${e['t']}${e['what']}': e};
    final out = m.values.toList()..sort((a, b) => '${a['t']}'.compareTo('${b['t']}'));
    usageDir.createSync(recursive: true);
    final tmp = File('${_file.path}.$pid.tmp')..writeAsStringSync(jsonEncode(out), flush: true);
    tmp.renameSync(_file.path);
    return out;
  }
}
