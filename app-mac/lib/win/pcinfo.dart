import 'dart:io';

import 'disk.dart';
import 'native.dart';
import 'net.dart';
import 'powermode.dart';
import 'ps.dart';
import 'system.dart';

List<Map<String, dynamic>> _all(List<Map<String, dynamic>> l) => [for (final x in l) ...[x, ..._all(listOf(x['_items']))]];
String _name(Map x) => '${x['_name'] ?? ''}'.trim();

/// Everything about this Mac in one read. No password needed: what only an administrator may see stays out.
Future<Map<String, dynamic>> pcDetails() async {
  Future<String> ask(String exe, List<String> args) => runText(exe, args, timeout: const Duration(seconds: 10)).catchError((_) => '');
  final parts = await Future.wait([for (final p in const ['SPHardwareDataType', 'SPDisplaysDataType', 'SPMemoryDataType', 'SPUSBDataType', 'SPBluetoothDataType', 'SPCameraDataType', 'SPAudioDataType', 'SPUSBHostDataType']) profile(p, fresh: true)]);
  final text = await Future.wait([
    ask('/usr/libexec/ApplicationFirewall/socketfilterfw', ['--getglobalstate']), // 0
    ask('/usr/sbin/spctl', ['--status']), // 1
    ask('/usr/bin/csrutil', ['status']), // 2
    ask('/usr/bin/fdesetup', ['status']), // 3
  ]);
  final net = NetInfo.load().then<NetInfo?>((v) => v).catchError((_) => null);
  await Future.wait<dynamic>([refreshDisks(force: true), readPowerMode(), net]);
  final [hw, show, mem, usb, blue, cam, sound, usb2] = parts;
  final h = hw.firstOrNull ?? const <String, dynamic>{}, info = await PcInfo.load(), adapters = (await net)?.adapters ?? const [];
  final screens = [
    for (final g in show)
      for (final d in listOf(g['spdisplays_ndrvs']))
        {'name': _name(d), 'maker': '', 'year': '', 'res': '${d['_spdisplays_pixels'] ?? d['_spdisplays_resolution'] ?? ''}'},
  ];
  final hz = [for (final g in show) for (final d in listOf(g['spdisplays_ndrvs'])) RegExp(r'@ ([\d.]+)\s*Hz').firstMatch('${d['_spdisplays_resolution']}')?[1]].nonNulls.firstOrNull;
  final ram = <Map<String, dynamic>>[
    for (final m in _all(mem))
      if ('${m['dimm_size'] ?? m['SPMemoryDataType'] ?? ''}' case final s when RegExp(r'\d').hasMatch(s))
        {'slot': m['SPMemoryDataType'] != null ? 'Built in' : _name(m), 'size': (double.tryParse(RegExp(r'[\d.]+').firstMatch(s)![0]!) ?? 0) * 1073741824, 'speed': RegExp(r'\d+').firstMatch('${m['dimm_speed'] ?? ''}')?[0] ?? '', 'run': '', //
          'maker': '${m['dimm_manufacturer'] ?? ''}'.startsWith('0x') ? '' : '${m['dimm_manufacturer'] ?? ''}', 'part': '', 'form': '', 'type': '${m['dimm_type'] ?? ''}'},
  ];
  for (final x in ram) {
    x['size'] = (x['size'] as num).round();
  }
  final disks = readDisks(), fs = {for (final m in mounts()) m.$2: m.$3}, swap = swapUse(), cores = RegExp(r'proc (\d+):(\d+):(\d+)').firstMatch('${h['number_processors']}');
  final joined = listOf(blue.firstOrNull?['device_connected']), away = listOf(blue.firstOrNull?['device_not_connected']);
  final on = text[0].contains('enabled') || RegExp(r'State = [12]').hasMatch(text[0]);
  return {
    'system': {
      'name': info['name'], 'maker': 'Apple', 'model': '${h['machine_name'] ?? 'Mac'}', 'family': sysctlText('hw.model'), //
      'type': laptop ? 'Laptop' : (sysctlText('hw.model').startsWith('VirtualMac') ? 'Virtual machine' : ('${h['machine_name']}'.contains('iMac') ? 'All in one' : 'Desktop')),
      'board': '${h['model_number'] ?? ''}', 'bios': '${h['boot_rom_version'] ?? ''}', 'biosDate': '', 'firmware': appleChip ? 'Apple' : 'EFI', 'user': Platform.environment['USER'] ?? '',
    },
    'windows': {
      'name': distroName, 'version': macVersion, 'build': macBuild, 'arch': appleChip ? 'arm64 (Apple chip)' : 'x86_64 (Intel)', 'installed': '${info['installed'] ?? ''}'.split('T').first, //
      'boot': DateTime.now().subtract(uptime()).toString().substring(0, 16), 'lang': Platform.localeName, 'tz': '${_zone()} (${DateTime.now().timeZoneName})', 'desktop': '', 'plan': powerMode(), 'init': 'Darwin ${sysctlText('kern.osrelease')}',
    },
    'cpu': {
      'name': cpuModel(), 'maker': appleChip ? 'Apple' : 'Intel', 'cores': cpuCores(), 'threads': Platform.numberOfProcessors, 'mhz': sysctlInt('hw.cpufrequency') ~/ 1000000, //
      'l2': (appleChip ? sysctlInt('hw.perflevel0.l2cachesize') : sysctlInt('hw.l2cachesize')) ~/ 1024, 'l3': sysctlInt('hw.l3cachesize') ~/ 1024, 'socket': '1',
      'virt': sysctlInt('kern.hv_support') == 1, 'id': cores == null || cores[2] == '0' ? '' : '${cores[2]} fast cores and ${cores[3]} saving cores',
    },
    'gpus': [
      for (final (i, g) in show.indexed)
        {'name': '${g['sppci_model'] ?? _name(g)}', 'driver': 'part of macOS${g['sppci_cores'] == null ? '' : ', ${g['sppci_cores']} cores'}', 'date': '', 'mem': _vram('${g['spdisplays_vram'] ?? ''}'), 'res': i == 0 && screens.isNotEmpty ? screens.first['res'] : '', 'hz': i == 0 ? hz ?? '' : ''},
    ],
    'ram': ram, 'ramAll': memTotalBytes, 'ramSlots': appleChip ? null : ram.length, 'ramMax': 0,
    'disks': [for (final d in disks) {'name': d.model, 'size': d.size, 'bus': d.bus, 'media': d.ssd ? 'SSD' : 'Hard disk'}],
    'monitors': screens,
    'audio': {for (final x in _all(sound)) if (x['_items'] == null && _name(x).isNotEmpty) _name(x)}.toList(),
    'nics': [for (final a in adapters) if (a['hw'] == true) a],
    'usb': {for (final x in _all([...usb, ...usb2])) if (_name(x).isNotEmpty && !RegExp(r'^USB\s?[\d.]*\s?Bus$|\bhub\b', caseSensitive: false).hasMatch(_name(x))) _name(x)}.toList(),
    'bt': [for (final (l, yes) in [(joined, true), (away, false)]) for (final m in l) for (final k in m.keys) {'name': k, 'on': yes}],
    'cams': {for (final x in _all(cam)) _name(x)}.where((s) => s.isNotEmpty).toList(),
    'problems': const <Map<String, dynamic>>[],
    'more': {
      'serial': '', 'sku': '', 'pageFile': swap.$1, 'pageUsed': swap.$2, 'tpm': appleChip ? 'Secure Enclave (in the chip)' : (File('/usr/libexec/seputil').existsSync() && sysctlText('hw.model').isNotEmpty ? 'T2 chip, if this Mac has one' : ''), 'secureBoot': '',
      'volumes': [for (final d in disks) for (final l in d.letters) if (freeSpace(l) case final f?) {'l': l, 'n': '', 'fs': fs[l] ?? '', 'size': f.$2, 'free': f.$1}],
    },
    'security': {
      'firewall': on ? 'The firewall of macOS is on' : 'The firewall of macOS is off', 'on': on, //
      'lsm': [if (text[1].contains('enabled')) 'Gatekeeper', if (text[2].contains('enabled')) 'System Integrity Protection'].join(', '),
      'lockdown': '', 'vault': text[3].contains('is On'),
    },
  };
}

int _vram(String s) {
  final m = RegExp(r'([\d.]+)\s*(GB|MB)').firstMatch(s);
  return m == null ? 0 : (double.parse(m[1]!) * (m[2] == 'GB' ? 1073741824 : 1048576)).round();
}

/// "Asia/Dhaka", from the link macOS keeps for its clock.
String _zone() {
  try {
    return Link('/etc/localtime').targetSync().split('/zoneinfo/').last;
  } catch (_) {
    return '';
  }
}
