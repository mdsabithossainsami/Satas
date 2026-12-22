// Checks the numbers behind the Processor, Memory, Battery and Home pages on this PC.
// Run: flutter test test/system_test.dart   (changes nothing: only starts and ends its own test program)
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:satas_windows/win/crashes.dart';
import 'package:satas_windows/win/junk.dart';
import 'package:satas_windows/win/live.dart';
import 'package:satas_windows/win/power_log.dart';
import 'package:satas_windows/win/powermode.dart';
import 'package:satas_windows/win/startup.dart';
import 'package:satas_windows/win/sysinfo.dart';

void main() {
  test('processes, threads and cores', () async {
    final l = readProcs();
    expect(l.length, greaterThan(40));
    final me = l.firstWhere((p) => p.id == pid);
    expect(me.started.difference(DateTime.now()).inMinutes.abs(), lessThan(30));
    expect(me.memory, greaterThan(5000000));
    final t = readThreads({pid})[pid]!;
    expect((t.length - me.threads).abs(), lessThan(8));
    expect(t.every((x) => x.tid > 0 && x.state < 10), isTrue);
    expect(readCores().length, cpuCount);
    // ignore: avoid_print
    print('${l.length} processes, ${l.fold<int>(0, (a, p) => a + p.threads)} threads; me ${procName(me)} ${me.memory >> 20} MB; windows ${appWindows().length}');
  });

  test('memory adds up', () {
    final m = MemInfo.read()!;
    expect(m.used + m.available, m.total);
    expect(m.commit, lessThan(m.commitLimit));
    expect(m.processes, greaterThan(40));
  });

  test('live readings', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final v = Live.i;
    v.start();
    await Future<void>.delayed(const Duration(seconds: 4));
    expect(v.mem!.total, greaterThan(1 << 30));
    expect(v.apps, isNotEmpty);
    expect(v.disks, isNotEmpty);
    expect(v.baseMhz, greaterThan(500));
    expect(v.standby, greaterThan(0));
    expect(v.cores.length, cpuCount);
    final sum = v.apps.fold<double>(0, (a, x) => a + x.cpu);
    // ignore: avoid_print
    print('cpu ${v.cpu.toStringAsFixed(1)}% (apps add up to ${sum.toStringAsFixed(1)}%), ${v.ghz.toStringAsFixed(2)} GHz, gpu ${v.gpu.toStringAsFixed(1)}%, '
        'disks ${[for (final d in v.disks) '${d.model} ${d.bus} ${v.diskSpeed[d.number]?.read.round()}/${v.diskSpeed[d.number]?.write.round()}']}, '
        'net ${v.netName} ${v.down.round()}/${v.up.round()} apps ${v.netApps}, battery ${v.battery}, board ${Temps.boardSeen}, '
        'top ${[for (final a in v.apps.take(4)) '${a.name} ${a.cpu.toStringAsFixed(1)}%']}');
    v.stop();
  });

  test('ending a process works and Windows parts are protected', () async {
    final p = await Process.start('ping', ['-n', '60', '127.0.0.1']);
    await Future<void>.delayed(const Duration(milliseconds: 500));
    final mine = readProcs().where((x) => x.id == p.pid).toList();
    expect(mine.length, 1);
    expect(setPriority(mine.first, 0x4000), isTrue);
    expect(priorityOf(mine.first), 0x4000);
    expect(endNow(mine), (1, 0));
    await p.exitCode.timeout(const Duration(seconds: 3));
    final lsass = readProcs().firstWhere((x) => x.exe.toLowerCase() == 'lsass.exe');
    expect(endNow([lsass]), (0, 0)); // not even tried
  });

  test('asking an app to close', () async {
    final p = await Process.start('powershell', ['-NoProfile', '-Command', r"Add-Type -A System.Windows.Forms; $f = New-Object Windows.Forms.Form; $f.Text = 'Satas test'; [void]$f.ShowDialog()"]);
    for (var i = 0; i < 40 && !appWindows().containsKey(p.pid); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
    expect(askClose(readProcs().where((x) => x.id == p.pid).toList()), isTrue);
    expect(await p.exitCode.timeout(const Duration(seconds: 10)), 0);
  }, timeout: const Timeout(Duration(minutes: 1)));

  test('sensor helper tree', () {
    Temps.parse({
      'Text': 'Sensor',
      'Children': [
        {
          'Text': 'CPU',
          'HardwareId': '/intelcpu/0',
          'Children': [
            {'Text': 'CPU Package', 'Type': 'Temperature', 'SensorId': '/intelcpu/0/temperature/1', 'Value': '71,0 °C'},
            {'Text': 'CPU Core #1', 'Type': 'Temperature', 'SensorId': '/intelcpu/0/temperature/2', 'Value': '68.0 °C'},
            {'Text': 'CPU Core #1 Distance to TjMax', 'Type': 'Temperature', 'SensorId': '/intelcpu/0/temperature/3', 'Value': '32.0 °C'},
          ],
        },
      ],
    });
    expect(Temps.cpu, 71);
    expect(Temps.cpuParts.length, 2);
  });

  test('database files are never junk', () {
    expect(isLogFile(r'C:\u\AppData\Local\App\IndexedDB\x.leveldb\000123.log'), isFalse);
    expect(isLogFile(r'C:\u\AppData\Roaming\App\000004.log'), isFalse);
    expect(isLogFile(r'C:\u\AppData\Local\App\Local Storage\leveldb\LOG.log'), isFalse);
    expect(isLogFile(r'C:\u\AppData\Local\App\logs\main.log'), isTrue);
    expect(isLogFile(r'C:\u\AppData\Local\App\logs\main.log.3'), isTrue);
  });

  test('battery times', () {
    final t = DateTime(2026, 1, 1, 10);
    final d = PowerDay(t, {
      'A': [10, 5],
      'B': [1, 20],
    }, [
      for (var i = 0; i < 30; i++) BatPoint(t.add(Duration(minutes: i)), 80 - i / 2, false, -9000),
      BatPoint(t.add(const Duration(minutes: 30)), 66, true, 30000),
    ]);
    final s = batSessions([d]);
    expect(s.length, 1);
    expect(s.first.length.inMinutes, 29);
    expect(s.first.avgW, 9);
    expect(topApps([d]).first.$1, 'B');
    expect(topApps([d], onBattery: true).first, ('B', 20));
  });

  test('crash log, startup list, power mode can be read', () async {
    final c = await readCrashes();
    final s = await startupApps();
    // ignore: avoid_print
    print('${c.length} crashes ${[for (final x in c.take(3)) x.title]}; ${s.length} startup, ${s.where((x) => x.on).length} on; mode ${powerMode()}');
    expect(s, isNotEmpty);
  }, timeout: const Timeout(Duration(minutes: 2)));
}
