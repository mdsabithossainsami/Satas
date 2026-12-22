// Nothing that another program changed may run as admin, and no download is kept unless it is the right file.
// Run: flutter test test/safety_test.dart   (asks for no admin and downloads nothing; the first part needs PowerShell)
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:satas_windows/win/elevate.dart';
import 'package:satas_windows/win/ytdlp.dart';

final _ps = Platform.environment['SATAS_TEST_PS'] ?? 'powershell';

/// Stands in for Start-Process: the same command line, but no "as admin" and no hidden window.
final _noAdmin = r'function Start-Process { param($FilePath, $Verb, [switch]$Wait, [switch]$PassThru, $WindowStyle, $ArgumentList) '
    r"if ($Verb -ne 'RunAs') { throw 'not as admin' }; Microsoft.PowerShell.Management\Start-Process -FilePath "
    "${psQuote(_ps)} -ArgumentList (\$ArgumentList -replace '-WindowStyle Hidden ', '') -Wait -PassThru }";

void main() {
  late Directory dir;
  String at(String name) => '${dir.path}${Platform.pathSeparator}$name';
  // a user name can hold all of these
  setUp(() => dir = Directory.systemTemp.createTempSync("satas t'est ’\$(1)"));
  tearDown(() => dir.deleteSync(recursive: true));

  Future<ProcessResult> run(String script, {String? swapped}) {
    final f = File(at('run.ps1')), bytes = utf8.encode(adminScript(script));
    f.writeAsBytesSync(swapped == null ? bytes : utf8.encode(swapped));
    final cmd = checkedCommand(f.path, bytes, {'out': at('out.txt'), 'done': at('done.txt')});
    expect(cmd.contains('"') || cmd.contains('\n'), isFalse);
    // the whole way through both PowerShells, only without the admin question
    return Process.run(_ps, ['-NoProfile', '-NonInteractive', '-Command', '$_noAdmin; ${elevateCommand(cmd)}']);
  }

  group('the admin script', () {
    test('runs when it is the one Satas wrote', () async {
      final r = await run("Write-Output 'hello ভালো'");
      expect(r.exitCode, 0, reason: '${r.stderr}');
      expect(File(at('done.txt')).readAsStringSync().trim(), 'ok');
      expect(File(at('out.txt')).readAsStringSync(), contains('hello ভালো'));
    });

    test('says so when it fails', () async {
      await run("throw 'broken'");
      expect(File(at('done.txt')).readAsStringSync().trim(), 'fail');
      expect(File(at('out.txt')).readAsStringSync(), contains('error: broken'));
    });

    test('does not run when another program swapped it', () async {
      final r = await run("Write-Output 'hello'", swapped: "'x' | Set-Content ${psQuote(at('evil.txt'))}");
      expect(r.exitCode, 87);
      expect(File(at('evil.txt')).existsSync(), isFalse);
      expect(File(at('done.txt')).existsSync(), isFalse);
    });
  });

  test('the admin command fits in what Windows takes', () {
    final d = 'C:\\Users\\${'n' * 40}\\AppData\\Local\\Temp\\satas_admin12345678';
    expect(checkedCommand('$d\\run.ps1', const [], {'out': '$d\\out.txt', 'done': '$d\\done.txt'}).length, lessThan(1500));
  });

  test('no name can break out of its quotes', () async {
    for (final s in ["it's", '’; exit 3; ‘', r'$(exit 3) `n $env:PATH', '‚‛']) {
      final r = await Process.run(_ps, ['-NoProfile', '-NonInteractive', '-Command', '[Console]::OutputEncoding = [Text.Encoding]::UTF8; [Console]::Write(${psQuote(s)})'], stdoutEncoding: utf8);
      expect((r.exitCode, r.stdout), (0, s));
    }
  });

  group('downloads', () {
    final good = utf8.encode('the real program');
    late HttpServer server;
    setUp(() async {
      server = await HttpServer.bind('127.0.0.1', 0);
      server.listen((q) => (q.response..add(good)).close());
    });
    tearDown(() => server.close(force: true));

    test('are kept only when the checksum fits', () async {
      final url = 'http://127.0.0.1:${server.port}/tool.exe', f = File(at('tool.exe'))..writeAsStringSync('old');
      await expectLater(Engine.fetchTo(url, f, (_) {}, sha: '0' * 64), throwsException);
      expect(f.readAsStringSync(), 'old');
      expect(File('${f.path}.part').existsSync(), isFalse);
      await Engine.fetchTo(url, f, (_) {}, sha: '${sha256.convert(good)}');
      expect(f.readAsStringSync(), 'the real program');
    });

    test('need a checksum on GitHub', () {
      Map rel(Object? digest) => {
            'assets': [
              {'name': 'yt-dlp.exe.sig', 'digest': 'sha256:${'b' * 64}', 'browser_download_url': 'https://example.com/sig'},
              {'name': 'yt-dlp.exe', 'digest': digest, 'browser_download_url': 'https://example.com/exe'},
            ],
          };
      expect(Engine.releaseFile(rel('sha256:${'a' * 64}'), 'yt-dlp.exe'), ('https://example.com/exe', 'a' * 64));
      expect(() => Engine.releaseFile(rel(null), 'yt-dlp.exe'), throwsException);
      expect(() => Engine.releaseFile(rel('sha256:${'a' * 64}'), '7zr.exe'), throwsException);
    });
  });
}
