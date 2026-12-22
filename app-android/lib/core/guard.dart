import 'package:flutter/foundation.dart';

import '../services/localsend.dart';
import 'api.dart';
import 'store.dart';

/// Security and privacy switches, and the app lock state.
class Guard {
  /// True while the lock screen covers the app.
  static final locked = ValueNotifier<bool>(false);

  /// Bumps when any switch below changes (Home and Settings redraw).
  static final changes = ValueNotifier<int>(0);

  static bool lockOn = false; // a PIN is set
  static bool bio = true; // fingerprint may unlock
  static bool face = false; // face unlock may unlock too (Android rates it weaker)
  static bool bioStrong = false; // the phone has a fingerprint saved
  static bool bioWeak = false; // the phone has face unlock (or a fingerprint) set up
  static List<Json> trustedBt = []; // paired Bluetooth devices that keep Satas open while connected

  /// Fingerprint or face can be offered on the lock screen.
  static bool get bioReady => (bio && bioStrong) || (face && bioWeak);
  static int delaySec = 0; // lock after leaving for this long
  static bool hideRecents = true;
  static bool blockShots = false;
  static bool autoIp = true; // check the public IP when Network opens (Cloudflare)
  static bool ispLookup = true; // ask ipinfo.io for the internet provider and city

  static DateTime? _leftAt;
  static DateTime? _externalAt; // when Satas last opened another screen itself
  static bool _gracedLeave = false;

  static Future<void> load() async {
    lockOn = await PhoneApi.pinHas();
    bio = await Store.flag('lock_bio', def: true);
    await refreshBio();
    face = await Store.flag('lock_face');
    final bt = await Store.json('lock_bt');
    trustedBt = bt is List ? asJsonList(bt) : [];
    delaySec = int.tryParse(await PhoneApi.getPref('lock_delay') ?? '') ?? 0;
    hideRecents = await Store.flag('sec_recents', def: true);
    blockShots = await Store.flag('sec_shots');
    autoIp = await Store.flag('net_auto_ip');
    ispLookup = await Store.flag('net_isp', def: true);
    LocalSend.allowPlain = await Store.flag('ls_plain');
    locked.value = lockOn;
    // Opening Android settings or the photo picker shouldn't lock you out when you come back.
    PhoneApi.onExternal = () => _externalAt = DateTime.now();
  }

  static void _changed() => changes.value++;

  static Future<void> refreshBio() async {
    final b = await PhoneApi.bioAvailable();
    bioStrong = b['strong'] == true;
    bioWeak = b['weak'] == true;
  }

  /// Shows Android's own fingerprint / face prompt. True only on a real match.
  static Future<bool> tryBio() => PhoneApi.bioAuth(weak: face && bioWeak);

  /// True when one of your trusted Bluetooth devices (e.g. your watch) is connected right now.
  static Future<bool> trustedNearby() async {
    if (trustedBt.isEmpty) return false;
    try {
      return (await PhoneApi.btTrusted([for (final d in trustedBt) '${d['address']}'])).isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  static Future<void> setFace(bool v) async {
    face = v;
    await Store.setFlag('lock_face', v);
    _changed();
  }

  static Future<void> setTrustedBt(List<Json> l) async {
    trustedBt = l;
    await Store.setJson('lock_bt', l);
    _changed();
  }

  // ---------------- app lock ----------------

  static void onLeave() {
    if (!lockOn) return;
    final now = DateTime.now();
    _leftAt = now;
    // Leaving within a few seconds of Satas opening a settings screen or picker is "our own" trip.
    final ext = _externalAt;
    _externalAt = null;
    _gracedLeave = ext != null && now.difference(ext).inSeconds < 5;
    // "Right away": cover the app at once.
    if (delaySec == 0 && !_gracedLeave) locked.value = true;
  }

  static void onReturn() {
    if (!lockOn) return;
    final left = _leftAt;
    final graced = _gracedLeave;
    _leftAt = null;
    _gracedLeave = false;
    if (left == null) return;
    final away = DateTime.now().difference(left).inSeconds;
    // back from our own settings trip (within 10 minutes): no PIN needed
    if (graced && away < 600) return;
    if (away >= delaySec) locked.value = true;
  }

  static void unlock() => locked.value = false;

  static Future<void> setPin(String pin) async {
    await PhoneApi.pinSet(pin);
    lockOn = true;
    _changed();
  }

  static Future<void> removePin() async {
    await PhoneApi.pinClear();
    lockOn = false;
    locked.value = false;
    _changed();
  }

  static Future<void> setBio(bool v) async {
    bio = v;
    await Store.setFlag('lock_bio', v);
    _changed();
  }

  static Future<void> setDelay(int s) async {
    delaySec = s;
    await PhoneApi.setPref('lock_delay', '$s');
    _changed();
  }

  // ---------------- screen privacy ----------------

  static Future<void> setRecents(bool v) async {
    hideRecents = v;
    await Store.setFlag('sec_recents', v);
    await PhoneApi.setWindowSecurity(shots: blockShots, recents: hideRecents);
    _changed();
  }

  static Future<void> setShots(bool v) async {
    blockShots = v;
    await Store.setFlag('sec_shots', v);
    await PhoneApi.setWindowSecurity(shots: blockShots, recents: hideRecents);
    _changed();
  }

  // ---------------- internet ----------------

  static Future<void> setAutoIp(bool v) async {
    autoIp = v;
    await Store.setFlag('net_auto_ip', v);
    _changed();
  }

  static Future<void> setIsp(bool v) async {
    ispLookup = v;
    await Store.setFlag('net_isp', v);
    _changed();
  }

  static Future<void> setPlainLocalSend(bool v) async {
    LocalSend.allowPlain = v;
    await Store.setFlag('ls_plain', v);
    _changed();
  }
}
