// The helper programs: which version is newer, which file is picked, and (with SATAS_NET=1) a real download of each.
// Run with LOCALAPPDATA set to an empty folder, so the real Satas files are not touched.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:satas_windows/core/roots.dart';
import 'package:satas_windows/win/disk.dart';
import 'package:satas_windows/win/tools.dart';
import 'package:satas_windows/win/ytdlp.dart';

void main() {
  test('versions are compared as numbers', () {
    expect(Tool.isBehind('2.9.9', '2.9.10'), isTrue);
    expect(Tool.isBehind('2.9.10', '2.9.9'), isFalse);
    expect(Tool.isBehind('2026.12.12', '2026.12.12'), isFalse);
    expect(Tool.isBehind('2026.12.12', '2026.12.12.1'), isTrue);
    expect(Tool.isBehind('9.1', '9.1.0'), isFalse);
    expect(Tool.isBehind(null, '1.0'), isFalse);
    expect(Tool.isBehind('?', '1.0'), isTrue); // does not start: get it again
  });

  test('a daily build goes by its date', () {
    final old = DateTime(2026, 1, 1), late = DateTime(2026, 6, 1);
    expect(Tool.isBehind('of 1/1/2026', '9.1', saved: old, at: late), isTrue);
    expect(Tool.isBehind('of 1/6/2026', '9.1', saved: late, at: old), isFalse);
  });

  test('the right file of a release is picked', () {
    Map rel(String tag, List<String> names, [String? digest]) => {'tag_name': tag, 'assets': [for (final n in names) {'name': n, 'browser_download_url': 'https://x/$n', 'digest': digest}]};
    final sum = 'a' * 64;
    final y = Tools.ytdlp.pick(rel('2026.12.12', ['yt-dlp', 'yt-dlp_x86.exe', 'yt-dlp.exe', 'yt-dlp_arm64.exe'], 'sha256:$sum'));
    expect((y.url, y.version, y.sha), ('https://x/yt-dlp.exe', '2026.12.12', sum));
    expect(Tools.ffmpeg.pick(rel('9.1', ['ffmpeg-9.1-essentials_build.zip', 'ffmpeg-9.1-full_build.7z', 'ffmpeg-9.1-essentials_build.7z'])).url, endsWith('essentials_build.7z'));
    expect(Tools.deno.pick(rel('v2.9.10', ['denort-x86_64-pc-windows-msvc.zip', 'libdenort-x86_64-pc-windows-msvc.zip', 'deno-x86_64-pc-windows-msvc.zip'])).url, endsWith('/deno-x86_64-pc-windows-msvc.zip'));
    expect(Tools.aria.pick(rel('release-1.37.0', ['aria2-1.37.0-win-64bit-build1.zip'])).sha, isNotNull);
    expect(Tools.aria.pick(rel('release-1.38.0', ['aria2-1.38.0-win-64bit-build1.zip'])).sha, isNull);
    expect(() => Tools.tdl.pick(rel('v1', ['tdl_Linux_64bit.tar.gz'])), throwsA(contains('no file for Windows')));
  });

  test('errors are said in plain words', () {
    expect(Tool.reason(const SocketException('Failed host lookup')), contains('internet'));
    expect(Tool.reason('HandshakeException: CERTIFICATE_VERIFY_FAILED'), contains('date and time'));
    expect(Tool.reason('OS Error: There is not enough space on the disk, errno = 112'), contains('free space'));
  });

  test('virtual drives are known', () {
    expect(virtualDrive('Msft Virtual Disk'), isTrue);
    expect(virtualDrive('Samsung SSD 990 PRO 1TB'), isFalse);
  });

  final net = Platform.environment['SATAS_NET'] == '1' && !binDir.path.contains('AppData');

  test('every tool can be got, starts, and is then up to date', () async {
    trustRoots(File('assets/certs/roots.pem'));
    for (final t in Tools.all) {
      expect(t.own, isFalse, reason: t.name);
      final w = Stopwatch()..start();
      final e = await t.get();
      expect(e, isNull, reason: t.name);
      await t.look();
      // ignore: avoid_print
      print('${t.name} ${t.have} latest ${t.latest} ${(t.exe.lengthSync() / 1048576).toStringAsFixed(1)} MB in ${w.elapsed.inSeconds}s');
      expect(t.error, isNull);
      expect(t.behind, isFalse, reason: t.name);
      expect(t.ready && t.own, isTrue);
    }
    expect(Engine.complete, isTrue);
    expect(await Tools.ytdlp.get(), isNull); // over a copy that is there
    final left = [for (final f in binDir.listSync()) f.path.split('\\').last]..sort();
    // ignore: avoid_print
    print(left);
    expect(left.where((n) => n.endsWith('.part') || n.contains('-new') || n.endsWith('.old')), isEmpty);
  }, skip: !net, timeout: const Timeout(Duration(minutes: 9)));

  test('a download goes on after the connection drops', () async {
    final data = List<int>.generate(300000, (i) => i % 251);
    var calls = 0;
    final s = await HttpServer.bind('127.0.0.1', 0);
    s.listen((q) async {
      calls++;
      final from = int.parse(RegExp(r'bytes=(\d+)-').firstMatch(q.headers.value('range') ?? '')?[1] ?? '0');
      if (calls == 1) {
        final k = await q.response.detachSocket(writeHeaders: false);
        k.write('HTTP/1.1 200 OK\r\ncontent-length: ${data.length}\r\n\r\n');
        k.add(data.sublist(0, 100000));
        await k.flush();
        await Future<void>.delayed(const Duration(milliseconds: 300));
        k.destroy();
      } else {
        q.response.statusCode = 206;
        q.response.contentLength = data.length - from;
        q.response.add(data.sublist(from));
        await q.response.close();
      }
    });
    final d = Directory.systemTemp.createTempSync('satas_dl');
    final f = File('${d.path}\\x.bin');
    await Engine.fetchTo('http://127.0.0.1:${s.port}/x', f, (_) {});
    expect(calls, 2);
    expect(f.readAsBytesSync(), data);
    await s.close(force: true);
    d.deleteSync(recursive: true);
  });
}
