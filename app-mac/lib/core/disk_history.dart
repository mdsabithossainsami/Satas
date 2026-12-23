import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import '../win/disk.dart';
import 'store.dart';

/// A health score from 0 to 100 with the reasons behind it, in plain words.
class HealthScore {
  final int value;
  final List<String> reasons; // what lowered it, or why it is fine
  final String verdict;
  HealthScore(this.value, this.reasons, this.verdict);
}

HealthScore scoreOf(NvmeHealth h, {int warnC = 0}) {
  var v = 100.0 - h.usedPct;
  final r = <String>[];
  if (h.usedPct > 0) r.add('${h.usedPct}% of the rated life is used (the drive\'s own estimate)');
  if (h.spare < 100) {
    v -= (100 - h.spare) / 2;
    r.add('Spare space is down to ${h.spare}% (it replaces worn-out cells)');
  }
  if (h.spare <= h.spareThreshold && h.spareThreshold > 0) {
    v = math.min(v, 10);
    r.add('Spare space is at or below the drive\'s own danger level (${h.spareThreshold}%)');
  }
  if (h.moved > 0) {
    v -= math.min(35, 3 + h.moved / 8);
    r.add('${h.moved.toInt()} bad place${h.moved == 1 ? '' : 's'} on the disk replaced by spare ones');
  }
  if (h.waiting > 0) {
    v -= math.min(40, 10 + h.waiting);
    r.add('${h.waiting.toInt()} place${h.waiting == 1 ? '' : 's'} could not be read well and wait to be replaced: back up important files');
  }
  if (h.cable > 20) r.add('${h.cable.toInt()} errors on the way to the drive: usually the cable or USB box, not the drive');
  if (h.mediaErrors > 0) {
    v -= math.min(40, h.mediaErrors * 2);
    r.add('${h.mediaErrors.toInt()} data errors the drive could not fix');
  }
  if (h.criticalWarning & 4 != 0) {
    v = math.min(v, 20);
    r.add('The drive says its reliability has dropped');
  }
  if (h.criticalWarning & 8 != 0) {
    v = math.min(v, 5);
    r.add('The drive is now read-only: copy your files off it');
  }
  if (h.critTempMinutes > 0) {
    v -= math.min(10, h.critTempMinutes / 60);
    r.add('It has spent ${h.critTempMinutes} min above its critical temperature');
  }
  final s = v.clamp(0, 100).round();
  if (r.isEmpty || (r.length == 1 && h.cable > 20)) r.add('No worn cells, no errors and no warnings from the drive');
  if (h.ata && !h.wear) r.add('This drive does not say how worn it is, so the score comes from its errors only');
  final verdict = s >= 90
      ? 'Excellent. Nothing to worry about.'
      : s >= 70
          ? 'Good. Keep an eye on it.'
          : s >= 40
              ? 'Worn. Keep backups of important files.'
              : 'Weak. Back up now and plan to replace it.';
  return HealthScore(s, r, verdict);
}

/// What happened to the disks over time. Kept as a plain file in ~/Library/Application Support/Satas/disks.json.
/// Samples: every ~10 min for 14 days. Days: one summary per day, kept forever.
class DiskHistory {
  static final _file = File('${dataDir.path}/disks.json');
  static Map<String, dynamic> _all = {};
  static bool _loaded = false;

  static DateTime? _stamp;

  /// The window and the background recorder both write this file, so it is read again whenever it changed.
  static Map<String, dynamic> load() {
    final st = _file.statSync();
    if (_loaded && st.modified == _stamp) return _all;
    try {
      _all = Map<String, dynamic>.from(jsonDecode(_file.readAsStringSync()) as Map);
      _stamp = st.modified;
    } catch (_) {
      // being written this very moment: keep what we have. Damaged: keep a copy before starting anew.
      if (_all.isEmpty && st.type != FileSystemEntityType.notFound && st.size > 0) {
        try {
          jsonDecode(_file.readAsStringSync());
        } catch (_) {
          try {
            _file.copySync('${_file.path}.damaged-${DateTime.now().millisecondsSinceEpoch}');
          } catch (_) {}
        }
      }
    }
    _loaded = true;
    return _all;
  }

  static void _save() {
    final tmp = File('${_file.path}.$pid.tmp')..writeAsStringSync(jsonEncode(_all), flush: true);
    tmp.renameSync(_file.path);
    _stamp = _file.statSync().modified;
  }

  /// Bytes (read, written) today: the drive's own counter now against the first reading of the day.
  static (double, double) today(DiskInfo d) {
    final h = d.health, x = (of(d.id)['days'] as Map?)?[dayKey(DateTime.now())] as Map?;
    if (x == null) return (0, 0);
    if (h == null || !h.counts || x['r0'] == null) {
      final c = _since(d, of(d.id));
      return ((x['cr'] as num? ?? 0) + c.$1.toDouble(), (x['cw'] as num? ?? 0) + c.$2.toDouble());
    }
    return (math.max(0, h.readBytes - (x['r0'] as num)).toDouble(), math.max(0, h.writtenBytes - (x['w0'] as num)).toDouble());
  }

  /// macOS' own counter: what this drive read and wrote since Satas looked last. It starts at zero again when the
  /// drive is plugged in or the Mac starts.
  static (int, int) _since(DiskInfo d, Map e) {
    final now = d.past ? null : diskBytes(d.number), was = e['cnt'] as List?;
    if (now == null || was == null) return (0, 0);
    final r = (was[0] as num).toInt(), w = (was[1] as num).toInt();
    return now.$1 >= r && now.$2 >= w ? (now.$1 - r, now.$2 - w) : (now.$1, now.$2);
  }

  /// All that Satas itself counted on a drive since it first saw it: (read, written).
  static (double, double) counted(String id) {
    var r = 0.0, w = 0.0;
    for (final x in ((of(id)['days'] as Map?) ?? const {}).values) {
      r += ((x as Map)['cr'] as num? ?? 0);
      w += (x['cw'] as num? ?? 0);
    }
    return (r, w);
  }

  /// Every drive Satas ever saw, the newest first: (id, what was saved).
  static List<(String, Map)> known() {
    final l = [for (final e in load().entries) if (e.value is Map && (e.value as Map)['model'] != null) (e.key, e.value as Map)];
    int seen(Map e) => (e['seen'] as num? ?? ((e['samples'] as List?)?.lastOrNull as List?)?.first as num? ?? 0).toInt();
    return l..sort((a, b) => seen(b.$2).compareTo(seen(a.$2)));
  }

  /// What kind of files are on a drive letter, kept so it can still be shown when the drive is away.
  static void saveKinds(String id, String letter, Map<String, int> bytes, Map<String, int> files) {
    load();
    final e = Map<String, dynamic>.from(_all[id] as Map? ?? {});
    e['kinds'] = {...?(e['kinds'] as Map?), letter: {'at': DateTime.now().millisecondsSinceEpoch, 'b': bytes, 'f': files}};
    _all[id] = e;
    _save();
  }

  /// One value per day, for as long as there is: 'w' and 'r' (bytes), 't' (average °C), 'health', 'free'.
  static Map<String, num> series(String id, String what) {
    final out = <String, num>{};
    ((of(id)['days'] as Map?) ?? const {}).forEach((k, v) {
      final x = v as Map;
      final num? n = switch (what) {
        'w' => x['w0'] != null ? (x['w1'] as num) - (x['w0'] as num) : x['cw'] as num? ?? 0,
        'r' => x['r0'] != null ? (x['r1'] as num) - (x['r0'] as num) : x['cr'] as num? ?? 0,
        't' => (x['n'] as num? ?? 0) > 0 ? (x['tSum'] as num) / (x['n'] as num) : null,
        _ => x[what] as num?,
      };
      if (n != null) out['$k'] = n;
    });
    return out;
  }

  static Map<String, dynamic> of(String id) => Map<String, dynamic>.from(load()[id] as Map? ?? {});

  static String dayKey(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  /// Adds one reading of every disk. Returns new problems found since the last reading.
  static List<String> record(List<DiskInfo> disks, {bool force = false}) {
    load();
    final now = DateTime.now();
    final ms = now.millisecondsSinceEpoch;
    final alerts = <String>[];
    var changed = false;
    for (final d in disks) {
      if (d.bus == 'Virtual' || d.size == 0) continue; // an empty card reader
      final h = d.health, temp = d.temp;
      final e = Map<String, dynamic>.from(_all[d.id] as Map? ?? {});
      final samples = List<dynamic>.from(e['samples'] as List? ?? []);
      final last = samples.isEmpty ? null : List<num>.from(samples.last as List);
      final seen = (e['seen'] as num? ?? last?[0] ?? 0).toInt();
      // A USB drive can be pulled out at any moment, so its counters are looked at every minute.
      if (!force && ms - seen < (d.bus == 'USB' ? 50000 : 9 * 60000)) continue;
      changed = true;

      // read and written, counted by macOS: for every drive, also those that tell nothing themselves
      final days = Map<String, dynamic>.from(e['days'] as Map? ?? {});
      final k = dayKey(now);
      final day = Map<String, dynamic>.from(days[k] as Map? ?? {});
      final since = _since(d, e), count = diskBytes(d.number);
      day['cr'] = (day['cr'] as num? ?? 0) + since.$1;
      day['cw'] = (day['cw'] as num? ?? 0) + since.$2;
      if (count != null) e['cnt'] = [count.$1, count.$2];
      e['seen'] = ms;
      e['bus'] = d.bus;
      e['ssd'] = d.ssd;
      day['free'] = d.letters.fold<int>(0, (a, l) => a + (freeSpace(l)?.$1 ?? 0));
      final lastRead = (e['at'] as num? ?? last?[0] ?? 0).toInt();
      if (!force && ms - lastRead < 9 * 60000) {
        days[k] = day;
        _all[d.id] = {...e, 'model': d.model, 'size': d.size, 'days': days, 'first': e['first'] ?? ms};
        continue; // one reading every ~10 min
      }
      e['at'] = ms;
      if (temp != null) {
        day['tMin'] = math.min((day['tMin'] as num? ?? temp).toInt(), temp);
        day['tMax'] = math.max((day['tMax'] as num? ?? temp).toInt(), temp);
        day['tSum'] = (day['tSum'] as num? ?? 0) + temp;
        day['n'] = (day['n'] as num? ?? 0) + 1;
      }
      days[k] = day;
      if (h == null) {
        final events = List<dynamic>.from(e['events'] as List? ?? []);
        if (events.isEmpty) events.add([ms, 'Satas started watching this drive', 0]);
        // temperature only: the other places stay empty, so a later health report does not look like a jump
        if (temp != null) e['temps'] = [...(e['temps'] as List? ?? []).where((s) => (s as List)[0] > ms - 14 * 86400000), [ms, temp]];
        _all[d.id] = {...e, 'model': d.model, 'size': d.size, 'days': days, 'events': events, 'first': e['first'] ?? ms};
        continue;
      }
      e['last'] = h.toJson();
      final score = scoreOf(h, warnC: d.limits?.warnC ?? 0).value;
      final row = <num>[ms, h.tempC, h.writtenBytes, h.readBytes, h.usedPct, h.spare, h.powerOnHours, h.unsafeShutdowns, h.mediaErrors, score, h.powerCycles];
      samples.add(row);
      final cut = ms - 14 * 86400000;
      samples.removeWhere((s) => (s as List)[0] < cut);
      if (h.counts) {
        // a drive that was away may have been used elsewhere: that is not today's
        final fresh = last != null && ms - last[0] < 86400000;
        day['w0'] ??= fresh ? last[2] : h.writtenBytes;
        day['r0'] ??= fresh ? last[3] : h.readBytes;
        day['w1'] = h.writtenBytes;
        day['r1'] = h.readBytes;
      }
      day['health'] = score;
      day['used'] = h.usedPct;
      day['hours'] = h.powerOnHours;
      day['unsafe'] = h.unsafeShutdowns;
      day['err'] = h.mediaErrors;

      // what changed since the last reading
      final events = List<dynamic>.from(e['events'] as List? ?? []);
      void ev(String t, int level) {
        events.add([ms, t, level]);
        if (level >= 1) alerts.add('${d.model}: $t');
      }

      if (last == null) {
        ev('Satas started watching this drive', 0);
      } else {
        if (h.unsafeShutdowns > last[7]) ev('Mac was switched off without a proper shut down (${(h.unsafeShutdowns - last[7]).toInt()}×)', 0);
        if (h.mediaErrors > last[8]) ev('${(h.mediaErrors - last[8]).toInt()} new data errors the drive could not fix', 2);
        if (score < last[9]) ev('Health went down from ${last[9]}% to $score%', score < 70 ? 2 : 1);
        if (h.spare < last[5]) ev('Spare space went down to ${h.spare}%', 1);
        if (h.usedPct > last[4]) ev('Rated life used is now ${h.usedPct}%', 0);
        if (ms - last[0] > 86400000 && d.bus == 'USB') ev('Plugged in again after ${((ms - last[0]) / 86400000).round()} days', 0);
      }
      final warnAt = Store.jsonOf('disk_temp_alert') as num? ?? (d.limits != null && d.limits!.warnC > 0 ? d.limits!.warnC - 5 : 70);
      if (h.tempC >= warnAt && (last == null || last[1] < warnAt)) ev('Very hot: ${h.tempC}°C', 1);
      for (final w in h.warnings) {
        if (!(events.any((x) => (x as List)[1] == w && ms - (x[0] as num) < 86400000))) ev(w, 2);
      }
      if (events.length > 20000) events.removeRange(0, events.length - 20000);

      _all[d.id] = {
        ...e,
        'model': d.model,
        'size': d.size,
        'samples': samples,
        'days': days,
        'events': events,
        'first': e['first'] ?? ms,
      };
    }
    if (changed) _save();
    return alerts;
  }

  /// Bytes written per day for the last [n] days (newest last).
  static List<(DateTime, double, double)> perDay(String id, int n) {
    final days = Map<String, dynamic>.from(of(id)['days'] as Map? ?? {});
    final out = <(DateTime, double, double)>[];
    final today = DateTime.now();
    for (var i = n - 1; i >= 0; i--) {
      final d = DateTime(today.year, today.month, today.day - i);
      final x = days[dayKey(d)] as Map?;
      if (x == null) {
        out.add((d, 0, 0));
        continue;
      }
      final own = x['w0'] != null;
      out.add((d, (own ? (x['w1'] as num) - (x['w0'] as num) : x['cw'] as num? ?? 0).toDouble(), (own ? (x['r1'] as num) - (x['r0'] as num) : x['cr'] as num? ?? 0).toDouble()));
    }
    return out;
  }

  /// Average bytes written per day over the days we have, or null.
  static double? avgWritePerDay(String id) {
    final s = List<dynamic>.from(of(id)['samples'] as List? ?? []);
    final days = Map<String, dynamic>.from(of(id)['days'] as Map? ?? {});
    if (days.length >= 2) {
      final ks = days.keys.toList()..sort();
      final a = days[ks.first] as Map, b = days[ks.last] as Map;
      if (a['w0'] == null || b['w1'] == null) return counted(id).$2 / ks.length;
      final span = DateTime.parse(ks.last).difference(DateTime.parse(ks.first)).inDays + 1;
      return (((b['w1'] as num) - (a['w0'] as num)) / span).toDouble();
    }
    if (s.length >= 2) {
      final a = s.first as List, b = s.last as List;
      final hours = ((b[0] as num) - (a[0] as num)) / 3600000;
      if (hours >= 1) return ((b[2] as num) - (a[2] as num)) / hours * 24;
    }
    return null;
  }
}
