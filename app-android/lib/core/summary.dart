/// One minute's record from the background recorder.
class Sample {
  final DateTime t;
  final int level; // battery %
  final bool plugged;
  final double currentMa;
  final int counterUah; // battery charge counter, -1 if unknown
  final double cpuLoad; // 0..100, -1 if unknown
  final double ramPct;
  final double tempC; // battery temperature
  final int thermal;
  final double cpuTempC; // -1 if unknown

  Sample(this.t, this.level, this.plugged, this.currentMa, this.counterUah, this.cpuLoad, this.ramPct,
      this.tempC, this.thermal, this.cpuTempC);

  /// timeMs,level,plugged,currentMa,counterUah,cpuLoad,ramUsedPct,tempC,thermal[,cpuTempC]
  static Sample? parse(String line) {
    final p = line.trim().split(',');
    if (p.length < 9) return null;
    try {
      return Sample(
        DateTime.fromMillisecondsSinceEpoch(int.parse(p[0])),
        int.parse(p[1]),
        p[2] == '1',
        double.parse(p[3]),
        int.parse(p[4]),
        double.parse(p[5]),
        double.parse(p[6]),
        double.parse(p[7]),
        int.parse(p[8]),
        p.length > 9 ? double.parse(p[9]) : -1,
      );
    } catch (_) {
      return null;
    }
  }

  /// Minutes since midnight, for the x-axis of the day charts.
  double get minuteOfDay => t.hour * 60 + t.minute + t.second / 60;
}

class DaySummary {
  final double chargedMah; // from the battery's charge counter
  final int chargedPct; // every % gained while plugged in
  final int usedPct; // every % lost while unplugged
  final int plugIns;
  final Duration pluggedTime;
  final int? busiestHour;
  final double busiestHourLoad;
  final double maxBatteryTemp;
  final double maxCpuTemp;
  final DateTime? firstSample;
  final int samples;

  DaySummary({
    required this.chargedMah,
    required this.chargedPct,
    required this.usedPct,
    required this.plugIns,
    required this.pluggedTime,
    required this.busiestHour,
    required this.busiestHourLoad,
    required this.maxBatteryTemp,
    required this.maxCpuTemp,
    required this.firstSample,
    required this.samples,
  });

  factory DaySummary.from(List<Sample> s) {
    double mah = 0;
    int pct = 0;
    int used = 0;
    int plugIns = 0;
    var plugged = Duration.zero;
    double maxBat = -1, maxCpu = -1;
    for (var i = 0; i < s.length; i++) {
      final cur = s[i];
      if (cur.tempC > maxBat) maxBat = cur.tempC;
      if (cur.cpuTempC > maxCpu) maxCpu = cur.cpuTempC;
      if (i == 0) {
        if (cur.plugged) plugIns++;
        continue;
      }
      final prev = s[i - 1];
      if (cur.plugged && !prev.plugged) plugIns++;
      final dl = cur.level - prev.level;
      if (cur.plugged || prev.plugged) {
        if (cur.counterUah > 0 && prev.counterUah > 0) {
          final d = cur.counterUah - prev.counterUah;
          if (d > 0) mah += d / 1000.0;
        }
        if (dl > 0) pct += dl;
      } else if (dl < 0) {
        used += -dl;
      }
      // a gap means the recorder was stopped (phone off, app killed): don't count unknown time as charging
      final gap = cur.t.difference(prev.t);
      if (cur.plugged && prev.plugged && gap <= const Duration(minutes: 5)) plugged += gap;
    }

    final byHour = <int, List<double>>{};
    for (final x in s) {
      if (x.cpuLoad >= 0) byHour.putIfAbsent(x.t.hour, () => []).add(x.cpuLoad);
    }
    int? bestHour;
    double bestLoad = -1;
    byHour.forEach((h, v) {
      final avg = v.reduce((a, b) => a + b) / v.length;
      if (avg > bestLoad) {
        bestLoad = avg;
        bestHour = h;
      }
    });

    return DaySummary(
      chargedMah: mah,
      chargedPct: pct,
      usedPct: used,
      plugIns: plugIns,
      pluggedTime: plugged,
      busiestHour: bestHour,
      busiestHourLoad: bestLoad,
      maxBatteryTemp: maxBat,
      maxCpuTemp: maxCpu,
      firstSample: s.isEmpty ? null : s.first.t,
      samples: s.length,
    );
  }
}
