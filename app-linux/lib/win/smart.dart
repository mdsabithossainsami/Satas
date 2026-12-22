// Health of drives that the desktop's own disk service does not show.
//
// Linux gives the full health report only to the administrator. So a small helper is installed once (the desktop asks
// for the password): smartmontools, the open-source program most disk checkers rely on, from the store of this Linux,
// started by systemd every 5 minutes. It only reads. It writes the reports to a folder that only the administrator can
// change, and Satas reads them there. Satas itself never runs as administrator.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../core/paths.dart';
import 'disk.dart';
import 'elevate.dart';
import 'pkg.dart';

class SmartHelper {
  static const unit = 'satas-disk-health';
  static const _dir = '/var/lib/satas-helper';
  static const _script = '/usr/local/lib/satas/disk-health';

  static bool get installed => File('/etc/systemd/system/$unit.timer').existsSync();

  /// The helper comes by itself every 5 minutes and Satas may not push it, so this only looks again.
  static Future<void> poke() async {
    _at = DateTime(0);
    await refreshDisks(force: true);
  }

  static Map<String, (DateTime, SmartReport)> _mem = {};
  static DateTime _at = DateTime(0);

  /// The newest report of every drive, by its name in Linux.
  static Map<String, (DateTime, SmartReport)> read() {
    if (DateTime.now().difference(_at).inSeconds < 4) return _mem;
    _at = DateTime.now();
    final m = <String, (DateTime, SmartReport)>{};
    try {
      // The helper marks every round. A drive that is gone has its report deleted, so what is left is still true,
      // also when a hard disk sleeps and is not asked.
      final round = File('$_dir/ran');
      if (!round.existsSync() || DateTime.now().difference(round.lastModifiedSync()).inMinutes > 15) return _mem = m;
      for (final f in Directory(_dir).listSync().whereType<File>()) {
        final n = RegExp(r'/disk-([a-z0-9]+)\.json$').firstMatch(f.path);
        if (n == null) continue;
        final r = SmartReport.parse(f.readAsStringSync());
        if (r != null) m[n[1]!] = (f.lastModifiedSync(), r);
      }
    } catch (_) {}
    return _mem = m;
  }

  /// The report that really belongs to this drive: the size must fit.
  static SmartReport? of(String device, int size, String serial) {
    final r = read()[device]?.$2;
    if (r == null) return null;
    if (r.size > 0 && size > 0 && (r.size - size).abs() > size * 0.02) return null;
    return r;
  }

  /// Sets the helper up. Returns null when it worked.
  static Future<String?> install(void Function(String) say) async {
    if (!has('systemctl') || !Directory('/run/systemd/system').existsSync()) return 'This Linux does not use systemd, which starts the helper. Its desktop may still show the health by itself.';
    if (!has('smartctl')) {
      if (sealedSystem) return 'Install "smartmontools" the way your Linux wants (for example: rpm-ostree install smartmontools), then try again.';
      if (installCommand(const ['smartmontools']) == null) return 'Install "smartmontools" with the store of your Linux, then try again.';
    }
    say('Your desktop asks for your password now…');
    final (ok, text) = await runAdmin(setupScript(has('smartctl') ? null : installCommand(const ['smartmontools'])));
    forgetWhich('smartctl');
    if (!ok || !installed) return text.isEmpty ? 'The helper was not installed.' : text;
    await Future<void>.delayed(const Duration(seconds: 4));
    _at = DateTime(0);
    return null;
  }

  static String setupScript(String? getTool) => '''
set -e
${getTool ?? ''}
command -v smartctl >/dev/null || [ -x /usr/sbin/smartctl ] || { echo 'smartmontools did not install.' >&2; exit 1; }
mkdir -p ${File(_script).parent.path} $_dir
chmod 755 ${File(_script).parent.path} $_dir
cat > $_script <<'SATAS_END'
$readScript
SATAS_END
chmod 755 $_script
cat > /etc/systemd/system/$unit.service <<'SATAS_END'
[Unit]
Description=Reads the health of the drives for Satas. Only reads.

[Service]
Type=oneshot
ExecStart=/bin/sh $_script
TimeoutStartSec=180
ProtectHome=yes
ProtectSystem=strict
ReadWritePaths=$_dir
NoNewPrivileges=yes
PrivateNetwork=yes
SATAS_END
cat > /etc/systemd/system/$unit.timer <<'SATAS_END'
[Unit]
Description=Satas: the health of the drives every 5 minutes

[Timer]
OnBootSec=1min
OnUnitActiveSec=5min

[Install]
WantedBy=timers.target
SATAS_END
systemctl daemon-reload
systemctl enable --now $unit.timer
systemctl start $unit.service || true
''';

  /// Every real drive. A sleeping hard disk is left asleep; its last report stays. A USB box smartctl does not know is
  /// asked the one standard way (SAT), nothing exotic.
  static const readScript = r'''#!/bin/sh
PATH=/usr/sbin:/usr/bin:/sbin:/bin:/usr/local/sbin:/usr/local/bin
cd /var/lib/satas-helper || exit 1
umask 022
for f in disk-*.json; do
  [ -e "$f" ] || continue
  n=${f#disk-}; [ -e "/sys/block/${n%.json}" ] || rm -f "$f"
done
for p in /sys/block/sd* /sys/block/hd* /sys/block/nvme*n*; do
  [ -e "$p" ] || continue
  n=${p##*/}
  case "$n" in *[!a-z0-9]*) continue;; esac
  smartctl -j -a --nocheck=standby "/dev/$n" > new.tmp 2>/dev/null
  if grep -q 'Unknown USB bridge' new.tmp; then smartctl -j -a -d sat --nocheck=standby "/dev/$n" > new.tmp 2>/dev/null; fi
  if grep -q '"serial_number"' new.tmp; then mv new.tmp "disk-$n.json"
  elif ! grep -qi 'STANDBY\|SLEEP' new.tmp; then rm -f "disk-$n.json"; fi
done
rm -f new.tmp
date > ran''';

  static Future<String?> remove() async {
    final (ok, text) = await runAdmin('''
systemctl disable --now $unit.timer 2>/dev/null
rm -f /etc/systemd/system/$unit.timer /etc/systemd/system/$unit.service $_script
rmdir ${File(_script).parent.path} 2>/dev/null
rm -f $_dir/disk-*.json $_dir/ran $_dir/new.tmp
rmdir $_dir 2>/dev/null
systemctl daemon-reload
exit 0''');
    return ok && !installed ? null : text;
  }
}

/// One line of an ATA drive's own table.
class SmartAttr {
  final int id, value, worst, thresh;
  final String name, raw;
  final bool failed;
  const SmartAttr(this.id, this.name, this.value, this.worst, this.thresh, this.raw, this.failed);
}

/// What smartctl says about a drive (its JSON output).
class SmartReport {
  final String model, serial, firmware, protocol;
  final int size, rpm; // rpm 0 = SSD, -1 = unknown
  final int? temp;
  final NvmeHealth? health;
  final List<SmartAttr> attrs;
  const SmartReport(this.model, this.serial, this.firmware, this.protocol, this.size, this.rpm, this.temp, this.health, this.attrs);

  static num _n(Object? v) => v is num ? v : num.tryParse('$v') ?? 0;

  static SmartReport? parse(String text) {
    final Map j;
    try {
      j = jsonDecode(text) as Map;
    } catch (_) {
      return null;
    }
    final model = '${j['model_name'] ?? j['scsi_model_name'] ?? ''}', serial = '${j['serial_number'] ?? ''}';
    if (serial.isEmpty) return null;
    final size = _n((j['user_capacity'] as Map?)?['bytes'] ?? j['nvme_total_capacity']).toInt();
    final proto = '${(j['device'] as Map?)?['protocol'] ?? ''}';
    final temp = (j['temperature'] as Map?)?['current'] as num?;
    final rpm = j['rotation_rate'] is num ? (j['rotation_rate'] as num).toInt() : -1;
    final hours = _n((j['power_on_time'] as Map?)?['hours']).toDouble(), cycles = _n(j['power_cycle_count']).toDouble();
    final passed = (j['smart_status'] as Map?)?['passed'] != false;

    final log = j['nvme_smart_health_information_log'] as Map?;
    if (log != null) {
      return SmartReport(
        model, serial, '${j['firmware_version'] ?? ''}', 'NVMe', size, 0, temp?.toInt(), //
        NvmeHealth.of(
          warning: _n(log['critical_warning']).toInt(),
          temp: _n(log['temperature']).toInt(),
          spare: _n(log['available_spare']).toInt(),
          spareMin: _n(log['available_spare_threshold']).toInt(),
          used: _n(log['percentage_used']).toInt(),
          read: _n(log['data_units_read']) * 512000.0,
          written: _n(log['data_units_written']) * 512000.0,
          readCmds: _n(log['host_reads']).toDouble(),
          writeCmds: _n(log['host_writes']).toDouble(),
          busyMin: _n(log['controller_busy_time']).toDouble(),
          cycles: _n(log['power_cycles']).toDouble(),
          hours: _n(log['power_on_hours']).toDouble(),
          unsafe: _n(log['unsafe_shutdowns']).toDouble(),
          mediaErr: _n(log['media_errors']).toDouble(),
          errLog: _n(log['num_err_log_entries']).toDouble(),
          hotMin: _n(log['warning_temp_time']).toInt(),
          critMin: _n(log['critical_comp_time']).toInt(),
          sensors: [for (final s in (log['temperature_sensors'] as List? ?? [])) _n(s).toInt()],
        ),
        const [],
      );
    }

    // ATA: SATA SSDs and hard disks
    final attrs = [
      for (final a in ((j['ata_smart_attributes'] as Map?)?['table'] as List? ?? []))
        if (a is Map)
          SmartAttr(_n(a['id']).toInt(), '${a['name']}'.replaceAll('_', ' '), _n(a['value']).toInt(), _n(a['worst']).toInt(), _n(a['thresh']).toInt(),
              '${(a['raw'] as Map?)?['string'] ?? ''}', '${a['when_failed'] ?? ''}'.isNotEmpty),
    ];
    if (attrs.isEmpty && temp == null && hours == 0) return SmartReport(model, serial, '${j['firmware_version'] ?? ''}', proto, size, rpm, null, null, const []);
    double raw(int id) {
      for (final a in ((j['ata_smart_attributes'] as Map?)?['table'] as List? ?? [])) {
        if (a is Map && a['id'] == id) {
          // some makers hide more numbers in the upper bytes: what smartctl prints first is the real one
          final s = RegExp(r'^\d+').firstMatch('${(a['raw'] as Map?)?['string'] ?? ''}')?[0];
          return double.tryParse(s ?? '') ?? _n((a['raw'] as Map?)?['value']).toDouble();
        }
      }
      return -1;
    }

    SmartAttr? attr(int id) => attrs.where((a) => a.id == id).firstOrNull;
    // Bytes read and written: in blocks for most, in 32 MB or GB for some; the attribute's name tells which.
    double bytes(int id) {
      final v = raw(id);
      if (v < 0) return -1;
      final n = (attr(id)?.name ?? '').toLowerCase();
      if (n.contains('32mib')) return v * 33554432;
      if (n.contains('gib')) return v * 1073741824;
      if (n.contains('mib')) return v * 1048576;
      if (n.contains('gb')) return v * 1e9;
      return v * 512;
    }

    final stats = <String, num>{};
    for (final p in ((j['ata_device_statistics'] as Map?)?['pages'] as List? ?? [])) {
      for (final x in ((p as Map)['table'] as List? ?? [])) {
        if (x is Map && x['value'] is num) stats['${x['name']}'] = x['value'] as num;
      }
    }
    var written = bytes(241), read = bytes(242);
    if (written < 0 && stats['Logical Sectors Written'] != null) written = stats['Logical Sectors Written']! * 512.0;
    if (read < 0 && stats['Logical Sectors Read'] != null) read = stats['Logical Sectors Read']! * 512.0;
    // Wear of an SSD: the drive's own percentage when it gives one, else the maker's "life left" value.
    int? used = ((j['endurance_used'] as Map?)?['current_percent'] as num?)?.toInt() ?? stats['Percentage Used Endurance Indicator']?.toInt();
    if (used == null && rpm == 0) {
      for (final id in const [231, 233, 202, 177, 169, 173]) {
        final a = attr(id);
        if (a != null && a.value > 0 && a.value <= 100) {
          used = 100 - a.value;
          break;
        }
      }
    }
    double pos(double v) => v < 0 ? 0 : v;
    return SmartReport(
      model, serial, '${j['firmware_version'] ?? ''}', proto, size, rpm, temp?.toInt(), //
      NvmeHealth.of(
        ata: true,
        warning: passed ? 0 : 4,
        temp: temp?.toInt() ?? 0,
        spare: 100,
        spareMin: 0,
        used: (used ?? 0).clamp(0, 100),
        read: pos(read),
        written: pos(written),
        cycles: cycles > 0 ? cycles : pos(raw(12)),
        hours: hours > 0 ? hours : pos(raw(9)),
        unsafe: pos([192, 174].map(raw).firstWhere((v) => v >= 0, orElse: () => 0)),
        mediaErr: pos(raw(187)) + pos(raw(198)),
        moved: pos(raw(5)),
        waiting: pos(raw(197)),
        cable: pos(raw(199)),
        errLog: _n(((j['ata_smart_error_log'] as Map?)?['summary'] as Map?)?['count']).toDouble(),
        counts: written >= 0,
        wear: used != null,
      ),
      attrs,
    );
  }
}
