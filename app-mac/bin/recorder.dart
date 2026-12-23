// Satas' background recorder: screen time, data use, battery, disks and Wi-Fi, on this PC only. No window.
import 'dart:io';

import 'package:satas/win/tracker.dart';

Future<void> main(List<String> args) async {
  if (args.contains('--record')) {
    await recordDisks();
    exit(0);
  }
  if (args.contains('--tracker')) return runTracker();
  stdout.writeln('This is the recorder of Satas. Satas starts it by itself; the switch is in Activity.');
}
