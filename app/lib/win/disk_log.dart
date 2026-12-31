// When each app read from and wrote to the disks: bytes per app and per hour, kept for ever by the background
// recorder in %LOCALAPPDATA%\Satas\usage\disk-YYYY-MM-DD.json. The totals of a day are in power-YYYY-MM-DD.json.
import 'dart:convert';
import 'dart:io';

import '../core/safe_file.dart';
import 'daylog.dart' show Minute;
import 'power_log.dart' show PowerDay;
import 'tracker.dart' show usageDir;

File _file(DateTime d) => File('${usageDir.path}\\disk-${d.year}-${'${d.month}'.padLeft(2, '0')}-${'${d.day}'.padLeft(2, '0')}.json');

class DiskDay {
  final DateTime day;
  final Map<String, Map<int, List<double>>> apps; // name -> hour -> bytes [read, written]
  DiskDay(this.day, this.apps);

  static DiskDay read(DateTime d) {
    try {
      return _of(d, jsonDecode(_file(d).readAsStringSync()) as Map);
    } catch (_) {
      return DiskDay(d, {});
    }
  }

  /// For the recorder, which writes the day back: an unreadable file must not look like an empty day.
  static DiskDay toContinue(DateTime d) => readKept(_file(d), (j) => _of(d, j)) ?? DiskDay(d, {});

  static DiskDay _of(DateTime d, Map j) => DiskDay(d, {
        for (final e in (j['apps'] as Map).entries)
          '${e.key}': {
            for (final h in e.value as List) ((h as List)[0] as num).toInt(): [(h[1] as num).toDouble(), (h[2] as num).toDouble()],
          },
      });

  void add(String app, int hour, num read, num written) {
    if (read <= 0 && written <= 0) return;
    final a = (apps[app] ??= {})[hour] ??= [0, 0];
    if (read > 0) a[0] += read;
    if (written > 0) a[1] += written;
  }

  Map<String, dynamic> toJson() => {
        'apps': {
          for (final a in apps.entries)
            // a program that moved less than 1 MB in the whole day would only make the file long
            if (a.value.values.fold<double>(0, (s, v) => s + v[0] + v[1]) >= 1e6)
              a.key: [for (final h in a.value.entries) [h.key, h.value[0].round(), h.value[1].round()]],
        },
      };

  void save() {
    usageDir.createSync(recursive: true);
    saveText(_file(day), jsonEncode(toJson()));
  }

  /// Bytes read and written by [app] in each hour.
  List<(double, double)> hoursOf(String app) => [for (var h = 0; h < 24; h++) (apps[app]?[h]?[0] ?? 0, apps[app]?[h]?[1] ?? 0)];

  /// The apps of one hour, biggest first: (name, read, written).
  List<(String, double, double)> atHour(int h) => [
        for (final a in apps.entries)
          if (a.value[h] case final v?) (a.key, v[0], v[1]),
      ]..sort((a, b) => (b.$2 + b.$3).compareTo(a.$2 + a.$3));
}

/// What the disks themselves read and wrote in each hour.
List<(double, double)> diskHours(List<Minute> l) {
  final r = List.filled(24, 0.0), w = List.filled(24, 0.0);
  for (final m in l) {
    r[m.at.hour] += m.read;
    w[m.at.hour] += m.written;
  }
  return [for (var h = 0; h < 24; h++) (r[h], w[h])];
}

/// One app, day by day: (day, read, written). Days without it are left out.
List<(DateTime, double, double)> appByDay(List<PowerDay> days, String app) => [
      for (final d in days)
        if (d.apps[app] case final v? when v[2] + v[3] > 0) (d.day, v[2], v[3]),
    ];
