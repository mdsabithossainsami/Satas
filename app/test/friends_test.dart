// DockFinder and Dhaal: which file is taken from GitHub, and the numbers of Dhaal.
// Run with LOCALAPPDATA set to an empty folder, so the real Satas files are not touched.
import 'package:flutter_test/flutter_test.dart';
import 'package:satas_windows/win/friends.dart';

void main() {
  final sum = 'a' * 64;
  Map rel(String repo, List<String> names, {String? digest, String host = 'github.com'}) => {
        'tag_name': 'v2.0',
        'assets': [for (final n in names) {'name': n, 'size': 10, 'browser_download_url': 'https://$host/mdsabithossainsami/$repo/releases/download/v2.0/$n', 'digest': digest ?? 'sha256:$sum'}],
      };

  test('the installer comes before the zip, and only files of that name count', () {
    expect(Friend.dhaal.pick(rel('Dhaal', ['Dhaal-linux-x86_64.deb', 'Dhaal-Setup.exe.sig', 'Dhaal-Setup.exe'])).file, 'Dhaal-Setup.exe');
    expect(Friend.dock.pick(rel('MyDockFinder', ['DockFinder.zip'])).file, 'DockFinder.zip');
    expect(Friend.dock.pick(rel('MyDockFinder', ['DockFinder-2.1.zip', 'DockFinder-Setup-2.1.exe'])).file, 'DockFinder-Setup-2.1.exe');
    expect(Friend.dock.pick(rel('MyDockFinder', ['DockFinder.zip'])).version, '2.0');
    expect(() => Friend.dock.pick(rel('MyDockFinder', ['source.zip'])), throwsA(contains('no file for Windows')));
  });

  test('a file without a checksum or from another place is refused', () {
    expect(() => Friend.dhaal.pick(rel('Dhaal', ['Dhaal-Setup.exe'], digest: '')), throwsA(contains('could not be checked')));
    expect(() => Friend.dhaal.pick(rel('Dhaal', ['Dhaal-Setup.exe'], host: 'example.com')), throwsA(contains('could not be checked')));
    expect(() => Friend.dhaal.pick(rel('Other', ['Dhaal-Setup.exe'])), throwsA(contains('could not be checked')));
  });

  test('right now, today and in total', () {
    final s = Shield(), t = DateTime(2026, 1, 1, 12);
    String say(int ever, int today, [bool on = true]) => '{"ever":$ever,"on":$on,"since":1,"today":{"ads":3,"annoyances":0,"blocked":$today,"malware":0,"requests":99,"trackers":4}}';
    s.take(say(1000, 100), t);
    expect((s.state, s.now, s.today, s.ever, s.ads, s.trackers), (ShieldState.on, 0, 100, 1000, 3, 4));
    s.take(say(1010, 110), t.add(const Duration(seconds: 30)));
    expect(s.now, 10);
    s.take(say(1030, 130), t.add(const Duration(seconds: 70)));
    expect(s.now, 20); // the first reading is older than a minute
    s.take(say(5, 5, false), t.add(const Duration(seconds: 73))); // Dhaal's numbers were cleared
    expect((s.state, s.now, s.ever), (ShieldState.off, 0, 5));
  });
}
