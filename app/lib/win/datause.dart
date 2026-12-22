import 'ps.dart';

/// Data use from Windows' own counters (the same numbers as Settings > Network > Data usage).
class DataUse {
  final List<Map<String, dynamic>> apps, nets, days;
  DataUse(this.apps, this.nets, this.days);

  static const _ps = r'''
$days = DAYS
Add-Type -AssemblyName System.Runtime.WindowsRuntime
$null = [Windows.Networking.Connectivity.NetworkInformation, Windows.Networking.Connectivity, ContentType = WindowsRuntime]
$asTask = ([System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object { $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1' })[0]
function Await($op, [Type]$t) { $task = $asTask.MakeGenericMethod($t).Invoke($null, @($op)); $null = $task.Wait(-1); $task.Result }
$states = New-Object Windows.Networking.Connectivity.NetworkUsageStates
$states.Roaming = 0; $states.Shared = 0
$end = [DateTimeOffset]::Now
$start = [DateTimeOffset]::new((Get-Date).Date.AddDays(-($days - 1)))
$apps = @{}; $nets = @(); $daysMap = @{}
foreach ($p in [Windows.Networking.Connectivity.NetworkInformation]::GetConnectionProfiles()) {
  $u = Await ($p.GetNetworkUsageAsync($start, $end, [Windows.Networking.Connectivity.DataUsageGranularity]::PerDay, $states)) ([System.Collections.Generic.IReadOnlyList[Windows.Networking.Connectivity.NetworkUsage]])
  $tot = 0; $i = 0
  foreach ($x in $u) {
    $b = [double]$x.BytesReceived + [double]$x.BytesSent; $tot += $b
    $k = $start.AddDays($i).ToString('yyyy-MM-dd'); $i++
    if ($b -gt 0) { if (-not $daysMap[$k]) { $daysMap[$k] = @(0,0) }; $daysMap[$k][0] += [double]$x.BytesReceived; $daysMap[$k][1] += [double]$x.BytesSent }
  }
  if ($tot -le 0) { continue }
  $nets += [pscustomobject]@{ name = $p.ProfileName; wifi = $p.IsWlanConnectionProfile; mobile = $p.IsWwanConnectionProfile; bytes = $tot }
  $a = Await ($p.GetAttributedNetworkUsageAsync($start, $end, $states)) ([System.Collections.Generic.IReadOnlyList[Windows.Networking.Connectivity.AttributedNetworkUsage]])
  foreach ($x in $a) {
    $n = $x.AttributionName; if (-not $n) { $n = $x.AttributionId }
    if (-not $apps[$n]) { $apps[$n] = @(0,0,$x.AttributionId) }
    $apps[$n][0] += [double]$x.BytesReceived; $apps[$n][1] += [double]$x.BytesSent
  }
}
$out = [pscustomobject]@{
  apps = @($apps.GetEnumerator() | ForEach-Object { [pscustomobject]@{ name = $_.Key; id = $_.Value[2]; down = $_.Value[0]; up = $_.Value[1] } } | Sort-Object { $_.down + $_.up } -Descending)
  nets = @($nets | Sort-Object bytes -Descending)
  days = @($daysMap.GetEnumerator() | ForEach-Object { [pscustomobject]@{ day = $_.Key; down = $_.Value[0]; up = $_.Value[1] } } | Sort-Object day)
}
''';

  static Future<DataUse> load(int days) async {
    final j = await psJson(_ps.replaceFirst('DAYS', '$days'), timeout: const Duration(seconds: 90)) as Map?;
    return DataUse(listOf(j?['apps']), listOf(j?['nets']), listOf(j?['days']));
  }

  /// "brave.exe" path or store id -> a readable name.
  static String niceName(String raw) {
    if (raw.isEmpty) return 'Windows system';
    if (raw.contains('\\')) {
      var f = raw.split('\\').last;
      if (f.toLowerCase().endsWith('.exe')) f = f.substring(0, f.length - 4);
      return f.isEmpty ? raw : f[0].toUpperCase() + f.substring(1);
    }
    if (raw.contains('_') && raw.contains('.')) {
      final pkg = raw.split('_').first;
      final last = pkg.split('.').last;
      return last.replaceAllMapped(RegExp(r'([a-z])([A-Z])'), (m) => '${m[1]} ${m[2]}');
    }
    return raw;
  }
}

/// Mobile hotspot: on/off and who is connected.
Future<Map<String, dynamic>?> hotspotState() async {
  const ps = r'''
Add-Type -AssemblyName System.Runtime.WindowsRuntime
$null = [Windows.Networking.Connectivity.NetworkInformation, Windows.Networking.Connectivity, ContentType = WindowsRuntime]
$null = [Windows.Networking.NetworkOperators.NetworkOperatorTetheringManager, Windows.Networking.NetworkOperators, ContentType = WindowsRuntime]
$cp = [Windows.Networking.Connectivity.NetworkInformation]::GetInternetConnectionProfile()
if ($cp) {
  $tm = [Windows.Networking.NetworkOperators.NetworkOperatorTetheringManager]::CreateFromConnectionProfile($cp)
  $ap = $tm.GetCurrentAccessPointConfiguration()
  $out = [pscustomobject]@{
    state = "$($tm.TetheringOperationalState)"; clients = $tm.ClientCount; max = $tm.MaxClientCount; ssid = $ap.Ssid; band = "$($ap.Band)"
    list = @($tm.GetTetheringClients() | ForEach-Object { [pscustomobject]@{ mac = $_.MacAddress; names = @($_.HostNames | ForEach-Object { $_.DisplayName }) } })
  }
}
''';
  final j = await psJson(ps);
  return j is Map ? j.cast<String, dynamic>() : null;
}
