import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'meters.dart' show netCounters;
import 'net.dart' show pingTime;
import 'ps.dart' show english;

/// Live speed of every network card, read once a second.
class LiveNet extends ChangeNotifier {
  Timer? _t;
  final Map<String, (int, int)> _last = {};
  DateTime? _lastAt;
  double down = 0, up = 0; // bytes per second, all cards
  final downHist = <double>[], upHist = <double>[];
  final perAdapter = <String, (double, double)>{};
  int sessionDown = 0, sessionUp = 0;

  Future<void> start() async {
    if (_t != null) return;
    _step();
    _t = Timer.periodic(const Duration(seconds: 1), (_) => _step());
  }

  void _step() {
    final now = DateTime.now();
    final dt = _lastAt == null ? 1.0 : now.difference(_lastAt!).inMilliseconds / 1000;
    _lastAt = now;
    double d = 0, u = 0;
    netCounters().forEach((name, v) {
      final prev = _last[name];
      _last[name] = v;
      if (prev == null || dt <= 0) return;
      final dd = (v.$1 - prev.$1).clamp(0, 1 << 40) / dt, uu = (v.$2 - prev.$2).clamp(0, 1 << 40) / dt;
      perAdapter[name] = (dd, uu);
      d += dd;
      u += uu;
    });
    down = d;
    up = u;
    sessionDown += (d * dt).round();
    sessionUp += (u * dt).round();
    downHist.add(d);
    upHist.add(u);
    if (downHist.length > 120) {
      downHist.removeAt(0);
      upHist.removeAt(0);
    }
    notifyListeners();
  }

  void stop() {
    _t?.cancel();
    _t = null;
    _last.clear();
    _lastAt = null;
  }

  @override
  void dispose() {
    stop();
    super.dispose();
  }
}

/// Continuous ping (like `ping -t`), with loss and jitter.
class PingRun extends ChangeNotifier {
  final String host;
  PingRun(this.host);
  Process? _p;
  final times = <double?>[]; // null = lost
  int sent = 0, lost = 0;

  bool get running => _p != null;
  double? get last => times.isEmpty ? null : times.last;
  Iterable<double> get ok => times.whereType<double>();
  double? get avg => ok.isEmpty ? null : ok.reduce((a, b) => a + b) / ok.length;
  double? get min => ok.isEmpty ? null : ok.reduce((a, b) => a < b ? a : b);
  double? get max => ok.isEmpty ? null : ok.reduce((a, b) => a > b ? a : b);
  double? get jitter {
    final l = ok.toList();
    if (l.length < 2) return null;
    var s = 0.0;
    for (var i = 1; i < l.length; i++) {
      s += (l[i] - l[i - 1]).abs();
    }
    return s / (l.length - 1);
  }

  Future<void> start() async {
    if (_p != null) return;
    _p = await Process.start('/sbin/ping', ['-n', '-i', '1', host], environment: english);
    _p!.stdout.transform(const Utf8Decoder(allowMalformed: true)).transform(const LineSplitter()).listen((l) {
      final m = pingTime.firstMatch(l);
      if (m != null) {
        sent++;
        times.add(double.parse(m.group(1)!));
      } else if (l.contains('Request timeout') || l.contains('nreachable')) {
        sent++;
        lost++;
        times.add(null);
      } else {
        return;
      }
      if (times.length > 300) times.removeAt(0);
      notifyListeners();
    });
    _p!.exitCode.then((_) {
      _p = null;
      notifyListeners();
    });
    notifyListeners();
  }

  void stop() {
    _p?.kill();
    _p = null;
    notifyListeners();
  }

  @override
  void dispose() {
    _p?.kill();
    super.dispose();
  }
}

