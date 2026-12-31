// The recorder's icon near the clock (windows/runner/tray.cpp): shows that Satas is working, and opens it.
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

import 'tracker.dart' show usageDir;

/// "Satas is on", with today's numbers.
String trayText(int seconds, int? clicks) {
  final m = seconds ~/ 60;
  final n = clicks?.toString().replaceAllMapped(RegExp(r'(\d)(?=(\d{3})+$)'), (x) => '${x[1]},');
  return ['Satas is on', 'Screen time today: ${m < 60 ? '$m min' : '${m ~/ 60} h ${m % 60} min'}', if (n != null) 'Keys and clicks today: $n'].join('\n');
}

class Tray {
  static final _exe = DynamicLibrary.executable();
  static final bool _ok = _exe.providesSymbol('SatasTrayStart');
  static final _show = _exe.lookupFunction<Void Function(Pointer<Utf16>), void Function(Pointer<Utf16>)>('SatasTrayShow');
  static NativeCallable<Void Function(Int32)>? _word;
  static String? _now;

  static File get _off => File('${usageDir.path}\\.noicon');
  static bool get on => !_off.existsSync();
  static set on(bool v) {
    if (v) {
      if (_off.existsSync()) _off.deleteSync();
    } else {
      usageDir.createSync(recursive: true);
      _off.writeAsStringSync('off');
    }
  }

  /// [onEnd] is called when Windows signs out or turns off: save and quit within about 3 seconds.
  static void start({required void Function() onEnd}) {
    if (!_ok || _word != null) return;
    final w = _word = NativeCallable<Void Function(Int32)>.listener((int what) {
      if (what == 2) return onEnd();
      on = false;
      show(null);
    });
    _exe.lookupFunction<Int32 Function(Pointer<NativeFunction<Void Function(Int32)>>), int Function(Pointer<NativeFunction<Void Function(Int32)>>)>('SatasTrayStart')(w.nativeFunction);
  }

  /// The icon with this text; null takes it away. Called often: Windows may refuse it while it is still starting.
  static void show(String? text) {
    if (!_ok || (text == null && _now == null)) return;
    _now = text;
    text == null ? _show(nullptr) : using((a) => _show(text.toNativeUtf16(allocator: a)));
  }
}
