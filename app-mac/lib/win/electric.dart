// What the electricity of this Mac costs: in the user's own currency and at the user's own price.
import 'dart:io';
import 'dart:math' as math;

import '../core/store.dart';
import 'system.dart' show appleChip;

/// The currency sign: what the user typed, else the one of the region this Mac is set to.
class Currency {
  static String? _region;

  static String get sign {
    final s = Store.jsonOf('currency');
    return s is String && s.trim().isNotEmpty ? s.trim() : region;
  }

  static String get region => _region ??= _read();

  static String _read() {
    try {
      final s = '${Process.runSync('/usr/bin/defaults', ['read', '-g', 'AppleLocale']).stdout}'.trim(); // "en_BD"
      return _signs[RegExp(r'_([A-Z]{2})(?:@|$)').firstMatch(s)?[1]] ?? r'$';
    } catch (_) {
      return r'$';
    }
  }

  static const _signs = {
    'BD': '৳', 'IN': '₹', 'PK': '₨', 'LK': '₨', 'NP': '₨', 'GB': '£', 'JP': '¥', 'CN': '¥', 'KR': '₩', 'TR': '₺', 'RU': '₽', 'UA': '₴', 'NG': '₦', 'PH': '₱', 'VN': '₫', 'TH': '฿', 'IL': '₪', 'KZ': '₸', //
    'DE': '€', 'FR': '€', 'IT': '€', 'ES': '€', 'NL': '€', 'BE': '€', 'AT': '€', 'IE': '€', 'PT': '€', 'FI': '€', 'GR': '€', 'SK': '€', 'SI': '€', 'EE': '€', 'LV': '€', 'LT': '€', 'HR': '€', 'LU': '€', 'MT': '€', 'CY': '€', //
    'CH': 'CHF', 'SE': 'kr', 'NO': 'kr', 'DK': 'kr', 'PL': 'zł', 'CZ': 'Kč', 'HU': 'Ft', 'RO': 'lei', 'BR': r'R$', 'ZA': 'R', 'SA': 'SAR', 'AE': 'AED', 'QA': 'QAR', 'KW': 'KD', 'EG': 'E£', 'MY': 'RM', 'ID': 'Rp', //
  };

  static void set(String? s) => Store.setJson('currency', s == null || s.trim().isEmpty ? null : s.trim());

  /// 1,00,000 in South Asia, 100,000 elsewhere.
  static bool lakh(String s) => s.contains('৳') || s.contains('₹') || s.contains('₨') || RegExp(r'^(tk|rs)\b\.?', caseSensitive: false).hasMatch(s);
}

/// What one kWh costs, or null when the user has not said it yet. Satas never makes a price up.
class Price {
  static double? get own {
    final v = (Store.jsonOf('power_price') as num?)?.toDouble();
    return v != null && v > 0 ? v : null;
  }

  static void set(double? v) => Store.setJson('power_price', v != null && v > 0 ? v : null);

  /// From a bill: the amount paid divided by the units on it.
  static double? fromBill(double? paid, double? kwh) => paid == null || kwh == null || paid <= 0 || kwh <= 0 ? null : paid / kwh;
}

/// How much the whole home uses in a month (kWh, from a bill), or null.
class HomeUse {
  static double? get kwh {
    final v = (Store.jsonOf('home_kwh') as num?)?.toDouble();
    return v != null && v > 0 ? v : null;
  }

  static void set(double? v) => Store.setJson('home_kwh', v != null && v > 0 ? v : null);
}

/// "$1.24", "€12.50", "$1,240", "₹1,24,000". Very small amounts keep more digits.
String money(num v, [String? sign]) {
  final s = sign ?? Currency.sign;
  final t = v >= 1000
      ? v.round().toString().replaceAllMapped(RegExp(Currency.lakh(s) ? r'(\d)(?=(\d\d)*\d{3}$)' : r'(\d)(?=(\d{3})+$)'), (m) => '${m[1]},')
      : v.toStringAsFixed(v == 0 || v >= 0.1 ? (v < 100 ? 2 : 0) : 4);
  return s.length > 1 && RegExp(r'[A-Za-z]$').hasMatch(s) ? '$s $t' : '$s$t'; // "kr 12", "$12"
}

String units(num wh) => wh < 1000 ? '${wh.toStringAsFixed(wh < 10 ? 1 : 0)} Wh' : '${(wh / 1000).toStringAsFixed(2)} kWh';

/// Money when a price is known, else the energy itself.
String costText(num wh) {
  final p = Price.own;
  return p == null ? units(wh) : money(wh / 1000 * p);
}

/// How much a PC without a battery takes: nothing in it measures that, so it goes by how busy the processor is,
/// between two numbers the user can set (from a plug-in power meter, for example). A battery measures itself.
class PcWatts {
  // a Mac with an Apple chip takes far less than an older one with Intel
  static final usualIdle = appleChip ? 10.0 : 45.0, usualBusy = appleChip ? 50.0 : 150.0;
  static double? _n(String k) => (Store.jsonOf(k) as num?)?.toDouble();

  static double get idle => _n('pc_idle_w') ?? usualIdle;
  static double get busy => math.max(idle, _n('pc_busy_w') ?? usualBusy);
  static bool get set => _n('pc_idle_w') != null || _n('pc_busy_w') != null;

  /// A monitor, speakers or anything else on the same socket.
  static double get extra => _n('pc_extra_w') ?? 0;

  static void save({double? idle, double? busy, double? extra}) {
    Store.setJson('pc_idle_w', idle);
    Store.setJson('pc_busy_w', busy);
    Store.setJson('pc_extra_w', extra);
  }

  /// From the socket, for a PC without a battery (the numbers of a power meter have the loss in them already).
  static double wall(double cpu) => idle + (busy - idle) * (cpu / 100).clamp(0, 1) + extra;
}
