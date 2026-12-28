// The new Satas out of GitHub's answer, what a file is, and the newer parts: memory diary, apps that wait their turn.
@TestOn('linux')
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:satas/core/paths.dart';
import 'package:satas/core/safe_file.dart';
import 'package:satas/win/calm.dart';
import 'package:satas/win/live.dart';
import 'package:satas/win/mem_log.dart';
import 'package:satas/win/self_update.dart';
import 'package:satas/win/sysinfo.dart';

final sum = 'a' * 64;
Map asset(String n, {String? digest}) => {'name': n, 'digest': digest ?? 'sha256:$sum', 'size': 10, 'browser_download_url': 'https://example.org/$n'};
Map release(String tag, List<String> names, {bool draft = false, bool pre = false}) => {'tag_name': tag, 'draft': draft, 'prerelease': pre, 'html_url': 'page/$tag', 'assets': [for (final n in names) asset(n)]};

void main() {
  test('1.10.0 is newer than 1.9.2', () {
    expect(SelfUpdate.compare('1.10.0', '1.9.2'), greaterThan(0));
    expect(SelfUpdate.compare('0.10.1', '0.10.1'), 0);
    expect(SelfUpdate.compare('0.9.9', '1.0.0'), lessThan(0));
  });

  test('takes the newest release that has a file for Linux', () {
    final l = [
      release('v1.31.0', ['Satas-1.31.0-x86_64.AppImage'], draft: true),
      release('v1.30.5', ['Satas-1.30.5-x86_64.AppImage'], pre: true),
      release('v1.30.0', ['Satas-Setup-1.30.0.exe']), // only Windows
      release('v1.28.0', ['Satas-Setup-1.28.0.exe', 'Satas-1.27.0-x86_64.AppImage', 'Satas-1.27.0-linux-x64.tar.gz', 'evil-9.9.9-x86_64.AppImage']),
      release('v1.29.0', ['Satas-1.29.0-x86_64.AppImage']),
    ];
    final a = SelfUpdate.pick(l, Kind.appImage)!;
    expect((a.version, a.sha256, a.page), ('1.29.0', sum, 'page/v1.29.0'));
    expect(SelfUpdate.pick(l, Kind.folder)!.version, '1.27.0');
    expect(SelfUpdate.pick(l, Kind.package), isNull);
    expect(SelfUpdate.pick([], Kind.folder), isNull);
  });

  test('without a checksum nothing is installed', () async {
    final n = SelfUpdate.pick([
      {'assets': [asset('Satas-2.0.0-x86_64.AppImage', digest: '')]},
    ], Kind.appImage)!;
    expect(n.sha256, '');
  });

  test('the script for a package stops when the file was swapped', () async {
    final d = Directory.systemTemp.createTempSync("satas ' test"), f = File('${d.path}/x.deb')..writeAsStringSync('hello');
    final bin = File('${d.path}/apt-get')..writeAsStringSync('#!/bin/sh\necho "\$@" >> "${d.path}/called"\n');
    Process.runSync('chmod', ['755', bin.path]);
    final good = '${(await Process.run('sha256sum', [f.path])).stdout}'.replaceFirst(r'\', '').split(' ').first;
    Future<int> go(String s) async => (await Process.run('/bin/sh', ['-c', SelfUpdate.packageScript(f.path, s)], environment: {'PATH': '${d.path}:/usr/bin:/bin'})).exitCode;
    expect(await go(sum), isNot(0));
    expect(File('${d.path}/called').existsSync(), isFalse);
    expect(await go(good), 0);
    expect(File('${d.path}/called').readAsStringSync(), contains('install -y /tmp/'));
    d.deleteSync(recursive: true);
  });

  test('what went to and from the drives', () {
    final a = IoTotals.parse('nr_free 1\npgpgin 100\npgpgout 200\npswpin 3\npswpout 4\n')!;
    expect((a.bytesRead, a.bytesWritten, a.pagesIn, a.pagesOut), (102400, 204800, 3, 4));
    final b = IoTotals.parse('pgpgin 110\npgpgout 200\npswpin 5\npswpout 4\n')!;
    expect(b.since(a), [10240, 0, 2 * IoTotals.page, 0]);
    expect(IoTotals.read(), isNotNull);
  });

  test('the memory diary is kept and goes on', () async {
    await RamLog.tick();
    await RamLog.tick();
    final d = RamDay.read(DateTime.now());
    expect(d.minutes, 2);
    expect(d.apps, isNotEmpty);
    final l = await RamDay.load(0);
    expect(l.length, 1);
    expect(topRam(l).first.average, greaterThan(1e6));
    expect(RamDay.toContinue(DateTime.now()).minutes, 2);
  });

  test('a damaged file is kept, never written over', () {
    final f = File('${dataDir.path}/x.json')..writeAsStringSync('{"a": 1');
    expect(readKept(f, (j) => j), isNull);
    expect(dataDir.listSync().where((e) => e.path.contains('x.json.damaged-')), isNotEmpty);
    saveText(f, jsonEncode({'a': 2}));
    expect(readKept(f, (j) => j), {'a': 2});
  });

  test('a busy app waits its turn with every thread, and comes back', () async {
    final p = await Process.start('python3', ['-c', 'import threading,time\nfor i in range(4): threading.Thread(target=time.sleep,args=(60,)).start()\ntime.sleep(60)']);
    addTearDown(() => p.kill(ProcessSignal.sigkill));
    await Future<void>.delayed(const Duration(seconds: 1));
    final me = readProcs().firstWhere((x) => x.id == p.pid);
    List<int> nice() => [for (final t in readThreads({p.pid})[p.pid]!) t.priority];
    expect(nice(), List.filled(5, 0));
    expect(await setPriority([me], 10), isNull);
    expect(nice(), List.filled(5, 10));
    expect(await setPriority([me], 0), isNull); // these tests run as root
    final a = AppUse('Test', '/home/x/test', 'test', [me], false)..busy = 50;
    // with an app in front that is not this one
    await Calm.slow([a]);
    expect(nice(), List.filled(5, Calm.nice));
    expect(Calm.count, 1);
    final (n, err) = await Calm.undo();
    expect((n, err), (1, null));
    expect(nice(), List.filled(5, 0));
    expect(Calm.count, 0);
  }, skip: Platform.environment['USER'] == 'root' || Process.runSync('id', ['-u']).stdout.toString().trim() == '0' ? null : 'needs root');

  test('never the app used last, parts of Linux, or Satas itself', () {
    Proc p(int id, String exe) => Proc(id, 1, exe, 1, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0);
    AppUse a(int id, String exe, {double busy = 20, int windows = 0}) => AppUse(exe, '/home/u/$exe', exe, [p(id, exe)], false)
      ..busy = busy
      ..windows = windows;
    final l = [a(1, 'game', windows: 1), a(2, 'encoder'), a(3, 'satas', windows: 1), a(4, 'quiet', busy: 0.2), a(5, 'browser', windows: 2)];
    expect([for (final x in Calm.candidates(l, 1)) x.name], ['encoder', 'browser']);
  });
}
