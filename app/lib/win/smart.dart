// Health of drives that do not show it to normal programs: USB boxes, SATA SSDs, hard disks.
//
// Windows gives their health report only to an administrator. So a small helper is installed once (Windows asks
// "Yes / No"): smartmontools, the open-source program most disk checkers rely on, started by Windows' own Task
// Scheduler every 5 minutes. It only reads. It writes the reports to a folder that only an administrator can change,
// and Satas reads them there. Satas itself never runs as administrator.
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import 'disk.dart';
import 'elevate.dart';
import 'ytdlp.dart' show Engine, binDir;

class SmartHelper {
  static const _url = 'https://github.com/smartmontools/smartmontools/releases/download/RELEASE_7_5/smartmontools-7.5.win32-setup.exe';
  static const _sha = '896337fcc253220614cf8cdbd5cf2321c5aa326a37a04160a672a281e6104c70';
  static const task = 'Satas disk health';
  static String get dir => '${Platform.environment['ProgramFiles'] ?? r'C:\Program Files'}\\Satas Helper';
  static Directory get _out => Directory('$dir\\data');

  static bool get installed => File('$dir\\read.cmd').existsSync();

  /// Asks the helper for a fresh reading (it allows every user of this PC to start it, not to change it).
  static Future<void> poke() async {
    if (!installed) return;
    try {
      await Process.run('schtasks', ['/run', '/tn', task]);
    } catch (_) {}
  }

  static Map<String, (DateTime, SmartReport)> _mem = {};
  static DateTime _at = DateTime(0);

  /// The newest report of every drive, by serial number ("" + number when a drive has none).
  static Map<String, (DateTime, SmartReport)> read() {
    if (DateTime.now().difference(_at).inSeconds < 4) return _mem;
    _at = DateTime.now();
    final m = <String, (DateTime, SmartReport)>{};
    try {
      // The helper marks every round. A drive that is gone has its report deleted, so what is left is still true,
      // also when a hard disk sleeps and is not asked.
      final round = File('${_out.path}\\ran.txt');
      if (!round.existsSync() || DateTime.now().difference(round.lastModifiedSync()).inMinutes > 15) return _mem = m;
      for (final f in _out.listSync().whereType<File>()) {
        final n = RegExp(r'disk(\d+)\.json$').firstMatch(f.path);
        if (n == null) continue;
        final r = SmartReport.parse(f.readAsStringSync());
        if (r != null) m['#${n[1]}'] = (f.lastModifiedSync(), r);
      }
    } catch (_) {}
    return _mem = m;
  }

  /// The report that really belongs to drive [number]: size (and serial, when the box shows the real one) must fit.
  static SmartReport? of(int number, int size, String serial) {
    final r = read()['#$number']?.$2;
    if (r == null) return null;
    if (r.size > 0 && size > 0 && (r.size - size).abs() > size * 0.02) return null;
    return r;
  }

  /// Downloads the installer, checks that it is the real one, and sets the helper up. Returns null when it worked.
  static Future<String?> install(void Function(String) say) async {
    final f = File('${binDir.path}\\smartmontools-setup.exe');
    try {
      say('Getting smartmontools (1 MB, from its GitHub page)…');
      await Engine.fetchTo(_url, f, (p) => say('Getting smartmontools… $p'));
      if (sha256.convert(await f.readAsBytes()).toString() != _sha) return 'The download is not the file it should be. Nothing was installed.';
      say('Windows asks for your OK now…');
      final (ok, text) = await runAdmin(setupScript(f.path));
      if (!ok || !installed) return text.isEmpty ? 'The helper was not installed.' : text;
      await Future<void>.delayed(const Duration(seconds: 3));
      _at = DateTime(0);
      return null;
    } catch (e) {
      return '$e';
    } finally {
      try {
        if (f.existsSync()) f.deleteSync();
      } catch (_) {}
    }
  }

  static String setupScript(String setup) => '''
\$ErrorActionPreference = 'Stop'
\$dir = Join-Path \$env:ProgramFiles 'Satas Helper'
New-Item -ItemType Directory -Force "\$dir\\data" | Out-Null
\$exe = Join-Path \$dir 'setup.exe'
Copy-Item -LiteralPath '${setup.replaceAll("'", "''")}' -Destination \$exe -Force
# checked again here, in a folder no normal program can change
if ((Get-FileHash -Algorithm SHA256 -LiteralPath \$exe).Hash -ne '${_sha.toUpperCase()}') { Remove-Item \$exe; throw 'The installer was changed on the way. Nothing was installed.' }
Start-Process -FilePath \$exe -ArgumentList '/S', "/D=\$dir\\smart" -Wait
Remove-Item \$exe -Force
if (-not (Test-Path "\$dir\\smart\\bin\\smartctl.exe")) { throw 'smartmontools did not install.' }
@'
$readCmd
'@ | Set-Content -Encoding ASCII "\$dir\\read.cmd"
\$a = New-ScheduledTaskAction -Execute "\$env:SystemRoot\\System32\\cmd.exe" -Argument "/d /c ""\$dir\\read.cmd"""
\$t = New-ScheduledTaskTrigger -Once -At (Get-Date) -RepetitionInterval (New-TimeSpan -Minutes 5)
\$b = New-ScheduledTaskTrigger -AtStartup
\$p = New-ScheduledTaskPrincipal -UserId 'S-1-5-18' -LogonType ServiceAccount -RunLevel Highest
\$s = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable -Hidden -MultipleInstances IgnoreNew -ExecutionTimeLimit (New-TimeSpan -Minutes 3)
Register-ScheduledTask -TaskName '$task' -Action \$a -Trigger \$t, \$b -Principal \$p -Settings \$s -Description 'Reads the health of the drives for Satas. Only reads.' -Force | Out-Null
\$svc = New-Object -ComObject Schedule.Service; \$svc.Connect()
\$svc.GetFolder('\\').GetTask('$task').SetSecurityDescriptor('D:(A;;FA;;;BA)(A;;FA;;;SY)(A;;GRGX;;;BU)', 0)
Start-ScheduledTask -TaskName '$task'
''';

  /// Drives 0 to 15. A sleeping hard disk is left asleep; its last report stays. A USB box smartctl does not know is
  /// asked the one standard way (SAT), nothing exotic.
  static const readCmd = r'''
@echo off
setlocal
cd /d "%~dp0"
for /L %%i in (0,1,15) do call :one %%i
echo done > data\ran.txt
exit /b 0
:one
smart\bin\smartctl.exe -j -a --nocheck=standby /dev/pd%1 > data\new.tmp 2>nul
findstr /c:"Unknown USB bridge" data\new.tmp >nul && smart\bin\smartctl.exe -j -a -d sat --nocheck=standby /dev/pd%1 > data\new.tmp 2>nul
findstr /c:"serial_number" data\new.tmp >nul && (move /y data\new.tmp data\disk%1.json >nul & exit /b)
findstr /i /c:"STANDBY" /c:"SLEEP" data\new.tmp >nul && exit /b
del /q data\disk%1.json 2>nul
exit /b''';

  static Future<String?> remove() async {
    final (ok, text) = await runAdmin('''
Unregister-ScheduledTask -TaskName '$task' -Confirm:\$false -ErrorAction SilentlyContinue
\$dir = Join-Path \$env:ProgramFiles 'Satas Helper'
if (Test-Path "\$dir\\smart\\uninst-smartmontools.exe") { Start-Process "\$dir\\smart\\uninst-smartmontools.exe" -ArgumentList '/S' -Wait; Start-Sleep 3 }
Remove-Item -LiteralPath \$dir -Recurse -Force -ErrorAction SilentlyContinue
''');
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
