import 'package:flutter_test/flutter_test.dart';
import 'package:satas_phone/core/self_update.dart';

Map _file(String name, {String repo = SelfUpdate.repo, String? sum}) =>
    {'name': name, 'browser_download_url': 'https://github.com/$repo/releases/download/v1/$name', 'digest': sum ?? 'sha256:${'ab' * 32}', 'size': 5};
Map _release(List<Map> files, {bool early = false}) => {'draft': false, 'prerelease': early, 'html_url': 'https://github.com/x', 'assets': files};

void main() {
  test('1.10.0 is newer than 1.9.2', () {
    expect(SelfUpdate.compare('1.10.0', '1.9.2') > 0, true);
    expect(SelfUpdate.compare('1.33.0', '1.33.0'), 0);
    expect(SelfUpdate.compare('1.32.9', '1.33.0') < 0, true);
  });

  test('takes the newest Android file, and only one that can be checked', () {
    final n = SelfUpdate.pick([
      _release([_file('Satas-Android-9.0.0.apk')], early: true),
      _release([_file('Satas-Setup-8.0.0.exe'), _file('Satas-8.0.0-x86_64.AppImage')]),
      _release([_file('Satas-Android-7.0.0.apk', sum: '')]),
      _release([_file('Satas-Android-6.0.0.apk', repo: 'someone/else')]),
      _release([_file('Satas-Android-1.9.0.apk')]),
      _release([_file('Satas-Android-1.33.0.apk')]),
    ]);
    expect(n?.version, '1.33.0');
    expect(SelfUpdate.pick(const []), null);
  });
}
