import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:satas/win/clicks.dart';
import 'package:satas/win/input_x11.dart';

Uint8List event(int what, int detail, {int dev = 9, int time = 0}) => (ByteData(32)
      ..setUint8(0, 35)
      ..setUint16(8, what, Endian.host)
      ..setUint16(10, 3, Endian.host)
      ..setUint32(12, time, Endian.host)
      ..setUint32(16, detail, Endian.host)
      ..setUint16(20, dev, Endian.host))
    .buffer
    .asUint8List();

/// One device in the answer of the screen.
List<int> device(int id, String name, List<int> parts) {
  final n = utf8.encode(name), pad = (4 - n.length % 4) % 4;
  final head = ByteData(12)
    ..setUint16(0, id, Endian.host)
    ..setUint16(6, parts.length, Endian.host)
    ..setUint16(8, n.length, Endian.host);
  return [
    ...head.buffer.asUint8List(),
    ...n,
    ...List.filled(pad, 0),
    for (final p in parts) ...((ByteData(p * 4)..setUint16(2, p, Endian.host)).buffer.asUint8List()),
  ];
}

void main() {
  test('keys: a held key counts once, also when its end was never seen', () {
    final b = InputBook()..names = {9: 'AT Translated Set 2 keyboard'};
    b.add(event(InputBook.keyDown, 46, time: 1000)); // L
    b.add(event(InputBook.keyDown, 46, time: 1600)); // repeats
    b.add(event(InputBook.keyDown, 46, time: 1630));
    expect(b.counted.values.single.$2.keys, {0x26: 1});
    b.add(event(InputBook.keyDown, 46, time: 9000)); // Super+L locked the screen: the end was not seen
    b.add(event(InputBook.keyUp, 46, time: 9100));
    b.add(event(InputBook.keyDown, 46, time: 9150)); // quickly again
    expect(b.counted.values.single.$2.c[0], 3);
    expect(b.counted.values.single.$1, ClickKind.laptopKeyboard);
    b.add(event(InputBook.keyUp, 46, time: 9200));
    b.add(event(InputBook.keyDown, 46, time: 9500), locked: true);
    expect(b.counted.values.single.$2.c[0], 3);
  });

  test('buttons, wheel, and kinds of devices', () {
    final b = InputBook()..names = {9: 'ELAN1200:00 04F3:3067 Touchpad', 10: 'Logitech G102'};
    for (final d in [1, 1, 3, 2, 4, 5, 8, 9, 6]) {
      b.add(event(InputBook.buttonDown, d, dev: 10));
    }
    b.add(event(InputBook.buttonDown, 1));
    final mouse = b.counted['linux:mouse:Logitech G102']!, pad = b.counted['linux:mouse:ELAN1200:00 04F3:3067 Touchpad']!;
    expect(mouse.$2.c.take(6), [2, 1, 1, 1, 2, 1]);
    expect(mouse.$2.clicks, 6); // the wheel is no click
    expect((mouse.$1, pad.$1), (ClickKind.mouse, ClickKind.touchpad));
    expect(kindByName('Virtual core XTEST keyboard', keyboard: true), ClickKind.software);
    expect(kindByName('USB Keyboard', keyboard: true), ClickKind.externalKeyboard);
    expect(kindByName('Asus WMI hotkeys', keyboard: true), ClickKind.laptopKeyboard);
  });

  test('places on the keyboard are those of Windows', () {
    expect(keyName(placeOf(30)), 'A');
    expect(keyName(placeOf(57)), 'Space');
    expect(keyName(placeOf(43)), r'\');
    expect(keyName(placeOf(103)), 'Up');
    expect(keyName(placeOf(125)), 'Win');
    expect(keyName(placeOf(96)), 'Num enter');
    expect(keyName(placeOf(999)), 'Other');
  });

  test('list of devices, and the question for events', () {
    final body = [...device(2, 'Virtual core pointer', [3, 7]), ...device(11, 'Mouse', []), ...device(12, 'Keys', [2])];
    final r = Uint8List.fromList([...(ByteData(32)..setUint16(8, 3, Endian.host)).buffer.asUint8List(), ...body]);
    expect(readDevices(r), {2: 'Virtual core pointer', 11: 'Mouse', 12: 'Keys'});
    // 16 + ... : window, two lists, "all masters" with bits 13 14 15, "all devices" with bit 11
    expect(askEvents(0x1234).sublist(4), [0x34, 0x12, 0, 0, 2, 0, 0, 0, 1, 0, 1, 0, 0, 0xE0, 0, 0, 0, 0, 1, 0, 0, 0x08, 0, 0]);
  });

  test('saving adds only what is new, and keeps what is in the file', () {
    final now = DateTime.now();
    final b = InputBook()..names = {9: 'USB Keyboard'};
    void press(int t) {
      b.add(event(InputBook.keyDown, 38, time: t));
      b.add(event(InputBook.keyUp, 38, time: t + 50));
    }

    int shown() => ClickStats.read().allToday;
    final before = shown();
    press(0);
    press(100);
    var saved = saveClicks(b.counted, {}, 5, now);
    expect(shown(), before + 2);
    saved = saveClicks(b.counted, saved, 5, now); // nothing new
    press(200);
    saveClicks(b.counted, saved, 5, now.add(const Duration(milliseconds: 1)));
    sleep(const Duration(milliseconds: 20));
    expect(ClickStats.read().allToday, before + 3);
    expect(ClickStats.read().days[dayOf(now)]!['linux:keys:USB Keyboard']!.hours, {now.hour: 3});
  });
}
