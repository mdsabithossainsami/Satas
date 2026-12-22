import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../core/api.dart';

/// Polls the phone once a second while the Home page is visible.
class LiveController extends ChangeNotifier {
  Json? data;
  String? error;
  double down = 0, up = 0;
  final downHist = <double>[];
  final upHist = <double>[];
  final cpuHist = <double>[];
  final tempHist = <double>[];
  final batTempHist = <double>[];

  Timer? _timer;
  int? _lastRx, _lastTx;
  DateTime? _lastT;
  bool _busy = false;

  bool get running => _timer != null;

  void start() {
    if (_timer != null) return;
    _tick();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => _tick());
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
    _lastRx = null;
  }

  void _push(List<double> l, double v) {
    l.add(v);
    if (l.length > 60) l.removeAt(0);
  }

  Future<void> _tick() async {
    if (_busy) return;
    _busy = true;
    try {
      final m = await PhoneApi.live();
      final now = DateTime.now();
      final rx = (m['rxTotal'] as num).toInt();
      final tx = (m['txTotal'] as num).toInt();
      if (_lastRx != null && rx >= 0 && tx >= 0) {
        final secs = now.difference(_lastT!).inMilliseconds / 1000;
        if (secs > 0) {
          down = max(0, (rx - _lastRx!) / secs);
          up = max(0, (tx - _lastTx!) / secs);
        }
      }
      _lastRx = rx;
      _lastTx = tx;
      _lastT = now;
      _push(downHist, down);
      _push(upHist, up);
      final cpu = (m['cpuLoad'] as num).toDouble();
      if (cpu >= 0) _push(cpuHist, cpu);
      final temps = asJson(m['temps']);
      final cpuT = (temps['CPU'] as num?)?.toDouble();
      if (cpuT != null) _push(tempHist, cpuT);
      _push(batTempHist, (asJson(m['battery'])['tempC'] as num).toDouble());
      data = m;
      error = null;
    } catch (e) {
      error = '$e';
    } finally {
      _busy = false;
    }
    notifyListeners();
  }

  @override
  void dispose() {
    stop();
    super.dispose();
  }
}
