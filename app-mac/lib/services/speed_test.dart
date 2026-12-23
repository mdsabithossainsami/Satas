import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../core/store.dart';

/// Internet speed test against Cloudflare's speed test servers (the same ones speed.cloudflare.com uses).
enum SpeedPhase { idle, connecting, ping, download, upload, done, error }

class ServerInfo {
  final String ip, isp, city, country, colo;
  final String region, timezone;
  ServerInfo(this.ip, this.isp, this.city, this.country, this.colo, {this.region = '', this.timezone = ''});

  /// "Dhaka, Dhaka Division, Bangladesh"
  String get place => [city, region, countryName(country)].where((s) => s.isNotEmpty).toSet().join(', ');
}

class SpeedTest extends ChangeNotifier {
  static const _base = 'https://speed.cloudflare.com';
  SpeedPhase phase = SpeedPhase.idle;
  double liveMbps = 0;
  double? downMbps, upMbps, pingMs, jitterMs;
  int downBytes = 0, upBytes = 0; // data the test itself used
  int _phaseBytes = 0;
  ServerInfo? server;
  String? error;
  final samples = <double>[]; // live Mbps during the current phase
  bool _stop = false;
  HttpClient? _client;

  bool get running => phase != SpeedPhase.idle && phase != SpeedPhase.done && phase != SpeedPhase.error;

  void cancel() {
    _stop = true;
    _client?.close(force: true);
  }

  void _set(SpeedPhase p) {
    phase = p;
    samples.clear();
    liveMbps = 0;
    notifyListeners();
  }

  /// Your public IP, ISP and the nearest test server. Also used by the Network page.
  static Future<String> _get(HttpClient c, String url) async {
    final req = await c.getUrl(Uri.parse(url));
    final res = await req.close().timeout(const Duration(seconds: 8));
    final body = await utf8.decodeStream(res);
    if (res.statusCode != 200) throw HttpException('HTTP ${res.statusCode}');
    return body;
  }

  static Future<ServerInfo?> meta() async {
    final c = HttpClient()..connectionTimeout = const Duration(seconds: 6);
    try {
      // ip, country and the Cloudflare data centre that will run the test
      final trace = <String, String>{};
      for (final line in const LineSplitter().convert(await _get(c, '$_base/cdn-cgi/trace'))) {
        final i = line.indexOf('=');
        if (i > 0) trace[line.substring(0, i)] = line.substring(i + 1);
      }
      var isp = '', city = '', region = '', tz = '';
      if (Store.flagOf('isp_lookup')) try {
        // internet provider name and city (optional; can be turned off on the Privacy page)
        final j = jsonDecode(await _get(c, 'https://ipinfo.io/${trace['ip'] ?? ''}/json')) as Map<String, dynamic>;
        isp = '${j['org'] ?? ''}'.replaceFirst(RegExp(r'^AS\d+\s+'), '');
        city = '${j['city'] ?? ''}';
        region = '${j['region'] ?? ''}';
        tz = '${j['timezone'] ?? ''}';
      } catch (_) {}
      return ServerInfo(trace['ip'] ?? '', isp, city, trace['loc'] ?? '', trace['colo'] ?? '', region: region, timezone: tz);
    } catch (_) {
      return null;
    } finally {
      c.close(force: true);
    }
  }
  Future<void> run() async {
    if (running) return;
    _stop = false;
    downMbps = upMbps = pingMs = jitterMs = null;
    downBytes = upBytes = 0;
    error = null;
    _client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 8)
      ..maxConnectionsPerHost = 8;
    try {
      _set(SpeedPhase.connecting);
      server = await meta();
      if (_stop) return _finish();
      _set(SpeedPhase.ping);
      await _ping();
      if (_stop) return _finish();
      _set(SpeedPhase.download);
      downMbps = await _download();
      downBytes = _phaseBytes;
      if (_stop) return _finish();
      _set(SpeedPhase.upload);
      upMbps = await _upload();
      upBytes = _phaseBytes;
      _finish();
    } catch (e) {
      error = _stop ? null : 'Test failed: ${e is SocketException ? 'no internet connection' : e}';
      phase = _stop ? SpeedPhase.idle : SpeedPhase.error;
      notifyListeners();
    } finally {
      _client?.close(force: true);
      _client = null;
    }
  }

  void _finish() {
    phase = _stop ? SpeedPhase.idle : SpeedPhase.done;
    liveMbps = 0;
    notifyListeners();
  }

  Future<void> _ping() async {
    final times = <double>[];
    for (var i = 0; i < 12 && !_stop; i++) {
      final sw = Stopwatch()..start();
      final req = await _client!.getUrl(Uri.parse('$_base/__down?bytes=0'));
      final res = await req.close();
      await res.drain<void>();
      sw.stop();
      if (i > 0) times.add(sw.elapsedMicroseconds / 1000); // first one includes connection setup
      if (times.isNotEmpty) {
        final sorted = [...times]..sort();
        pingMs = sorted[sorted.length ~/ 2];
        notifyListeners();
      }
    }
    if (times.length > 1) {
      double j = 0;
      for (var i = 1; i < times.length; i++) {
        j += (times[i] - times[i - 1]).abs();
      }
      jitterMs = j / (times.length - 1);
    }
  }

  /// Runs [workers] in parallel for [seconds], counting bytes; returns the average Mbps after warm-up.
  Future<double> _measure(int workers, int seconds, Future<void> Function(void Function(int) add, bool Function() stop) worker) async {
    var bytes = 0;
    final sw = Stopwatch()..start();
    var done = false;
    bool stop() => done || _stop;
    void add(int n) => bytes += n;

    // live speed over a sliding 1.5 s window
    final hist = <(int, int)>[]; // (ms, bytes)
    var warmBytes = 0, warmMs = 0;
    final timer = Timer.periodic(const Duration(milliseconds: 250), (_) {
      final ms = sw.elapsedMilliseconds;
      hist.add((ms, bytes));
      while (hist.length > 2 && ms - hist.first.$1 > 1500) {
        hist.removeAt(0);
      }
      if (hist.length >= 2) {
        final dt = (hist.last.$1 - hist.first.$1) / 1000;
        if (dt > 0) liveMbps = (hist.last.$2 - hist.first.$2) * 8 / dt / 1e6;
        samples.add(liveMbps);
        notifyListeners();
      }
      if (warmMs == 0 && ms >= 2000) {
        warmMs = ms;
        warmBytes = bytes;
      }
      if (ms >= seconds * 1000) done = true;
    });
    await Future.wait([for (var i = 0; i < workers; i++) worker(add, stop).catchError((_) {})]);
    timer.cancel();
    _phaseBytes = bytes;
    final ms = sw.elapsedMilliseconds;
    if (warmMs == 0 || ms <= warmMs) return bytes * 8 / max(ms, 1) / 1000;
    return (bytes - warmBytes) * 8 / ((ms - warmMs) / 1000) / 1e6;
  }

  Future<double> _download() async {
    final mbps = await _measure(6, 10, (add, stop) async {
      while (!stop()) {
        // 25 MB pieces; when time is up the connection is cut so nothing keeps downloading in the background.
        final req = await _client!.getUrl(Uri.parse('$_base/__down?bytes=25000000'));
        final res = await req.close();
        await for (final chunk in res) {
          add(chunk.length);
          if (stop()) {
            req.abort();
            break;
          }
        }
      }
    });
    // Throw away every open download connection before the upload starts.
    _client?.close(force: true);
    _client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 8)
      ..maxConnectionsPerHost = 8;
    return mbps;
  }

  Future<double> _upload() {
    final chunk = Uint8List(64 * 1024);
    final r = Random();
    for (var i = 0; i < chunk.length; i++) {
      chunk[i] = r.nextInt(256);
    }
    const size = 20 * 1024 * 1024;
    return _measure(4, 8, (add, stop) async {
      while (!stop()) {
        final req = await _client!.postUrl(Uri.parse('$_base/__up'));
        req.headers.contentType = ContentType.binary;
        req.contentLength = size;
        var sent = 0;
        while (sent < size) {
          if (stop()) {
            req.abort();
            return;
          }
          req.add(chunk);
          await req.flush();
          sent += chunk.length;
          add(chunk.length);
        }
        final res = await req.close();
        await res.drain<void>();
      }
    });
  }
}

/// Country code -> name for the most common ones (falls back to the code).
String countryName(String code) {
  const m = {
    'BD': 'Bangladesh', 'IN': 'India', 'US': 'United States', 'GB': 'United Kingdom', 'DE': 'Germany', 'NL': 'Netherlands',
    'SG': 'Singapore', 'JP': 'Japan', 'CA': 'Canada', 'FR': 'France', 'AU': 'Australia', 'HK': 'Hong Kong', 'SE': 'Sweden',
    'CH': 'Switzerland', 'AE': 'United Arab Emirates', 'SA': 'Saudi Arabia', 'MY': 'Malaysia', 'TH': 'Thailand', 'ID': 'Indonesia',
    'PK': 'Pakistan', 'NP': 'Nepal', 'LK': 'Sri Lanka', 'KR': 'South Korea', 'CN': 'China', 'TR': 'Turkey', 'IT': 'Italy',
    'ES': 'Spain', 'PL': 'Poland', 'RO': 'Romania', 'FI': 'Finland', 'NO': 'Norway', 'DK': 'Denmark', 'IE': 'Ireland',
    'BR': 'Brazil', 'MX': 'Mexico', 'ZA': 'South Africa', 'RU': 'Russia', 'UA': 'Ukraine', 'VN': 'Vietnam', 'PH': 'Philippines',
  };
  return m[code.toUpperCase()] ?? code;
}