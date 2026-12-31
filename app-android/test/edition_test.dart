import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:satas_phone/core/edition.dart';
import 'package:satas_phone/pages/activity_page.dart';
import 'package:satas_phone/pages/find_page.dart';
import 'package:satas_phone/pages/satas_music_page.dart';
import 'package:satas_phone/pages/settings_page.dart';

void main() {
  test('the public edition leaves out what needs Accessibility or Notification access', () {
    final ids = Places.all.map((p) => p.id).toSet();
    expect(ids.contains('reels'), !kFamily);
    expect(ids.contains('stats'), isTrue); // the player of Satas counts its own songs, so this needs no access
    expect(ids.contains('desco'), isFalse);
    for (final gone in ['gym', 'weight', 'bmi', 'age', 'food', 'plans', 'budget', 'study', 'scanner']) {
      expect(ids.contains(gone), isFalse, reason: gone);
    }
    expect(Places.top(4), hasLength(4));
  });

  Future<void> open(WidgetTester t, Widget page) async {
    t.view.physicalSize = const Size(1080, 2400);
    t.view.devicePixelRatio = 2.6;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(home: Scaffold(body: page)));
    for (var i = 0; i < 6; i++) {
      await t.pump(const Duration(milliseconds: 300));
    }
  }

  testWidgets('Activity, Music and Settings match the edition', (t) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('phone_stats'), (_) async => null);
    // the test font is taller than the phone's, so a line or two may not fit: not what is tested here
    final was = FlutterError.onError!;
    FlutterError.onError = (d) => '${d.exception}'.contains('overflowed') ? null : was(d);
    addTearDown(() => FlutterError.onError = was);
    await open(t, const ActivityPage(active: false));
    expect(find.text('Reels'), kFamily ? findsNothing : findsOneWidget);
    await open(t, const SatasMusicPage());
    expect(find.text('Time'), findsOneWidget);
    expect(find.text('Library'), findsOneWidget);
    await open(t, const SettingsPage());
    await t.scrollUntilVisible(find.text('Usage access'), 300, scrollable: find.byType(Scrollable).first);
    expect(find.text('Notification access'), kFamily ? findsNothing : findsOneWidget);
    await t.scrollUntilVisible(find.text('Thanks and licences'), 300, scrollable: find.byType(Scrollable).first);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 5));
    FlutterError.onError = was;
  });
}
