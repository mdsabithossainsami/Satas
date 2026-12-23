import 'dart:io';

import 'native.dart';
import 'ps.dart';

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

final String macVersion = sysctlText('kern.osproductversion');
final String macBuild = sysctlText('kern.osversion');
int get macMajor => int.tryParse(macVersion.split('.').first) ?? 0;

/// "macOS 15.1 Sequoia".
String get distroName {
  final n = const {11: 'Big Sur', 12: 'Monterey', 13: 'Ventura', 14: 'Sonoma', 15: 'Sequoia', 26: 'Tahoe'}[macMajor];
  return ['macOS', macVersion, ?n].where((s) => s.isNotEmpty).join(' ');
}

/// An Apple chip (M1 and later) or an Intel one.
final bool appleChip = sysctlInt('hw.optional.arm64') == 1;

String cpuModel() => sysctlText('machdep.cpu.brand_string').replaceAll(RegExp(r'\((R|TM|tm|r)\)|\bCPU\b'), '').replaceAll(RegExp(r'\s+'), ' ').trim();
int cpuCores() => sysctlInt('hw.physicalcpu') > 0 ? sysctlInt('hw.physicalcpu') : Platform.numberOfProcessors;

final _prof = <String, Future<List<Map<String, dynamic>>>>{};

/// One part of "System Information", for example SPHardwareDataType. Asked once.
Future<List<Map<String, dynamic>>> profile(String part, {bool fresh = false}) {
  if (fresh) _prof.remove(part);
  return _prof[part] ??= runJson('/usr/sbin/system_profiler', ['-json', part], timeout: const Duration(seconds: 40)).then((j) => listOf(j is Map ? j[part] : null)).catchError((_) => <Map<String, dynamic>>[]);
}

/// Graphics chips by name.
Future<List<String>> graphicsNames() async => {for (final g in await profile('SPDisplaysDataType')) '${g['sppci_model'] ?? g['_name'] ?? ''}'}.where((s) => s.isNotEmpty).toList();

/// Things about the Mac that don't change: asked once.
class PcInfo {
  static Map<String, dynamic>? cached;

  static Future<Map<String, dynamic>> load() async {
    if (cached != null) return cached!;
    final r = await Future.wait([profile('SPHardwareDataType'), graphicsNames().then((l) => [for (final n in l) <String, dynamic>{'n': n}])]);
    final h = r[0].firstOrNull ?? const <String, dynamic>{};
    DateTime? installed;
    for (final p in ['/private/var/db/.AppleSetupDone', '/Users/Shared']) {
      final t = File(p).statSync();
      if (t.type != FileSystemEntityType.notFound && t.modified.year > 2005 && (installed == null || t.modified.isBefore(installed))) installed = t.modified;
    }
    return cached = {
      'maker': 'Apple',
      'model': '${h['machine_name'] ?? 'Mac'}',
      'id': sysctlText('hw.model'),
      'name': Platform.localHostname.replaceFirst(RegExp(r'\.(local|lan|home)$'), ''),
      'os': distroName,
      'build': macBuild,
      'version': macVersion,
      'cpu': cpuModel(),
      'cores': cpuCores(),
      'threads': Platform.numberOfProcessors,
      'gpu': [for (final x in r[1]) '${x['n']}'],
      'bios': '${h['boot_rom_version'] ?? ''}',
      'board': sysctlText('hw.model'),
      if (installed != null) 'installed': installed.toIso8601String(),
      'ram': memTotalBytes,
    };
  }
}

/// Time since macOS started.
Duration uptime() => Duration(milliseconds: getTickCount64());

/// Is this Mac one with a lid?
final bool laptop = sysctlText('hw.model').startsWith('MacBook');
