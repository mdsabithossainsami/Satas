import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

import '../win/daylog.dart' show netBytes;
import '../win/native.dart' as nat;

/// Everything the menu bar asks Windows for. Small and fast: it runs every second.
class BarSys {
  static final _exe = DynamicLibrary.executable();
  static final ok = _exe.providesSymbol('SatasBarSize');
  static final _size = _exe.lookupFunction<Void Function(Int32), void Function(int)>('SatasBarSize');
  static final _effect = _exe.lookupFunction<Void Function(Int32, Uint32), void Function(int, int)>('SatasBarEffect');
  static final _front = _exe.lookupFunction<Int32 Function(Pointer<Utf16>, Int32), int Function(Pointer<Utf16>, int)>('SatasBarFront');
  static final _window = _exe.lookupFunction<Void Function(Int64, Int32), void Function(int, int)>('SatasBarWindow');
  static final _volume = _exe.lookupFunction<Float Function(Float), double Function(double)>('SatasBarVolume');
  static final _mute = _exe.lookupFunction<Int32 Function(Int32), int Function(int)>('SatasBarMute');
  static final _mic = _exe.lookupFunction<Int32 Function(Int32), int Function(int)>('SatasBarMicMute');
  static final _theme = _exe.lookupFunction<Void Function(), void Function()>('SatasBarThemeChanged');
  static final _full = _exe.lookupFunction<Int32 Function(), int Function()>('SatasBarFullScreen');

  static final _user32 = DynamicLibrary.open('user32.dll');
  static final _lock = _user32.lookupFunction<Int32 Function(), int Function()>('LockWorkStation');
  static final _key = _user32.lookupFunction<Void Function(Uint8, Uint8, Uint32, IntPtr), void Function(int, int, int, int)>('keybd_event');
  static final _suspend = DynamicLibrary.open('powrprof.dll').lookupFunction<Uint8 Function(Uint8, Uint8, Uint8), int Function(int, int, int)>('SetSuspendState');

  static void size(int logical) => ok ? _size(logical) : null;
  static void effect({required bool blur, required int argb}) {
    if (!ok) return;
    // Windows wants the colour as AABBGGRR.
    final a = (argb >> 24) & 0xff, r = (argb >> 16) & 0xff, g = (argb >> 8) & 0xff, b = argb & 0xff;
    _effect(blur ? 1 : 0, (a << 24) | (b << 16) | (g << 8) | r);
  }

  static bool get fullScreen => ok && _full() == 1;

  /// The app in front: (window, name, title, exe path).
  static (int, String, String, String) front() {
    if (!ok) return (0, 'Satas', '', '');
    return using((a) {
      final buf = a<Uint16>(1200).cast<Utf16>();
      _front(buf, 1200);
      final p = buf.toDartString().split('\t');
      return (int.tryParse(p[0]) ?? 0, p.length > 1 ? p[1] : '', p.length > 2 ? p[2] : '', p.length > 3 ? p[3] : '');
    });
  }

  /// 1 minimize, 2 maximize or restore, 3 close, 4 bring to front.
  static void window(int hwnd, int cmd) => ok && hwnd != 0 ? _window(hwnd, cmd) : null;

  static double get volume => ok ? _volume(-1) : -1;
  static set volume(double v) => ok ? _volume(v.clamp(0, 1)) : null;
  static bool get muted => ok && _mute(-1) == 1;
  static set muted(bool v) => ok ? _mute(v ? 1 : 0) : null;

  /// The microphone: null when there is none, else whether it is muted.
  static bool? get micMuted {
    final v = ok ? _mic(-1) : -1;
    return v < 0 ? null : v == 1;
  }

  static set micMuted(bool? v) => ok && v != null ? _mic(v ? 1 : 0) : null;

  static (int, int, DateTime)? _lastNet;

  /// Bytes a second, down and up, since the last call.
  static (double, double) net() {
    final b = netBytes(), t = DateTime.now(), l = _lastNet;
    _lastNet = (b.$1, b.$2, t);
    final s = l == null ? 0.0 : t.difference(l.$3).inMilliseconds / 1000;
    // a card that comes or goes makes the total jump
    if (l == null || s < 0.2 || b.$1 < l.$1 || b.$2 < l.$2) return (0, 0);
    return ((b.$1 - l.$1) / s, (b.$2 - l.$2) / s);
  }

  /// Windows' own "Safely remove hardware" window.
  static void eject() => run('rundll32.exe', ['shell32.dll,Control_RunDLL', 'hotplug.dll']);

  // ---------- power, CPU, memory ----------


  static (bool, int, bool, int, bool) power() => nat.power();
  static (int, int, int)? _lastCpu;
  static int cpu() {
    final t = nat.systemTimes();
    if (t == null) return 0;
    final l = _lastCpu;
    _lastCpu = t;
    if (l == null) return 0;
    final idle = t.$1 - l.$1, busy = (t.$2 - l.$2) + (t.$3 - l.$3);
    return busy <= 0 ? 0 : (((busy - idle) * 100) / busy).round().clamp(0, 100);
  }

  static int memory() => nat.memory().$1;

  // ---------- Wi-Fi ----------

  static Future<Map<String, String>> wifi() async {
    try {
      final r = await Process.run('netsh', ['wlan', 'show', 'interfaces']);
      final m = <String, String>{};
      for (final l in '${r.stdout}'.split('\n')) {
        final i = l.indexOf(':');
        if (i > 0) m.putIfAbsent(l.substring(0, i).trim(), () => l.substring(i + 1).trim());
      }
      return m;
    } catch (_) {
      return {};
    }
  }

  static Future<List<(String, int)>> networks() async {
    try {
      final r = await Process.run('netsh', ['wlan', 'show', 'networks', 'mode=bssid']);
      final out = <String, int>{};
      String? name;
      for (final l in '${r.stdout}'.split('\n')) {
        final t = l.trim();
        final s = RegExp(r'^SSID \d+ : (.*)$').firstMatch(t);
        if (s != null) {
          name = s[1]!.trim();
          continue;
        }
        final q = RegExp(r'^Signal\s*:\s*(\d+)%').firstMatch(t);
        if (q != null && name != null && name.isNotEmpty) {
          final v = int.parse(q[1]!);
          if ((out[name] ?? -1) < v) out[name] = v;
        }
      }
      final l = out.entries.map((e) => (e.key, e.value)).toList()..sort((a, b) => b.$2.compareTo(a.$2));
      return l;
    } catch (_) {
      return [];
    }
  }

  static Future<Set<String>> savedNetworks() async {
    try {
      final r = await Process.run('netsh', ['wlan', 'show', 'profiles']);
      return {for (final m in RegExp(r':\s*(.+)$', multiLine: true).allMatches('${r.stdout}')) m[1]!.trim()};
    } catch (_) {
      return {};
    }
  }

  static Future<void> join(String ssid) => Process.run('netsh', ['wlan', 'connect', 'name=$ssid']);

  // ---------- brightness (laptop screens) ----------

  static Future<int?> brightness() async {
    try {
      final r = await Process.run('powershell', ['-NoProfile', '-Command', '(Get-CimInstance -Namespace root/WMI -ClassName WmiMonitorBrightness -ErrorAction Stop | Select-Object -First 1).CurrentBrightness']);
      return int.tryParse('${r.stdout}'.trim());
    } catch (_) {
      return null;
    }
  }

  static Future<void> setBrightness(int v) => Process.run('powershell', [
        '-NoProfile',
        '-Command',
        '(Get-CimInstance -Namespace root/WMI -ClassName WmiMonitorBrightnessMethods | Select-Object -First 1) | Invoke-CimMethod -MethodName WmiSetBrightness -Arguments @{Timeout=1; Brightness=${v.clamp(0, 100)}}',
      ]);

  // ---------- light / dark ----------

  static const _personalize = r'HKCU\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize';

  static bool get dark {
    try {
      final r = Process.runSync('reg', ['query', _personalize, '/v', 'AppsUseLightTheme']);
      return '${r.stdout}'.contains('0x0');
    } catch (_) {
      return true;
    }
  }

  static Future<void> setDark(bool v) async {
    for (final k in ['AppsUseLightTheme', 'SystemUsesLightTheme']) {
      await Process.run('reg', ['add', _personalize, '/v', k, '/t', 'REG_DWORD', '/d', v ? '0' : '1', '/f']);
    }
    if (ok) _theme();
  }

  // ---------- actions ----------

  static void open(String what) => Process.start('explorer.exe', [what], mode: ProcessStartMode.detached).catchError((_) => Process.start('cmd', []));
  static void run(String exe, [List<String> args = const []]) => Process.start(exe, args, mode: ProcessStartMode.detached).catchError((_) => Process.start('cmd', []));
  static void lock() => _lock();
  static void sleep() => _suspend(0, 0, 0);

  /// Opens Windows search (Win + S).
  static void search() {
    _key(0x5B, 0, 0, 0);
    _key(0x53, 0, 0, 0);
    _key(0x53, 0, 2, 0);
    _key(0x5B, 0, 2, 0);
  }

  /// Screen mirroring: internal, clone, extend, external.
  static void display(String mode) => run('DisplaySwitch.exe', ['/$mode']);

  // ---------- About this PC ----------

  static String _reg(String key, String value) {
    try {
      final r = Process.runSync('reg', ['query', key, '/v', value]);
      final m = RegExp('$value\\s+REG_\\w+\\s+(.*)').firstMatch('${r.stdout}');
      return m?[1]?.trim() ?? '';
    } catch (_) {
      return '';
    }
  }

  static Map<String, String> about() {
    const nt = r'HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion';
    final build = int.tryParse(_reg(nt, 'CurrentBuild')) ?? 0;
    var name = _reg(nt, 'ProductName');
    if (build >= 22000) name = name.replaceFirst('Windows 10', 'Windows 11');
    final mem = nat.memory().$2;
    return {
      'name': Platform.localHostname,
      'os': name,
      'version': '${_reg(nt, 'DisplayVersion')} (build $build)',
      'cpu': _reg(r'HKLM\HARDWARE\DESCRIPTION\System\CentralProcessor\0', 'ProcessorNameString'),
      'memory': '${(mem / (1 << 30)).round()} GB',
      'maker': [_reg(r'HKLM\HARDWARE\DESCRIPTION\System\BIOS', 'SystemManufacturer'), _reg(r'HKLM\HARDWARE\DESCRIPTION\System\BIOS', 'SystemProductName')].where((s) => s.isNotEmpty).join(' '),
    };
  }
}
