// Checks the numbers behind the Processor, Memory, Battery and Home pages on this Mac.
// Run: flutter test test/system_test.dart   (changes nothing: only starts and ends its own test program)
@TestOn('mac-os')
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:satas/core/browsers.dart';
import 'package:satas/core/paths.dart';
import 'package:satas/win/apps.dart';
import 'package:satas/win/crashes.dart';
import 'package:satas/win/cyber/audit.dart';
import 'package:satas/win/cyber/dnsq.dart';
import 'package:satas/win/cyber/watch.dart' as watch;
import 'package:satas/win/disk.dart';
import 'package:satas/win/live.dart';
import 'package:satas/win/net.dart';
import 'package:satas/win/power_log.dart';
import 'package:satas/win/powermode.dart';
import 'package:satas/win/ps.dart';
import 'package:satas/win/startup.dart';
import 'package:satas/win/sysinfo.dart';
import 'package:satas/win/tracker.dart';

// ignore: avoid_print
void say(Object? o) => print(o);

void main() {
  test('the recorder rests when Satas was deleted', () {
    final u = Directory('${dataDir.path}/usage')..createSync(recursive: true), app = File('${u.path}/app-file')..writeAsStringSync('x');
    final note = File('${u.path}/.app');
    expect(appIsGone(), isFalse); // nothing known
    note.writeAsStringSync(app.path);
    expect(appIsGone(), isFalse);
    app.deleteSync();
    expect(appIsGone(), isTrue);
    note.deleteSync();
  });

  test('processes, threads and cores', () {
    final l = readProcs();
    expect(l.length, greaterThan(3));
    final me = l.firstWhere((p) => p.id == pid);
    expect(me.started.difference(DateTime.now()).inMinutes.abs(), lessThan(30));
    expect(me.memory, greaterThan(5000000));
    final t = readThreads({pid})[pid]!;
    expect((t.length - me.threads).abs(), lessThan(8));
    expect(readCores().length, cpuCount);
    say('${l.length} processes, ${l.fold<int>(0, (a, p) => a + p.threads)} threads; me ${procName(me)} ${me.memory >> 20} MB');
  });

  test('memory adds up', () {
    final m = MemInfo.read()!;
    expect(m.used + m.available, m.total);
    expect(m.total, greaterThan(1 << 29));
    expect(m.threads, greaterThan(3));
  });

  test('live readings', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final v = Live.i;
    v.start();
    await Future<void>.delayed(const Duration(seconds: 4));
    expect(v.mem!.total, greaterThan(1 << 29));
    expect(v.apps, isNotEmpty);
    expect(v.cores.length, cpuCount);
    final sum = v.apps.fold<double>(0, (a, x) => a + x.cpu);
    say('cpu ${v.cpu.toStringAsFixed(1)}% (apps add up to ${sum.toStringAsFixed(1)}%), ${v.ghz.toStringAsFixed(2)} GHz, gpu ${v.gpu.toStringAsFixed(1)}%, '
        'disks ${[for (final d in v.disks) '${d.model} ${d.bus} ${v.diskSpeed[d.number]?.read.round()}/${v.diskSpeed[d.number]?.write.round()}']}, '
        'net ${v.netName} ${v.down.round()}/${v.up.round()} apps ${v.netApps}, battery ${v.battery}, '
        'top ${[for (final a in v.apps.take(4)) '${a.name} ${a.cpu.toStringAsFixed(1)}%']}');
    v.stop();
  });

  test('ending a process works and parts of macOS are protected', () async {
    final p = await Process.start('/bin/sleep', ['60']);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    final mine = readProcs().where((x) => x.id == p.pid).toList();
    expect(mine.length, 1);
    expect(await setPriority(mine, 10), isNull);
    expect(priorityOf(mine.first), 10);
    expect(endNow(mine), (1, 0));
    await p.exitCode.timeout(const Duration(seconds: 3));
    final first = readProcs().where((x) => x.id == 1).toList();
    if (first.isNotEmpty) expect(endNow(first), (0, 0)); // not even tried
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

  // Nothing here may crash, whatever this Mac has or lacks.
  test('crash log, startup list, power mode can be read', () async {
    final c = await readCrashes();
    final s = await startupApps();
    say('${c.length} crashes ${[for (final x in c.take(3)) x.title]}; ${s.length} startup, ${s.where((x) => x.on).length} on; mode ${powerMode()}');
  }, timeout: const Timeout(Duration(minutes: 1)));

  test('apps, disks and browsers', () async {
    final a = await installedApps();
    say('${a.length} apps ${[for (final x in a.take(5)) '${x['name']} ${x['ver']} (${x['source']})']}');
    await refreshDisks(force: true);
    final d = readDisks();
    say('disks ${[for (final x in d) '${x.number} ${x.model} ${[for (final p in readParts(x.number)) p.kind]}']}; browsers $browsersHere');
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('network', () async {
    final n = await NetInfo.load();
    say('net $n; neighbours ${await neighbours()}; ${(await liveConnections()).length} connections; ${(await listeningPorts()).length} open doors');
  }, timeout: const Timeout(Duration(minutes: 1)));

  test('safety check', () async {
    final l = buildChecks(await readAudit());
    expect(l, isNotEmpty);
    say([for (final c in l) '${c.id}=${c.ok}'].join(' '));
  }, timeout: const Timeout(Duration(minutes: 1)));

  test('stopping a program that does not listen', () async {
    final p = await Process.start('/bin/sh', ['-c', 'trap "" TERM; while :; do sleep 1; done']);
    await Future<void>.delayed(const Duration(milliseconds: 500));
    p.kill();
    await Future<void>.delayed(const Duration(milliseconds: 500));
    expect(stillRuns(p.pid), isTrue);
    p.kill(ProcessSignal.sigkill);
    await p.exitCode;
    expect(stillRuns(p.pid), isFalse);
  });

  test('live watch', () async {
    final (p, c) = await watch.readProcs();
    watch.flagProcs(p, c);
    expect(p, isNotEmpty);
    final own = await watch.readPersistence();
    final trust = await watch.readTrust();
    final events = await watch.readEvents();
    say('${p.length} programs, ${p.where((x) => x.level > 0).length} odd ${[for (final x in p.where((x) => x.level > 0).take(5)) '${x.name}:${x.flags}']}; ${c.length} connections; '
        '${own.length} start by themselves; ${(trust['roots'] as List).length} trust anchors; ${events.length} events, diary open ${watch.eventsOpen}');
    expect(trust['roots'] as List, isNotEmpty);
  }, timeout: const Timeout(Duration(minutes: 1)));

  test('DNS', () async {
    final a = await dnsAsk('example.com', 'A');
    say(a);
    expect(a, isNotEmpty);
    await expectLater(dnsAsk('no-such-name-for-a-test.example', 'A'), throwsA(isA<FormatException>()));
  });
}
