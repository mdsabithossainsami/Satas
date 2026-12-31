import 'dart:async';
import 'dart:io';

/// The tests write settings. They only run with a data folder of their own, so they never touch the Satas on this PC:
///   set LOCALAPPDATA=C:\some\empty\folder\satas-test
///   flutter test
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  if (!'${Platform.environment['LOCALAPPDATA']}'.contains(RegExp('satas.test'))) {
    throw StateError('Set LOCALAPPDATA to an empty folder with "satas-test" in its name before running the tests.');
  }
  await testMain();
}
