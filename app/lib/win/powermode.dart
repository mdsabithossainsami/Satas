// Windows power modes, switched without admin.
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

import '../core/store.dart';

enum PowerMode { ultra, saver, balanced, max }

final _pow = DynamicLibrary.open('powrprof.dll');
// A GUID passed "by value" is a pointer to 16 bytes on 64-bit Windows.
final _set = _pow.lookupFunction<Uint32 Function(Pointer<Uint8>), int Function(Pointer<Uint8>)>('PowerSetActiveOverlayScheme');
final _get = _pow.lookupFunction<Uint32 Function(Pointer<Uint8>), int Function(Pointer<Uint8>)>('PowerGetActualOverlayScheme');

const _saver = [0x77, 0xc7, 0x1c, 0x96, 0x47, 0x25, 0x9d, 0x4f, 0x81, 0x74, 0x7d, 0x86, 0x18, 0x1b, 0x8a, 0x7a];
const _best = [0xb5, 0x74, 0xd5, 0xde, 0xa0, 0x45, 0x42, 0x4f, 0x87, 0x37, 0x46, 0x34, 0x5c, 0x09, 0xc2, 0x38];

List<int> _overlay() {
  final p = calloc<Uint8>(16);
  try {
    return _get(p) == 0 ? List.of(p.asTypedList(16)) : const [];
  } finally {
    calloc.free(p);
  }
}

bool _setOverlay(List<int>? guid) {
  final p = calloc<Uint8>(16);
  try {
    if (guid != null) p.asTypedList(16).setAll(0, guid);
    return _set(p) == 0;
  } finally {
    calloc.free(p);
  }
}

bool _eq(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// The mode that is on now.
PowerMode powerMode() {
  if (Store.get('pw_ultra') != null) return PowerMode.ultra;
  final o = _overlay();
  if (_eq(o, _saver)) return PowerMode.saver;
  if (_eq(o, _best)) return PowerMode.max;
  return PowerMode.balanced;
}

/// Current (plugged in, on battery) value of one power setting.
Future<(int, int)?> _read(String group, String setting) async {
  final r = await Process.run('powercfg', ['/qh', 'SCHEME_CURRENT', group, setting]);
  final m = RegExp(r'0x([0-9a-fA-F]{8})\s*$', multiLine: true).allMatches('${r.stdout}').toList();
  if (r.exitCode != 0 || m.length < 2) return null;
  // the last two numbers are "Current AC" and "Current DC", in every language
  return (int.parse(m[m.length - 2].group(1)!, radix: 16), int.parse(m.last.group(1)!, radix: 16));
}

Future<void> _write(String group, String setting, int ac, int dc) async {
  await Process.run('powercfg', ['/setacvalueindex', 'SCHEME_CURRENT', group, setting, '$ac']);
  await Process.run('powercfg', ['/setdcvalueindex', 'SCHEME_CURRENT', group, setting, '$dc']);
}

Future<int?> _brightness([int? to]) async {
  final r = await Process.run('powershell', [
    '-NoProfile',
    '-NonInteractive',
    '-Command',
    to == null
        ? '(Get-CimInstance -Namespace root/wmi -ClassName WmiMonitorBrightness -ErrorAction SilentlyContinue | Select-Object -First 1).CurrentBrightness'
        : 'Get-CimInstance -Namespace root/wmi -ClassName WmiMonitorBrightnessMethods -ErrorAction SilentlyContinue | Select-Object -First 1 | Invoke-CimMethod -MethodName WmiSetBrightness -Arguments @{Timeout=1;Brightness=$to} | Out-Null',
  ]);
  return int.tryParse('${r.stdout}'.trim());
}

/// Ultra save: slowest processor limit, battery saver on, dim screen.
const ultraCpuLimit = 50, ultraBrightness = 20;

/// Switches the mode. Ultra save remembers the settings it changes and every other mode puts them back.
Future<bool> setPowerMode(PowerMode m) async {
  if (m != PowerMode.ultra) await _leaveUltra();
  switch (m) {
    case PowerMode.ultra:
      if (Store.get('pw_ultra') == null) {
        final cpu = await _read('SUB_PROCESSOR', 'PROCTHROTTLEMAX');
        final saver = await _read('SUB_ENERGYSAVER', 'ESBATTTHRESHOLD');
        final light = await _brightness();
        // Written down before anything changes, so it can always be put back.
        Store.put('pw_ultra', jsonEncode({'cpu': cpu == null ? null : [cpu.$1, cpu.$2], 'saver': saver == null ? null : [saver.$1, saver.$2], 'light': light}));
        if (cpu != null) await _write('SUB_PROCESSOR', 'PROCTHROTTLEMAX', ultraCpuLimit, ultraCpuLimit);
        if (saver != null) await _write('SUB_ENERGYSAVER', 'ESBATTTHRESHOLD', saver.$1, 100);
        await Process.run('powercfg', ['/setactive', 'SCHEME_CURRENT']);
        if (light != null && light > ultraBrightness) await _brightness(ultraBrightness);
      }
      return _setOverlay(_saver);
    case PowerMode.saver:
      return _setOverlay(_saver);
    case PowerMode.balanced:
      return _setOverlay(null);
    case PowerMode.max:
      return _setOverlay(_best);
  }
}

Future<void> _leaveUltra() async {
  final old = Store.jsonOf('pw_ultra');
  if (old is! Map) return;
  final cpu = old['cpu'], saver = old['saver'], light = old['light'];
  if (cpu is List) await _write('SUB_PROCESSOR', 'PROCTHROTTLEMAX', cpu[0] as int, cpu[1] as int);
  if (saver is List) await _write('SUB_ENERGYSAVER', 'ESBATTTHRESHOLD', saver[0] as int, saver[1] as int);
  await Process.run('powercfg', ['/setactive', 'SCHEME_CURRENT']);
  if (light is int) await _brightness(light);
  Store.put('pw_ultra', null);
}
