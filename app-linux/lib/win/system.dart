import 'dart:io';

import '../core/paths.dart';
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

/// /etc/os-release: the name and version of this Linux.
final Map<String, String> osRelease = () {
  final out = <String, String>{};
  for (final p in ['/etc/os-release', '/usr/lib/os-release']) {
    for (final l in readText(p).split('\n')) {
      final m = RegExp(r'^([A-Z_]+)=(.*)$').firstMatch(l.trim());
      if (m != null) out.putIfAbsent(m[1]!, () => m[2]!.replaceAll(RegExp(r'''^["']|["']$'''), ''));
    }
    if (out.isNotEmpty) break;
  }
  return out;
}();

/// "Ubuntu 24.04", "Arch Linux", "Fedora Linux 43 (Workstation)".
String get distroName => osRelease['PRETTY_NAME'] ?? osRelease['NAME'] ?? 'Linux';

/// The model of the processor, as Linux knows it.
String cpuModel() {
  final m = RegExp(r'^(?:model name|Model|Hardware)\s*:\s*(.+)$', multiLine: true).firstMatch(readProc('/proc/cpuinfo') ?? '');
  return (m?[1] ?? '').replaceAll(RegExp(r'\((R|TM|tm|r)\)|\bCPU\b'), '').replaceAll(RegExp(r'\s+'), ' ').trim();
}

int cpuCores() {
  final seen = <String>{};
  try {
    for (final d in Directory('/sys/devices/system/cpu').listSync()) {
      if (!RegExp(r'/cpu\d+$').hasMatch(d.path)) continue;
      final core = readText('${d.path}/topology/core_id');
      if (core.isNotEmpty) seen.add('${readText('${d.path}/topology/physical_package_id')}:$core');
    }
  } catch (_) {}
  return seen.isEmpty ? Platform.numberOfProcessors : seen.length;
}

/// Graphics chips by name.
Future<List<String>> graphicsNames() async {
  final out = <String>[];
  for (final l in (await runText('lspci', [])).split('\n')) {
    final m = RegExp(r'(?:VGA compatible controller|3D controller|Display controller): (.+)$').firstMatch(l);
    if (m == null) continue;
    final s = m[1]!.replaceAll(RegExp(r'\s*\(rev [0-9a-f]+\)'), ''), inside = RegExp(r'\[([^\]]+)\]').allMatches(s).lastOrNull?[1];
    final maker = s.startsWith('Intel') ? 'Intel ' : (s.startsWith('NVIDIA') ? 'NVIDIA ' : (s.startsWith('Advanced Micro') || s.startsWith('AMD') ? 'AMD ' : ''));
    out.add(inside != null && maker.isNotEmpty && !inside.startsWith('AMD') ? '$maker$inside' : s.replaceFirst(' Corporation', ''));
  }
  return out;
}

/// Boards that were never given a name say things like this.
String dmi(String what) {
  final s = readText('/sys/class/dmi/id/$what');
  return RegExp(r'^(to be filled|default string|system (product|manufacturer|serial)|not applicable|none|o\.e\.m\.|\s*)$|to be filled', caseSensitive: false).hasMatch(s) ? '' : s;
}

/// Things about the PC that don't change: asked once.
class PcInfo {
  static Map<String, dynamic>? cached;

  static Future<Map<String, dynamic>> load() async {
    if (cached != null) return cached!;
    final lenovo = dmi('sys_vendor').toLowerCase().contains('lenovo'); // Lenovo puts the name people know in "version"
    DateTime? installed;
    for (final p in ['/etc/machine-id', '/lost+found', '/etc/hostname']) {
      try {
        final t = File(p).statSync();
        if (t.type != FileSystemEntityType.notFound && t.modified.year > 2005 && (installed == null || t.modified.isBefore(installed))) installed = t.modified;
      } catch (_) {}
    }
    return cached = {
      'maker': dmi('sys_vendor'),
      'model': lenovo && dmi('product_version').isNotEmpty ? dmi('product_version') : dmi('product_name'),
      'name': Platform.localHostname,
      'os': distroName,
      'build': readText('/proc/sys/kernel/osrelease'),
      'version': osRelease['VERSION_ID'] ?? osRelease['BUILD_ID'] ?? '',
      'cpu': cpuModel(),
      'cores': cpuCores(),
      'threads': Platform.numberOfProcessors,
      'gpu': await graphicsNames(),
      'bios': dmi('bios_version'),
      'board': dmi('board_name'),
      if (installed != null) 'installed': installed.toIso8601String(),
      'ram': memory().$2,
    };
  }
}

/// Time since Linux started.
Duration uptime() => Duration(milliseconds: getTickCount64());
