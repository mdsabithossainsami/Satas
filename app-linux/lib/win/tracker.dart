// Screen time: which app is in front, every 5 seconds. Only the app name is kept, on this PC.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../core/disk_history.dart';
import '../core/paths.dart';
import '../core/store.dart';
import '../core/safe_file.dart';
import 'alerts.dart' show showToast;
import 'backup.dart';
import 'clicks.dart' show ClickRecorder;
import 'cyber/watch.dart' show guardBackground;
import 'datalog.dart';
import 'daylog.dart';
import 'desktop_files.dart';
import 'disk.dart' show readDisks, refreshDisks;
import 'hotspot.dart';
import 'mem_log.dart';
import 'native.dart' show readProc;
import 'pc_events.dart';
import 'power_log.dart';
import 'recorder.dart';
import 'transfers.dart';
import 'updates.dart';
import 'wifi_log.dart';
import 'windows.dart';

export '../core/paths.dart' show usageDir;

File get _stopFile => File('${usageDir.path}/.stop');
File get _appFile => File('${usageDir.path}/.app'); // where Satas itself is: without it nothing is recorded
File _dayFile(DateTime d) => File('${usageDir.path}/${d.toIso8601String().substring(0, 10)}.json');

/// What the time is written under when the desktop does not tell which app is in front (GNOME and KDE on Wayland).
const allApps = 'All apps together';

/// Name of the app in front, or null when nothing is.
Future<String?> foregroundApp() async {
  if (!Windows.canSeeFront) return allApps;
  final w = await Windows.front();
  if (w == null) return null;
  final prog = baseName((readProc('/proc/${w.pid}/cmdline') ?? '').split('\x00').first.split(' ').first);
  final app = appByClass(w.cls) ?? (prog.isEmpty ? null : appByProgram(prog));
  final n = app?.name ?? (w.cls.isNotEmpty ? w.cls : prog);
  return n.isEmpty ? null : n;
}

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
      return _of(d, jsonDecode(_dayFile(d).readAsStringSync()) as Map);
    } catch (_) {
      return UsageDay(d, {}, List.filled(24, 0), [], 0);
    }
  }

  /// For the recorder, which writes the day back: an unreadable file must not look like an empty day.
  static UsageDay toContinue(DateTime d) => readKept(_dayFile(d), (j) => _of(d, j)) ?? UsageDay(d, {}, List.filled(24, 0), [], 0);

  static UsageDay _of(DateTime d, Map j) =>
      UsageDay(d, (j['apps'] as Map).map((k, v) => MapEntry('$k', (v as num).toInt())), (j['hours'] as List).map((e) => (e as num).toInt()).toList(),
          (j['sessions'] as List).map((s) => (s as List).map((e) => (e as num).toInt()).toList()).toList(), (j['switches'] as num?)?.toInt() ?? 0);

  void save() {
    usageDir.createSync(recursive: true);
    saveText(_dayFile(day), jsonEncode({'apps': apps, 'hours': hours, 'sessions': sessions, 'switches': switches}));
  }
}

File get _verFile => File('${usageDir.path}/.ver');

RandomAccessFile? _lock; // kept open while the recorder runs: closing it gives the lock back. It is read below, or the compiler would leave it out

/// True when no other recorder works on this data folder.
bool onlyRecorder() {
  try {
    usageDir.createSync(recursive: true);
    _lock = File('${usageDir.path}/.lock').openSync(mode: FileMode.append)..lockSync(FileLock.exclusive);
    return true;
  } catch (_) {
    return false;
  }
}

/// Background mode, every 15 minutes: one disk reading, and a warning when needed.
Future<void> recordDisks() async {
  if (appIsGone()) return;
  try {
    await refreshDisks(force: true);
    final alerts = DiskHistory.record(readDisks());
    if (alerts.isNotEmpty && Store.flagOf('alerts', def: true)) await showToast('Satas: disk warning', alerts.join('\n'));
  } catch (_) {}
}

/// Satas was deleted (an AppImage is just one file that people throw away): then its recorder must not go on by itself.
bool appIsGone() {
  try {
    final p = _appFile.readAsStringSync().trim();
    return p.isNotEmpty && !File(p).existsSync();
  } catch (_) {
    return false;
  }
}

/// Background loop (`satas-recorder --tracker`). Exits when the switch is turned off.
Future<void> runTracker() async {
  usageDir.createSync(recursive: true);
  if (appIsGone()) exit(0);
  // Only one recorder at a time, or everything is counted twice.
  if (!onlyRecorder()) exit(0);
  try {
    // left behind by an update that was broken off: it would stop every new recorder after 5 seconds
    if (_stopFile.existsSync() && _stopFile.readAsStringSync() == 'update') _stopFile.deleteSync();
  } catch (_) {}
  try {
    _verFile.writeAsStringSync(recorderBuild(File(Platform.resolvedExecutable)));
  } catch (_) {}
  const step = 5;
  UsageDay? begin;
  while (begin == null) {
    try {
      begin = UsageDay.toContinue(DateTime.now());
    } catch (_) {
      await Future<void>.delayed(const Duration(seconds: 2)); // today's file cannot be read right now: wait, never start an empty day over it
    }
  }
  var day = begin;
  String? last;
  var lastSave = DateTime.now();
  var lastActive = 0;
  // Hotspot devices and data use, every minute. Linux forgets both when it is turned off.
  Timer.periodic(const Duration(minutes: 1), (_) => HotLog.tick().catchError((_) {}));
  Timer.periodic(const Duration(seconds: 15), (_) => DataLog.look().catchError((_) {}));
  Timer.periodic(const Duration(minutes: 1), (_) => DataLog.tick().catchError((_) {}));
  DataLog.look().then((_) => DataLog.tick()).catchError((_) {});
  Timer(const Duration(minutes: 2), () => DataLog.sync(60).then((_) {}).catchError((_) {}));
  // Cyber Lab: Wi-Fi guard + bait files, every 2 minutes (each has its own off switch).
  Timer(const Duration(seconds: 90), () => guardBackground().catchError((_) {}));
  Timer.periodic(const Duration(minutes: 2), (_) => guardBackground().catchError((_) {}));
  var minutes = 0;
  Timer.periodic(const Duration(minutes: 1), (_) async {
    try {
      PowerLog.tick();
    } catch (_) {}
    RamLog.tick().catchError((_) {});
    DayLog.tick().catchError((_) {});
    WifiLog.tick().catchError((_) {});
    minutes++;
    if (minutes % 60 == 5) WifiLog.sync().catchError((_) {});
    // the free tools, the link lists and apps on this PC: looked at once a day
    if (minutes % 60 == 20) Updates.auto().catchError((_) {});
    if (minutes % 60 == 35) Backup.autoRun().catchError((_) {});
    if (minutes % 720 == 8) PcEvents.sync().then((_) {}).catchError((_) {});
    try {
      await refreshDisks();
      final disks = readDisks();
      UsbWatch.renew(disks);
      final alerts = DiskHistory.record(disks);
      if (alerts.isNotEmpty && Store.flagOf('alerts', def: true)) showToast('Satas: disk warning', alerts.join('\n')).catchError((_) {});
    } catch (_) {}
  });
  DayLog.tick().catchError((_) {});
  Timer.periodic(const Duration(seconds: 20), (_) {
    try {
      PowerLog.look();
    } catch (_) {}
  });
  var busy = false, locked = false, ticks = 0, seconds = 0;
  // Keys and clicks (numbers only): taken in every second, saved every 30.
  Timer.periodic(const Duration(seconds: 1), (_) {
    try {
      ClickRecorder.tick(save: ++seconds % 30 == 0, locked: locked);
    } catch (_) {}
  });
  void quit() {
    for (final save in [ClickRecorder.quit, () => day.save(), PowerLog.save]) {
      try {
        save();
      } catch (_) {}
    }
    exit(0);
  }

  // Signing out or turning off: Linux asks programs to end first.
  for (final s in [ProcessSignal.sigterm, ProcessSignal.sighup]) {
    s.watch().listen((_) => quit());
  }
  Timer.periodic(const Duration(seconds: step), (_) async {
    if (_stopFile.existsSync() || _lock == null) quit();
    if (busy) return;
    busy = true;
    try {
      try {
        UsbWatch.tick();
      } catch (_) {}
      if (ticks++ % 3 == 0) locked = await Windows.locked().catchError((_) => false);
      final app = locked || await Windows.idleMs() > 5 * 60 * 1000 ? null : await foregroundApp();
      final now = DateTime.now();
      if (now.day != day.day.day || now.month != day.day.month) {
        try {
          day.save();
          day = UsageDay.toContinue(now);
        } catch (_) {
          return; // tried again in 5 seconds
        }
      }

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
        day.save();
      }
    } catch (_) {
    } finally {
      busy = false;
    }
  });
  await Completer<void>().future;
}

/// Turns tracking on/off: starts the recorder now and at every sign-in (this account only, no password).
class Tracker {
  static File get _auto => File('$configHome/autostart/satas-recorder.desktop');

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
      _appFile.writeAsStringSync(satasFile);
      final exec = 'Exec=${execWord(installRecorder())} --tracker';
      final old = _auto.existsSync() ? _auto.readAsStringSync() : '';
      _auto.parent.createSync(recursive: true);
      // turned off in the list of apps that start by themselves: that stays as it is
      _auto.writeAsStringSync(old.contains('Exec=')
          ? old.replaceFirst(RegExp(r'^Exec=.*$', multiLine: true), exec)
          : '[Desktop Entry]\nType=Application\nName=Satas screen time\nComment=Keeps the screen time, data use and disk diary of Satas\n$exec\nIcon=app.satas.satas\nTerminal=false\nX-GNOME-Autostart-enabled=true\n');
      await ensureRunning();
    } else {
      _stopFile.writeAsStringSync('off');
      if (_auto.existsSync()) _auto.deleteSync();
    }
  }

  static Future<void> ensureRunning() async {
    if (!on) return;
    try {
      // After an update an older recorder may still run: ask it to save and quit, then start this one.
      installRecorder();
      final old = _verFile.existsSync() ? _verFile.readAsStringSync() : '';
      if (old.isNotEmpty && old != recorderBuild(recorderFile)) {
        _stopFile.writeAsStringSync('update');
        await Future<void>.delayed(const Duration(seconds: 7)); // it looks every 5 seconds
        if (!on) return; // turned off in the meantime
        if (_stopFile.existsSync()) _stopFile.deleteSync();
      }
      await startRecorder('--tracker');
    } catch (_) {}
  }
}
