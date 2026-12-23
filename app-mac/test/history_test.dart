// Checks the day totals, the electricity cost and the Wi-Fi safety score.
// Run with SATAS_DATA set to an empty folder, so the real Satas files are not touched.
import 'package:flutter_test/flutter_test.dart';
import 'package:satas/ui/summary.dart';
import 'package:satas/win/daylog.dart';
import 'package:satas/win/electric.dart';
import 'package:satas/win/wifi_log.dart';

void main() {
  Minute m(DateTime t, {bool ac = true, double wall = 60, double sys = 20, double gap = 0}) => Minute(t, 10, 50, 40, 45, 100, 200, 30, 4, 80, ac, sys, wall, gap);

  test('an hour at 60 W is 60 Wh, time on battery costs nothing', () {
    final t = DateTime(2026, 1, 1, 10);
    final d = DaySum.of('2026-01-01', [
      for (var i = 0; i < 60; i++) m(t.add(Duration(minutes: i))),
      for (var i = 60; i < 90; i++) m(t.add(Duration(minutes: i)), ac: false, wall: 0),
    ]);
    expect(d.v('wallWh'), closeTo(60, 0.01));
    expect(d.v('sysWh'), closeTo(30, 0.01));
    expect(d.v('on'), 90 * 60);
    expect(d.v('onBat'), 30 * 60);
    expect(d.v('written'), 90 * 200);
  });

  test('a pause (Mac off) is not counted as time, but its charging is', () {
    final t = DateTime(2026, 1, 1, 10);
    final d = DaySum.of('2026-01-01', [m(t), m(t.add(const Duration(hours: 5)), gap: 25)]);
    expect(d.v('on'), 120);
    expect(d.v('wallWh'), closeTo(27, 0.01));
  });

  test('a saved line reads back the same', () {
    final a = m(DateTime.fromMillisecondsSinceEpoch(1760000000000), gap: 1.5);
    expect(Minute.parse(a.line())!.line(), a.line());
    expect(Minute.parse('broken,line'), isNull);
  });

  test('money and price', () {
    Price.set(null);
    expect(Price.own, isNull);
    expect(costText(500), "500 Wh"); // no price typed: never invent one
    Currency.set(r"$");
    Price.set(0.25);
    expect(costText(2000), r"$0.50");
    expect(money(1234567, r"$"), r"$1,234,567");
    expect(money(1234567, "₹"), "₹12,34,567");
    expect(money(1234, "€"), "€1,234");
    expect(money(12, "kr"), "kr 12.00");
    expect(money(0.0042, "€"), "€0.0042");
    expect(Price.fromBill(60, 200), closeTo(0.3, 1e-9));
    expect(Price.fromBill(60, 0), isNull);
    Currency.set(null);
    expect(Currency.sign, Currency.region);
    expect(Currency.region, isNotEmpty);
    Price.set(null);
  });

  test('a PC without a battery counts between two numbers', () {
    PcWatts.save();
    expect(PcWatts.wall(0), PcWatts.usualIdle);
    expect(PcWatts.wall(100), PcWatts.usualBusy);
    PcWatts.save(idle: 60, busy: 260, extra: 30);
    expect(PcWatts.wall(50), closeTo(190, 0.001));
    PcWatts.save();
  });

  test('days without data stay in the chart', () {
    final l = fillDays({'2026-01-01': 5}, 0);
    expect(l.first.$2, 5);
    expect(fillDays(const {}, 7).length, 7);
  });

  test('wifi safety', () {
    final open = wifiSafety('Open', 'None').$1, two = wifiSafety('WPA2-Personal', 'CCMP').$1, three = wifiSafety('WPA3-Personal', 'CCMP').$1;
    expect(open < two && two < three, isTrue);
  });
}
