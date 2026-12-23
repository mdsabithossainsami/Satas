// Charging, worked out from the minute log of the battery: how often the charger went in, how fast it charged, and
// how long the battery will still last or take.
import 'dart:math' as math;

import '../core/store.dart';
import 'power_log.dart';

/// One time on the charger.
class ChargeRun {
  final DateTime from, to;
  final double startPct, endPct, avgW, maxW;
  final Duration charging; // the time it really charged, not the time it was only plugged in
  final bool off; // charged while the Mac was off or asleep: no watts known
  final double measured; // % added while the Mac was on to see it
  const ChargeRun(this.from, this.to, this.startPct, this.endPct, this.avgW, this.maxW, this.charging, this.off, [this.measured = 0]);

  double get added => math.max(0, endPct - startPct);
  double? get perHour => charging.inMinutes < 3 || measured < 1 ? null : measured / (charging.inSeconds / 3600);

  String get _key => '${from.millisecondsSinceEpoch ~/ 60000}';

  /// macOS does not tell apps which hole the charger is in, so the user says it once; the last answer stays.
  String get port => '${(Store.jsonOf('charge_ports') as Map?)?[_key] ?? Store.jsonOf('charge_port') ?? ''}';
  void setPort(String p) {
    final m = Map<String, dynamic>.from(Store.jsonOf('charge_ports') as Map? ?? {});
    m[_key] = p;
    Store.setJson('charge_ports', m);
    Store.setJson('charge_port', p);
  }
}

const ports = ['Round plug', 'USB-C', 'Power bank'];

/// Every time on the charger, the oldest first.
List<ChargeRun> chargeRuns(List<PowerDay> days) {
  final out = <ChargeRun>[];
  final run = <BatPoint>[];
  void end() {
    if (run.isEmpty) return;
    final w = [for (final p in run) if (p.mw > 500) p.mw / 1000];
    var sec = 0, seen = 0.0;
    for (var i = 1; i < run.length; i++) {
      if (run[i].mw > 500 || run[i].pct > run[i - 1].pct) sec += math.min(180, run[i].at.difference(run[i - 1].at).inSeconds);
      if (run[i].at.difference(run[i - 1].at).inSeconds <= 180) seen += math.max(0, run[i].pct - run[i - 1].pct);
    }
    out.add(ChargeRun(run.first.at, run.last.at, run.first.pct, run.map((p) => p.pct).reduce(math.max), w.isEmpty ? 0 : w.reduce((a, b) => a + b) / w.length, w.isEmpty ? 0 : w.reduce(math.max),
        Duration(seconds: sec), false, seen));
    run.clear();
  }

  BatPoint? last;
  for (final p in days.expand((d) => d.bat)) {
    if (last != null && p.at.difference(last.at).inMinutes > 10) {
      // the Mac was off: a higher level afterwards means it was charged meanwhile
      if (p.pct > last.pct + 1) {
        if (run.isNotEmpty && p.ac) {
          run.add(p); // still the same time on the charger
          last = p;
          continue;
        }
        end();
        out.add(ChargeRun(last.at, p.at, last.pct, p.pct, 0, 0, Duration.zero, true));
      } else if (!p.ac) {
        end();
      }
    }
    if (p.ac) {
      run.add(p);
    } else {
      end();
    }
    last = p;
  }
  end();
  return out;
}

/// A day of charging.
class ChargeDay {
  final DateTime day;
  double added = 0, wSum = 0, maxW = 0, sec = 0, addedOn = 0;
  int times = 0;
  final ports = <String>{};
  ChargeDay(this.day);
  double get avgW => sec == 0 ? 0 : wSum / sec;
  double? get perHour => sec < 180 || addedOn < 1 ? null : addedOn / (sec / 3600);
}

List<ChargeDay> chargeDays(List<ChargeRun> runs) {
  final m = <String, ChargeDay>{};
  for (final r in runs) {
    final d = m['${r.from.year}-${r.from.month}-${r.from.day}'] ??= ChargeDay(DateTime(r.from.year, r.from.month, r.from.day));
    d.times++;
    d.added += r.added;
    if (!r.off) d.addedOn += r.measured;
    d.sec += r.charging.inSeconds;
    d.wSum += r.avgW * r.charging.inSeconds;
    d.maxW = math.max(d.maxW, r.maxW);
    if (r.port.isNotEmpty) d.ports.add(r.port);
  }
  return m.values.toList()..sort((a, b) => a.day.compareTo(b.day));
}

/// Milliamp-hours as printed on the battery, and what the same energy would be in a phone (one cell, 3.85 V).
class Mah {
  final double nominal; // volts of the whole pack
  const Mah._(this.nominal);
  factory Mah.of(num? millivolts) => Mah._((millivolts == null || millivolts < 3000 ? 3 : (millivolts / 1000 / 3.85).round().clamp(1, 6)) * 3.85);
  int of(num mwh) => (mwh / nominal).round();
  static int phone(num mwh) => (mwh / 3.85).round();
}

/// How long still. [recent]: the signed watts of the last two minutes; [days]: the minute log.
class TimeLeft {
  /// Until about 5%, where macOS puts the laptop to sleep.
  static Duration? empty(num remain, num full, List<double> recent, List<PowerDay> days) {
    final live = recent.where((w) => w < -0.5).toList();
    final since = DateTime.now().subtract(const Duration(minutes: 15));
    final log = <double>[];
    for (final p in (days.lastOrNull?.bat ?? const <BatPoint>[]).reversed) {
      if (p.at.isBefore(since) || p.ac) break;
      if (p.mw < 0) log.add(-p.mw / 1000);
    }
    double? avg(List<double> l) => l.isEmpty ? null : l.reduce((a, b) => a + b) / l.length;
    final a = avg([for (final w in live) -w]), b = log.length < 3 ? null : avg(log);
    if (a == null && b == null) return null;
    final w = a == null ? b! : (b == null ? a : a * 0.35 + b * 0.65);
    final mwh = math.max(0, remain - full * 0.05);
    return Duration(minutes: (mwh / 1000 / w * 60).round());
  }

  static double _taper(double pct) => pct >= 97 ? 0.15 : (pct >= 92 ? 0.35 : (pct >= 85 ? 0.6 : (pct >= 78 ? 0.85 : 1)));

  /// Until full. The last part goes slower: how much slower is learned from this laptop's own charging.
  static Duration? fullIn(num remain, num full, List<double> recent, List<PowerDay> days) {
    final live = recent.where((w) => w > 0.3).toList();
    if (live.isEmpty || full <= 0) return null;
    final now = live.reduce((a, b) => a + b) / live.length;
    final sum = List<double>.filled(21, 0), n = List<int>.filled(21, 0);
    for (final p in days.expand((d) => d.bat)) {
      if (!p.ac || p.mw < 300) continue;
      sum[(p.pct ~/ 5).clamp(0, 20)] += p.mw / 1000;
      n[(p.pct ~/ 5).clamp(0, 20)]++;
    }
    double usual(double pct) {
      final i = (pct ~/ 5).clamp(0, 20);
      if (n[i] >= 4) return sum[i] / n[i];
      final all = [for (var k = 4; k < 15; k++) if (n[k] >= 4) sum[k] / n[k]];
      return (all.isEmpty ? 40.0 : all.reduce((a, b) => a + b) / all.length) * _taper(pct);
    }

    final at = remain / full * 100;
    final scale = (now / math.max(1, usual(at))).clamp(0.2, 3.0);
    var min = 0.0;
    for (var p = at; p < 99.5; p += 1) {
      min += full / 100 / 1000 / math.max(0.5, usual(p) * scale) * 60;
    }
    return Duration(minutes: min.round());
  }
}
