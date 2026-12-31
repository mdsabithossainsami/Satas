// Screen time: which app is in front, every 5 seconds. Only the app name is kept, on this PC.
import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

import 'clicks.dart';
import 'alerts.dart' show showToast;
import 'backup.dart';
import 'transfers.dart';
import 'tray.dart';
import 'datalog.dart';
import 'daylog.dart';
import 'disk.dart' show readDisks;
import 'hotspot.dart';
import 'cyber/watch.dart' show guardBackground;
import 'native.dart' show idleMs;
import 'pc_events.dart';
import 'power_log.dart';
import 'updates.dart';
import 'wifi_log.dart';
import '../core/disk_history.dart';
import '../core/store.dart';

final _u32 = DynamicLibrary.open('user32.dll');
final _k32 = DynamicLibrary.open('kernel32.dll');
final _fg = _u32.lookupFunction<IntPtr Function(), int Function()>('GetForegroundWindow');
final _tid = _u32.lookupFunction<Uint32 Function(IntPtr, Pointer<Uint32>), int Function(int, Pointer<Uint32>)>('GetWindowThreadProcessId');
final _title = _u32.lookupFunction<Int32 Function(IntPtr, Pointer<Utf16>, Int32), int Function(int, Pointer<Utf16>, int)>('GetWindowTextW');
final _open = _k32.lookupFunction<IntPtr Function(Uint32, Int32, Uint32), int Function(int, int, int)>('OpenProcess');
final _close = _k32.lookupFunction<Int32 Function(IntPtr), int Function(int)>('CloseHandle');
final _image = _k32.lookupFunction<Int32 Function(IntPtr, Uint32, Pointer<Utf16>, Pointer<Uint32>), int Function(int, int, Pointer<Utf16>, Pointer<Uint32>)>(
    'QueryFullProcessImageNameW');

Directory get usageDir => Directory('${Platform.environment['LOCALAPPDATA']}\\Satas\\usage');
File get _stopFile => File('${usageDir.path}\\.stop');
File _dayFile(DateTime d) => File('${usageDir.path}\\${d.toIso8601String().substring(0, 10)}.json');

/// Name of the app in front, or null when locked / nothing.
String? foregroundApp() {
  final h = _fg();
  if (h == 0) return null;
  final pid = calloc<Uint32>();
  final buf = calloc<Uint16>(1024).cast<Utf16>();
  final len = calloc<Uint32>()..value = 1024;
  try {
    _tid(h, pid);
    final p = _open(0x1000, 0, pid.value);
    if (p == 0) return null;
    String path = '';
    if (_image(p, 0, buf, len) != 0) path = buf.toDartString(length: len.value);
    _close(p);
    var name = path.split('\\').last;
    if (name.toLowerCase().endsWith('.old')) name = name.substring(0, name.length - 4);
    if (name.toLowerCase().endsWith('.exe')) name = name.substring(0, name.length - 4);
    final low = name.toLowerCase();
    if (low == 'lockapp' || low.isEmpty) return null;
    if (low == 'applicationframehost') {
      // Store apps run inside a frame: the window title is the app's name.
      final n = _title(h, buf, 1024);
      name = n > 0 ? buf.toDartString(length: n).split(' - ').last.trim() : 'Store app';
    }
    if (low == 'explorer') name = 'File Explorer / Desktop';
    return _pretty[low] ?? name;
  } finally {
    calloc.free(pid);
    calloc.free(buf);
    calloc.free(len);
  }
}

const _pretty = {
  'brave': 'Brave', 'chrome': 'Chrome', 'msedge': 'Edge', 'firefox': 'Firefox', 'code': 'VS Code', 'satas': 'Satas', 'windowsterminal': 'Terminal',
  'whatsapp': 'WhatsApp', 'telegram': 'Telegram', 'discord': 'Discord', 'spotify': 'Spotify', 'vlc': 'VLC', 'winword': 'Word', 'excel': 'Excel',
  'powerpnt': 'PowerPoint', 'steam': 'Steam', 'studio64': 'Android Studio', 'claude': 'Claude', 'notepad': 'Notepad', 'acrobat': 'Acrobat',
};

/// One day of use: seconds per app, per hour, and when the PC was used.
class UsageDay {
  final DateTime day;
  final Map<String, int> apps;
  final List<int> hours; // seconds in each hour
  final List<List<int>> sessions; // [start, end] epoch seconds
  int switches;
  UsageDay(this.day, this.apps, this.hours, this.sessions, this.switches);

  int get total => apps.values.fold(0, (a, b) => a + b);

  static UsageDay read(DateTime d) {
    try {
      final j = jsonDecode(_dayFile(d).readAsStringSync()) as Map;
      return UsageDay(d, (j['apps'] as Map).map((k, v) => MapEntry('$k', (v as num).toInt())), (j['hours'] as List).map((e) => (e as num).toInt()).toList(),
          (j['sessions'] as List).map((s) => (s as List).map((e) => (e as num).toInt()).toList()).toList(), (j['switches'] as num?)?.toInt() ?? 0);
    } catch (_) {
      return UsageDay(d, {}, List.filled(24, 0), [], 0);
    }
  }

  void save() {
    usageDir.createSync(recursive: true);
    final f = _dayFile(day);
    final tmp = File('${f.path}.tmp')..writeAsStringSync(jsonEncode({'apps': apps, 'hours': hours, 'sessions': sessions, 'switches': switches}));
    tmp.renameSync(f.path);
  }
}

File get _verFile => File('${usageDir.path}\\.ver');

/// Which copy and build of Satas this is.
String _version() {
  final exe = Platform.resolvedExecutable;
  return '$exe|${File('${File(exe).parent.path}\\data\\app.so').statSync().modified.toIso8601String()}';
}


/// Background loop (`Satas.exe --tracker`). Exits when the switch is turned off.
Future<void> runTracker() async {
  usageDir.createSync(recursive: true);
  // Only one recorder at a time, or everything is counted twice. Windows itself holds this (a named mutex): a lock
  // on a file was given back as soon as Dart tidied up its memory.
  if (!onlyRecorder()) exit(0);
  try {
    // left behind by an update that was broken off: it would stop every new recorder after 5 seconds
    if (_stopFile.existsSync() && _stopFile.readAsStringSync() == 'update') _stopFile.deleteSync();
  } catch (_) {}
  try {
    _verFile.writeAsStringSync(_version());
  } catch (_) {}
  const step = 5;
  var day = UsageDay.read(DateTime.now());
  String? last;
  var lastSave = DateTime.now();
  var lastActive = 0;
  // Hotspot devices every minute, and Windows' data use saved every 3 hours (kept forever).
  Timer.periodic(const Duration(minutes: 1), (_) => HotLog.tick().catchError((_) {}));
  // Cyber Lab: Wi-Fi guard + bait files, every 2 minutes (each has its own off switch).
  Timer(const Duration(seconds: 90), () => guardBackground().catchError((_) {}));
  Timer.periodic(const Duration(minutes: 2), (_) => guardBackground().catchError((_) {}));
  Future<void> dataSync() => DataLog.sync(DataLog.empty ? 60 : 3).then((_) {}).catchError((_) {});
  Future.delayed(const Duration(minutes: 2), dataSync);
  Timer.periodic(const Duration(hours: 3), (_) => dataSync());
  // Key and click counts (numbers only), and which apps use the processor and battery.
  var ticks = 0, minutes = 0;
  ClickRecorder.tick(save: false);
  Timer.periodic(const Duration(minutes: 1), (_) {
    try {
      PowerLog.tick();
    } catch (_) {}
    DayLog.tick().catchError((_) {});
    minutes++;
    {
      try {
        final disks = readDisks();
        UsbWatch.renew(disks);
        final alerts = DiskHistory.record(disks);
        if (alerts.isNotEmpty && Store.flagOf('alerts', def: true)) showToast('Satas: disk warning', alerts.join('\n')).catchError((_) {});
      } catch (_) {}
    }
    if (minutes % 60 == 5) WifiLog.sync().catchError((_) {});
    // the free tools, the link lists and apps on this PC: looked at once a day
    if (minutes % 60 == 20) Updates.auto().catchError((_) {});
    if (minutes % 60 == 35) Backup.autoRun().catchError((_) {});
    if (minutes % 720 == 8) PcEvents.sync().then((_) {}).catchError((_) {});
  });
  Timer.periodic(const Duration(seconds: 20), (_) {
    try {
      PowerLog.look();
    } catch (_) {}
  });
  DayLog.tick().catchError((_) {});
  Never quit() {
    for (final save in [() => ClickRecorder.tick(save: true), PowerLog.save, () => day.save()]) {
      try {
        save();
      } catch (_) {}
    }
    Tray.show(null);
    exit(0);
  }

  Tray.start(onEnd: quit); // Windows signs out or turns off
  Timer.periodic(const Duration(seconds: step), (_) {
    if (_stopFile.existsSync()) quit();
    try {
      ClickRecorder.tick(save: ++ticks % 6 == 0);
    } catch (_) {}
    try {
      Tray.show(Tray.on ? trayText(day.total, ClickRecorder.on && ClickRecorder.today?.$1 == dayOf(DateTime.now()) ? ClickRecorder.today!.$2 : null) : null);
    } catch (_) {}
    try {
      UsbWatch.tick();
    } catch (_) {}
    final now = DateTime.now();
    if (now.day != day.day.day) {
      day.save();
      day = UsageDay.read(now);
    }
    final app = idleMs() > 5 * 60 * 1000 ? null : foregroundApp();
    final sec = now.millisecondsSinceEpoch ~/ 1000;
    if (app != null) {
      day.apps[app] = (day.apps[app] ?? 0) + step;
      day.hours[now.hour] += step;
      if (app != last) day.switches++;
      // a new session when the PC was not used for 2+ minutes
      if (day.sessions.isEmpty || sec - lastActive > 120) {
        day.sessions.add([sec - step, sec]);
      } else {
        day.sessions.last[1] = sec;
      }
      lastActive = sec;
    }
    last = app;
    if (now.difference(lastSave).inSeconds >= 60) {
      lastSave = now;
      try {
        day.save();
      } catch (_) {}
    }
  });
  await Completer<void>().future;
}

/// Turns tracking on/off: starts the tracker now and at every sign-in (current user only, no admin).
class Tracker {
  static const _runKey = r'HKCU\Software\Microsoft\Windows\CurrentVersion\Run';
  static bool get on {
    try {
      return _stopFile.readAsStringSync() == 'update'; // only making room for a newer recorder
    } catch (_) {
      return !_stopFile.existsSync();
    }
  }

  static Future<void> set(bool v) async {
    usageDir.createSync(recursive: true);
    if (v) {
      if (_stopFile.existsSync()) _stopFile.deleteSync();
      await Process.run('reg', ['add', _runKey, '/v', 'Satas screen time', '/t', 'REG_SZ', '/d', '"${Platform.resolvedExecutable}" --tracker', '/f']);
      await ensureRunning();
    } else {
      _stopFile.writeAsStringSync('off');
      await Process.run('reg', ['delete', _runKey, '/v', 'Satas screen time', '/f']);
    }
  }

  /// Every 15 minutes, from Windows' own list of tasks: when the recorder was ended by something, it starts again.
  static Future<void> revive() async {
    if (on && !recorderRuns()) await Process.start(Platform.resolvedExecutable, ['--tracker'], mode: ProcessStartMode.detached);
  }

  static Future<void> ensureRunning() async {
    if (!on) return;
    try {
      // After an update an older recorder may still run: ask it to save and quit, then start this one.
      final old = _verFile.existsSync() ? _verFile.readAsStringSync() : '';
      if (old != _version()) {
        _stopFile.writeAsStringSync('update');
        await Future<void>.delayed(const Duration(seconds: 7)); // it looks every 5 seconds
        if (!on) return; // turned off in the meantime
        if (_stopFile.existsSync()) _stopFile.deleteSync();
      }
      await Process.start(Platform.resolvedExecutable, ['--tracker'], mode: ProcessStartMode.detached);
    } catch (_) {}
  }
}
