// Power modes of a Mac: "Low Power Mode" and, on some, "High Power". macOS lets only the administrator switch them, so
// it asks for the password.
import '../core/store.dart';
import 'elevate.dart';
import 'ps.dart';

enum PowerMode { ultra, saver, balanced, max }

PowerMode _now = PowerMode.balanced;
Set<PowerMode> powerModes = {PowerMode.saver, PowerMode.balanced};

/// How this Mac can switch: "password", or '' when it has no such modes.
String powerWay = '';

/// What "pmset -g" says is on now.
PowerMode modeFrom(String t) {
  int? n(String k) => int.tryParse(RegExp('^\\s*$k\\s+(\\d)', multiLine: true).firstMatch(t)?[1] ?? '');
  if (n('powermode') == 2 || n('highpowermode') == 1) return PowerMode.max;
  return n('powermode') == 1 || n('lowpowermode') == 1 ? PowerMode.saver : PowerMode.balanced;
}

/// Asks which mode is on now.
Future<PowerMode> readPowerMode() async {
  final r = await Future.wait([runText('/usr/bin/pmset', ['-g'], timeout: const Duration(seconds: 6)), runText('/usr/bin/pmset', ['-g', 'cap'], timeout: const Duration(seconds: 6))]);
  final cap = r[1];
  powerWay = RegExp(r'lowpowermode|powermode').hasMatch(cap) || RegExp(r'^\s*(low)?powermode\s', multiLine: true).hasMatch(r[0]) ? 'password' : '';
  powerModes = {PowerMode.saver, PowerMode.balanced, if (cap.contains('highpowermode')) PowerMode.max};
  if (Store.get('pw_ultra') != null) Store.put('pw_ultra', null); // from a backup of another PC
  return _now = modeFrom(r[0]);
}

/// The mode that was on when Satas last asked.
PowerMode powerMode() => _now;

/// macOS does not let other programs change the light of the screen.
int? brightness() => null;
Future<bool> setBrightness(int percent) async => false;
const ultraBrightness = 20;

/// Switches the mode.
Future<bool> setPowerMode(PowerMode m) async {
  if (powerWay.isEmpty) await readPowerMode();
  if (powerWay.isEmpty) return false;
  final high = powerModes.contains(PowerMode.max);
  final (ok, _) = await runAdmin(switch (m) {
    PowerMode.max => '/usr/bin/pmset -a highpowermode 1',
    PowerMode.balanced => '/usr/bin/pmset -a lowpowermode 0${high ? ' highpowermode 0' : ''}',
    _ => '/usr/bin/pmset -a lowpowermode 1',
  });
  if (ok) await readPowerMode();
  return ok;
}
