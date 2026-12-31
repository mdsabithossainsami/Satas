import 'dart:convert';
import 'package:flutter/services.dart';

typedef Json = Map<String, dynamic>;

Json asJson(Object? o) => o == null ? <String, dynamic>{} : Map<String, dynamic>.from(o as Map);
List<Json> asJsonList(Object? o) => o == null ? <Json>[] : (o as List).map(asJson).toList();

/// The readable part of an error from the Kotlin side.
String errText(Object e) => e is PlatformException ? (e.message ?? e.code) : '$e';

/// Talks to the Android (Kotlin) side, which reads the real phone data.
class PhoneApi {
  static const _ch = MethodChannel('phone_stats');

  /// Called before Satas opens another screen (settings, file picker…), so the app lock doesn't
  /// lock you out when you come straight back.
  static void Function()? onExternal;
  static bool _isExternal(String m) =>
      m.startsWith('open') || m.startsWith('pick') || m == 'requestPermissions' || m == 'requestIgnoreBatteryOpt' || m == 'saveToDownloads';

  static Future<T?> _call<T>(String m, [Map<String, dynamic>? args]) {
    if (_isExternal(m)) onExternal?.call();
    return _ch.invokeMethod<T>(m, args);
  }

  /// Any call by name, for the newer pages.
  static Future<T?> call<T>(String m, [Map<String, dynamic>? args]) => _call<T>(m, args);

  // Security
  static Future<bool> pinHas() async => await _call<bool>('pinHas') ?? false;
  static Future<void> pinSet(String pin) => _call('pinSet', {'pin': pin});
  static Future<void> pinClear() => _call('pinClear');
  static Future<Json> pinCheck(String pin) async => asJson(await _call('pinCheck', {'pin': pin}));
  static Future<int> pinWait() async => await _call<int>('pinWait') ?? 0;
  /// {strong: fingerprint, weak: face or fingerprint}
  static Future<Json> bioAvailable() async => asJson(await _call('bioAvailable'));
  static Future<bool> bioAuth({bool weak = false}) async => await _ch.invokeMethod<bool>('bioAuth', {'weak': weak}) ?? false;
  static Future<List<String>> btTrusted(List<String> addresses) async =>
      ((await _call<List>('btTrusted', {'addresses': addresses})) ?? const []).cast<String>();
  static Future<void> setTouchFilter(bool on) => _call('setTouchFilter', {'on': on});
  static Future<void> setWindowSecurity({required bool shots, required bool recents}) =>
      _call('setWindowSecurity', {'shots': shots, 'recents': recents});
  static Future<Json> phoneSafety() async => asJson(await _call('phoneSafety'));
  static Future<Json> permissionAudit({bool system = false}) async => asJson(await _call('permissionAudit', {'system': system}));
  static Future<Json> vaultStatus() async => asJson(await _call('vaultStatus'));
  static Future<void> copySecret(String text) => _call('copySecret', {'text': text});
  static Future<void> eraseAll() => _call('eraseAll');

  // Backup
  /// Encrypted backup saved to Download/Satas. {name, uri, prefs, files, bytes}
  static Future<Json> backupExport(String password) async => asJson(await _call('backupExport', {'password': password}));
  /// Lets you choose a backup file; returns its content Uri or null.
  static Future<String?> pickBackup() => _call<String>('pickBackup');
  /// {prefs, files, created}. Throws with a readable message on a wrong password.
  static Future<Json> backupRestore(String uri, String password) async => asJson(await _call('backupRestore', {'uri': uri, 'password': password}));
  static Future<void> restartApp() => _call('restartApp');
  static Future<void> openSecuritySettings(String which) => _call('openSecuritySettings', {'which': which});

  // Live + history
  static Future<Json> live() async => asJson(await _call('live'));
  static Future<List<String>> history(int daysAgo) async =>
      List<String>.from(await _call<List>('history', {'daysAgo': daysAgo}) ?? const []);
  static Future<List<Json>> events(int daysAgo) async => asJsonList(await _call('events', {'daysAgo': daysAgo}));

  // Usage access
  static Future<bool> hasUsageAccess() async => await _call<bool>('hasUsageAccess') ?? false;
  static Future<void> openUsageAccess() => _call('openUsageAccess');
  static Future<Json> dataUsage(String period) async => asJson(await _call('dataUsage', {'period': period}));
  static Future<Json> screenActivity(int daysAgo) async => asJson(await _call('screenActivity', {'daysAgo': daysAgo}));
  static Future<List<Json>> usageTrend(int days) async => asJsonList(await _call('usageTrend', {'days': days}));
  static Future<List<Json>> chargeCalendar(int days) async => asJsonList(await _call('chargeCalendar', {'days': days}));
  static Future<List<Json>> eventsRange(int days, [List<String>? types]) async =>
      asJsonList(await _call('eventsRange', {'days': days, 'types': types}));
  static Future<Json> batteryHealth() async => asJson(await _call('batteryHealth'));
  static Future<Json> musicReport(int days) async => asJson(await _call('musicReport', {'days': days}));
  static Future<Json> batteryStats() async => asJson(await _call('batteryStats'));
  static Future<List<Json>> dataHistory(int days) async => asJsonList(await _call('dataHistory', {'days': days}));
  static Future<List<Json>> storageVolumes() async => asJsonList(await _call('storageVolumes'));
  static Future<List<Json>> appSizes() async => asJsonList(await _call('appSizes'));
  static Future<Json> recentApps(int minutes) async => asJson(await _call('recentApps', {'minutes': minutes}));
  static Future<bool> allFilesAccess() async => await _call<bool>('allFilesAccess') ?? false;
  static Future<void> openAllFilesAccess() => _call('openAllFilesAccess');
  static Future<void> mediaScan(List<String> paths) => _call('mediaScan', {'paths': paths});
  static Future<bool> deviceAuth(String title) async => await _call<bool>('deviceAuth', {'title': title}) ?? false;
  static Future<List<Json>> musicSongs() async => asJsonList(await _call('musicSongs'));
  static Future<void> musicPlay(List<Json> items, int index, {bool shuffle = false}) => _call('musicPlay', {'items': items, 'index': index, 'shuffle': shuffle});
  static Future<void> musicCmd(String cmd, [int v = 0]) => _call('musicCmd', {'cmd': cmd, 'v': v});
  static Future<List<Json>> ytmSearch(String q) async => asJsonList(await _call('ytmSearch', {'q': q}));
  static Future<List<Json>> ytmRadio(String id) async => asJsonList(await _call('ytmRadio', {'id': id}));
  static Future<List<Json>> ytmPlaylist(String url) async => asJsonList(await _call('ytmPlaylist', {'url': url}));
  static Future<void> ytmAddNext(List<Json> items, {bool end = false}) => _call('ytmAddNext', {'items': items, 'end': end});
  static Future<Json> ytmHome([String? params]) async => asJson(await _call('ytmHome', {'params': params}));
  static Future<Json> ytmPage(String id, [String params = '']) async => asJson(await _call('ytmPage', {'id': id, 'params': params}));
  static Future<Json> ytmBrowse(String id) async => asJson(await _call('ytmBrowse', {'id': id}));
  static Future<List<Json>> ytmQuick() async => asJsonList(await _call('ytmQuick'));
  static Future<Json> ytmHistory() async => asJson(await _call('ytmHistory'));
  static Future<void> ytmHistOn(bool on) => _call('ytmHistOn', {'on': on});
  static Future<void> ytmForget(List<String> ids, {bool likes = false}) => _call('ytmForget', {'ids': ids, 'likes': likes});
  static Future<void> ytmLike(Json item, bool on) => _call('ytmLike', {'item': item, 'on': on});
  static Future<List<Json>> musicQueue() async => asJsonList(await _call('musicQueue'));
  static Future<bool> musicDelete(List<String> uris) async => await _call<bool>('musicDelete', {'uris': uris}) ?? false;
  static Future<List<String>> ytmSuggest(String q) async => ((await _call<List>('ytmSuggest', {'q': q})) ?? const []).map((e) => '$e').toList();
  static Future<List<Json>> ytmSearchKind(String q, String kind) async => asJsonList(await _call('ytmSearchKind', {'q': q, 'kind': kind}));
  static Future<Json> ytmLyrics(String id) async => asJson(await _call('ytmLyrics', {'id': id}));
  static Future<List<String>> ytmSearches() async => ((await _call<List>('ytmSearches')) ?? const []).map((e) => '$e').toList();
  static Future<void> ytmForgetSearch([String? q]) => _call('ytmForgetSearch', {'q': q});
  static Future<bool> musicCanReadAll() async => await _call<bool>('musicCanReadAll') ?? false;
  static Future<void> musicAskRead() => _call('musicAskRead');
  static Future<bool> musicTrash(String uri) async => await _call<bool>('musicTrash', {'uri': uri}) ?? false;
  static Future<Json> musicState() async => asJson(await _call('musicState'));
  static Future<String> musicFollowList() async => await _call<String>('musicFollowList') ?? '[]';
  static Future<void> musicFollowAdd(String url, String name) => _call('musicFollowAdd', {'url': url, 'name': name});
  static Future<void> musicFollowRemove(String url) => _call('musicFollowRemove', {'url': url});
  static Future<int> musicSyncNow() async => await _call<int>('musicSyncNow') ?? 0;
  static Future<Json> appLockGet() async => asJson(await _call('appLockGet'));
  static Future<void> appLockSet(bool on, Map<String, String> apps) => _call('appLockSet', {'on': on, 'apps': apps});
  static Future<bool> play({String? path, String? uri}) async => await _call<bool>('play', {'path': path, 'uri': uri}) ?? false;
  static Future<bool> openFile(String path) async => await _call<bool>('openFile', {'path': path}) ?? false;
  static Future<void> openAppInfo(String pkg) => _call('openAppInfo', {'pkg': pkg});
  static Future<Json> wifiHistory() async => asJson(await _call('wifiHistory'));
  static Future<Json> tetherHistory([int days = 90]) async => asJson(await _call('tetherHistory', {'days': days}));
  static Future<Json> hotspotLive() async => asJson(await _call('hotspotLive'));
  static Future<List<Json>> btHistory() async => asJsonList(await _call('btHistory'));
  static Future<Json> appDetail(String pkg, [int days = 14]) async => asJson(await _call('appDetail', {'pkg': pkg, 'days': days}));
  static Future<Json> browserInfo() async => asJson(await _call('browserInfo'));
  static Future<String?> pickImage() => _call<String>('pickImage');
  static Future<bool> notifAccess() async => await _call<bool>('notifAccess') ?? false;
  static Future<void> openNotifAccess() => _call('openNotifAccess');

  /// Mobile data [download, upload] in bytes since [start].
  static Future<List<int>> mobileSince(DateTime start) async =>
      List<int>.from((await _call<List>('mobileSince', {'start': start.millisecondsSinceEpoch})) ?? const [0, 0]);

  // Background service + speed meter
  static Future<void> startMonitor() => _call('startMonitor');
  static Future<void> stopMonitor() => _call('stopMonitor');
  static Future<void> ensureService() => _call('ensureService');
  static Future<bool> monitorRunning() async => await _call<bool>('monitorRunning') ?? false;
  static Future<void> setMeter(bool on) => _call('setMeter', {'on': on});
  static Future<bool> meterOn() async => await _call<bool>('meterOn') ?? false;
  static Future<bool> ignoringBatteryOpt() async => await _call<bool>('ignoringBatteryOpt') ?? true;
  static Future<void> requestIgnoreBatteryOpt() => _call('requestIgnoreBatteryOpt');

  // Permissions & settings
  static Future<Map<String, bool>> permissionStatus() async =>
      Map<String, bool>.from(await _call<Map>('permissionStatus') ?? const {});
  static Future<bool> requestPermissions() async => await _call<bool>('requestPermissions') ?? false;
  static Future<bool> locationEnabled() async => await _call<bool>('locationEnabled') ?? true;
  static Future<void> openLocationSettings() => _call('openLocationSettings');
  static Future<void> openWifiSettings() => _call('openWifiSettings');
  static Future<void> openAppSettings() => _call('openAppSettings');

  // Network, Bluetooth, USB
  static Future<Json> wifiInfo() async => asJson(await _call('wifiInfo'));
  static Future<List<Json>> wifiScan({bool trigger = true}) async =>
      asJsonList(await _call('wifiScan', {'trigger': trigger}));
  static Future<Json> lanScan() async => asJson(await _call('lanScan'));
  static Future<Json> bluetooth() async => asJson(await _call('bluetooth'));
  static Future<Json> usbStatus() async => asJson(await _call('usbStatus'));

  // Misc
  static Future<String> deviceName() async => await _call<String>('deviceName') ?? 'Android';
  static Future<String> cacheDir() async => (await _call<String>('cacheDir'))!;
  static Future<Json> localSendIdentity() async => asJson(await _call('localSendIdentity'));
  static Future<String?> getPref(String key) => _call<String>('getPref', {'key': key});
  static Future<void> setPref(String key, String value) => _call('setPref', {'key': key, 'value': value});
  static Future<void> multicastLock(bool on) => _call('multicastLock', {'on': on});
  static Future<String> saveToDownloads(String path, String name, String mime) async =>
      (await _call<String>('saveToDownloads', {'path': path, 'name': name, 'mime': mime}))!;
  static Future<void> openUri(String uri) => _call('openUri', {'uri': uri});
  static Future<void> openDownloads() => _call('openDownloads');
  /// Opens a web link in the phone's browser. False if no app can open it.
  static Future<bool> openLink(String url) async => await _call<bool>('openLink', {'url': url}) ?? false;
  /// Lets you choose a file; returns its content Uri or null.
  static Future<String?> pickFile([List<String>? mimes]) => _call<String>('pickFile', {'mimes': mimes});
  /// Reads a chosen file as text (up to 20 MB).
  static Future<String> readUriText(String uri) async => (await _call<String>('readUriText', {'uri': uri}))!;

  // ---- downloader (yt-dlp on the phone)

  /// What yt-dlp knows about a link, as decoded JSON.
  static Future<Json> dlInfo(String url, {bool playlist = false, bool cookies = false}) async {
    final s = await _call<String>('dlInfo', {'url': url, 'playlist': playlist, 'cookies': cookies});
    return asJson(jsonDecode(s ?? '{}'));
  }

  /// The sign-in the Satas browser holds for a site; asked for only when "Use browser login" is on.
  static Future<String> webCookie(String url) async => await _call<String>('webCookie', {'url': url}) ?? '';

  static Future<void> dlStart({
    required String url,
    required String kind,
    String quality = 'best',
    String title = '',
    String? thumb,
    bool subs = false,
    bool cookies = false,
    String? name,
    Map<String, Object?>? opts,
  }) =>
      _call('dlStart', {
        'url': url,
        'kind': kind,
        'quality': quality,
        'title': title,
        'thumb': thumb,
        'subs': subs,
        'cookies': cookies,
        'name': name,
        'opts': jsonEncode(opts ?? const {}),
      });
  static Future<List<Json>> dlJobs() async => asJsonList(await _call('dlJobs'));
  static Future<void> dlCancel(String id) => _call('dlCancel', {'id': id});
  static Future<void> dlRetry(String id) => _call('dlRetry', {'id': id});
  static Future<void> dlPause(String id) => _call('dlPause', {'id': id});
  static Future<void> dlResume(String id) => _call('dlResume', {'id': id});
  static Future<void> dlClearDone() => _call('dlClearDone');
  static Future<List<Json>> dlHistory() async => asJsonList(jsonDecode(await _call<String>('dlHistory') ?? '[]'));
  static Future<bool> dlForget(String id, {bool delete = false}) async => await _call<bool>('dlForget', {'id': id, 'delete': delete}) ?? false;
  static Future<bool> dlExists(String uri) async => await _call<bool>('dlExists', {'uri': uri}) ?? false;
  static Future<String> dlVersion() async => await _call<String>('dlVersion') ?? '';
  static Future<String> dlUpdate() async => await _call<String>('dlUpdate') ?? '';
  static Future<void> clearBrowser() => _call('clearBrowser');
  static Future<bool> openMedia(String uri, String mime) async => await _call<bool>('openMedia', {'uri': uri, 'mime': mime}) ?? false;
  static Future<void> shareUri(String uri, String mime) => _call('shareUri', {'uri': uri, 'mime': mime});
  static Future<String?> takeShared() => _ch.invokeMethod<String>('takeShared');
  static Future<String?> takeOpen() => _ch.invokeMethod<String>('takeOpen');
  // share popup (ShareActivity)
  static Future<void> nativeToast(String text) => _call('nativeToast', {'text': text});
  static Future<void> closePopup() => _call('closePopup');
  static Future<void> openSatasDownloads() => _call('openSatasDownloads');
  static Future<void> reelBubbleReset() => _call('reelBubbleReset');

  /// Calls from the Android side (a link shared to Satas, a notification tap).
  static void listen(void Function(String method, Object? arg) on) {
    _ch.setMethodCallHandler((c) async => on(c.method, c.arguments));
  }

  // ---- reels counter

  static Future<Json> reelData() async => asJson(await _call('reelData'));
  static Future<void> reelReload() => _call('reelReload');
  static Future<void> reelLock(int minutes) => _call('reelLock', {'minutes': minutes});
  static Future<void> reelEndLock() => _call('reelEndLock');
  static Future<void> openReelSettings() => _call('openReelSettings');
  static Future<bool> askSteps() async => await _ch.invokeMethod<bool>('askSteps') ?? false;
}
