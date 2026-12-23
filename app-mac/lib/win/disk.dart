// The disks of this Mac: model, size, how they are connected, their health report and what is on them.
//
// macOS reads the health of its own SSDs without a password. For others the free program smartctl is asked when it is
// installed.
import 'dart:async';
import 'dart:typed_data';

import '../core/paths.dart';
import 'native.dart';
import 'ps.dart';
import 'smart.dart';

export 'native.dart' show freeSpace;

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
  final String device; // its name in macOS: disk0
  DiskInfo(this.number, this.model, this.serial, this.firmware, this.bus, this.size, this.removable, this.ssd, this.trim, this.health, this.limits,
      this.letters, this.error, {this.temp, this.attrs = const [], this.rpm = -1, this.pastId, this.device = ''});

  bool get past => pastId != null;

  /// Cheap USB boxes give every drive the same made-up serial number, so the name and size have to help.
  static final _fake = RegExp(r'^(0123456789.*|(.)\2+|123456.*|)$');
  String get id => pastId ?? (bus != 'USB' ? (serial.isNotEmpty ? serial : '$model#$number') : (_fake.hasMatch(serial) ? '$model#$size' : serial));

  /// A drive Satas knows from before, made from what it saved.
  static DiskInfo remembered(String id, Map e) => DiskInfo(-1, '${e['model'] ?? id}', '', '', '${e['bus'] ?? ''}', (e['size'] as num? ?? 0).toInt(), false, e['ssd'] != false, false, null, null, const [], null, pastId: id);
}


/// A part of a disk, as its partition table says.
class DiskPart {
  final String kind;
  final int size;
  final bool linux; // a part of macOS that holds no files of yours
  final String? letter;
  const DiskPart(this.kind, this.size, {this.linux = false, this.letter});
}

// ---------------------------------------------------------------- the disks of this Mac

int numberOf(String device) => int.tryParse(RegExp(r'^disk(\d+)').firstMatch(device)?[1] ?? '') ?? -1;
String? deviceOf(int number) => number < 0 ? null : 'disk$number';

var _counters = <String, (int, int)>{};
DateTime _cAt = DateTime(0);
Future<void>? _cBusy;

/// "Statistics" of each disk stand just above its name in the answer.
Map<String, (int, int)> countersFrom(String text) {
  final out = <String, (int, int)>{};
  (int, int)? now;
  for (final l in text.split('\n')) {
    if (l.contains('"Statistics" = {')) {
      int n(String k) => int.tryParse(RegExp('"Bytes \\($k\\)"=(\\d+)').firstMatch(l)?[1] ?? '') ?? 0;
      now = (n('Read'), n('Write'));
    } else if (now != null) {
      final m = RegExp(r'"BSD Name" = "(disk\d+)"').firstMatch(l);
      if (m != null) {
        out[m[1]!] = now;
        now = null;
      }
    }
  }
  return out;
}

Future<void> askCounters() => _cBusy ??= runText('/usr/sbin/ioreg', ['-r', '-c', 'IOBlockStorageDriver', '-l', '-w', '0', '-d', '3'], timeout: const Duration(seconds: 5)).then((t) {
      final m = countersFrom(t);
      if (m.isNotEmpty) _counters = m;
    }).catchError((_) {}).whenComplete(() {
      _cAt = DateTime.now();
      _cBusy = null;
    });

/// Bytes every disk read and wrote since the Mac started: name -> (read, written).
Map<String, (int, int)> diskCounters() {
  if (DateTime.now().difference(_cAt).inMilliseconds > 800) unawaited(askCounters());
  return _counters;
}

/// Bytes a disk has read and written since the Mac started.
(int, int)? diskBytes(int number) => diskCounters()[deviceOf(number)];

/// Everything mounted that holds files a person would look for: (device name, place, file system).
List<(String, String, String)> mounts() {
  final out = <(String, String, String)>[];
  for (final m in readMounts()) {
    if (!m.device.startsWith('/dev/') || m.size == 0) continue;
    // macOS splits its start disk into parts; to a person they are one place: "/"
    if (m.place != '/' && !m.place.startsWith('/Volumes/')) continue;
    if (m.hidden && m.place != '/') continue;
    out.add((baseName(m.device), m.place, m.fs));
  }
  return out..sort((a, b) => a.$2.compareTo(b.$2));
}

/// A place in one word: the name of the start disk, or "MY USB".
String placeName(String place) => place == '/' ? 'Macintosh HD' : baseName(place);

/// Every place with files, the start disk first.
List<String> filePlaces() => {for (final (_, p, _) in mounts()) p}.toList();

/// What diskutil last said. It is asked again in the background.
class _Known {
  final List<Map> list; // disks, their parts and the APFS containers on them
  final Map<String, Map> info; // disk0 -> everything about it
  final Map<String, SmartReport> smart;
  const _Known(this.list, this.info, this.smart);
}

_Known _known = const _Known([], {}, {});
DateTime _kAt = DateTime(0);
Future<void>? _kBusy;

Future<void> _ask() async {
  final j = await runPlist('/usr/sbin/diskutil', ['list', '-plist'], timeout: const Duration(seconds: 25));
  if (j is! Map) return;
  final list = [for (final x in (j['AllDisksAndPartitions'] as List? ?? const [])) if (x is Map) x];
  final info = <String, Map>{}, smart = <String, SmartReport>{};
  await Future.wait([
    for (final d in list)
      if (d['APFSPhysicalStores'] == null)
        () async {
          final id = '${d['DeviceIdentifier']}', i = await runPlist('/usr/sbin/diskutil', ['info', '-plist', id], timeout: const Duration(seconds: 20));
          if (i is! Map) return;
          info[id] = i;
          // the health of drives in USB boxes and of old SATA drives: only when smartctl is there
          if (has('smartctl') && i['VirtualOrPhysical'] != 'Virtual' && _health(i) == null) {
            final r = SmartReport.parse(await runText(which('smartctl')!, ['-j', '-a', '--nocheck=standby', '/dev/$id'], timeout: const Duration(seconds: 20)));
            if (r != null) smart[id] = r;
          }
        }(),
  ]);
  if (info.isNotEmpty) _known = _Known(list, info, smart);
}

/// Asks everything that takes a moment, so the next [readDisks] has it.
Future<void> refreshDisks({bool force = false}) {
  final running = _kBusy;
  if (running != null) return running;
  if (!force && DateTime.now().difference(_kAt).inSeconds < 50) return Future.value();
  return _kBusy = _ask().catchError((_) {}).whenComplete(() {
    _kAt = DateTime.now();
    _kBusy = null;
  });
}

/// The health report macOS reads from an NVMe drive. Null when it gives none.
NvmeHealth? _health(Map i) => healthFrom(i['SMARTDeviceSpecificKeysMayVaryNotGuaranteed'], '${i['SMARTStatus'] ?? ''}');

NvmeHealth? healthFrom(Object? s, String status) {
  if (s is! Map || s['PERCENTAGE_USED'] == null) return null;
  double n(String k) => (numOf(s[k]) ?? (numOf(s['${k}_0']) ?? 0) + (numOf(s['${k}_1']) ?? 0) * 18446744073709551616.0).toDouble();
  final k = n('TEMPERATURE').toInt();
  return NvmeHealth.of(
    warning: status == 'Failing' ? 4 : 0, temp: k > 200 ? k - 273 : k, spare: n('AVAILABLE_SPARE').toInt(), spareMin: n('AVAILABLE_SPARE_THRESHOLD').toInt(), used: n('PERCENTAGE_USED').toInt(), //
    read: n('DATA_UNITS_READ') * 512000, written: n('DATA_UNITS_WRITTEN') * 512000, readCmds: n('HOST_READ_COMMANDS'), writeCmds: n('HOST_WRITE_COMMANDS'), busyMin: n('CONTROLLER_BUSY_TIME'), cycles: n('POWER_CYCLES'),
    hours: n('POWER_ON_HOURS'), unsafe: n('UNSAFE_SHUTDOWNS'), mediaErr: n('MEDIA_ERRORS'), errLog: n('NUM_ERROR_INFO_LOG_ENTRIES'),
  );
}

String _root(String part) => RegExp(r'^disk\d+').firstMatch(part)?[0] ?? part;

/// Where the volumes of each real disk show in the folder tree.
Map<String, List<String>> _places() {
  final m = <String, List<String>>{};
  // an APFS container is a disk of its own in the list; its "store" says which real disk it lies on
  final on = <String, String>{for (final d in _known.list) for (final s in (d['APFSPhysicalStores'] as List? ?? const [])) '${d['DeviceIdentifier']}': _root('${(s as Map)['DeviceIdentifier']}')};
  for (final (dev, place, _) in mounts()) {
    final r = _root(dev);
    (m[on[r] ?? r] ??= []).add(place);
  }
  return m;
}

String _kind(String c) => switch (c) {
      'EFI' => 'Start-up (EFI)', 'Apple_APFS' => 'Mac files (APFS)', 'Apple_HFS' => 'Mac files (HFS+)', 'Apple_APFS_ISC' => 'macOS start-up', 'Apple_APFS_Recovery' => 'macOS recovery', 'Apple_Boot' => 'macOS recovery', //
      'Microsoft Basic Data' || 'Windows_NTFS' => 'Files (Windows)', 'DOS_FAT_32' || 'Windows_FAT_32' => 'Files (FAT)', 'Linux Filesystem' || 'Linux' => 'Linux files', 'Microsoft Reserved' => 'Reserved by Windows', '' => 'Other', _ => c.replaceAll('_', ' '),
    };

List<DiskPart> readParts(int number) {
  final dev = deviceOf(number);
  final d = _known.list.where((x) => x['DeviceIdentifier'] == dev).firstOrNull;
  if (d == null) return const [];
  final at = <String, String>{};
  for (final c in _known.list) {
    for (final s in (c['APFSPhysicalStores'] as List? ?? const [])) {
      final v = [for (final x in (c['APFSVolumes'] as List? ?? const [])) if ((x as Map)['MountPoint'] == '/' || '${x['MountPoint'] ?? ''}'.startsWith('/Volumes/') || '${x['MountPoint'] ?? ''}' == '/System/Volumes/Data') x];
      if (v.isNotEmpty) at['${(s as Map)['DeviceIdentifier']}'] = '${v.first['MountPoint']}'.startsWith('/System/') ? '/' : '${v.first['MountPoint']}';
    }
  }
  return [
    for (final p in (d['Partitions'] as List? ?? const []))
      if (p is Map)
        DiskPart(_kind('${p['Content'] ?? ''}'), (numOf(p['Size']) ?? 0).toInt(), linux: false, letter: at['${p['DeviceIdentifier']}'] ?? ('${p['MountPoint'] ?? ''}'.startsWith('/Volumes/') ? '${p['MountPoint']}' : null)),
  ];
}

/// Every physical disk on this Mac.
List<DiskInfo> readDisks() {
  refreshDisks();
  final places = _places(), out = <DiskInfo>[];
  final ids = _known.info.keys.toList()..sort((a, b) => numberOf(a) - numberOf(b));
  for (final id in ids) {
    final i = _known.info[id]!, bus = '${i['BusProtocol'] ?? ''}';
    if (bus == 'Disk Image') continue; // an opened .dmg
    final size = (numOf(i['TotalSize'] ?? i['Size']) ?? 0).toInt();
    if (size == 0) continue;
    final r = _known.smart[id], own = _health(i), h = own ?? r?.health;
    final virtual = i['VirtualOrPhysical'] == 'Virtual' || '${i['MediaName']}'.toLowerCase().contains('virt');
    final kind = switch (bus) { 'Apple Fabric' => 'Apple SSD', 'PCI-Express' => own != null ? 'NVMe' : 'PCIe', 'Secure Digital' => 'SD card', '' => 'Other', _ => bus };
    var name = (r != null && r.model.isNotEmpty ? r.model : '${i['MediaName'] ?? ''}').trim();
    if (name.isEmpty) name = id;
    final ssd = i['SolidState'] == true || (r != null && r.rpm == 0), t = h != null && h.tempC > 0 ? h.tempC : r?.temp;
    out.add(DiskInfo(
      numberOf(id), name, r?.serial ?? '${i['DiskUUID'] ?? ''}', r?.firmware ?? '', virtual ? 'Virtual' : kind, size, i['RemovableMediaOrExternalDevice'] == true || i['Internal'] == false, ssd, ssd && i['Internal'] == true, h, null, places[id] ?? const [], //
      h != null
          ? null
          : virtual
              ? 'This is not a real drive but a part of another computer\'s disk, so it has no health of its own.'
              : 'macOS shows no health report for this drive.${'${i['SMARTStatus']}' == 'Verified' ? ' It does say that the drive is all right.' : ''}${has('smartctl') ? '' : ' With the free program "smartmontools" (from Homebrew) Satas can ask more drives.'}',
      temp: t, attrs: r?.attrs ?? const [], rpm: r?.rpm ?? -1, device: id,
    ));
  }
  return out;
}
