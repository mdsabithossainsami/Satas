String fmtBytes(num b, {int digits = 1}) {
  if (b < 1024) return '${b.toInt()} B';
  if (b < 1024 * 1024) return '${(b / 1024).toStringAsFixed(b < 10 * 1024 ? 1 : 0)} KB';
  if (b < 1024 * 1024 * 1024) return '${(b / (1024 * 1024)).toStringAsFixed(digits)} MB';
  return '${(b / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
}

/// Splits a byte count into number and unit, e.g. (1.24, "GB").
(String, String) splitBytes(num b) {
  final s = fmtBytes(b);
  final i = s.lastIndexOf(' ');
  return (s.substring(0, i), s.substring(i + 1));
}

/// Network speed in bits, like ISPs and speed tests show it (Mbps).
String fmtSpeed(double bytesPerSec) {
  final kbit = bytesPerSec * 8 / 1000;
  if (kbit < 1) return '0 Kbps';
  if (kbit < 1000) return '${kbit.toStringAsFixed(kbit < 10 ? 1 : 0)} Kbps';
  final mbit = kbit / 1000;
  if (mbit < 1000) return '${mbit.toStringAsFixed(mbit < 10 ? 2 : 1)} Mbps';
  return '${(mbit / 1000).toStringAsFixed(2)} Gbps';
}

(String, String) splitSpeed(double bytesPerSec) {
  final s = fmtSpeed(bytesPerSec);
  final i = s.lastIndexOf(' ');
  return (s.substring(0, i), s.substring(i + 1));
}

String fmtMbps(double mbps) => mbps >= 100 ? mbps.toStringAsFixed(0) : mbps.toStringAsFixed(1);

String fmtGhz(num? khz) => khz == null ? '—' : '${(khz / 1000000).toStringAsFixed(2)} GHz';

String fmtDuration(Duration d) {
  final h = d.inHours;
  final m = d.inMinutes % 60;
  if (h > 0) return '${h}h ${m}m';
  if (d.inMinutes > 0) return '${d.inMinutes}m';
  return '${d.inSeconds}s';
}

String fmtTime(DateTime t) {
  final h12 = t.hour % 12 == 0 ? 12 : t.hour % 12;
  final mm = t.minute.toString().padLeft(2, '0');
  return '$h12:$mm ${t.hour < 12 ? 'AM' : 'PM'}';
}

String fmtHourRange(int h) {
  String one(int x) {
    final h12 = x % 12 == 0 ? 12 : x % 12;
    return '$h12 ${x % 24 < 12 ? 'AM' : 'PM'}';
  }

  return '${one(h)} – ${one((h + 1) % 24)}';
}

String fmtUptime(int ms) {
  final d = Duration(milliseconds: ms);
  if (d.inDays > 0) return '${d.inDays}d ${d.inHours % 24}h';
  return fmtDuration(d);
}

const thermalLabels = ['Normal', 'Light', 'Moderate', 'Severe', 'Critical', 'Emergency', 'Shutdown'];
