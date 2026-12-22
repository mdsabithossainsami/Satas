import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

import '../core/store.dart';

/// Turns the Mac-style menu bar on and off: now and at every sign-in (current user, no admin).
class BarControl {
  static const _runKey = r'HKCU\Software\Microsoft\Windows\CurrentVersion\Run';
  static bool get on => Store.flagOf('bar_on');

  static Future<void> set(bool v) async {
    await Store.setFlag('bar_on', v);
    if (v) {
      await Process.run('reg', ['add', _runKey, '/v', 'Satas bar', '/t', 'REG_SZ', '/d', '"${Platform.resolvedExecutable}" --bar', '/f']);
      try {
        if (_stop.existsSync()) _stop.deleteSync();
      } catch (_) {}
      await Process.start(Platform.resolvedExecutable, ['--bar'], mode: ProcessStartMode.detached);
    } else {
      await Process.run('reg', ['delete', _runKey, '/v', 'Satas bar', '/f']);
    }
  }

  /// The installer writes "update" here so the old bar quits before its files are replaced.
  static File get _stop => File('${dataDir.path}\\bar.stop');
  static bool get askedToQuit {
    try {
      return _stop.existsSync() && _stop.readAsStringSync().trim() == 'update';
    } catch (_) {
      return false;
    }
  }

  /// Only one bar at a time.
  static bool only() {
    final exe = DynamicLibrary.executable();
    if (!exe.providesSymbol('SatasOnly')) return true;
    final f = exe.lookupFunction<Int32 Function(Pointer<Utf16>), int Function(Pointer<Utf16>)>('SatasOnly');
    return using((a) => f('Local\\SatasBar'.toNativeUtf16(allocator: a))) == 1;
  }
}

/// What stands on the right side of the bar, in the order the user likes.
class BarItems {
  /// id, name, what it is
  static const all = [
    ('net', 'Internet speed', 'Down and up, right now'),
    ('stats', 'Processor and memory', 'CPU 12%  RAM 54%'),
    ('eject', 'Safely remove', 'Before you pull out a USB drive'),
    ('mic', 'Microphone', 'Press to mute it'),
    ('battery', 'Battery', 'Percentage and how full it is'),
    ('wifi', 'Wi-Fi', 'Signal, and the networks near you'),
    ('volume', 'Sound', 'Volume and mute'),
    ('search', 'Search', 'Opens Windows search'),
    ('cc', 'Control Center', 'Wi-Fi, Bluetooth, brightness and more'),
    ('clock', 'Clock', 'Time, date and a calendar'),
  ];

  static List<String> get order {
    final ids = [for (final a in all) a.$1];
    final l = [for (final s in (Store.get('bar_order') ?? '').split(',').toSet()) if (ids.contains(s)) s];
    for (final (i, s) in ids.indexed) {
      if (!l.contains(s)) l.insert(i.clamp(0, l.length), s);
    }
    return l;
  }

  static void save(List<String> l) => Store.put('bar_order', l.join(','));
  static bool shown(String id) => Store.flagOf(id == 'stats' ? 'bar_cpu' : 'bar_show_$id', def: id != 'stats' && id != 'eject' && id != 'mic');
  static void show(String id, bool v) => Store.setFlag(id == 'stats' ? 'bar_cpu' : 'bar_show_$id', v);

  static void reset() {
    Store.put('bar_order', null);
    for (final a in all) {
      Store.put(a.$1 == 'stats' ? 'bar_cpu' : 'bar_show_${a.$1}', null);
    }
  }
}
