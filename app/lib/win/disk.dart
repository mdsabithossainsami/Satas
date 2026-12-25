// Reads disks straight from Windows: model, size, bus, and the drive's own health report (NVMe SMART log).
// No admin rights are needed for NVMe drives; the others come through the helper in smart.dart.
import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import 'native.dart';
import 'smart.dart';

const _ioctlStorageQueryProperty = 0x2D1400;
const _ioctlDiskGeometryEx = 0x700A0;
const _ioctlVolumeDiskExtents = 0x560000;

const busNames = {
  1: 'SCSI', 2: 'ATAPI', 3: 'ATA', 4: 'FireWire', 5: 'SSA', 6: 'Fibre', 7: 'USB', 8: 'RAID', 9: 'iSCSI', 10: 'SAS', //
  11: 'SATA', 12: 'SD card', 13: 'MMC', 14: 'Virtual', 15: 'Virtual', 16: 'Storage Spaces', 17: 'NVMe', 18: 'SCM', 19: 'UFS',
};

/// The drive's own health report (NVMe "SMART / Health Information" log page).
class NvmeHealth {
  final int criticalWarning, tempC, spare, spareThreshold, usedPct;
  final double readBytes, writtenBytes; // bytes
  final double readCmds, writeCmds, busyMinutes, powerCycles, powerOnHours, unsafeShutdowns, mediaErrors, errorLogEntries;
  final int warnTempMinutes, critTempMinutes;
  final List<int> sensorsC;

  // Only SATA drives and hard disks have these.
  final bool ata, counts, wear; // counts: it tells how much was read and written; wear: it tells how worn it is
  final double moved, waiting, cable; // bad places replaced, places waiting to be replaced, errors on the cable
  NvmeHealth._(this.criticalWarning, this.tempC, this.spare, this.spareThreshold, this.usedPct, this.readBytes, this.writtenBytes, this.readCmds,
      this.writeCmds, this.busyMinutes, this.powerCycles, this.powerOnHours, this.unsafeShutdowns, this.mediaErrors, this.errorLogEntries,
      this.warnTempMinutes, this.critTempMinutes, this.sensorsC)
      : ata = false,
        counts = true,
        wear = true,
        moved = 0,
        waiting = 0,
        cable = 0;

  const NvmeHealth.of({
    this.ata = false,
    this.counts = true,
    this.wear = true,
    int warning = 0,
    int temp = 0,
    this.spare = 100,
    int spareMin = 0,
    int used = 0,
    double read = 0,
    double written = 0,
    this.readCmds = 0,
    this.writeCmds = 0,
    double busyMin = 0,
    double cycles = 0,
    double hours = 0,
    double unsafe = 0,
    double mediaErr = 0,
    double errLog = 0,
    this.moved = 0,
    this.waiting = 0,
    this.cable = 0,
    int hotMin = 0,
    int critMin = 0,
    List<int> sensors = const [],
  })  : criticalWarning = warning,
        tempC = temp,
        spareThreshold = spareMin,
        usedPct = used,
        readBytes = read,
        writtenBytes = written,
        busyMinutes = busyMin,
        powerCycles = cycles,
        powerOnHours = hours,
        unsafeShutdowns = unsafe,
        mediaErrors = mediaErr,
        errorLogEntries = errLog,
        warnTempMinutes = hotMin,
        critTempMinutes = critMin,
        sensorsC = sensors;

  static double _u128(ByteData d, int o) => d.getUint64(o, Endian.little) + d.getUint64(o + 8, Endian.little) * 18446744073709551616.0;

  factory NvmeHealth.parse(ByteData d) {
    final sensors = <int>[];
    for (var i = 0; i < 8; i++) {
      final k = d.getUint16(200 + i * 2, Endian.little);
      if (k > 0) sensors.add(k - 273);
    }
    return NvmeHealth._(
      d.getUint8(0),
      d.getUint16(1, Endian.little) - 273,
      d.getUint8(3),
      d.getUint8(4),
      d.getUint8(5),
      _u128(d, 32) * 512000,
      _u128(d, 48) * 512000,
      _u128(d, 64),
      _u128(d, 80),
      _u128(d, 96),
      _u128(d, 112),
      _u128(d, 128),
      _u128(d, 144),
      _u128(d, 160),
      _u128(d, 176),
      d.getUint32(192, Endian.little),
      d.getUint32(196, Endian.little),
      sensors,
    );
  }

  /// Plain-English list of what the drive itself warns about.
  List<String> get warnings => [
        if (criticalWarning & 1 != 0) 'Spare space is below the safe level',
        if (criticalWarning & 2 != 0) 'Temperature is outside the safe range',
        if (criticalWarning & 4 != 0) ata ? 'The drive says it is about to fail: copy your files off it now' : 'The drive reports its reliability has dropped',
        if (criticalWarning & 8 != 0) 'The drive has switched itself to read-only',
        if (criticalWarning & 16 != 0) 'Backup power for the drive cache has failed',
      ];

  Map<String, dynamic> toJson() => {
        'warn': criticalWarning, 'temp': tempC, 'spare': spare, 'spareMin': spareThreshold, 'used': usedPct, 'read': readBytes, //
        'written': writtenBytes, 'readCmds': readCmds, 'writeCmds': writeCmds, 'busyMin': busyMinutes, 'cycles': powerCycles,
        'hours': powerOnHours, 'unsafe': unsafeShutdowns, 'mediaErr': mediaErrors, 'errLog': errorLogEntries,
        'hotMin': warnTempMinutes, 'critMin': critTempMinutes, 'sensors': sensorsC,
      };
}

/// Temperature limits the drive itself says are safe (from NVMe Identify Controller).
class NvmeLimits {
  final int warnC, critC; // 0 = not given
  final String firmware;
  NvmeLimits(this.warnC, this.critC, this.firmware);
}

/// A file that plays a drive: it has no health, and no helper can read one.
bool virtualDrive(String model) => RegExp(r'virtual (disk|hd|drive)|vbox|vmware|qemu', caseSensitive: false).hasMatch(model);

class DiskInfo {
  final int number;
  final String model, serial, firmware, bus;
  final int size;
  final bool removable, ssd;
  final bool trim;
  final NvmeHealth? health;
  final NvmeLimits? limits;
  final List<String> letters;
  final String? error; // why the health report could not be read
  final int? temp; // from any source, also without a health report
  final List<SmartAttr> attrs; // the whole table of a SATA drive or hard disk
  final int rpm; // of a hard disk
  final String? pastId; // a drive that is not plugged in now
  DiskInfo(this.number, this.model, this.serial, this.firmware, this.bus, this.size, this.removable, this.ssd, this.trim, this.health, this.limits,
      this.letters, this.error, {this.temp, this.attrs = const [], this.rpm = -1, this.pastId});

  bool get past => pastId != null;

  /// Cheap USB boxes give every drive the same made-up serial number, so the name and size have to help.
  static final _fake = RegExp(r'^(0123456789.*|(.)\2+|123456.*|)$');
  String get id => pastId ?? (bus != 'USB' ? (serial.isNotEmpty ? serial : '$model#$number') : (_fake.hasMatch(serial) ? '$model#$size' : serial));

  /// A drive Satas knows from before, made from what it saved.
  static DiskInfo remembered(String id, Map e) => DiskInfo(-1, '${e['model'] ?? id}', '', '', '${e['bus'] ?? ''}', (e['size'] as num? ?? 0).toInt(), false, e['ssd'] != false, false, null, null, const [], null, pastId: id);
}

Uint8List _query(int id, [int extra = 0]) {
  final b = ByteData(12 + extra);
  b.setUint32(0, id, Endian.little);
  return b.buffer.asUint8List();
}

String _str(Uint8List raw, int off) {
  if (off <= 0 || off >= raw.length) return '';
  var e = off;
  while (e < raw.length && raw[e] != 0) {
    e++;
  }
  return String.fromCharCodes(raw.sublist(off, e)).trim();
}

/// Asks an NVMe drive for a log page or identify data.
Uint8List? _nvme(int h, int dataType, int request, int length) {
  const head = 8 + 40;
  final q = ByteData(head + length);
  q.setUint32(0, 50, Endian.little); // StorageDeviceProtocolSpecificProperty (49 = adapter)
  q.setUint32(4, 0, Endian.little);
  q.setUint32(8, 3, Endian.little); // NVMe
  q.setUint32(12, dataType, Endian.little); // 1 identify, 2 log page
  q.setUint32(16, request, Endian.little);
  q.setUint32(20, 0, Endian.little);
  q.setUint32(24, 40, Endian.little);
  q.setUint32(28, length, Endian.little);
  final r = deviceIo(h, _ioctlStorageQueryProperty, q.buffer.asUint8List(), head + length);
  if (r == null || r.length < head + 8) return null;
  return r.sublist(head);
}

/// Temperature as Windows' own storage driver knows it (many SATA and some USB drives, no admin needed).
int? _temperature(int h) {
  final r = deviceIo(h, _ioctlStorageQueryProperty, _query(52), 256);
  if (r == null || r.length < 28) return null;
  final d = ByteData.sublistView(r);
  if (d.getUint16(12, Endian.little) < 1) return null;
  final t = d.getInt16(26, Endian.little);
  return t > 0 && t < 120 ? t : null;
}

/// A part of a disk, as its partition table says. Also Linux parts, which Windows shows no letter for.
class DiskPart {
  final String kind;
  final int size;
  final bool linux;
  final String? letter;
  const DiskPart(this.kind, this.size, {this.linux = false, this.letter});
}

List<DiskPart> readParts(int number) {
  final h = openDisk('\\\\.\\PhysicalDrive$number');
  if (h == invalidHandle) return const [];
  final r = deviceIo(h, 0x70050, Uint8List(0), 48 + 144 * 64); // IOCTL_DISK_GET_DRIVE_LAYOUT_EX
  closeHandle(h);
  if (r == null || r.length < 48) return const [];
  final d = ByteData.sublistView(r);
  final gpt = d.getUint32(0, Endian.little) == 1, n = d.getUint32(4, Endian.little);
  final out = <DiskPart>[];
  _letters();
  for (var i = 0; i < n && 48 + (i + 1) * 144 <= r.length; i++) {
    final o = 48 + i * 144, size = d.getInt64(o + 16, Endian.little);
    if (size <= 0) continue;
    final letter = _letterAt['$number|${d.getInt64(o + 8, Endian.little)}'];
    if (gpt) {
      final (k, l) = switch (d.getUint32(o + 32, Endian.little)) {
        0xEBD0A0A2 => ('Files (Windows)', false),
        0xC12A7328 => ('Start-up (EFI)', false),
        0xE3C9E316 => ('Reserved by Windows', false),
        0xDE94BBA4 => ('Windows recovery', false),
        0x0FC63DAF || 0x4F68BCE3 || 0x933AC7E1 => ('Linux files', true),
        0x0657FD6D => ('Linux swap', true),
        0xE6D6D379 => ('Linux LVM', true),
        0xCA7D7CCB => ('Linux, encrypted', true),
        0x48465300 || 0x7C3457EF => ('Mac', false),
        _ => ('Other', false),
      };
      out.add(DiskPart(k, size, linux: l, letter: letter));
    } else {
      final t = d.getUint8(o + 32);
      if (t == 0 || t == 5 || t == 15) continue;
      final (k, l) = switch (t) {
        0x07 => ('Files (NTFS / exFAT)', false),
        0x0B || 0x0C || 0x06 || 0x0E || 0x01 || 0x04 => ('Files (FAT)', false),
        0x27 => ('Windows recovery', false),
        0x82 => ('Linux swap', true),
        0x83 || 0x8E => ('Linux files', true),
        0xEF => ('Start-up (EFI)', false),
        _ => ('Other', false),
      };
      out.add(DiskPart(k, size, linux: l, letter: letter));
    }
  }
  return out;
}

/// Which disk each drive letter (C:, D:…) lives on.
final _letterAt = <String, String>{}; // "disk|where it starts" -> C:
Map<int, List<String>> _letters() {
  final m = <int, List<String>>{};
  for (var c = 'C'.codeUnitAt(0); c <= 'Z'.codeUnitAt(0); c++) {
    final l = String.fromCharCode(c);
    final h = openDisk('\\\\.\\$l:');
    if (h == invalidHandle) continue;
    try {
      final r = deviceIo(h, _ioctlVolumeDiskExtents, Uint8List(0), 256);
      if (r == null || r.length < 32) continue;
      final d = ByteData.sublistView(r);
      final n = d.getUint32(0, Endian.little);
      for (var i = 0; i < n && 8 + i * 24 + 24 <= r.length; i++) {
        if (d.getInt64(8 + i * 24 + 16, Endian.little) <= 0) continue; // a cloud drive (Google Drive) that only says it is here
        _letterAt['${d.getUint32(8 + i * 24, Endian.little)}|${d.getInt64(8 + i * 24 + 8, Endian.little)}'] = '$l:';
        (m[d.getUint32(8 + i * 24, Endian.little)] ??= []).add('$l:');
      }
    } finally {
      closeHandle(h);
    }
  }
  return m;
}

/// Every physical disk on this PC.
List<DiskInfo> readDisks() {
  final letters = _letters();
  final out = <DiskInfo>[];
  for (var n = 0; n < 16; n++) {
    final h = openDisk('\\\\.\\PhysicalDrive$n');
    if (h == invalidHandle) continue;
    try {
      final raw = deviceIo(h, _ioctlStorageQueryProperty, _query(0), 1024);
      if (raw == null || raw.length < 36) continue;
      final d = ByteData.sublistView(raw);
      final vendor = _str(raw, d.getUint32(12, Endian.little));
      final product = _str(raw, d.getUint32(16, Endian.little));
      var firmware = _str(raw, d.getUint32(20, Endian.little));
      final serial = _str(raw, d.getUint32(24, Endian.little)).replaceAll(RegExp(r'[._]+$'), '');
      final busId = d.getUint32(28, Endian.little);
      final removable = raw[10] != 0;

      var size = 0;
      final g = deviceIo(h, _ioctlDiskGeometryEx, Uint8List(0), 256);
      if (g != null && g.length >= 32) size = ByteData.sublistView(g).getInt64(24, Endian.little);

      final seek = deviceIo(h, _ioctlStorageQueryProperty, _query(7), 12);
      var ssd = busId == 17 || (seek != null && seek.length >= 9 && seek[8] == 0);
      final trimR = deviceIo(h, _ioctlStorageQueryProperty, _query(8), 12);
      final trim = trimR != null && trimR.length >= 9 && trimR[8] != 0;

      NvmeHealth? health;
      NvmeLimits? limits;
      String? error;
      var temp = busId == 17 ? null : _temperature(h);
      List<SmartAttr> attrs = const [];
      var rpm = -1;
      String? real; // the serial number of the drive itself, not of its USB box
      var name = [vendor, product].where((s) => s.isNotEmpty).join(' ');
      if (busId == 17) {
        final log = _nvme(h, 2, 2, 512);
        if (log != null && log.length >= 512) {
          health = NvmeHealth.parse(ByteData.sublistView(log));
        } else {
          error = 'The drive did not answer (Windows error $ioError)';
        }
        final idf = _nvme(h, 1, 1, 4096);
        if (idf != null && idf.length >= 270) {
          final x = ByteData.sublistView(idf);
          final w = x.getUint16(266, Endian.little), c = x.getUint16(268, Endian.little);
          final fw = String.fromCharCodes(idf.sublist(64, 72)).trim();
          if (fw.isNotEmpty) firmware = fw;
          limits = NvmeLimits(w > 0 ? w - 273 : 0, c > 0 ? c - 273 : 0, fw);
        }
      } else {
        // drives behind Intel RST / VMD call themselves RAID but answer like NVMe
        if (busId == 8) {
          final log = _nvme(h, 2, 2, 512);
          if (log != null && log.length >= 512) health = NvmeHealth.parse(ByteData.sublistView(log));
        }
        final r = health == null ? SmartHelper.of(n, size, serial) : null;
        if (r != null) {
          health = r.health;
          temp = r.temp ?? temp;
          attrs = r.attrs;
          real = r.serial;
          rpm = r.rpm;
          if (rpm > 0) ssd = false;
          if (r.firmware.isNotEmpty) firmware = r.firmware;
          if (r.model.isNotEmpty) name = r.model; // the drive inside the box, not the box
        }
        if (health == null) {
          error = virtualDrive(name)
              ? 'This is a virtual drive (Windows Sandbox or a virtual machine), so there is no health to read.'
              : !SmartHelper.installed
              ? 'Windows shows the health of this kind of drive only with admin rights. Set up the disk helper once, below.'
              : r != null
                  ? 'This drive answers, but keeps no health report.'
                  : busId == 7
                      ? 'This USB box does not pass the health report on. Another box or a direct cable would show it.'
                      : 'This drive shares no health report.';
        }
      }
      out.add(DiskInfo(n, name, busId == 7 && DiskInfo._fake.hasMatch(serial) ? (real ?? serial) : serial, firmware, busNames[busId] ?? 'Other', size, removable,
          ssd, trim, health, limits, letters[n] ?? const [], error, temp: health != null && health.tempC > 0 ? health.tempC : temp, attrs: attrs, rpm: rpm));
    } finally {
      closeHandle(h);
    }
  }
  return out;
}

/// Free and total bytes of a drive letter like "C:".
(int, int)? freeSpace(String letter) {
  final f = DynamicLibrary.open('kernel32.dll').lookupFunction<Int32 Function(Pointer<Utf16>, Pointer<Uint64>, Pointer<Uint64>, Pointer<Uint64>),
      int Function(Pointer<Utf16>, Pointer<Uint64>, Pointer<Uint64>, Pointer<Uint64>)>('GetDiskFreeSpaceExW');
  final p = '$letter\\'.toNativeUtf16();
  final a = calloc<Uint64>(), t = calloc<Uint64>(), fr = calloc<Uint64>();
  try {
    if (f(p, a, t, fr) == 0) return null;
    return (fr.value, t.value);
  } finally {
    calloc.free(p);
    calloc.free(a);
    calloc.free(t);
    calloc.free(fr);
  }
}
