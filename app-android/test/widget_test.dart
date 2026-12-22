import 'package:flutter_test/flutter_test.dart';
import 'package:satas_phone/core/format.dart';
import 'package:satas_phone/core/summary.dart';
import 'package:satas_phone/pages/speed_test_page.dart';
import 'package:satas_phone/services/localsend.dart';

String line(int minute, int level, bool plugged, int counterUah, double cpu) {
  final t = DateTime(2026, 12, 13, 8).add(Duration(minutes: minute)).millisecondsSinceEpoch;
  return '$t,$level,${plugged ? 1 : 0},100.0,$counterUah,$cpu,50.0,30.0,0,45.0';
}

void main() {
  test('charge summary counts only what came in while plugged', () {
    final s = [
      line(0, 50, false, 2000000, 10),
      // plugged in, one line every 5 minutes: +20%, +800 mAh
      for (var m = 1; m <= 61; m += 5) line(m, 50 + (m - 1) ~/ 3, true, 2000000 + (m - 1) * 800000 ~/ 60, m == 61 ? 90 : 10),
      line(62, 70, false, 2800000, 90), // unplugged
      line(120, 60, false, 2400000, 20), // drained 10%, not counted as charge
    ].map(Sample.parse).whereType<Sample>().toList();

    final sum = DaySummary.from(s);
    expect(sum.chargedMah, closeTo(800, 0.01));
    expect(sum.chargedPct, 20);
    expect(sum.usedPct, 10);
    expect(sum.plugIns, 1);
    expect(sum.pluggedTime, const Duration(minutes: 60));
    expect(sum.busiestHour, 9);
    expect(sum.maxCpuTemp, 45.0);
  });

  test('old 9-column history lines still parse', () {
    final s = Sample.parse('1797119236056,91,1,-1296.0,3435156,100.0,72.2,32.9,0');
    expect(s, isNotNull);
    expect(s!.cpuTempC, -1);
  });

  test('formatting', () {
    expect(fmtBytes(500), '500 B');
    expect(fmtBytes(1536), '1.5 KB');
    expect(fmtBytes(3 * 1024 * 1024 * 1024), '3.00 GB');
    expect(fmtSpeed(0), '0 KB/s');
    expect(fmtSpeed(2.5 * 1024 * 1024), '2.50 MB/s');
    expect(fmtTime(DateTime(2026, 1, 1, 0, 5)), '12:05 AM');
    expect(fmtTime(DateTime(2026, 1, 1, 13, 30)), '1:30 PM');
  });

  test('speed gauge scale', () {
    expect(SpeedGauge.frac(0), 0);
    expect(SpeedGauge.frac(1000), 1);
    expect(SpeedGauge.frac(50), closeTo(4 / 8, 0.001));
  });

  test('LocalSend mime types', () {
    expect(LocalSend.mimeOf('photo.JPG'), 'image/jpeg');
    expect(LocalSend.mimeOf('noext'), 'application/octet-stream');
  });
}
