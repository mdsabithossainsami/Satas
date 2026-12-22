// Power modes, switched without a password: the service behind the switch in GNOME's and KDE's own menus.
import 'dart:convert';
import 'dart:io';

import '../core/paths.dart';
import '../core/store.dart';
import 'elevate.dart';
import 'ps.dart';

enum PowerMode { ultra, saver, balanced, max }

const _names = {PowerMode.saver: 'power-saver', PowerMode.balanced: 'balanced', PowerMode.max: 'performance'};
const _services = [('org.freedesktop.UPower.PowerProfiles', '/org/freedesktop/UPower/PowerProfiles'), ('net.hadess.PowerProfiles', '/net/hadess/PowerProfiles')];

(String, String)? _service;
PowerMode _now = PowerMode.balanced;
Set<PowerMode> powerModes = {PowerMode.ultra, PowerMode.saver, PowerMode.balanced, PowerMode.max};

/// How this PC can switch: with the service, by hand (needs the password), or not at all.
String powerWay = '';

/// Asks which mode is on now.
Future<PowerMode> readPowerMode() async {
  String? name;
  for (final s in _service != null ? [_service!] : _services) {
    final p = await dbusProps(s.$1, s.$2, s.$1);
    if (p['ActiveProfile'] is String) {
      _service = s;
      name = p['ActiveProfile'] as String;
      final have = {for (final x in listOf(p['Profiles'])) '${x['Profile']}'};
      if (have.isNotEmpty) powerModes = {PowerMode.ultra, for (final e in _names.entries) if (have.contains(e.value)) e.key};
      powerWay = 'service';
      break;
    }
  }
  if (name == null) {
    final f = readText('/sys/firmware/acpi/platform_profile');
    final epp = readText('/sys/devices/system/cpu/cpu0/cpufreq/energy_performance_preference');
    powerWay = f.isNotEmpty || epp.isNotEmpty ? 'files' : '';
    name = switch (f.isNotEmpty ? f : epp) { 'low-power' || 'quiet' || 'power' || 'balance_power' => 'power-saver', 'performance' => 'performance', _ => 'balanced' };
  }
  _now = _names.entries.firstWhere((e) => e.value == name, orElse: () => const MapEntry(PowerMode.balanced, '')).key;
  return powerMode();
}

/// The mode that was on when Satas last asked.
PowerMode powerMode() => Store.get('pw_ultra') != null ? PowerMode.ultra : _now;

// ---------------------------------------------------------------- the light of the screen

String? _light() {
  try {
    final l = [for (final d in Directory('/sys/class/backlight').listSync()) baseName(d.path)]..sort();
    // the graphics chip's own one is the exact one
    return l.where((n) => n.startsWith('intel') || n.startsWith('amdgpu') || n.startsWith('nvidia')).firstOrNull ?? l.firstOrNull;
  } catch (_) {
    return null;
  }
}

int? brightness() {
  final n = _light();
  if (n == null) return null;
  final now = readInt('/sys/class/backlight/$n/brightness'), max = readInt('/sys/class/backlight/$n/max_brightness');
  return now == null || max == null || max == 0 ? null : (now * 100 / max).round();
}

/// The person at the screen may change the light without a password.
Future<bool> setBrightness(int percent) async {
  final n = _light(), max = n == null ? null : readInt('/sys/class/backlight/$n/max_brightness');
  if (n == null || max == null) return false;
  final v = (max * percent.clamp(1, 100) / 100).round();
  final (code, _, _) = await run('gdbus', [
    'call', '--system', '--dest', 'org.freedesktop.login1', '--object-path', '/org/freedesktop/login1/session/auto', //
    '--method', 'org.freedesktop.login1.Session.SetBrightness', "'backlight'", "'$n'", 'uint32 $v',
  ]);
  if (code == 0) return true;
  return (await run('brightnessctl', ['set', '$percent%'])).$1 == 0;
}

/// Ultra save: the saver mode and a dim screen.
const ultraBrightness = 20;

Future<bool> _set(PowerMode m) async {
  final s = _service, name = _names[m]!;
  if (s != null) {
    final (code, _, _) = await run('gdbus', ['call', '--system', '--dest', s.$1, '--object-path', s.$2, '--method', 'org.freedesktop.DBus.Properties.Set', s.$1, 'ActiveProfile', "<'$name'>"]);
    if (code == 0) _now = m;
    return code == 0;
  }
  if (powerWay != 'files') return false;
  final (epp, prof) = switch (m) { PowerMode.max => ('performance', 'performance'), PowerMode.balanced => ('balance_performance', 'balanced'), _ => ('power', 'low-power') };
  final (ok, _) = await runAdmin('''
for f in /sys/devices/system/cpu/cpu*/cpufreq/energy_performance_preference; do [ -w "\$f" ] && echo $epp > "\$f"; done 2>/dev/null
p=/sys/firmware/acpi/platform_profile
if [ -w \$p ]; then echo $prof > \$p 2>/dev/null || { [ $prof = low-power ] && echo quiet > \$p; }; fi
exit 0''');
  if (ok) _now = m;
  return ok;
}

/// Switches the mode. Ultra save remembers the light of the screen and every other mode puts it back.
Future<bool> setPowerMode(PowerMode m) async {
  if (powerWay.isEmpty) await readPowerMode();
  if (m == PowerMode.ultra) {
    if (Store.get('pw_ultra') == null) {
      final light = brightness();
      Store.put('pw_ultra', jsonEncode({'light': light}));
      if (light != null && light > ultraBrightness) await setBrightness(ultraBrightness);
    }
    final ok = await _set(PowerMode.saver);
    return ok || brightness() != null;
  }
  final old = Store.jsonOf('pw_ultra');
  if (old is Map) {
    if (old['light'] is int) await setBrightness(old['light'] as int);
    Store.put('pw_ultra', null);
  }
  return _set(m);
}
