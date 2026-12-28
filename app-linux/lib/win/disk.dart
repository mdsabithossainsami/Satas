// The disks of this PC: model, size, how they are connected, their health report and what is on them.
//
// The health comes from the disk service every desktop has (UDisks), without a password. What it does not know comes
// from the helper in smart.dart.
import 'dart:async';
import 'dart:io';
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
  final String device; // its name in Linux: nvme0n1, sda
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
  final bool linux;
  final String? letter;
  const DiskPart(this.kind, this.size, {this.linux = false, this.letter});
}

// ---------------------------------------------------------------- the disks of this PC

const _block = '/sys/block';
final _numbers = <String>[]; // place in the list = number of the disk; a drive keeps its number while Satas runs

int numberOf(String device) {
  final at = _numbers.indexOf(device);
  if (at >= 0) return at;
  _numbers.add(device);
  return _numbers.length - 1;
}

String? deviceOf(int number) => number >= 0 && number < _numbers.length ? _numbers[number] : null;

/// Bytes every disk and partition read and wrote since Linux started: name -> (read, written).
Map<String, (int, int)> diskCounters() {
  final out = <String, (int, int)>{};
  for (final l in (readProc('/proc/diskstats') ?? '').split('\n')) {
    final f = l.trim().split(RegExp(r'\s+'));
    if (f.length > 9) out[f[2]] = ((int.tryParse(f[5]) ?? 0) * 512, (int.tryParse(f[9]) ?? 0) * 512);
  }
  return out;
}

/// Bytes a disk has read and written since Linux started.
(int, int)? diskBytes(int number) => diskCounters()[deviceOf(number)];

/// The partitions (and whole disks) a mapped device stands on: encrypted disks, LVM, RAID.
Set<String> _under(String dev, [int deep = 0]) {
  if (deep > 6) return const {};
  final s = Directory('$_block/$dev/slaves');
  try {
    final l = s.existsSync() ? s.listSync() : const <FileSystemEntity>[];
    if (l.isEmpty) return {dev};
    return {for (final x in l) ..._under(baseName(x.path), deep + 1)};
  } catch (_) {
    return {dev};
  }
}

/// The disk a partition belongs to: nvme0n1p2 -> nvme0n1.
String _parent(String dev) {
  if (Directory('$_block/$dev').existsSync()) return dev;
  try {
    final p = Link('/sys/class/block/$dev').resolveSymbolicLinksSync().split('/');
    if (p.length > 1 && Directory('$_block/${p[p.length - 2]}').existsSync()) return p[p.length - 2];
  } catch (_) {}
  return dev;
}

String _unescape(String s) => s.replaceAllMapped(RegExp(r'\\(\d{3})'), (m) => String.fromCharCode(int.parse(m[1]!, radix: 8)));

/// Everything mounted: (device name, place, file system). The first and shortest place of each device only, because the
/// same disk can show in many places (btrfs parts, snaps, containers).
List<(String, String, String)> mounts() {
  final by = <String, (String, String, String)>{};
  for (final l in (readProc('/proc/self/mounts') ?? '').split('\n')) {
    final f = l.split(' ');
    if (f.length < 3 || !f[0].startsWith('/dev/') || f[0].startsWith('/dev/loop')) continue;
    final place = _unescape(f[1]);
    if (place.startsWith('/snap/') || place.startsWith('/var/lib/docker') || place.startsWith('/var/lib/containers') || place.startsWith('/var/snap/') || place.startsWith('/run/credentials')) continue;
    var dev = _unescape(f[0]);
    try {
      dev = File(dev).resolveSymbolicLinksSync();
    } catch (_) {}
    dev = baseName(dev);
    final old = by[dev];
    if (old == null || place.length < old.$2.length) by[dev] = (dev, place, f[2]);
  }
  return by.values.toList()..sort((a, b) => a.$2.compareTo(b.$2));
}

/// Places that hold the user's files, not the small ones the PC starts from.
bool _shown(String place) => !place.startsWith('/boot') && !place.startsWith('/efi') && !place.startsWith('/etc/') && !place.startsWith('/usr/lib/wsl') && place != '/init';

/// Which disk each place ("/", "/home", "/run/media/me/USB") lives on.
Map<String, List<String>> _places() {
  final m = <String, List<String>>{};
  for (final (dev, place, _) in mounts()) {
    if (!_shown(place)) continue;
    for (final d in {for (final u in _under(dev)) _parent(u)}) {
      (m[d] ??= []).add(place);
    }
  }
  return m;
}

/// A place in one word: "/", "home", "MY USB".
String placeName(String place) => place == '/' ? '/' : baseName(place);

/// Every place with files, the root first.
List<String> filePlaces() => {for (final (_, p, _) in mounts()) if (_shown(p)) p}.toList();

const _gpt = {
  'c12a7328-f81f-11d2-ba4b-00a0c93ec93b': 'Start-up (EFI)', 'e3c9e316-0b5c-4db8-817d-f92df00215ae': 'Reserved by Windows', 'de94bba4-06d1-4d40-a16a-bfd50179d6ac': 'Windows recovery', //
  '0657fd6d-a4ab-43c4-84e5-0933c84b4f4f': 'Linux swap', 'e6d6d379-f507-44c2-a23c-238f2a3df928': 'Linux LVM', 'ca7d7ccb-63ed-4c53-861c-1742536059cc': 'Linux, encrypted', '21686148-6449-6e6f-744e-656564454649': 'Start-up (BIOS)',
  'bc13c2ff-59e6-4262-a352-b275fd6f7172': 'Start-up files',
};

String _kindOf(String fs, String type) => switch (fs) {
      'ntfs' => 'Files (Windows)', 'exfat' => 'Files (exFAT)', 'vfat' => _gpt[type] ?? 'Files (FAT)', 'swap' => 'Linux swap', 'crypto_LUKS' => 'Linux, encrypted', 'LVM2_member' => 'Linux LVM', //
      'BitLocker' => 'Windows, encrypted', 'hfsplus' || 'apfs' => 'Mac', 'linux_raid_member' => 'Linux RAID', '' => _gpt[type] ?? 'Other', _ => 'Linux files ($fs)',
    };

/// What lsblk last said, by device. It is asked again in the background.
Map<String, Map<String, dynamic>> _lsblk = {};
bool _lsBusy = false;

Future<void> _askLsblk() async {
  if (_lsBusy) return;
  _lsBusy = true;
  try {
    final j = await runJson('lsblk', ['-J', '-b', '-o', 'NAME,KNAME,TYPE,SIZE,FSTYPE,PARTTYPE,MOUNTPOINT,LABEL,TRAN,SERIAL,MODEL,VENDOR,REV,START'], timeout: const Duration(seconds: 15)) ??
        await runJson('lsblk', ['-J', '-b', '-o', 'NAME,KNAME,TYPE,SIZE,FSTYPE,MOUNTPOINT,LABEL,TRAN,SERIAL,MODEL,VENDOR,REV'], timeout: const Duration(seconds: 15));
    final m = <String, Map<String, dynamic>>{};
    void walk(dynamic l) {
      for (final e in listOf(l)) {
        m['${e['kname'] ?? e['name']}'] = e;
        walk(e['children']);
      }
    }

    walk((j as Map?)?['blockdevices']);
    if (m.isNotEmpty) _lsblk = m;
  } catch (_) {
  } finally {
    _lsBusy = false;
  }
}

List<DiskPart> readParts(int number) {
  final dev = deviceOf(number);
  if (dev == null) return const [];
  final at = {for (final (d, p, _) in mounts()) for (final u in _under(d)) u: p};
  final out = <(int, DiskPart)>[];
  try {
    for (final p in Directory('$_block/$dev').listSync()) {
      if (!File('${p.path}/partition').existsSync()) continue;
      final n = baseName(p.path), i = _lsblk[n];
      final kind = _kindOf('${i?['fstype'] ?? ''}', '${i?['parttype'] ?? ''}'.toLowerCase());
      out.add((procInt('${p.path}/start') ?? 0, DiskPart(kind, (procInt('${p.path}/size') ?? 0) * 512, linux: kind.startsWith('Linux'), letter: at[n])));
    }
  } catch (_) {}
  out.sort((a, b) => a.$1.compareTo(b.$1));
  return [for (final x in out) x.$2];
}

// ---------------------------------------------------------------- health without a password, from the desktop's own disk service (UDisks)

class _Said {
  final NvmeHealth? health;
  final int? temp;
  const _Said(this.health, this.temp);
}

final _udisks = <String, _Said>{}; // device -> what it says
DateTime _uAt = DateTime(0);
Future<void>? _uBusy;

Future<void> _askUdisks() async {
  const dest = 'org.freedesktop.UDisks2', root = '/org/freedesktop/UDisks2';
  final all = await dbus(dest, root, 'org.freedesktop.DBus.ObjectManager.GetManagedObjects', timeout: const Duration(seconds: 15));
  if (all is! Map) return;
  Map? part(Object? path, String iface) => (all['$path'] as Map?)?['$dest.$iface'] as Map?;
  for (final e in all.entries) {
    final b = (e.value as Map)['$dest.Block'] as Map?;
    if (b == null || (e.value as Map)['$dest.Partition'] != null) continue;
    final dev = '${b['PreferredDevice'] ?? b['Device'] ?? ''}'.replaceAll('\x00', '').split('/').last, drive = '${b['Drive']}';
    if (dev.isEmpty || drive == '/') continue;
    final nv = part(drive, 'NVMe.Controller'), ata = part(drive, 'Drive.Ata');
    if (nv != null) {
      final a = await dbus(dest, drive, '$dest.NVMe.Controller.SmartGetAttributes', args: ['{}']);
      if (a is Map) _udisks[dev] = _Said(fromUdisksNvme(a, nv), null);
    } else if (ata != null && ata['SmartSupported'] == true) {
      final l = await dbus(dest, drive, '$dest.Drive.Ata.SmartGetAttributes', args: ['{}']);
      final k = numOf(ata['SmartTemperature'])?.toDouble() ?? 0;
      _udisks[dev] = _Said(fromUdisksAta(l is List ? l : const [], ata), k > 200 ? (k - 273.15).round() : null);
    }
  }
}

NvmeHealth fromUdisksNvme(Map a, Map p) {
  double n(String k) => numOf(a[k])?.toDouble() ?? 0;
  final w = '${p['SmartCriticalWarning'] ?? ''}';
  int c(num? k) => k == null || k < 200 ? 0 : (k - 273.15).round();
  return NvmeHealth.of(
    warning: (w.contains('spare') ? 1 : 0) | (w.contains('temperature') ? 2 : 0) | (w.contains('degraded') ? 4 : 0) | (w.contains('readonly') ? 8 : 0) | (w.contains('volatile') ? 16 : 0),
    temp: c(numOf(p['SmartTemperature'])),
    spare: n('avail_spare').toInt(),
    spareMin: n('spare_thresh').toInt(),
    used: n('percent_used').toInt(),
    read: n('total_data_read'),
    written: n('total_data_written'),
    busyMin: n('ctrl_busy_time'),
    cycles: n('power_cycles'),
    hours: numOf(p['SmartPowerOnHours'])?.toDouble() ?? 0,
    unsafe: n('unsafe_shutdowns'),
    mediaErr: n('media_errors'),
    errLog: n('num_err_log_entries'),
    hotMin: n('warning_temp_time').toInt(),
    critMin: n('critical_temp_time').toInt(),
    sensors: [for (final t in (a['temp_sensors'] as List? ?? const [])) if (c(numOf(t)) > 0) c(numOf(t))],
  );
}

NvmeHealth? fromUdisksAta(List l, Map p) {
  // each line: number, name, flags, value, worst, threshold, pretty value, unit, more
  num? pretty(int id) => [for (final a in l) if (a is List && a.length > 6 && a[0] == id) numOf(a[6])].firstOrNull;
  int? value(int id) => [for (final a in l) if (a is List && a.length > 6 && a[0] == id) numOf(a[3])?.toInt()].firstOrNull;
  final hours = (numOf(p['SmartPowerOnSeconds']) ?? 0) / 3600, k = numOf(p['SmartTemperature'])?.toDouble() ?? 0;
  if (l.isEmpty && hours == 0 && k < 200) return null;
  final life = [for (final id in const [231, 233, 202, 177, 169, 173]) value(id)].whereType<int>().where((v) => v > 0 && v <= 100).firstOrNull;
  // only when the answer is in blocks is it sure what the number means
  num? blocks(int id) => [for (final a in l) if (a is List && a.length > 7 && a[0] == id && a[7] == 3) (numOf(a[6]) ?? 0) * 512].firstOrNull;
  final w = blocks(241), r = blocks(242);
  return NvmeHealth.of(
    ata: true,
    warning: p['SmartFailing'] == true ? 4 : 0,
    temp: k > 200 ? (k - 273.15).round() : 0,
    used: life == null ? 0 : 100 - life,
    wear: life != null,
    counts: w != null,
    written: (w ?? 0).toDouble(),
    read: (r ?? 0).toDouble(),
    cycles: (pretty(12) ?? 0).toDouble(),
    hours: hours > 0 ? hours.toDouble() : (pretty(9) ?? 0) / 3600000,
    moved: (pretty(5) ?? 0).toDouble(),
    waiting: (pretty(197) ?? 0).toDouble(),
    cable: (pretty(199) ?? 0).toDouble(),
    mediaErr: (pretty(187) ?? 0).toDouble() + (pretty(198) ?? 0).toDouble(),
    unsafe: (pretty(192) ?? pretty(174) ?? 0).toDouble(),
  );
}

/// Asks everything that takes a moment (health, kinds of partitions), so the next [readDisks] has it.
Future<void> refreshDisks({bool force = false}) {
  final running = _uBusy;
  if (running != null) return running;
  if (!force && DateTime.now().difference(_uAt).inSeconds < 50) return Future.value();
  return _uBusy = Future.wait([_askLsblk(), _askUdisks()]).then((_) {}).catchError((_) {}).whenComplete(() {
    _uAt = DateTime.now();
    _uBusy = null;
  });
}

/// The warmth of a drive from its own sensor: (now, warning, danger).
(int?, int, int) _sensor(String dev) {
  for (final base in ['$_block/$dev/device', '$_block/$dev/device/device']) {
    try {
      final dirs = <Directory>[
        if (Directory('$base/hwmon').existsSync()) ...Directory('$base/hwmon').listSync().whereType<Directory>(),
        ...Directory(base).listSync().whereType<Directory>().where((d) => baseName(d.path).startsWith('hwmon') && baseName(d.path) != 'hwmon'),
      ];
      for (final h in dirs) {
        final t = procInt('${h.path}/temp1_input');
        if (t != null) return (t ~/ 1000, (procInt('${h.path}/temp1_max') ?? 0) ~/ 1000, (procInt('${h.path}/temp1_crit') ?? 0) ~/ 1000);
      }
    } catch (_) {}
  }
  return (null, 0, 0);
}

String _busOf(String dev) {
  if (dev.startsWith('nvme')) return 'NVMe';
  if (dev.startsWith('mmcblk')) return readText('$_block/$dev/device/type') == 'SD' ? 'SD card' : 'MMC';
  if (dev.startsWith('vd') || dev.startsWith('xvd')) return 'Virtual';
  var p = '';
  try {
    p = Directory('$_block/$dev').resolveSymbolicLinksSync();
  } catch (_) {}
  if (p.contains('/usb')) return 'USB';
  if (p.contains('/ata')) return 'SATA';
  if (p.contains('/virtio') || p.contains('VMBUS') || p.contains('vmbus') || readText('$_block/$dev/device/vendor') == 'Msft') return 'Virtual';
  return '${_lsblk[dev]?['tran'] ?? ''}' == 'sas' ? 'SAS' : 'SCSI';
}

/// A file that plays a drive: it has no health, and no helper can read one.
bool virtualDrive(String model) => RegExp(r'virtual (disk|hd|drive)|vbox|vmware|qemu', caseSensitive: false).hasMatch(model);

/// Every physical disk on this PC.
List<DiskInfo> readDisks() {
  refreshDisks();
  final places = _places(), out = <DiskInfo>[];
  final devs = <String>[];
  try {
    for (final e in Directory(_block).listSync()) {
      final n = baseName(e.path);
      if (RegExp(r'^(sd[a-z]+|hd[a-z]|vd[a-z]+|xvd[a-z]+|nvme\d+n\d+|mmcblk\d+)$').hasMatch(n)) devs.add(n);
    }
  } catch (_) {}
  int rank(String n) => n.startsWith('nvme') ? 0 : (n.startsWith('sd') ? 1 : 2);
  devs.sort((a, b) => rank(a) != rank(b) ? rank(a) - rank(b) : (a.length != b.length ? a.length - b.length : a.compareTo(b)));
  for (final dev in devs) {
    final d = '$_block/$dev', size = (procInt('$d/size') ?? 0) * 512;
    if (size == 0) continue; // an empty card reader
    final n = numberOf(dev), bus = _busOf(dev), ls = _lsblk[dev];
    final vendor = readText('$d/device/vendor').trim(), model = readText('$d/device/model').trim();
    var name = bus == 'NVMe' || vendor.isEmpty || vendor == 'ATA' || vendor.startsWith('0x') ? model : '$vendor $model';
    if (name.isEmpty) name = readText('$d/device/name').isNotEmpty ? '${readText('$d/device/name')} card' : (bus == 'Virtual' ? 'Virtual disk' : dev);
    // lsblk has the full name of SATA drives; the kernel cuts it after 16 letters
    final long = '${ls?['model'] ?? ''}'.replaceAll('_', ' ').trim();
    if (bus == 'SATA' && long.length > name.length) name = long;
    var serial = readText('$d/device/serial').trim();
    if (serial.isEmpty) serial = '${ls?['serial'] ?? ''}'.trim();
    var firmware = readText('$d/device/firmware_rev').trim();
    if (firmware.isEmpty) firmware = readText('$d/device/rev').trim();
    final removable = readText('$d/removable') == '1' || bus == 'USB';
    var ssd = readText('$d/queue/rotational') == '0';
    final trim = (procInt('$d/queue/discard_max_bytes') ?? 0) > 0;
    final (t, warm, danger) = _sensor(dev);

    final r = SmartHelper.of(dev, size, serial), u = _udisks[dev];
    var health = r?.health ?? u?.health;
    int? temp = r?.temp ?? t ?? u?.temp ?? (health != null && health.tempC > 0 ? health.tempC : null);
    if (t != null) temp = t; // the sensor is asked this moment, the reports are minutes old
    var rpm = -1;
    String? real, error; // the serial number of the drive itself, not of its USB box
    if (r != null) {
      real = r.serial;
      rpm = r.rpm;
      if (rpm > 0) ssd = false;
      if (r.firmware.isNotEmpty) firmware = r.firmware;
      if (r.model.isNotEmpty) name = r.model; // the drive inside the box, not the box
    }
    if (health == null && virtualDrive(name)) {
      error = 'This is a virtual drive (a virtual machine), so there is no health to read.';
    } else if (health == null && bus != 'Virtual') {
      error = _uBusy != null && _uAt.year == 0
          ? 'Reading the health report…'
          : !SmartHelper.installed
              ? 'Linux shows the health of this drive only to the administrator. Set up the disk helper once, below.'
              : r != null
                  ? 'This drive answers, but keeps no health report.'
                  : bus == 'USB'
                      ? 'This USB box does not pass the health report on. Another box or a direct cable would show it.'
                      : 'This drive shares no health report.';
    } else if (health == null) {
      error = 'This is not a real drive but a part of another PC\'s disk, so it has no health of its own.';
    }
    out.add(DiskInfo(n, name, bus == 'USB' && DiskInfo._fake.hasMatch(serial) ? (real ?? serial) : serial, firmware, bus, size, removable, ssd, trim, health,
        warm > 0 || danger > 0 ? NvmeLimits(warm, danger, firmware) : null, places[dev] ?? const [], error, temp: temp, attrs: r?.attrs ?? const [], rpm: rpm, device: dev));
  }
  return out;
}
