// Every running program, straight from Windows in one fast call (no admin, no PowerShell):
// processor time, memory, threads, handles and disk use. Also: end a program, change its
// priority, free its unused memory, and read its name and icon.
import 'dart:async';
import 'dart:ffi';
import 'dart:io' show Platform, pid;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:ffi/ffi.dart';

final _nt = DynamicLibrary.open('ntdll.dll');
final _k32 = DynamicLibrary.open('kernel32.dll');
final _u32 = DynamicLibrary.open('user32.dll');
final _gdi = DynamicLibrary.open('gdi32.dll');
final _shell = DynamicLibrary.open('shell32.dll');
final _ver = DynamicLibrary.open('version.dll');

final _ntQuery = _nt.lookupFunction<Int32 Function(Uint32, Pointer, Uint32, Pointer<Uint32>), int Function(int, Pointer, int, Pointer<Uint32>)>('NtQuerySystemInformation');
final _open = _k32.lookupFunction<IntPtr Function(Uint32, Int32, Uint32), int Function(int, int, int)>('OpenProcess');
final _close = _k32.lookupFunction<Int32 Function(IntPtr), int Function(int)>('CloseHandle');
final _terminate = _k32.lookupFunction<Int32 Function(IntPtr, Uint32), int Function(int, int)>('TerminateProcess');
final _image = _k32.lookupFunction<Int32 Function(IntPtr, Uint32, Pointer<Utf16>, Pointer<Uint32>), int Function(int, int, Pointer<Utf16>, Pointer<Uint32>)>(
    'QueryFullProcessImageNameW');
final _setPriority = _k32.lookupFunction<Int32 Function(IntPtr, Uint32), int Function(int, int)>('SetPriorityClass');
final _getPriority = _k32.lookupFunction<Uint32 Function(IntPtr), int Function(int)>('GetPriorityClass');
final _emptyWs = _k32.lookupFunction<Int32 Function(IntPtr), int Function(int)>('K32EmptyWorkingSet');
final _perfInfo = _k32.lookupFunction<Int32 Function(Pointer<Uint8>, Uint32), int Function(Pointer<Uint8>, int)>('K32GetPerformanceInfo');
final _findWindowEx =
    _u32.lookupFunction<IntPtr Function(IntPtr, IntPtr, Pointer<Utf16>, Pointer<Utf16>), int Function(int, int, Pointer<Utf16>, Pointer<Utf16>)>('FindWindowExW');
final _windowPid = _u32.lookupFunction<Uint32 Function(IntPtr, Pointer<Uint32>), int Function(int, Pointer<Uint32>)>('GetWindowThreadProcessId');
final _visible = _u32.lookupFunction<Int32 Function(IntPtr), int Function(int)>('IsWindowVisible');
final _dwmGet = DynamicLibrary.open('dwmapi.dll')
    .lookupFunction<Int32 Function(IntPtr, Uint32, Pointer<Uint32>, Uint32), int Function(int, int, Pointer<Uint32>, int)>('DwmGetWindowAttribute');
final _titleLen = _u32.lookupFunction<Int32 Function(IntPtr), int Function(int)>('GetWindowTextLengthW');
final _post = _u32.lookupFunction<Int32 Function(IntPtr, Uint32, IntPtr, IntPtr), int Function(int, int, int, int)>('PostMessageW');
final _foreground = _u32.lookupFunction<IntPtr Function(), int Function()>('GetForegroundWindow');

final int cpuCount = Platform.numberOfProcessors;

/// One running process at one moment. Times are in 100 ns units, sizes in bytes.
class Proc {
  final int id, parent, threads, handles, cpu, created, memory, privateMem, peakMem, pageFaults;
  final int read, written, other, basePriority, session;
  final String exe;
  const Proc(this.id, this.parent, this.exe, this.threads, this.handles, this.cpu, this.created, this.memory, this.privateMem, this.peakMem, this.pageFaults,
      this.read, this.written, this.other, this.basePriority, this.session);

  /// Same process in two readings (Windows reuses process numbers).
  String get key => '$id:$created';
  DateTime get started => DateTime.fromMicrosecondsSinceEpoch((created - 116444736000000000) ~/ 10);
}

class ProcThread {
  final int tid, cpu, priority, state, reason, switches;
  const ProcThread(this.tid, this.cpu, this.priority, this.state, this.reason, this.switches);
  String get stateText => switch (state) { 2 => 'Running', 1 || 3 || 7 => 'Ready', 5 => _reasons[reason] ?? 'Waiting', 4 => 'Ended', _ => 'Starting' };
  static const _reasons = {5: 'Suspended', 4: 'Sleeping', 11: 'Sleeping', 15: 'Waiting (queue)', 6: 'Waiting (user)', 13: 'Waiting (user)'};
}

Pointer<Uint8> _buf = nullptr;
int _bufSize = 0;

/// Runs [f] over the raw list Windows returns. The memory is reused between calls.
T? _withList<T>(T Function(Pointer<Uint8> p, ByteData d) f) {
  final need = calloc<Uint32>();
  try {
    for (var i = 0; i < 6; i++) {
      if (_bufSize == 0) {
        _bufSize = 1 << 20;
        _buf = calloc<Uint8>(_bufSize);
      }
      final r = _ntQuery(5, _buf, _bufSize, need); // SystemProcessInformation
      if (r == 0) return f(_buf, ByteData.sublistView(_buf.asTypedList(_bufSize)));
      if (r.toUnsigned(32) != 0xC0000004) return null; // only "too small" is worth another try
      calloc.free(_buf);
      _bufSize = need.value + (256 << 10);
      _buf = calloc<Uint8>(_bufSize);
    }
    return null;
  } finally {
    calloc.free(need);
  }
}

List<Proc> readProcs() =>
    _withList((p, d) {
      const le = Endian.little;
      final out = <Proc>[];
      var o = 0;
      while (true) {
        final id = d.getInt64(o + 80, le);
        final len = d.getUint16(o + 56, le);
        final ptr = d.getInt64(o + 64, le);
        final exe = id == 0 ? 'Idle' : (ptr == 0 || len == 0 ? 'System' : Pointer<Utf16>.fromAddress(ptr).toDartString(length: len ~/ 2));
        out.add(Proc(
          id,
          d.getInt64(o + 88, le),
          exe,
          d.getUint32(o + 4, le),
          d.getUint32(o + 96, le),
          d.getInt64(o + 40, le) + d.getInt64(o + 48, le),
          d.getInt64(o + 32, le),
          d.getInt64(o + (exe == 'Memory Compression' ? 144 : 8), le), // private working set: the number Task Manager shows
          d.getInt64(o + 200, le),
          d.getInt64(o + 136, le),
          d.getUint32(o + 16, le),
          d.getInt64(o + 232, le),
          d.getInt64(o + 240, le),
          d.getInt64(o + 248, le),
          d.getInt32(o + 72, le),
          d.getUint32(o + 100, le),
        ));
        final next = d.getUint32(o, le);
        if (next == 0) break;
        o += next;
      }
      return out;
    }) ??
    const [];

/// The threads of the given processes.
Map<int, List<ProcThread>> readThreads(Set<int> pids) =>
    _withList((p, d) {
      const le = Endian.little;
      final out = <int, List<ProcThread>>{};
      var o = 0;
      while (true) {
        final id = d.getInt64(o + 80, le);
        if (pids.contains(id)) {
          final n = d.getUint32(o + 4, le);
          out[id] = [
            for (var i = 0, t = o + 256; i < n; i++, t += 80)
              ProcThread(d.getInt64(t + 48, le), d.getInt64(t, le) + d.getInt64(t + 8, le), d.getInt32(t + 56, le), d.getUint32(t + 68, le), d.getUint32(t + 72, le),
                  d.getUint32(t + 64, le)),
          ];
        }
        final next = d.getUint32(o, le);
        if (next == 0) break;
        o += next;
      }
      return out;
    }) ??
    const {};

/// Busy and total time of every processor thread since start.
List<(int, int)> readCores() {
  final size = 48 * cpuCount;
  final p = calloc<Uint8>(size);
  try {
    if (_ntQuery(8, p, size, nullptr) != 0) return const [];
    final d = ByteData.sublistView(p.asTypedList(size));
    return [
      for (var i = 0; i < cpuCount; i++)
        () {
          final idle = d.getInt64(i * 48, Endian.little), total = d.getInt64(i * 48 + 8, Endian.little) + d.getInt64(i * 48 + 16, Endian.little);
          return (total - idle, total); // kernel time includes idle
        }(),
    ];
  } finally {
    calloc.free(p);
  }
}

/// Totals for the whole PC, in bytes.
class MemInfo {
  final int commit, commitLimit, commitPeak, total, available, cache, kernelPaged, kernelNonpaged, handles, processes, threads;
  const MemInfo(this.commit, this.commitLimit, this.commitPeak, this.total, this.available, this.cache, this.kernelPaged, this.kernelNonpaged, this.handles,
      this.processes, this.threads);
  int get used => total - available;

  static MemInfo? read() {
    final p = calloc<Uint8>(104);
    try {
      if (_perfInfo(p, 104) == 0) return null;
      final d = ByteData.sublistView(p.asTypedList(104));
      final page = d.getUint64(80, Endian.little);
      int v(int i) => d.getUint64(8 + i * 8, Endian.little) * page;
      return MemInfo(v(0), v(1), v(2), v(3), v(4), v(5), v(7), v(8), d.getUint32(88, Endian.little), d.getUint32(92, Endian.little), d.getUint32(96, Endian.little));
    } finally {
      calloc.free(p);
    }
  }
}

// ---------------------------------------------------------------- names

final _paths = <String, String>{}; // process key -> full path ('' = Windows keeps it private)
final _names = <String, String>{}; // full path -> friendly name

String procPath(Proc p) {
  final known = _paths[p.key];
  if (known != null) return known;
  if (_paths.length > 4000) _paths.clear();
  var path = '';
  final h = p.id <= 4 ? 0 : _open(0x1000, 0, p.id);
  if (h != 0) {
    final buf = calloc<Uint16>(1024).cast<Utf16>();
    final len = calloc<Uint32>()..value = 1024;
    if (_image(h, 0, buf, len) != 0) path = buf.toDartString(length: len.value);
    calloc.free(buf);
    calloc.free(len);
    _close(h);
  }
  return _paths[p.key] = path;
}

final _verSize = _ver.lookupFunction<Uint32 Function(Pointer<Utf16>, Pointer<Uint32>), int Function(Pointer<Utf16>, Pointer<Uint32>)>('GetFileVersionInfoSizeW');
final _verInfo =
    _ver.lookupFunction<Int32 Function(Pointer<Utf16>, Uint32, Uint32, Pointer), int Function(Pointer<Utf16>, int, int, Pointer)>('GetFileVersionInfoW');
final _verQuery = _ver.lookupFunction<Int32 Function(Pointer, Pointer<Utf16>, Pointer<Pointer<Uint8>>, Pointer<Uint32>),
    int Function(Pointer, Pointer<Utf16>, Pointer<Pointer<Uint8>>, Pointer<Uint32>)>('VerQueryValueW');

/// What the program calls itself ("Brave Browser"), read from its file.
String? _describe(String path) => using((a) {
      final p = path.toNativeUtf16(allocator: a);
      final n = _verSize(p, a<Uint32>());
      if (n == 0) return null;
      final data = a<Uint8>(n);
      if (_verInfo(p, 0, n, data) == 0) return null;
      final out = a<Pointer<Uint8>>();
      final len = a<Uint32>();
      if (_verQuery(data, r'\VarFileInfo\Translation'.toNativeUtf16(allocator: a), out, len) == 0 || len.value < 4) return null;
      final t = ByteData.sublistView(out.value.asTypedList(4));
      String h(int v) => v.toRadixString(16).padLeft(4, '0');
      final lang = '${h(t.getUint16(0, Endian.little))}${h(t.getUint16(2, Endian.little))}';
      if (_verQuery(data, '\\StringFileInfo\\$lang\\FileDescription'.toNativeUtf16(allocator: a), out, len) == 0 || len.value < 2) return null;
      final s = out.value.cast<Utf16>().toDartString().trim();
      return s.isEmpty || s.length > 60 ? null : s;
    });

const _known = {
  'idle': 'Idle', 'system': 'Windows (System)', 'registry': 'Windows registry', 'memory compression': 'Compressed memory', 'secure system': 'Secure System', //
  'svchost': 'Windows services', 'csrss': 'Windows client server', 'dwm': 'Windows display (DWM)', 'lsass': 'Windows sign-in security', 'services': 'Services manager',
  'msmpeng': 'Microsoft Defender', 'explorer': 'Windows Explorer', 'searchindexer': 'Windows Search', 'wmiprvse': 'Windows info service (WMI)', 'satas': 'Satas',
  'msedgewebview2': 'Edge WebView (inside apps)', 'audiodg': 'Windows audio', 'conhost': 'Console window host', 'powershell': 'PowerShell', 'cmd': 'Command Prompt',
  'code': 'VS Code', 'dart': 'Dart', 'java': 'Java',
};

String procName(Proc p) {
  var exe = p.exe;
  if (exe.toLowerCase().endsWith('.old')) exe = exe.substring(0, exe.length - 4);
  if (exe.toLowerCase().endsWith('.exe')) exe = exe.substring(0, exe.length - 4);
  final k = _known[exe.toLowerCase()];
  if (k != null) return k;
  final path = procPath(p);
  if (path.isEmpty) return exe;
  return _names[path] ??= _describe(path) ?? exe;
}

/// Parts of Windows that must keep running: ending one freezes or restarts the PC.
const _critical = {
  'system', 'idle', 'registry', 'memory compression', 'secure system', 'smss.exe', 'csrss.exe', 'wininit.exe', 'winlogon.exe', 'services.exe', 'lsass.exe', //
  'lsaiso.exe', 'svchost.exe', 'dwm.exe', 'fontdrvhost.exe', 'sihost.exe', 'ntoskrnl.exe', 'msmpeng.exe', 'vmmem', 'vmmemsecure.exe',
};
bool isCritical(Proc p) => p.id <= 4 || _critical.contains(p.exe.toLowerCase());

// ---------------------------------------------------------------- control

/// Windows that belong to each process: only these count as "open apps".
Map<int, List<int>> appWindows() {
  final out = <int, List<int>>{};
  final p = calloc<Uint32>();
  try {
    var h = 0;
    for (var i = 0; i < 5000; i++) {
      h = _findWindowEx(0, h, nullptr, nullptr);
      if (h == 0) break;
      if (_visible(h) == 0 || _titleLen(h) == 0) continue;
      p.value = 0;
      _dwmGet(h, 14, p, 4); // "cloaked": Windows keeps it ready but nobody can see it
      if (p.value != 0) continue;
      _windowPid(h, p);
      (out[p.value] ??= []).add(h);
    }
  } finally {
    calloc.free(p);
  }
  return out;
}

int foregroundPid() {
  final p = calloc<Uint32>();
  try {
    final h = _foreground();
    if (h == 0) return 0;
    _windowPid(h, p);
    return p.value;
  } finally {
    calloc.free(p);
  }
}

/// Is this still the same process, not a new one that got the same number?
bool _same(Proc p) => readProcs().any((x) => x.key == p.key);

/// Asks an app to close, like pressing its X. It can still ask to save. False when it has no window.
bool askClose(List<Proc> procs) {
  final w = appWindows();
  var any = false;
  for (final p in procs) {
    if (!isCritical(p) && p.id != pid) {
      for (final h in w[p.id] ?? const <int>[]) {
        _post(h, 0x0010, 0, 0); // WM_CLOSE
        any = true;
      }
    }
  }
  return any;
}

/// Ends processes at once. Returns how many ended and how many Windows refused.
(int, int) endNow(List<Proc> procs) {
  final live = {for (final p in readProcs()) p.key};
  var ok = 0, no = 0;
  for (final p in procs) {
    if (isCritical(p) || p.id == pid || !live.contains(p.key)) continue;
    final h = _open(0x0001, 0, p.id);
    if (h == 0) {
      no++;
      continue;
    }
    _terminate(h, 1) != 0 ? ok++ : no++;
    _close(h);
  }
  return (ok, no);
}

const priorities = [(0x40, 'Low'), (0x4000, 'Below normal'), (0x20, 'Normal'), (0x8000, 'Above normal'), (0x80, 'High')];

int priorityOf(Proc p) {
  final h = _open(0x1000, 0, p.id);
  if (h == 0) return 0;
  final v = _getPriority(h);
  _close(h);
  return v;
}

bool setPriority(Proc p, int cls) {
  if (isCritical(p) || !_same(p)) return false;
  final h = _open(0x0200, 0, p.id);
  if (h == 0) return false;
  final ok = _setPriority(h, cls) != 0;
  _close(h);
  return ok;
}

/// Asks apps to hand back memory they are not using right now. Nothing is closed and no data is lost;
/// an app reads its memory back when it needs it. The app in front is left alone so it stays fast.
/// Returns (bytes that became free, apps touched).
Future<(int, int)> freeMemory({Set<int>? only}) async {
  final before = MemInfo.read()?.available ?? 0;
  final front = foregroundPid();
  var n = 0;
  for (final p in readProcs()) {
    if (isCritical(p) || p.id == pid) continue;
    if (only != null ? !only.contains(p.id) : p.id == front) continue;
    final h = _open(0x1100, 0, p.id); // set quota + limited query
    if (h == 0) continue;
    if (_emptyWs(h) != 0) n++;
    _close(h);
    if (n % 25 == 24) await Future<void>.delayed(Duration.zero); // keep the window smooth
  }
  await Future<void>.delayed(const Duration(milliseconds: 700));
  final after = MemInfo.read()?.available ?? 0;
  return (after > before ? after - before : 0, n);
}

// ---------------------------------------------------------------- icons

final _shGetFileInfo = _shell.lookupFunction<IntPtr Function(Pointer<Utf16>, Uint32, Pointer<Uint8>, Uint32, Uint32), int Function(Pointer<Utf16>, int, Pointer<Uint8>, int, int)>(
    'SHGetFileInfoW');
final _getIconInfo = _u32.lookupFunction<Int32 Function(IntPtr, Pointer<Uint8>), int Function(int, Pointer<Uint8>)>('GetIconInfo');
final _destroyIcon = _u32.lookupFunction<Int32 Function(IntPtr), int Function(int)>('DestroyIcon');
final _getDc = _u32.lookupFunction<IntPtr Function(IntPtr), int Function(int)>('GetDC');
final _releaseDc = _u32.lookupFunction<Int32 Function(IntPtr, IntPtr), int Function(int, int)>('ReleaseDC');
final _getObject = _gdi.lookupFunction<Int32 Function(IntPtr, Int32, Pointer<Uint8>), int Function(int, int, Pointer<Uint8>)>('GetObjectW');
final _deleteObject = _gdi.lookupFunction<Int32 Function(IntPtr), int Function(int)>('DeleteObject');
final _getDiBits = _gdi.lookupFunction<Int32 Function(IntPtr, IntPtr, Uint32, Uint32, Pointer<Uint8>, Pointer<Uint8>, Uint32),
    int Function(int, int, int, int, Pointer<Uint8>, Pointer<Uint8>, int)>('GetDIBits');

final _icons = <String, Future<ui.Image?>>{};

/// The icon of a program file, kept in memory.
Future<ui.Image?> exeIcon(String path) => path.isEmpty ? Future.value(null) : _icons[path] ??= _readIcon(path);

Future<ui.Image?> _readIcon(String path) async {
  final raw = using<(Uint8List, int, int)?>((a) {
    final info = a<Uint8>(696);
    if (_shGetFileInfo(path.toNativeUtf16(allocator: a), 0, info, 696, 0x100) == 0) return null; // SHGFI_ICON
    final icon = info.cast<IntPtr>().value;
    if (icon == 0) return null;
    final ii = a<Uint8>(32);
    if (_getIconInfo(icon, ii) == 0) {
      _destroyIcon(icon);
      return null;
    }
    final mask = (ii + 16).cast<IntPtr>().value, color = (ii + 24).cast<IntPtr>().value;
    (Uint8List, int, int)? out;
    if (color != 0) {
      final bm = a<Uint8>(32);
      _getObject(color, 32, bm);
      final w = (bm + 4).cast<Int32>().value, h = (bm + 8).cast<Int32>().value;
      if (w > 0 && h > 0 && w <= 256 && h <= 256) {
        final head = a<Uint8>(44);
        final hd = ByteData.sublistView(head.asTypedList(44));
        hd.setUint32(0, 40, Endian.little);
        hd.setInt32(4, w, Endian.little);
        hd.setInt32(8, -h, Endian.little); // top row first
        hd.setUint16(12, 1, Endian.little);
        hd.setUint16(14, 32, Endian.little);
        final bits = a<Uint8>(w * h * 4);
        final dc = _getDc(0);
        if (_getDiBits(dc, color, 0, h, bits, head, 0) != 0) {
          final px = Uint8List.fromList(bits.asTypedList(w * h * 4));
          var hasAlpha = false;
          for (var i = 3; i < px.length; i += 4) {
            if (px[i] != 0) {
              hasAlpha = true;
              break;
            }
          }
          for (var i = 0; i < px.length; i += 4) {
            if (!hasAlpha) px[i + 3] = 255;
            final al = px[i + 3];
            if (al != 255) {
              px[i] = px[i] * al ~/ 255;
              px[i + 1] = px[i + 1] * al ~/ 255;
              px[i + 2] = px[i + 2] * al ~/ 255;
            }
          }
          out = (px, w, h);
        }
        _releaseDc(0, dc);
      }
      _deleteObject(color);
    }
    if (mask != 0) _deleteObject(mask);
    _destroyIcon(icon);
    return out;
  });
  if (raw == null) return null;
  final done = Completer<ui.Image?>();
  ui.decodeImageFromPixels(raw.$1, raw.$2, raw.$3, ui.PixelFormat.bgra8888, done.complete);
  return done.future;
}
