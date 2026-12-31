// Which app used the disk in which hour. Changes nothing on the PC.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:satas_windows/pages/disk_apps.dart' show diskReason;
import 'package:satas_windows/win/daylog.dart';
import 'package:satas_windows/win/disk_log.dart';
import 'package:satas_windows/win/power_log.dart';

void main() {
  test('bytes land in their hour and add up', () {
    final d = DiskDay(DateTime(2026, 1, 1), {});
    d.add('Brave', 9, 5e6, 1e6);
    d.add('Brave', 9, 5e6, 0);
    d.add('Brave', 23, 0, 3e6);
    d.add('Defender', 9, 40e6, -5);
    d.add('Nothing', 9, 0, 0);
    expect(d.hoursOf('Brave')[9], (10e6, 1e6));
    expect(d.hoursOf('Brave')[23], (0.0, 3e6));
    expect(d.hoursOf('Unknown').every((h) => h == (0.0, 0.0)), isTrue);
    expect([for (final a in d.atHour(9)) a.$1], ['Defender', 'Brave']);
    expect(d.atHour(9).first.$3, 0);
    expect(d.apps.containsKey('Nothing'), isFalse);
  });

  test('what is written to the file is short', () {
    final d = DiskDay(DateTime(2026, 1, 1), {})
      ..add('Word', 10, 2e6, 7)
      ..add('Tiny', 10, 500, 500);
    expect(jsonEncode(d.toJson()), '{"apps":{"Word":[[10,2000000,7]]}}');
  });

  test('hours of the disks come from the minutes', () {
    Minute m(int h, int mi, int r, int w) => Minute(DateTime(2026, 1, 1, h, mi), 1, null, 1, null, r, w, 0, 0, null, true, 0, 0, 0);
    final h = diskHours([m(8, 1, 10, 1), m(8, 2, 20, 2), m(9, 0, 5, 50)]);
    expect(h[8], (30.0, 3.0));
    expect(h[9], (5.0, 50.0));
    expect(h.length, 24);
  });

  test('one app over days, without the days it did nothing', () {
    PowerDay p(int d, Map<String, List<double>> a) => PowerDay(DateTime(2026, 1, d), a, []);
    final l = appByDay([p(1, {'Brave': [1, 1, 100, 50]}), p(2, {'Word': [1, 1, 9, 9]}), p(3, {'Brave': [9, 9, 0, 0]}), p(4, {'Brave': [0, 0, 7, 0]})], 'Brave');
    expect(l, [(DateTime(2026, 1, 1), 100.0, 50.0), (DateTime(2026, 1, 4), 7.0, 0.0)]);
  });

  test('plain words for names people wonder about', () {
    expect(diskReason('Microsoft Defender'), contains('viruses'));
    expect(diskReason('Edge WebView (inside apps)'), contains('inside other apps'));
    expect(diskReason('Brave Browser'), contains('cache'));
    expect(diskReason('Some Game'), isNull);
  });
}
