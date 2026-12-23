// Tries what the pages use on a real Mac, without the window. dart compile exe tool/selftest.dart ; ./selftest [--change]
// --change also installs Nmap and Wireshark, applies every fix of the safety check and takes them back: only on a test Mac.
// ignore_for_file: avoid_print
import 'dart:io';

import 'package:satas/core/browsers.dart';
import 'package:satas/core/paths.dart';
import 'package:satas/win/apps.dart';
import 'package:satas/win/crashes.dart';
import 'package:satas/win/cyber/audit.dart';
import 'package:satas/win/cyber/dnsq.dart';
import 'package:satas/win/cyber/lab.dart' show dnsRecords;
import 'package:satas/win/cyber/tools.dart';
import 'package:satas/win/cyber/watch.dart';
import 'package:satas/win/disk.dart';
import 'package:satas/win/dns.dart';
import 'package:satas/win/net.dart';
import 'package:satas/win/pc_updates.dart';
import 'package:satas/win/pcinfo.dart';
import 'package:satas/win/startup.dart';
import 'package:satas/win/system.dart';

var bad = 0;

Future<void> step(String name, Future<Object?> Function() f) async {
  final sw = Stopwatch()..start();
  try {
    final r = '${await f().timeout(const Duration(minutes: 6))}';
    print('[ok ${sw.elapsedMilliseconds} ms] $name: ${r.length > 700 ? '${r.substring(0, 700)}…' : r}');
  } catch (e, s) {
    bad++;
    print('[BAD ${sw.elapsedMilliseconds} ms] $name: $e\n${'$s'.split('\n').take(6).join('\n')}');
  }
}

Future<void> main(List<String> args) async {
  print('$distroName, $macVersion');
  await step('apps', () async {
    final a = await installedApps();
    return '${a.length} ${[for (final x in a.take(4)) '${x['name']} ${x['ver']}']}';
  });
  await step('updates', () async {
    final a = await PcUpdates.apps(), w = await PcUpdates.windows(), s = await PcUpdates.state();
    return '${a?.length} apps, ${a?.where((x) => x.behind).length} behind; ${w.length} of macOS ${[for (final x in w.take(3)) '${x.title} ${x.kind}']}; ${s.windows}, last asked ${s.virusAt}, restart ${s.restart}';
  });
  await step('pc', () async => (await pcDetails()).entries.map((e) => '${e.key}: ${'${e.value}'.length > 70 ? '${'${e.value}'.substring(0, 70)}…' : e.value}').join(' | '));
  await step('disks', () async {
    await refreshDisks(force: true);
    return [for (final d in readDisks()) '${d.model} ${d.bus} parts ${[for (final p in readParts(d.number)) '${p.kind} ${p.letter}']}'];
  });
  await step('startup', () async => (await startupApps()).length);
  await step('crashes', () async => (await readCrashes()).length);
  await step('net', () async {
    final n = await NetInfo.wifiNow();
    return 'wifi $n; near ${await neighbours()}; open ${[for (final x in await listeningPorts()) x]}';
  });
  await step('dns', () async => '${await dnsNow()} ${await dnsRecords('github.com')}');
  await step('dns ask', () async => dnsAsk('example.com', 'AAAA'));
  await step('watch', () async {
    final (p, c) = await readProcs();
    // what the signature of Apple's own programs says, when Satas does not know it
    for (final x in p.where((x) => x.name.startsWith('com.apple') && x.flags.isNotEmpty).take(4)) {
      final r = await Process.run('/usr/bin/codesign', ['-dvv', x.path]);
      print('  ${x.path}: ${'${r.stderr}'.split('\n').where((l) => RegExp('^(Exec|Auth|Team|Iden)').hasMatch(l) || l.contains('denied')).join(' | ')}');
    }
    final start = await readPersistence(), t = await readTrust(), e = await readEvents();
    return '${p.length} programs, odd ${[for (final x in p.where((x) => x.level > 0)) '${x.name} ${x.flags}']}; ${c.length} talks; ${start.length} start, odd ${[for (final x in start.where((x) => persistLevel(x) > 0).take(5)) '${x['name']} ${x['where']} ${x['sig']}']}; ${(t['roots'] as List).length} roots; ${e.length} events open $eventsOpen';
  });
  await step('browsers', () async => browsersHere);
  late List<AuditCheck> before;
  await step('safety', () async {
    before = buildChecks(await readAudit());
    return [for (final c in before) '${c.id}=${c.ok}'].join(' ');
  });
  if (args.contains('--change')) {
    await step('install nmap', () => installNmap(print));
    await step('install wireshark', () => installWireshark(print));
    await step('makers', () async => (await macVendors()).length);
    await step('scan', () async => [for (final h in await nmapScan(['-sV', '-p', '22,53,80', '127.0.0.1'])) '${h.ip} ${h.name} ${[for (final p in h.ports) '${p.what}']}']);
    await step('may record', () async => '${npcapOk()} ${await allowCapture()} ${npcapOk()}');
    await step('cards', () async => [for (final i in await captureInterfaces()) '${i.id}=${i.name}']);
    await step('capture', () async {
      final card = (await captureInterfaces()).firstWhere((i) => i.id.startsWith('en')).id, c = LiveCapture();
      await c.start(card, saveTo: '/tmp/cap.pcapng', onChange: () {});
      await Future<void>.delayed(const Duration(seconds: 3));
      for (var i = 0; i < 3; i++) {
        await dnsAsk('wikipedia.org', 'A', server: '8.8.8.8');
        await Future<void>.delayed(const Duration(seconds: 1));
      }
      await Future<void>.delayed(const Duration(seconds: 2));
      await c.stop();
      return '${c.stats.packets} packets, ${File('/tmp/cap.pcapng').existsSync() ? File('/tmp/cap.pcapng').lengthSync() : 'no file'} bytes, error ${c.error}';
    });
    await step('tcpdump capture', () => rootCapture('/tmp/cap2.pcap', 3));
    await step('fix all', () async {
      final l = [for (final c in before) if (c.ok != true && c.fix != null) c];
      final (ok, text) = await applyFixes(l);
      final after = {for (final c in buildChecks(await readAudit())) c.id: c.ok};
      return '$ok; ${[for (final c in l) '${c.id}: ${c.ok}→${after[c.id]}']}\n$text';
    });
    await step('undo all', () async {
      final l = [for (final c in before) if (c.ok != true && c.undo != null) c];
      final (ok, text) = await applyFixes(l, undo: true);
      final after = {for (final c in buildChecks(await readAudit())) c.id: c.ok};
      return '$ok; ${[for (final c in l) '${c.id}: →${after[c.id]}']}\n$text';
    });
  }
  print('data folder ${dataDir.path}; $bad bad');
  exit(bad);
}
