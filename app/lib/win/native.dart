// Small hand-written bindings to the Windows functions Satas needs.
// Everything here runs on this PC only; nothing is sent anywhere.
import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

final _k32 = DynamicLibrary.open('kernel32.dll');
final _crypt = DynamicLibrary.open('crypt32.dll');
final _user32 = DynamicLibrary.open('user32.dll');

const invalidHandle = -1;

final createFile = _k32.lookupFunction<
    IntPtr Function(Pointer<Utf16>, Uint32, Uint32, Pointer, Uint32, Uint32, IntPtr),
    int Function(Pointer<Utf16>, int, int, Pointer, int, int, int)>('CreateFileW');
final closeHandle = _k32.lookupFunction<Int32 Function(IntPtr), int Function(int)>('CloseHandle');
final _deviceIoControl = _k32.lookupFunction<
    Int32 Function(IntPtr, Uint32, Pointer, Uint32, Pointer, Uint32, Pointer<Uint32>, Pointer),
    int Function(int, int, Pointer, int, Pointer, int, Pointer<Uint32>, Pointer)>('DeviceIoControl');
final getLastError = _k32.lookupFunction<Uint32 Function(), int Function()>('GetLastError');
final _getSystemTimes = _k32.lookupFunction<Int32 Function(Pointer<Uint64>, Pointer<Uint64>, Pointer<Uint64>),
    int Function(Pointer<Uint64>, Pointer<Uint64>, Pointer<Uint64>)>('GetSystemTimes');
final _globalMemoryStatusEx = _k32.lookupFunction<Int32 Function(Pointer<Uint8>), int Function(Pointer<Uint8>)>('GlobalMemoryStatusEx');
final _getSystemPowerStatus = _k32.lookupFunction<Int32 Function(Pointer<Uint8>), int Function(Pointer<Uint8>)>('GetSystemPowerStatus');
final getTickCount64 = _k32.lookupFunction<Uint64 Function(), int Function()>('GetTickCount64');
final _localFree = _k32.lookupFunction<IntPtr Function(Pointer), int Function(Pointer)>('LocalFree');
final _getLastInputInfo = _user32.lookupFunction<Int32 Function(Pointer<Uint32>), int Function(Pointer<Uint32>)>('GetLastInputInfo');

final class _Blob extends Struct {
  @Uint32()
  external int cbData;
  external Pointer<Uint8> pbData;
}

final _protect = _crypt.lookupFunction<
    Int32 Function(Pointer<_Blob>, Pointer<Utf16>, Pointer<_Blob>, Pointer, Pointer, Uint32, Pointer<_Blob>),
    int Function(Pointer<_Blob>, Pointer<Utf16>, Pointer<_Blob>, Pointer, Pointer, int, Pointer<_Blob>)>('CryptProtectData');
final _unprotect = _crypt.lookupFunction<
    Int32 Function(Pointer<_Blob>, Pointer<Pointer<Utf16>>, Pointer<_Blob>, Pointer, Pointer, Uint32, Pointer<_Blob>),
    int Function(Pointer<_Blob>, Pointer<Pointer<Utf16>>, Pointer<_Blob>, Pointer, Pointer, int, Pointer<_Blob>)>('CryptUnprotectData');

/// Locks bytes with the Windows account (DPAPI): only this user on this PC can open them again.
Uint8List? seal(Uint8List data, {bool open = false}) {
  final inB = calloc<_Blob>();
  final outB = calloc<_Blob>();
  final buf = calloc<Uint8>(data.isEmpty ? 1 : data.length);
  try {
    buf.asTypedList(data.length).setAll(0, data);
    inB.ref
      ..cbData = data.length
      ..pbData = buf;
    const uiForbidden = 1;
    final ok = open
        ? _unprotect(inB, nullptr, nullptr, nullptr, nullptr, uiForbidden, outB)
        : _protect(inB, nullptr, nullptr, nullptr, nullptr, uiForbidden, outB);
    if (ok == 0) return null;
    final r = Uint8List.fromList(outB.ref.pbData.asTypedList(outB.ref.cbData));
    _localFree(outB.ref.pbData);
    return r;
  } finally {
    calloc.free(buf);
    calloc.free(inB);
    calloc.free(outB);
  }
}

/// Sends a control code to a device. Returns the reply bytes, or null (with the Windows error code in [ioError]).
int ioError = 0;
Uint8List? deviceIo(int h, int code, Uint8List input, int outSize) {
  final inP = calloc<Uint8>(input.isEmpty ? 1 : input.length);
  final outP = calloc<Uint8>(outSize < 1 ? 1 : outSize);
  final ret = calloc<Uint32>();
  try {
    inP.asTypedList(input.length).setAll(0, input);
    final ok = _deviceIoControl(h, code, inP, input.length, outP, outSize, ret, nullptr);
    if (ok == 0) {
      ioError = getLastError();
      return null;
    }
    return Uint8List.fromList(outP.asTypedList(ret.value));
  } finally {
    calloc.free(inP);
    calloc.free(outP);
    calloc.free(ret);
  }
}

/// Opens \\.\PhysicalDriveN for questions only (no read/write rights needed, so no admin).
int openDisk(String path) {
  final p = path.toNativeUtf16();
  try {
    return createFile(p, 0, 3, nullptr, 3, 0, 0); // share read+write, OPEN_EXISTING
  } finally {
    calloc.free(p);
  }
}

/// Idle, kernel and user CPU time since boot (100 ns units).
(int, int, int)? systemTimes() {
  final i = calloc<Uint64>(), k = calloc<Uint64>(), u = calloc<Uint64>();
  try {
    if (_getSystemTimes(i, k, u) == 0) return null;
    return (i.value, k.value, u.value);
  } finally {
    calloc.free(i);
    calloc.free(k);
    calloc.free(u);
  }
}

/// (memory load %, total bytes, free bytes)
(int, int, int) memory() {
  final p = calloc<Uint8>(64);
  try {
    p.cast<Uint32>().value = 64;
    _globalMemoryStatusEx(p);
    final d = ByteData.sublistView(p.asTypedList(64));
    return (d.getUint32(4, Endian.little), d.getUint64(8, Endian.little), d.getUint64(16, Endian.little));
  } finally {
    calloc.free(p);
  }
}

/// (on charger, battery %, has battery, seconds left or -1, battery saver on)
(bool, int, bool, int, bool) power() {
  final p = calloc<Uint8>(12);
  try {
    _getSystemPowerStatus(p);
    final d = ByteData.sublistView(p.asTypedList(12));
    final flag = d.getUint8(1);
    return (d.getUint8(0) == 1, d.getUint8(2), flag != 128 && flag != 255, d.getInt32(4, Endian.little), d.getUint8(3) == 1);
  } finally {
    calloc.free(p);
  }
}

/// Milliseconds since the last key press or mouse move.
int idleMs() {
  final p = calloc<Uint32>(2);
  try {
    p[0] = 8;
    if (_getLastInputInfo(p) == 0) return 0;
    return (getTickCount64() & 0xFFFFFFFF) - p[1];
  } finally {
    calloc.free(p);
  }
}

// ---- Window title bar colour (Windows 11) ----
final _dwm = DynamicLibrary.open('dwmapi.dll');
final _dwmSet = _dwm.lookupFunction<Int32 Function(IntPtr, Uint32, Pointer<Uint32>, Uint32), int Function(int, int, Pointer<Uint32>, int)>('DwmSetWindowAttribute');
final _findWindowEx = _user32.lookupFunction<IntPtr Function(IntPtr, IntPtr, Pointer<Utf16>, Pointer<Utf16>), int Function(int, int, Pointer<Utf16>, Pointer<Utf16>)>('FindWindowExW');
final _windowPid = _user32.lookupFunction<Uint32 Function(IntPtr, Pointer<Uint32>), int Function(int, Pointer<Uint32>)>('GetWindowThreadProcessId');

/// The main window of this copy of Satas (another copy may be open too).
int myWindow(int pid) {
  final cls = 'FLUTTER_RUNNER_WIN32_WINDOW'.toNativeUtf16();
  final p = calloc<Uint32>();
  try {
    var h = 0;
    while (true) {
      h = _findWindowEx(0, h, cls, nullptr);
      if (h == 0) return 0;
      _windowPid(h, p);
      if (p.value == pid) return h;
    }
  } finally {
    calloc.free(cls);
    calloc.free(p);
  }
}

/// Paints the title bar in the app's colours instead of plain black. Colours are 0xAARRGGBB.
bool tintTitleBar(int pid, int caption, int text) {
  final h = myWindow(pid);
  if (h == 0) return false;
  int ref(int c) => ((c >> 16) & 0xFF) | (((c >> 8) & 0xFF) << 8) | ((c & 0xFF) << 16); // COLORREF = 0x00BBGGRR
  final p = calloc<Uint32>();
  try {
    p.value = ref(caption);
    final ok = _dwmSet(h, 35, p, 4) == 0; // DWMWA_CAPTION_COLOR
    _dwmSet(h, 34, p, 4); // DWMWA_BORDER_COLOR
    p.value = ref(text);
    _dwmSet(h, 36, p, 4); // DWMWA_TEXT_COLOR
    return ok;
  } finally {
    calloc.free(p);
  }
}
