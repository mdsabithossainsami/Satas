// The Battery tab on a PC without a battery (a desktop): the cost and the PC itself, and nothing about a battery.
// Run with LOCALAPPDATA set to an empty folder, so the real Satas files are not touched.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:satas_windows/pages/battery_page.dart';
import 'package:satas_windows/win/electric.dart';
import 'package:satas_windows/win/live.dart';
import 'package:satas_windows/win/system.dart' show PcInfo;

void main() {
  testWidgets('a desktop shows cost and PC, no battery', (t) async {
    t.view.physicalSize = const Size(1400, 1600);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    PcInfo.cached = {'maker': 'Example', 'model': 'Tower', 'cpu': 'Example CPU', 'cores': 8, 'threads': 16, 'gpu': ['Example GPU'], 'ram': 17179869184, 'os': 'Microsoft Windows 11 Pro', 'version': '25H2'};
    Price.set(0.2);
    Currency.set('€');
    void desktop() => Live.i.battery = (present: false, ac: true, charging: false, full: 0, remain: 0, rate: 0, secs: -1);
    desktop();
    await t.pumpWidget(const MaterialApp(home: Scaffold(body: BatteryPage())));
    desktop();
    await t.pump(const Duration(milliseconds: 600));
    expect(find.text('Power'), findsWidgets);
    expect(find.text('Electricity cost'), findsOneWidget);
    expect(find.text('This PC'), findsOneWidget);
    expect(find.text('Charging'), findsNothing);
    expect(find.text('Health'), findsNothing);
    expect(find.textContaining('for a usual desktop'), findsOneWidget);
    expect(find.text('Watts of this PC'), findsOneWidget);
    desktop();
    await t.tap(find.text('This PC'));
    await t.pump(const Duration(milliseconds: 50));
    desktop();
    await t.pump(const Duration(milliseconds: 200));
    expect(find.textContaining('Without a battery'), findsAny);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 100));
  });
}
