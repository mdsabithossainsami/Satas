import 'dart:io';

import '../core/paths.dart';
import 'disk.dart';
import 'net.dart';
import 'powermode.dart';
import 'ps.dart';
import 'system.dart';

/// Everything about this PC in one read. No password needed: what only an administrator may see stays out.
Future<Map<String, dynamic>> pcDetails() async {
  final r = await Future.wait<dynamic>([
    runJson('lscpu', ['-J', '-B']), // 0: processor, sizes in bytes
    runText('udevadm', ['info', '-q', 'property', '-p', '/sys/class/dmi/id']), // 1: memory modules
    runText('lspci', ['-vmmk']), // 2
    runText('lsusb', []), // 3
    runText('bluetoothctl', ['devices'], timeout: const Duration(seconds: 6)), // 4
    NetInfo.load(), // 5
    refreshDisks(force: true), // 6
    readPowerMode(), // 7
    runText('journalctl', ['-q', '-k', '-b', '-p', '3', '--no-pager', '-o', 'cat'], timeout: const Duration(seconds: 10)), // 8
    graphicsNames(), // 9
    runText('firewall-cmd', ['--state'], timeout: const Duration(seconds: 6)), // 10
    runText('systemctl', ['is-active', 'ufw', 'firewalld', 'nftables'], timeout: const Duration(seconds: 6)), // 11
    runText('timedatectl', ['show', '-p', 'Timezone', '--value'], timeout: const Duration(seconds: 6)), // 12
  ].map((f) => f.catchError((_) => null)));
  final cpu = {for (final x in listOf((r[0] as Map?)?['lscpu'])) '${x['field']}'.replaceAll(':', ''): '${x['data']}'};
  final dmiMem = {for (final l in '${r[1] ?? ''}'.split('\n')) if (l.contains('=')) l.substring(0, l.indexOf('=')): l.substring(l.indexOf('=') + 1)};
  int kb(String k) => (int.tryParse('${cpu[k] ?? ''}'.split(' ').first) ?? 0) ~/ 1024;
  final pci = [
    for (final b in '${r[2] ?? ''}'.split('\n\n')) {for (final l in b.split('\n')) if (l.contains(':\t')) l.substring(0, l.indexOf(':')): l.substring(l.indexOf('\t') + 1).trim()},
  ];
  final ram = <Map<String, dynamic>>[];
  for (var i = 0; i < 32; i++) {
    final size = int.tryParse(dmiMem['MEMORY_DEVICE_${i}_SIZE'] ?? '') ?? 0;
    if (size == 0) continue;
    String of(String k) => dmiMem['MEMORY_DEVICE_${i}_$k'] ?? '';
    ram.add({'slot': of('LOCATOR'), 'size': size, 'speed': of('SPEED_MTS'), 'run': of('CONFIGURED_SPEED_MTS'), 'maker': of('MANUFACTURER'), 'part': of('PART_NUMBER').trim(), 'form': of('FORM_FACTOR'), 'type': of('TYPE')});
  }
  final info = await PcInfo.load(), chassis = int.tryParse(readText('/sys/class/dmi/id/chassis_type')) ?? 0;
  final screens = _screens(), gpus = <Map<String, dynamic>>[], kernel = readText('/proc/sys/kernel/osrelease');
  final names = (r[9] as List<String>?) ?? const [];
  final vga = pci.where((p) => RegExp(r'VGA|3D|Display').hasMatch(p['Class'] ?? '')).toList();
  for (final (i, n) in names.indexed) {
    final drv = i < vga.length ? vga[i]['Driver'] ?? '' : '';
    final own = readText('/sys/module/${drv.replaceAll('-', '_')}/version');
    gpus.add({'name': n, 'driver': drv.isEmpty ? '' : '$drv ${own.isEmpty ? '(part of the kernel)' : own}', 'date': '', 'mem': _videoMemory(i), 'res': i == 0 && screens.isNotEmpty ? screens.first['res'] : '', 'hz': ''});
  }
  final boot = DateTime.now().subtract(uptime());
  final mem = readText('/proc/meminfo');
  int kbOf(String k) => int.tryParse(RegExp('^$k:\\s+(\\d+)', multiLine: true).firstMatch(mem)?[1] ?? '') ?? 0;
  final disks = readDisks(), fs = {for (final m in mounts()) m.$2: m.$3};
  return {
    'system': {
      'name': Platform.localHostname, 'maker': dmi('sys_vendor'), 'model': dmi('product_name'), 'family': info['model'], //
      'type': switch (chassis) { 8 || 9 || 10 || 14 => 'Laptop', 30 => 'Tablet', 31 || 32 => 'Laptop that folds into a tablet', 3 || 4 || 5 || 6 || 7 || 15 || 16 || 35 => 'Desktop', 13 => 'All in one', 17 || 23 => 'Server', 1 when dmi('sys_vendor').isNotEmpty => 'Virtual machine', _ => '' },
      'board': '${dmi('board_vendor')} ${dmi('board_name')}'.trim(), 'bios': '${dmi('bios_vendor')} ${dmi('bios_version')}'.trim(), 'biosDate': readText('/sys/class/dmi/id/bios_date'),
      'firmware': Directory('/sys/firmware/efi').existsSync() ? 'UEFI' : 'BIOS (old kind)', 'user': Platform.environment['USER'] ?? '',
    },
    'windows': {
      'name': distroName, 'version': osRelease['VERSION_ID'] ?? osRelease['BUILD_ID'] ?? 'rolling', 'build': kernel, 'arch': cpu['Architecture'] ?? '', 'installed': '${info['installed'] ?? ''}'.split('T').first, //
      'boot': boot.toString().substring(0, 16), 'lang': Platform.localeName, 'tz': '${r[12] ?? ''}'.trim(),
      'desktop': [Platform.environment['XDG_CURRENT_DESKTOP'] ?? '', switch (Platform.environment['XDG_SESSION_TYPE']) { 'wayland' => 'Wayland', 'x11' => 'X11', _ => '' }].where((s) => s.isNotEmpty).join(', '),
      'plan': powerMode(), 'init': readText('/proc/1/comm'),
    },
    'cpu': {
      'name': cpu['Model name'] ?? cpuModel(), 'maker': cpu['Vendor ID'] ?? '', 'cores': cpuCores(), 'threads': Platform.numberOfProcessors, //
      'mhz': (double.tryParse(cpu['CPU max MHz'] ?? cpu['CPU MHz'] ?? '') ?? _mhz()).round(), 'l2': kb('L2 cache'), 'l3': kb('L3 cache'), 'socket': cpu['Socket(s)'] ?? '',
      'virt': File('/dev/kvm').existsSync() || RegExp(r'\b(vmx|svm)\b').hasMatch(cpu['Flags'] ?? ''), 'id': 'Family ${cpu['CPU family'] ?? '?'}, model ${cpu['Model'] ?? '?'}, stepping ${cpu['Stepping'] ?? '?'}',
    },
    'gpus': gpus,
    'ram': ram, 'ramAll': memTotal(kbOf('MemTotal')), 'ramSlots': dmiMem['MEMORY_ARRAY_NUM_DEVICES'], 'ramMax': (int.tryParse(dmiMem['MEMORY_ARRAY_MAX_CAPACITY'] ?? '') ?? 0) ~/ 1024,
    'disks': [for (final d in disks) {'name': d.model, 'size': d.size, 'bus': d.bus, 'media': d.ssd ? 'SSD' : 'Hard disk'}],
    'monitors': screens,
    'audio': [for (final p in pci) if ((p['Class'] ?? '').contains('udio')) '${p['Vendor']} ${p['Device']}'],
    'nics': [for (final a in ((r[5] as NetInfo?)?.adapters ?? const [])) if (a['hw'] == true) a],
    'usb': [for (final m in RegExp(r'ID [0-9a-f]{4}:[0-9a-f]{4} (.+)$', multiLine: true).allMatches('${r[3] ?? ''}')) if (!m[1]!.contains('root hub') && !RegExp(r'\bhub\b', caseSensitive: false).hasMatch(m[1]!)) m[1]!.trim()].toSet().toList(),
    'bt': [for (final m in RegExp(r'^Device ([0-9A-F:]{17}) (.+)$', multiLine: true).allMatches('${r[4] ?? ''}')) {'name': m[2], 'on': (await runText('bluetoothctl', ['info', m[1]!], timeout: const Duration(seconds: 4))).contains('Connected: yes')}],
    'cams': _cameras(),
    'problems': [for (final l in '${r[8] ?? ''}'.split('\n').toSet().take(12)) if (l.trim().isNotEmpty) {'name': l.split(':').first, 'status': l.contains(':') ? l.substring(l.indexOf(':') + 1).trim() : l, 'cls': 'from the kernel'}],
    'more': {
      'serial': '', 'sku': dmi('product_sku'), 'pageFile': kbOf('SwapTotal') * 1024, 'pageUsed': (kbOf('SwapTotal') - kbOf('SwapFree')) * 1024,
      'tpm': Directory('/sys/class/tpm/tpm0').existsSync() ? 'TPM ${readText('/sys/class/tpm/tpm0/tpm_version_major')}.0' : 'None found', 'secureBoot': secureBoot(),
      'volumes': [for (final d in disks) for (final l in d.letters) if (freeSpace(l) case final f?) {'l': l, 'n': '', 'fs': fs[l] ?? '', 'size': f.$2, 'free': f.$1}],
    },
    'security': {
      'firewall': '${r[10]}'.contains('running') && !'${r[10]}'.contains('not running') ? 'firewalld is on' : ('${r[11]}'.split('\n').firstOrNull == 'active' && readText('/etc/ufw/ufw.conf').contains('ENABLED=yes') ? 'ufw is on' : 'No firewall service is on'),
      'lsm': [for (final l in readText('/sys/kernel/security/lsm').split(',')) if (const {'apparmor': 'AppArmor', 'selinux': 'SELinux', 'landlock': 'Landlock', 'smack': 'Smack', 'tomoyo': 'Tomoyo'}[l] case final n?) n].join(', '),
      'lockdown': RegExp(r'\[(\w+)\]').firstMatch(readText('/sys/kernel/security/lockdown'))?[1] ?? '',
    },
  };
}

/// Memory sold in whole GB: Linux leaves out what it keeps for itself.
int memTotal(int kb) => kb * 1024;

double _mhz() => double.tryParse(RegExp(r'^cpu MHz\s*: ([\d.]+)', multiLine: true).firstMatch(readText('/proc/cpuinfo'))?[1] ?? '') ?? 0;

/// "On", "OFF" or empty when this PC starts the old way.
String secureBoot() {
  try {
    final f = Directory('/sys/firmware/efi/efivars').listSync().where((e) => e.path.contains('/SecureBoot-')).firstOrNull;
    return f == null ? '' : (File(f.path).readAsBytesSync().last == 1 ? 'On' : 'OFF');
  } catch (_) {
    return '';
  }
}

int _videoMemory(int i) {
  final cards = <String>[];
  try {
    for (final d in Directory('/sys/class/drm').listSync()) {
      if (RegExp(r'/card\d+$').hasMatch(d.path)) cards.add(d.path);
    }
  } catch (_) {}
  cards.sort();
  return i < cards.length ? readInt('${cards[i]}/device/mem_info_vram_total') ?? 0 : 0;
}

/// The screens, from what each one tells about itself (EDID).
List<Map<String, dynamic>> _screens() {
  final out = <Map<String, dynamic>>[];
  try {
    for (final d in Directory('/sys/class/drm').listSync()) {
      if (readText('${d.path}/status') != 'connected') continue;
      final e = File('${d.path}/edid').readAsBytesSync(), res = readText('${d.path}/modes').split('\n').first.replaceFirst('x', ' x ');
      if (e.length < 128) {
        out.add({'name': baseName(d.path), 'maker': '', 'year': '', 'res': res});
        continue;
      }
      final id = e[8] << 8 | e[9];
      var name = '';
      for (var o = 54; o < 126; o += 18) {
        if (e[o] == 0 && e[o + 1] == 0 && (e[o + 3] == 0xFC || (e[o + 3] == 0xFE && name.isEmpty))) name = String.fromCharCodes(e.sublist(o + 5, o + 18)).split('\n').first.trim();
      }
      out.add({'name': name, 'maker': String.fromCharCodes([64 + (id >> 10 & 31), 64 + (id >> 5 & 31), 64 + (id & 31)]), 'year': 1990 + e[17], 'res': res});
    }
  } catch (_) {}
  return out;
}

List<String> _cameras() {
  try {
    return {for (final d in Directory('/sys/class/video4linux').listSync()) readText('${d.path}/name').split(':').first.trim()}.where((s) => s.isNotEmpty).toList();
  } catch (_) {
    return const [];
  }
}
