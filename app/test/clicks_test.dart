import 'package:flutter_test/flutter_test.dart';
import 'package:satas_windows/win/clicks.dart';
import 'package:satas_windows/win/tray.dart';

void main() {
  test('keys that no keyboard has are not shown, everything else is', () {
    final t = realOnly('software', {'c': [40], 'k': {'0': 36, '118': 4}, 'h': {'3': 20, '4': 20}});
    expect(t.clicks, 4);
    expect(t.keys, {118: 4});
    expect(t.hours, {3: 2, 4: 2});
    expect(realOnly('ACPI#1', {'c': [40], 'k': {'0': 36, '30': 4}}).clicks, 40);
    expect(realOnly('software', [7]).clicks, 7); // the oldest files
  });

  test('text of the icon', () {
    expect(trayText(59 * 60, null), 'Satas is on\nScreen time today: 59 min');
    expect(trayText(3 * 3600 + 120, 12345), 'Satas is on\nScreen time today: 3 h 2 min\nKeys and clicks today: 12,345');
  });
}
