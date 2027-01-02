import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:satas_windows/win/self_update.dart';

Map _file(String name, {String repo = SelfUpdate.repo, String? sum}) =>
    {'name': name, 'browser_download_url': 'https://github.com/$repo/releases/download/v1/$name', 'digest': sum ?? 'sha256:${'ab' * 32}', 'size': 5};
Map _release(List<Map> files, {bool early = false}) => {'draft': false, 'prerelease': early, 'html_url': 'https://github.com/x', 'assets': files};

void main() {
  test('1.10.0 is newer than 1.9.2', () {
    expect(SelfUpdate.compare('1.10.0', '1.9.2') > 0, true);
    expect(SelfUpdate.compare('1.33.0', '1.33.0'), 0);
    expect(SelfUpdate.compare('1.32.9', '1.33.0') < 0, true);
  });

  test('takes the newest setup file, and only one that can be checked', () {
    final n = SelfUpdate.pick([
      _release([_file('Satas-Setup-9.0.0.exe')], early: true),
      _release([_file('Satas-Android-8.0.0.apk'), _file('Satas-8.0.0-x86_64.AppImage')]),
      _release([_file('Satas-Setup-7.0.0.exe', sum: '')]),
      _release([_file('Satas-Setup-6.0.0.exe', repo: 'someone/else')]),
      _release([_file('Satas-Setup-1.9.0.exe')]),
      _release([_file('Satas-Setup-1.33.0.exe')]),
    ]);
    expect(n?.version, '1.33.0');
    expect(SelfUpdate.pick(const []), null);
  });

  test('reads the version of a program', () {
    final v = SelfUpdate.versionOf(r'C:\Windows\System32\notepad.exe');
    expect(RegExp(r'^10\.0\.\d+$').hasMatch(v), true, reason: v);
    expect(SelfUpdate.versionOf(r'C:\Windows\win.ini'), '');
    const here = 'build/windows/x64/runner/Release/Satas.exe';
    if (File(here).existsSync()) expect(RegExp(r'^1\.\d+\.\d+$').hasMatch(SelfUpdate.versionOf(here.replaceAll('/', r'\'))), true);
  });
}
