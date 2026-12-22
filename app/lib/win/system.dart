import 'dart:convert';
import 'dart:io';

import 'native.dart';

/// Live CPU use from the difference between two readings.
class CpuMeter {
  (int, int, int)? _last;
  double read() {
    final t = systemTimes();
    if (t == null) return 0;
    final l = _last;
    _last = t;
    if (l == null) return 0;
    final idle = t.$1 - l.$1, total = (t.$2 - l.$2) + (t.$3 - l.$3); // kernel time includes idle
    return total <= 0 ? 0 : ((total - idle) / total).clamp(0, 1).toDouble();
  }
}

/// Things about the PC that don't change: asked once from Windows (CIM), takes about a second.
class PcInfo {
  static Map<String, dynamic>? cached;

  static Future<Map<String, dynamic>> load() async {
    if (cached != null) return cached!;
    const ps = r'''
$cs = Get-CimInstance Win32_ComputerSystem; $os = Get-CimInstance Win32_OperatingSystem; $cpu = Get-CimInstance Win32_Processor | Select-Object -First 1
$gpu = @(Get-CimInstance Win32_VideoController | ForEach-Object { $_.Name }); $bios = Get-CimInstance Win32_BIOS; $bb = Get-CimInstance Win32_BaseBoard
@{ maker = $cs.Manufacturer; model = $cs.Model; name = $env:COMPUTERNAME; os = $os.Caption; build = $os.BuildNumber; version = (Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion').DisplayVersion;
   cpu = $cpu.Name.Trim(); cores = $cpu.NumberOfCores; threads = $cpu.NumberOfLogicalProcessors; gpu = $gpu; bios = $bios.SMBIOSBIOSVersion; board = $bb.Product;
   installed = $os.InstallDate.ToString('o'); ram = $cs.TotalPhysicalMemory } | ConvertTo-Json -Compress
''';
    try {
      final r = await Process.run('powershell', ['-NoProfile', '-NonInteractive', '-Command', ps]);
      cached = Map<String, dynamic>.from(jsonDecode('${r.stdout}'.trim()) as Map);
    } catch (_) {
      cached = {'name': Platform.environment['COMPUTERNAME'] ?? 'This PC'};
    }
    return cached!;
  }
}

/// Time since Windows started.
Duration uptime() => Duration(milliseconds: getTickCount64());
