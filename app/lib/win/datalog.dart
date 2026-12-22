import 'dart:convert';
import 'dart:io';

import 'datause.dart';
import 'ps.dart';

/// Keeps Windows' data use forever: Windows forgets after about 30-60 days, Satas saves one file per day.
/// %LOCALAPPDATA%\Satas\datause\YYYY-MM-DD.json  {day, down, up, nets:[{name,wifi,mobile,bytes}], apps:[{name,id,down,up}]}
class DataLog {
  static Directory get dir => Directory('${Platform.environment['LOCALAPPDATA']}\\Satas\\datause');

  static const _ps = r'''
$days = DAYS
Add-Type -AssemblyName System.Runtime.WindowsRuntime
$null = [Windows.Networking.Connectivity.NetworkInformation, Windows.Networking.Connectivity, ContentType = WindowsRuntime]
$asTask = ([System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object { $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1' })[0]
function Await($op, [Type]$t) { try { $task = $asTask.MakeGenericMethod($t).Invoke($null, @($op)); $null = $task.Wait(-1); $task.Result } catch { @() } }
$states = New-Object Windows.Networking.Connectivity.NetworkUsageStates
$states.Roaming = 0; $states.Shared = 0
$tU = [System.Collections.Generic.IReadOnlyList[Windows.Networking.Connectivity.NetworkUsage]]
$tA = [System.Collections.Generic.IReadOnlyList[Windows.Networking.Connectivity.AttributedNetworkUsage]]
$start = [DateTimeOffset]::new((Get-Date).Date.AddDays(-($days - 1)))
$end = [DateTimeOffset]::Now
$byDay = @{}
foreach ($p in [Windows.Networking.Connectivity.NetworkInformation]::GetConnectionProfiles()) {
  $u = Await ($p.GetNetworkUsageAsync($start, $end, [Windows.Networking.Connectivity.DataUsageGranularity]::PerDay, $states)) $tU
  $i = 0
  foreach ($x in $u) {
    $rx = [double]$x.BytesReceived; $tx = [double]$x.BytesSent
    if ($rx + $tx -gt 0) {
      $k = $start.AddDays($i).ToString('yyyy-MM-dd')
      if (-not $byDay[$k]) { $byDay[$k] = [pscustomobject]@{ day = $k; down = 0.0; up = 0.0; nets = [System.Collections.ArrayList]@(); apps = @{} } }
      $e = $byDay[$k]; $e.down += $rx; $e.up += $tx
      $null = $e.nets.Add([pscustomobject]@{ name = $p.ProfileName; wifi = $p.IsWlanConnectionProfile; mobile = $p.IsWwanConnectionProfile; bytes = $rx + $tx })
      $s = $start.AddDays($i); $f = $s.AddDays(1); if ($f -gt $end) { $f = $end }
      foreach ($a in (Await ($p.GetAttributedNetworkUsageAsync($s, $f, $states)) $tA)) {
        $n = $a.AttributionName; if (-not $n) { $n = $a.AttributionId }
        if (-not $e.apps[$n]) { $e.apps[$n] = @(0.0, 0.0, $a.AttributionId) }
        $e.apps[$n][0] += [double]$a.BytesReceived; $e.apps[$n][1] += [double]$a.BytesSent
      }
    }
    $i++
  }
}
$out = @($byDay.Values | ForEach-Object {
  [pscustomobject]@{ day = $_.day; down = $_.down; up = $_.up; nets = @($_.nets)
    apps = @($_.apps.GetEnumerator() | ForEach-Object { [pscustomobject]@{ name = $_.Key; id = $_.Value[2]; down = $_.Value[0]; up = $_.Value[1] } }) } })
''';

  /// Reads the last [days] days from Windows and saves them. Returns how many days had data.
  static Future<int> sync(int days) async {
    final l = listOf(await psJson(_ps.replaceFirst('DAYS', '$days'), timeout: const Duration(minutes: 5)));
    dir.createSync(recursive: true);
    for (final d in l) {
      final f = File('${dir.path}\\${d['day']}.json');
      num sum(Map m) => ((m['down'] as num?) ?? 0) + ((m['up'] as num?) ?? 0);
      try {
        if (f.existsSync() && sum(jsonDecode(f.readAsStringSync()) as Map) > sum(d)) continue;
      } catch (_) {}
      f.writeAsStringSync(jsonEncode(d));
    }
    File('${dir.path}\\.synced').writeAsStringSync(DateTime.now().toIso8601String());
    return l.length;
  }

  static bool get empty => !File('${dir.path}\\.synced').existsSync();

  static DateTime? get lastSync {
    try {
      return DateTime.parse(File('${dir.path}\\.synced').readAsStringSync());
    } catch (_) {
      return null;
    }
  }

  static List<Map<String, dynamic>> _days() {
    if (!dir.existsSync()) return [];
    final out = <Map<String, dynamic>>[];
    for (final f in dir.listSync().whereType<File>()) {
      if (!f.path.endsWith('.json')) continue;
      try {
        out.add((jsonDecode(f.readAsStringSync()) as Map).cast<String, dynamic>());
      } catch (_) {}
    }
    out.sort((a, b) => '${a['day']}'.compareTo('${b['day']}'));
    return out;
  }

  /// One saved day, or null.
  static Map<String, dynamic>? day(String d) {
    try {
      return (jsonDecode(File('${dir.path}\\$d.json').readAsStringSync()) as Map).cast<String, dynamic>();
    } catch (_) {
      return null;
    }
  }

  /// First saved day (for "All time").
  static String? get firstDay {
    final d = _days();
    return d.isEmpty ? null : '${d.first['day']}';
  }

  /// Adds up the saved days. [days] = 0 means all time.
  static DataUse range(int days) {
    final now = DateTime.now();
    final from = days == 0 ? '' : DateTime(now.year, now.month, now.day).subtract(Duration(days: days - 1)).toIso8601String().substring(0, 10);
    final apps = <String, Map<String, dynamic>>{};
    final nets = <String, Map<String, dynamic>>{};
    final list = <Map<String, dynamic>>[];
    for (final d in _days()) {
      if ('${d['day']}'.compareTo(from) < 0) continue;
      list.add({'day': d['day'], 'down': d['down'], 'up': d['up']});
      for (final n in (d['nets'] as List? ?? [])) {
        final m = nets.putIfAbsent('${n['name']}', () => {'name': n['name'], 'wifi': n['wifi'], 'mobile': n['mobile'], 'bytes': 0.0});
        m['bytes'] = (m['bytes'] as num) + ((n['bytes'] as num?) ?? 0);
      }
      for (final a in (d['apps'] as List? ?? [])) {
        final m = apps.putIfAbsent('${a['name']}', () => {'name': a['name'], 'id': a['id'], 'down': 0.0, 'up': 0.0});
        m['down'] = (m['down'] as num) + ((a['down'] as num?) ?? 0);
        m['up'] = (m['up'] as num) + ((a['up'] as num?) ?? 0);
      }
    }
    num b(Map m) => ((m['down'] as num?) ?? 0) + ((m['up'] as num?) ?? 0);
    return DataUse(
      apps.values.toList()..sort((x, y) => b(y).compareTo(b(x))),
      nets.values.toList()..sort((x, y) => (y['bytes'] as num).compareTo(x['bytes'] as num)),
      list,
    );
  }
}
