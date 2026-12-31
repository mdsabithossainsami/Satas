package com.satas.phone

import android.Manifest
import android.content.ContentValues
import android.content.Intent
import android.content.pm.PackageManager
import android.location.LocationManager
import android.net.Uri
import android.net.wifi.WifiManager
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.provider.MediaStore
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors

/** Bridge: the Flutter (Dart) screens ask for data here by name. */
class MainActivity : FlutterActivity() {
    private val bg = Executors.newCachedThreadPool()
    private val main = Handler(Looper.getMainLooper())
    private var permResult: MethodChannel.Result? = null
    private var multicastLock: WifiManager.MulticastLock? = null
    private var pickResult: MethodChannel.Result? = null
    private val more by lazy { Bridge2(this) }
    private val tools by lazy { Bridge3(this) }
    private var boxShown = false // the Secure Folder is never in screenshots or the app switcher

    override fun onStart() { super.onStart(); more.onStart() }
    override fun onStop() { more.onStop(); super.onStop() }

    /** Runs slow work off the main thread and replies on it. */
    private fun async(result: MethodChannel.Result, block: () -> Any?) {
        bg.execute {
            try {
                val v = block()
                main.post { result.success(v) }
            } catch (e: Throwable) {
                main.post { result.error("ERR", e.message ?: e.toString(), null) }
            }
        }
    }

    private fun wantedPermissions(): List<String> {
        val l = ArrayList<String>()
        l.add(Manifest.permission.ACCESS_FINE_LOCATION)
        if (Build.VERSION.SDK_INT >= 33) {
            l.add(Manifest.permission.POST_NOTIFICATIONS)
            l.add(Manifest.permission.NEARBY_WIFI_DEVICES)
        }
        if (Build.VERSION.SDK_INT >= 31) l.add(Manifest.permission.BLUETOOTH_CONNECT)
        return l
    }

    private fun granted(p: String) = checkSelfPermission(p) == PackageManager.PERMISSION_GRANTED

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val ch = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "phone_stats")
        channel = ch
        ch.setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "live" -> async(result) { StatsReader.live(this) }
                    "history" -> async(result) { HistoryStore.read(this, call.argument<Int>("daysAgo") ?: 0) }
                    "events" -> async(result) { HistoryStore.events(this, call.argument<Int>("daysAgo") ?: 0) }
                    "hasUsageAccess" -> result.success(DataUsage.hasAccess(this))
                    "openUsageAccess" -> {
                        startActivity(Intent(Settings.ACTION_USAGE_ACCESS_SETTINGS))
                        result.success(null)
                    }
                    "dataUsage" -> async(result) { DataUsage.query(this, call.argument<String>("period") ?: "today") }
                    "screenActivity" -> async(result) { ScreenActivity.summary(this, call.argument<Int>("daysAgo") ?: 0) }
                    "usageTrend" -> async(result) {
                        val d = call.argument<Int>("days") ?: 14
                        ScreenActivity.trend(this, if (d < 0) Extras.allDays(this) else d)
                    }
                    "wifiHistory" -> async(result) { WifiHistory.read(this) }
                    "tetherHistory" -> async(result) { TetherHistory.read(this, call.argument<Int>("days") ?: 90) }
                    "hotspotLive" -> async(result) { Hotspot.live(this) }
                    "btHistory" -> async(result) { BtHistory.read(this) }
                    "appDetail" -> async(result) { Extras.appDetail(this, call.argument<String>("pkg") ?: "", call.argument<Int>("days") ?: 14) }
                    "browserInfo" -> {
                        val ua = try { android.webkit.WebSettings.getDefaultUserAgent(this) } catch (_: Exception) { System.getProperty("http.agent") ?: "" }
                        async(result) { Extras.browserInfo(this, ua) }
                    }
                    "pickImage" -> {
                        pickResult = result
                        val i = if (Build.VERSION.SDK_INT >= 33) Intent(MediaStore.ACTION_PICK_IMAGES)
                        else Intent(Intent.ACTION_GET_CONTENT).setType("image/*").addCategory(Intent.CATEGORY_OPENABLE)
                        try { startActivityForResult(i, 77) } catch (e: Exception) { pickResult = null; result.error("ERR", e.message, null) }
                    }
                    "chargeCalendar" -> async(result) { HistoryStore.calendar(this, call.argument<Int>("days") ?: 42) }
                    "eventsRange" -> async(result) {
                        HistoryStore.eventsRange(this, call.argument<Int>("days") ?: 30, call.argument<List<String>>("types")?.toSet())
                    }
                    "batteryHealth" -> async(result) { StatsReader.batteryHealth(this) }
                    "musicReport" -> async(result) { MusicReport.build(this, call.argument<Int>("days") ?: 1) }
                    "batteryStats" -> async(result) { BatteryTracker.stats(this) }
                    "dataHistory" -> async(result) { DataUsage.dailyHistory(this, call.argument<Int>("days") ?: 183) }
                    "storageVolumes" -> async(result) { StorageInfo.volumes(this) }
                    "appSizes" -> async(result) { StorageInfo.appSizes(this) }
                    "recentApps" -> async(result) { StorageInfo.recentApps(this, call.argument<Int>("minutes") ?: 60) }
                    "allFilesAccess" -> result.success(StorageInfo.allFilesAccess())
                    "openAllFilesAccess" -> {
                        StorageInfo.openAllFilesAccess(this)
                        result.success(null)
                    }
                    "mediaScan" -> {
                        StorageInfo.mediaScan(this, call.argument<List<String>>("paths") ?: emptyList())
                        result.success(null)
                    }
                    "appLockGet" -> Thread {
                        val c = AppLock.cfg(this)
                        val apps = c.optJSONObject("apps")
                        val r = mapOf(
                            "on" to c.optBoolean("on"),
                            "apps" to (apps?.keys()?.asSequence()?.associateWith { apps.optString(it) } ?: emptyMap<String, String>()),
                            "watcher" to Reels.isOn(this),
                            "all" to AppLock.launchable(this),
                        )
                        runOnUiThread { result.success(r) }
                    }.start()
                    "appLockSet" -> {
                        @Suppress("UNCHECKED_CAST")
                        AppLock.save(this, call.argument<Boolean>("on") == true, (call.argument<Map<String, String>>("apps") ?: emptyMap()))
                        ReelWatch.instance?.watchPkgs()
                        result.success(null)
                    }
                    "deviceAuth" -> deviceAuth(result, call.argument<String>("title") ?: "Unlock")
                    "musicSongs" -> async(result) { MusicCore.songs(this) }
                    "musicPlay" -> {
                        @Suppress("UNCHECKED_CAST")
                        MusicCore.play(this, call.argument<List<Map<String, Any?>>>("items") ?: emptyList(), call.argument<Int>("index") ?: 0, call.argument<Boolean>("shuffle") == true)
                        result.success(null)
                    }
                    "musicCmd" -> { MusicCore.cmd(this, call.argument<String>("cmd") ?: "", (call.argument<Number>("v") ?: 0).toLong()); result.success(null) }
                    "musicState" -> result.success(MusicCore.state())
                    "ytmSearch" -> async(result) { YtMusic.search(this, call.argument<String>("q") ?: "") }
                    "ytmRadio" -> async(result) { YtMusic.radio(this, call.argument<String>("id") ?: "") }
                    "ytmPlaylist" -> async(result) { YtMusic.playlist(this, call.argument<String>("url") ?: "") }
                    "ytmHome" -> async(result) { YtMusic.home(call.argument<String>("params")) }
                    "ytmPage" -> async(result) { YtMusic.page(call.argument<String>("id") ?: "", call.argument<String>("params")) }
                    "ytmBrowse" -> async(result) { YtMusic.browse(call.argument<String>("id") ?: "") }
                    "ytmQuick" -> async(result) { YtMusic.quickPicks(this) }
                    "ytmHistory" -> async(result) { mapOf("on" to YtMusic.histOn(this), "items" to YtMusic.history(this), "likes" to YtMusic.likes(this)) }
                    "ytmHistOn" -> { YtMusic.setHistOn(this, call.argument<Boolean>("on") == true); result.success(null) }
                    "ytmForget" -> async(result) { YtMusic.remove(this, if (call.argument<Boolean>("likes") == true) "music_likes" else "music_hist", call.argument<List<String>>("ids") ?: emptyList()); null }
                    "ytmLike" -> async(result) {
                        @Suppress("UNCHECKED_CAST")
                        YtMusic.like(this, call.argument<Map<String, Any?>>("item") ?: emptyMap(), call.argument<Boolean>("on") == true); null
                    }
                    "musicCanReadAll" -> result.success(MusicCore.canReadAll(this))
                    "musicAskRead" -> {
                        requestPermissions(arrayOf(if (android.os.Build.VERSION.SDK_INT >= 33) "android.permission.READ_MEDIA_AUDIO" else "android.permission.READ_EXTERNAL_STORAGE"), 4421)
                        result.success(null)
                    }
                    "ytmSuggest" -> async(result) { try { YtMusic.suggest(call.argument<String>("q") ?: "") } catch (_: Exception) { emptyList<String>() } }
                    "ytmSearchKind" -> async(result) {
                        val q = call.argument<String>("q") ?: ""
                        YtMusic.searched(this, q)
                        YtMusic.searchKind(this, q, call.argument<String>("kind") ?: "songs")
                    }
                    "ytmLyrics" -> async(result) { try { YtMusic.lyrics(call.argument<String>("id") ?: "") } catch (_: Exception) { mapOf("text" to "") } }
                    "ytmSearches" -> result.success(YtMusic.searches(this))
                    "ytmForgetSearch" -> { YtMusic.forgetSearch(this, call.argument<String>("q")); result.success(null) }
                    "musicTrash" -> {
                        val uri = android.net.Uri.parse(call.argument<String>("uri") ?: "")
                        if (android.os.Build.VERSION.SDK_INT < 30) { result.success(false) }
                        else {
                            val done = try {
                                contentResolver.update(uri, android.content.ContentValues().apply { put(android.provider.MediaStore.MediaColumns.IS_TRASHED, 1) }, null, null) > 0
                            } catch (_: Exception) { false }
                            if (done) result.success(true)
                            else try {
                                pickResult = result
                                @Suppress("DEPRECATION")
                                startIntentSenderForResult(android.provider.MediaStore.createTrashRequest(contentResolver, listOf(uri), true).intentSender, 79, null, 0, 0, 0)
                            } catch (_: Exception) { pickResult = null; result.success(false) }
                        }
                    }
                    "musicQueue" -> result.success(MusicCore.queue())
                    "musicDelete" -> {
                        val left = MusicCore.delete(this, call.argument<List<String>>("uris") ?: emptyList())
                        if (left.isEmpty() || android.os.Build.VERSION.SDK_INT < 30) result.success(left.isEmpty())
                        else try {
                            pickResult = result
                            @Suppress("DEPRECATION")
                            startIntentSenderForResult(android.provider.MediaStore.createDeleteRequest(contentResolver, left.map { android.net.Uri.parse(it) }).intentSender, 79, null, 0, 0, 0)
                        } catch (e: Exception) { pickResult = null; result.success(false) }
                    }
                    "ytmAddNext" -> {
                        @Suppress("UNCHECKED_CAST")
                        MusicCore.addNext(call.argument<List<Map<String, Any?>>>("items") ?: emptyList(), call.argument<Boolean>("end") == true)
                        result.success(null)
                    }
                    "musicFollowList" -> result.success(MusicSync.list(this).toString())
                    "musicFollowAdd" -> { MusicSync.add(this, call.argument<String>("url") ?: "", call.argument<String>("name") ?: ""); result.success(null) }
                    "musicFollowRemove" -> { MusicSync.remove(this, call.argument<String>("url") ?: ""); result.success(null) }
                    "musicSyncNow" -> async(result) { MusicSync.run(this) }
                    "play" -> {
                        try {
                            val i = Intent(this, PlayerActivity::class.java)
                            PlayerActivity.boxId = null
                            PlayerActivity.ownPath = call.argument<String>("path")
                            call.argument<String>("uri")?.let { i.data = android.net.Uri.parse(it); i.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION) }
                            startActivity(i)
                            result.success(true)
                        } catch (_: Exception) { result.success(false) }
                    }
                    "openFile" -> {
                        try {
                            val file = File(call.argument<String>("path")!!)
                            val uri = androidx.core.content.FileProvider.getUriForFile(this, "$packageName.files", file)
                            val mime = android.webkit.MimeTypeMap.getSingleton()
                                .getMimeTypeFromExtension(file.extension.lowercase()) ?: "*/*"
                            startActivity(Intent.createChooser(
                                Intent(Intent.ACTION_VIEW).setDataAndType(uri, mime).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION), "Open with"))
                            result.success(true)
                        } catch (e: Exception) {
                            result.success(false)
                        }
                    }
                    "openAppInfo" -> {
                        startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:" + call.argument<String>("pkg"))))
                        result.success(null)
                    }
                    "notifAccess" -> result.success(NotifListener.enabled(this))
                    "openNotifAccess" -> {
                        startActivity(Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS))
                        result.success(null)
                    }
                    "mobileSince" -> async(result) {
                        val d = DataUsage.deviceTotals(this, call.argument<Number>("start")?.toLong() ?: 0L, System.currentTimeMillis())
                        listOf(d[2], d[3])
                    }

                    "startMonitor" -> {
                        Prefs.setRecording(this, true)
                        MonitorService.start(this)
                        result.success(null)
                    }
                    "stopMonitor" -> {
                        Prefs.setRecording(this, false)
                        if (Prefs.meterOn(this)) MonitorService.start(this)
                        else stopService(Intent(this, MonitorService::class.java))
                        result.success(null)
                    }
                    "ensureService" -> {
                        if (Prefs.recordingOn(this) || Prefs.meterOn(this)) MonitorService.start(this)
                        result.success(null)
                    }
                    "monitorRunning" -> result.success(MonitorService.running && Prefs.recordingOn(this))
                    "setMeter" -> {
                        val on = call.argument<Boolean>("on") ?: false
                        Prefs.setMeter(this, on)
                        if (on || Prefs.recordingOn(this)) MonitorService.start(this)
                        else stopService(Intent(this, MonitorService::class.java))
                        result.success(null)
                    }
                    "meterOn" -> result.success(Prefs.meterOn(this))
                    "ignoringBatteryOpt" -> {
                        val pm = getSystemService(POWER_SERVICE) as PowerManager
                        result.success(pm.isIgnoringBatteryOptimizations(packageName))
                    }
                    "requestIgnoreBatteryOpt" -> {
                        startActivity(
                            Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, Uri.parse("package:$packageName"))
                        )
                        result.success(null)
                    }

                    "permissionStatus" -> result.success(wantedPermissions().associateWith { granted(it) })
                    "requestPermissions" -> {
                        val missing = wantedPermissions().filter { !granted(it) }
                        if (missing.isEmpty()) result.success(true)
                        else {
                            permResult?.success(false)
                            permResult = result
                            requestPermissions(missing.toTypedArray(), 42)
                        }
                    }
                    "locationEnabled" -> {
                        val lm = getSystemService(LOCATION_SERVICE) as LocationManager
                        result.success(if (Build.VERSION.SDK_INT >= 28) lm.isLocationEnabled else true)
                    }
                    "openLocationSettings" -> {
                        startActivity(Intent(Settings.ACTION_LOCATION_SOURCE_SETTINGS))
                        result.success(null)
                    }
                    "openWifiSettings" -> {
                        startActivity(Intent(Settings.ACTION_WIFI_SETTINGS))
                        result.success(null)
                    }
                    "openAppSettings" -> {
                        startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$packageName")))
                        result.success(null)
                    }

                    "wifiInfo" -> async(result) { NetInfo.wifiInfo(this) }
                    "wifiScan" -> async(result) { NetInfo.scan(this, call.argument<Boolean>("trigger") ?: true) }
                    "lanScan" -> async(result) { NetInfo.lanScan(this) }
                    "bluetooth" -> async(result) { NetInfo.bluetooth(this) }
                    "usbStatus" -> async(result) { NetInfo.usbStatus(this) }

                    "deviceName" -> result.success("${Build.MANUFACTURER.replaceFirstChar { it.uppercase() }} ${Build.MODEL}")
                    "cacheDir" -> result.success(cacheDir.absolutePath)
                    "localSendIdentity" -> async(result) { CertGen.identity(this) }
                    // ---------- security ----------
                    "pinSet" -> async(result) { AppPin.set(this, call.argument<String>("pin") ?: ""); true }
                    "pinClear" -> { AppPin.clear(this); result.success(null) }
                    "pinHas" -> result.success(AppPin.has(this))
                    "pinCheck" -> async(result) { AppPin.check(this, call.argument<String>("pin") ?: "") }
                    "pinWait" -> result.success(AppPin.waitMs(this))
                    "bioAvailable" -> result.success(mapOf("strong" to bioAvailable(true), "weak" to bioAvailable(false)))
                    "bioAuth" -> bioAuth(result, call.argument<Boolean>("weak") ?: false)
                    "btTrusted" -> async(result) { trustedConnected(call.argument<List<String>>("addresses") ?: emptyList()) }
                    "setTouchFilter" -> {
                        // while the PIN pad shows, ignore taps that pass through another app's overlay (tapjacking)
                        window.decorView.filterTouchesWhenObscured = call.argument<Boolean>("on") ?: false
                        result.success(null)
                    }
                    "setWindowSecurity" -> {
                        getSharedPreferences("satas_lock", MODE_PRIVATE).edit()
                            .putBoolean("shots", call.argument<Boolean>("shots") ?: false)
                            .putBoolean("recents", call.argument<Boolean>("recents") ?: false).apply()
                        applyWindowSecurity()
                        result.success(null)
                    }
                    "phoneSafety" -> async(result) { PhoneSafety.check(this) }
                    "permissionAudit" -> async(result) { PhoneSafety.audit(this, call.argument<Boolean>("system") ?: false) }
                    "vaultStatus" -> async(result) {
                        Prefs.sealAll(this)
                        Vault.sealFiles(this)
                        val (sealed, plain) = Prefs.sealedCount(this)
                        val (fs, fp) = Vault.fileCounts(this)
                        mapOf("ready" to Vault.ready(), "hardware" to Vault.hardwareBacked(), "sealed" to sealed, "plain" to plain, "files" to fs, "plainFiles" to fp)
                    }
                    "copySecret" -> { SecretClip.copy(this, call.argument<String>("text") ?: ""); result.success(null) }
                    "eraseAll" -> { result.success(null); main.postDelayed({ Wipe.all(this) }, 300) }
                    "openSecuritySettings" -> {
                        val a = when (call.argument<String>("which")) {
                            "dev" -> Settings.ACTION_APPLICATION_DEVELOPMENT_SETTINGS
                            "lock" -> Settings.ACTION_SECURITY_SETTINGS
                            "a11y" -> Settings.ACTION_ACCESSIBILITY_SETTINGS
                            "update" -> "android.settings.SYSTEM_UPDATE_SETTINGS"
                            "keyboard" -> Settings.ACTION_INPUT_METHOD_SETTINGS
                            "dns" -> Settings.ACTION_WIRELESS_SETTINGS
                            "vpn" -> Settings.ACTION_VPN_SETTINGS
                            "notif" -> Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS
                            "install" -> Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES
                            "admin" -> "android.settings.DEVICE_ADMIN_SETTINGS"
                            else -> Settings.ACTION_SECURITY_SETTINGS
                        }
                        try { startActivity(Intent(a)) } catch (_: Exception) { try { startActivity(Intent(Settings.ACTION_SETTINGS)) } catch (_: Exception) {} }
                        result.success(null)
                    }

                    "getPref" -> result.success(Prefs.get(this, call.argument<String>("key") ?: ""))
                    "setPref" -> {
                        Prefs.put(this, call.argument<String>("key") ?: "", call.argument<String>("value") ?: "")
                        result.success(null)
                    }
                    "multicastLock" -> {
                        val on = call.argument<Boolean>("on") ?: false
                        val wm = applicationContext.getSystemService(WIFI_SERVICE) as WifiManager
                        if (on && multicastLock == null) {
                            multicastLock = wm.createMulticastLock("localsend").apply { setReferenceCounted(false); acquire() }
                        } else if (!on) {
                            multicastLock?.release(); multicastLock = null
                        }
                        result.success(null)
                    }
                    "saveToDownloads" -> async(result) {
                        saveToDownloads(
                            call.argument<String>("path")!!, call.argument<String>("name")!!,
                            call.argument<String>("mime") ?: "application/octet-stream"
                        )
                    }
                    "openUri" -> {
                        val uri = Uri.parse(call.argument<String>("uri"))
                        val i = Intent(Intent.ACTION_VIEW).setDataAndType(uri, contentResolver.getType(uri) ?: "*/*")
                            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
                        try { startActivity(Intent.createChooser(i, "Open with")) } catch (_: Exception) {}
                        result.success(null)
                    }
                    "backupExport" -> async(result) {
                        val r = Backup.export(this, call.argument<String>("password") ?: "")
                        val tmp = File(r["path"] as String)
                        val day = java.text.SimpleDateFormat("yyyy-MM-dd_HHmm", java.util.Locale.US).format(java.util.Date())
                        val name = "Satas-backup-$day.satasbak"
                        try {
                            r + mapOf("uri" to saveToDownloads(tmp.path, name, "application/octet-stream"), "name" to name)
                        } finally {
                            tmp.delete()
                        }
                    }
                    // ---- downloader
                    "dlInfo" -> {
                        val url = call.argument<String>("url") ?: ""
                        val cookie = if (call.argument<Boolean>("cookies") == true) browserCookie(url) else null
                        async(result) { Dl.info(this, url, call.argument<Boolean>("playlist") == true, cookie) }
                    }
                    "webCookie" -> result.success(browserCookie(call.argument<String>("url") ?: "") ?: "")
                    "dlStart" -> {
                        val url = call.argument<String>("url") ?: ""
                        val cookie = if (call.argument<Boolean>("cookies") == true) browserCookie(url) else null
                        @Suppress("UNCHECKED_CAST")
                        Dl.add(this, Dl.jobFrom(call.arguments as Map<String, Any?>, cookie))
                        result.success(null)
                    }
                    "dlJobs" -> { Dl.restore(this); result.success(Dl.list()) }
                    "dlPause" -> { Dl.pause(call.argument<String>("id") ?: ""); result.success(null) }
                    "dlResume" -> { Dl.resume(this, call.argument<String>("id") ?: ""); result.success(null) }
                    "dlCancel" -> { Dl.cancel(call.argument<String>("id") ?: ""); result.success(null) }
                    "dlRetry" -> { Dl.retry(this, call.argument<String>("id") ?: ""); result.success(null) }
                    "dlClearDone" -> { Dl.clearDone(); result.success(null) }
                    "dlHistory" -> async(result) { Dl.History.read(this).toString() }
                    "dlForget" -> async(result) { Dl.History.remove(this, call.argument<String>("id") ?: "", call.argument<Boolean>("delete") == true) }
                    "dlExists" -> async(result) { Dl.History.exists(this, call.argument<String>("uri") ?: "") }
                    "dlVersion" -> async(result) { Dl.version(this) }
                    "dlUpdate" -> async(result) { Dl.update(this) }
                    "clearBrowser" -> {
                        android.webkit.CookieManager.getInstance().removeAllCookies(null)
                        android.webkit.WebStorage.getInstance().deleteAllData()
                        result.success(null)
                    }
                    "openMedia" -> {
                        val ok = try {
                            startActivity(Intent(Intent.ACTION_VIEW).setDataAndType(Uri.parse(call.argument<String>("uri")), call.argument<String>("mime") ?: "*/*")
                                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK))
                            true
                        } catch (_: Exception) { false }
                        result.success(ok)
                    }
                    "shareUri" -> {
                        val i = Intent(Intent.ACTION_SEND).setType(call.argument<String>("mime") ?: "*/*")
                            .putExtra(Intent.EXTRA_STREAM, Uri.parse(call.argument<String>("uri")))
                            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                        startActivity(Intent.createChooser(i, "Share"))
                        result.success(null)
                    }
                    "takeShared" -> { result.success(pendingShared); pendingShared = null }
                    "takeOpen" -> { result.success(pendingOpen); pendingOpen = null }
                    // ---- reels
                    "reelData" -> async(result) { Reels.snapshot(this) }
                    "reelReload" -> {
                        Reels.load(this); Reels.reloadCfg(this)
                        try { ReelWidget.updateAll(this) } catch (_: Exception) {}
                        ReelWatch.instance?.onCfgChanged()
                        result.success(null)
                    }
                    "reelBubbleReset" -> { Reels.load(this); ReelWatch.instance?.resetBubble() ?: run { Reels.state.remove("bubbleSide"); Reels.state.remove("bubbleY"); Reels.saveNow() }; result.success(null) }
                    "reelLock" -> { Reels.load(this); Reels.lockFor(call.argument<Int>("minutes") ?: 60); result.success(null) }
                    "reelEndLock" -> { Reels.load(this); Reels.endLock(); result.success(null) }
                    "openReelSettings" -> {
                        startActivity(Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS))
                        result.success(null)
                    }
                    "askSteps" -> {
                        if (Build.VERSION.SDK_INT < 29 || granted(Manifest.permission.ACTIVITY_RECOGNITION)) result.success(true)
                        else {
                            permResult?.success(false)
                            permResult = result
                            requestPermissions(arrayOf(Manifest.permission.ACTIVITY_RECOGNITION), 42)
                        }
                    }
                    "openLink" -> {
                        val ok = try {
                            startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(call.argument<String>("url"))).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                            true
                        } catch (_: Exception) { false }
                        result.success(ok)
                    }
                    "pickFile" -> {
                        pickResult = result
                        val i = Intent(Intent.ACTION_OPEN_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE).setType("*/*")
                        call.argument<List<String>>("mimes")?.let { i.putExtra(Intent.EXTRA_MIME_TYPES, it.toTypedArray()) }
                        try { startActivityForResult(i, 78) } catch (e: Exception) { pickResult = null; result.error("ERR", e.message, null) }
                    }
                    "readUriText" -> async(result) {
                        contentResolver.openInputStream(Uri.parse(call.argument<String>("uri")))!!.use { s ->
                            val out = java.io.ByteArrayOutputStream()
                            val buf = ByteArray(64 * 1024)
                            while (true) {
                                val n = s.read(buf)
                                if (n < 0) break
                                out.write(buf, 0, n)
                                if (out.size() > 20 * 1024 * 1024) throw IllegalStateException("The file is too big (over 20 MB)")
                            }
                            String(out.toByteArray(), Charsets.UTF_8)
                        }
                    }
                    "pickBackup" -> {
                        pickResult = result
                        val i = Intent(Intent.ACTION_OPEN_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE).setType("*/*")
                        try { startActivityForResult(i, 78) } catch (e: Exception) { pickResult = null; result.error("ERR", e.message, null) }
                    }
                    "backupRestore" -> async(result) {
                        Backup.restore(this, Uri.parse(call.argument<String>("uri")), call.argument<String>("password") ?: "")
                    }
                    "restartApp" -> {
                        result.success(null)
                        main.postDelayed({
                            val launch = packageManager.getLaunchIntentForPackage(packageName)
                            if (launch?.component != null) startActivity(Intent.makeRestartActivityTask(launch.component))
                            Runtime.getRuntime().exit(0)
                        }, 250)
                    }
                    "openDownloads" -> {
                        try { startActivity(Intent(android.app.DownloadManager.ACTION_VIEW_DOWNLOADS)) } catch (_: Exception) {}
                        result.success(null)
                    }
                    "boxScreen" -> { boxShown = call.argument<Boolean>("on") == true; applyWindowSecurity(); result.success(null) }
                    else -> if (!more.handle(call, result) && !tools.handle(call, result)) result.notImplemented()
                }
            } catch (e: Exception) {
                result.error("ERR", e.message, null)
            }
        }
    }

    /** Copies a received file into Download/PhoneStats so it shows in Files/Gallery. Returns its content Uri. */
    private fun saveToDownloads(path: String, name: String, mime: String): String {
        val src = File(path)
        if (Build.VERSION.SDK_INT >= 29) {
            val values = ContentValues().apply {
                put(MediaStore.Downloads.DISPLAY_NAME, name)
                put(MediaStore.Downloads.MIME_TYPE, mime)
                put(MediaStore.Downloads.RELATIVE_PATH, Environment.DIRECTORY_DOWNLOADS + "/Satas")
                put(MediaStore.Downloads.IS_PENDING, 1)
            }
            val uri = contentResolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
                ?: throw IllegalStateException("Could not create file in Downloads")
            contentResolver.openOutputStream(uri)!!.use { out -> src.inputStream().use { it.copyTo(out, 1 shl 16) } }
            values.clear()
            values.put(MediaStore.Downloads.IS_PENDING, 0)
            contentResolver.update(uri, values, null, null)
            return uri.toString()
        }
        val dir = File(getExternalFilesDir(Environment.DIRECTORY_DOWNLOADS), "Satas").apply { mkdirs() }
        val dest = File(dir, name)
        src.copyTo(dest, overwrite = true)
        return Uri.fromFile(dest).toString()
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == 42) {
            permResult?.success(grantResults.all { it == PackageManager.PERMISSION_GRANTED })
            permResult = null
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (more.onResult(requestCode, resultCode, data) || tools.onResult(requestCode, resultCode, data)) return
        if (requestCode == 79) {
            val r = pickResult ?: return
            pickResult = null
            r.success(resultCode == RESULT_OK)
            return
        }
        if (requestCode == 78) {
            val r = pickResult ?: return
            pickResult = null
            r.success(if (resultCode == RESULT_OK) data?.data?.toString() else null)
            return
        }
        if (requestCode != 77) return
        val r = pickResult ?: return
        pickResult = null
        val uri = data?.data
        if (resultCode != RESULT_OK || uri == null) { r.success(null); return }
        bg.execute {
            try {
                val path = saveSquarePhoto(uri)
                main.post { r.success(path) }
            } catch (e: Exception) {
                main.post { r.error("ERR", e.message, null) }
            }
        }
    }

    /** Profile photo: rotated upright, cropped square, 512 px, saved privately. */
    private fun saveSquarePhoto(uri: Uri): String {
        val bounds = android.graphics.BitmapFactory.Options().apply { inJustDecodeBounds = true }
        contentResolver.openInputStream(uri)!!.use { android.graphics.BitmapFactory.decodeStream(it, null, bounds) }
        var sample = 1
        while (minOf(bounds.outWidth, bounds.outHeight) / (sample * 2) >= 512) sample *= 2
        val bmp = contentResolver.openInputStream(uri)!!.use {
            android.graphics.BitmapFactory.decodeStream(it, null, android.graphics.BitmapFactory.Options().apply { inSampleSize = sample })
        } ?: throw IllegalStateException("Not an image")
        val rot = try {
            contentResolver.openInputStream(uri)!!.use {
                when (android.media.ExifInterface(it).getAttributeInt(android.media.ExifInterface.TAG_ORIENTATION, 1)) {
                    6 -> 90f; 3 -> 180f; 8 -> 270f; else -> 0f
                }
            }
        } catch (_: Exception) { 0f }
        val side = minOf(bmp.width, bmp.height)
        val m = android.graphics.Matrix().apply { postRotate(rot); val s = 512f / side; postScale(s, s) }
        val sq = android.graphics.Bitmap.createBitmap(bmp, (bmp.width - side) / 2, (bmp.height - side) / 2, side, side, m, true)
        File(filesDir, "profile").mkdirs()
        File(filesDir, "profile").listFiles()?.forEach { it.delete() }
        val f = File(File(filesDir, "profile"), "dp_${System.currentTimeMillis()}.jpg")
        f.outputStream().use { sq.compress(android.graphics.Bitmap.CompressFormat.JPEG, 90, it) }
        return f.absolutePath
    }

    override fun onCreate(savedInstanceState: android.os.Bundle?) {
        super.onCreate(savedInstanceState)
        applyWindowSecurity()
        takeIntent(intent, live = false)
    }

    private var pendingShared: String? = null
    private var pendingOpen: String? = null
    private var channel: MethodChannel? = null

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        takeIntent(intent, live = true)
    }

    /** A link shared to Satas, or a notification asking to open a screen. */
    /** live = the app was already running (onNewIntent); at start-up Dart asks with takeShared/takeOpen instead. */
    private fun takeIntent(i: Intent?, live: Boolean) {
        if (i == null) return
        if (i.action == Intent.ACTION_SEND && i.type?.startsWith("text/") == true) {
            val t = i.getStringExtra(Intent.EXTRA_TEXT) ?: return
            if (live && channel != null) channel?.invokeMethod("shared", t) else pendingShared = t
            i.removeExtra(Intent.EXTRA_TEXT)
        }
        i.getStringExtra("open")?.let {
            if (live && channel != null) channel?.invokeMethod("open", it) else pendingOpen = it
            i.removeExtra("open")
        }
    }

    /** Cookies the Satas browser holds for this site (only sent when the user turns on "Use browser login"). */
    private fun browserCookie(url: String): String? = try { android.webkit.CookieManager.getInstance().getCookie(url) } catch (_: Exception) { null }

    /** "Block screenshots" sets FLAG_SECURE; "Hide in recent apps" blanks the preview in the app switcher. */
    private fun applyWindowSecurity() {
        val sp = getSharedPreferences("satas_lock", MODE_PRIVATE)
        val shots = sp.getBoolean("shots", false)
        val recents = sp.getBoolean("recents", true)
        if (shots || boxShown) window.addFlags(android.view.WindowManager.LayoutParams.FLAG_SECURE)
        else window.clearFlags(android.view.WindowManager.LayoutParams.FLAG_SECURE)
        if (Build.VERSION.SDK_INT >= 33) setRecentsScreenshotEnabled(!recents && !shots)
        if (Build.VERSION.SDK_INT >= 31) window.setHideOverlayWindows(boxShown) // no other app can draw over the Secure Folder
    }

    /** strong = fingerprint (Class 3); weak also counts face unlock (Class 2). */
    private fun bioAvailable(strong: Boolean): Boolean {
        if (Build.VERSION.SDK_INT < 28) return false
        return if (Build.VERSION.SDK_INT >= 30) {
            val bm = getSystemService(android.hardware.biometrics.BiometricManager::class.java)
            val a = if (strong) android.hardware.biometrics.BiometricManager.Authenticators.BIOMETRIC_STRONG
                else android.hardware.biometrics.BiometricManager.Authenticators.BIOMETRIC_WEAK
            bm?.canAuthenticate(a) == android.hardware.biometrics.BiometricManager.BIOMETRIC_SUCCESS
        } else if (Build.VERSION.SDK_INT == 29) {
            @Suppress("DEPRECATION")
            getSystemService(android.hardware.biometrics.BiometricManager::class.java)?.canAuthenticate() ==
                android.hardware.biometrics.BiometricManager.BIOMETRIC_SUCCESS
        } else {
            packageManager.hasSystemFeature(PackageManager.FEATURE_FINGERPRINT)
        }
    }

    /** Fingerprint, face or the phone's own PIN/pattern. A phone with no screen lock at all just says yes. */
    private fun deviceAuth(result: MethodChannel.Result, title: String) {
        val km = getSystemService(android.app.KeyguardManager::class.java)
        if (Build.VERSION.SDK_INT < 30 || km?.isDeviceSecure != true) { result.success(true); return }
        var replied = false
        fun reply(v: Boolean) { if (!replied) { replied = true; result.success(v) } }
        try {
            android.hardware.biometrics.BiometricPrompt.Builder(this)
                .setTitle(title)
                .setAllowedAuthenticators(android.hardware.biometrics.BiometricManager.Authenticators.BIOMETRIC_WEAK or
                        android.hardware.biometrics.BiometricManager.Authenticators.DEVICE_CREDENTIAL)
                .build()
                .authenticate(android.os.CancellationSignal(), mainExecutor, object : android.hardware.biometrics.BiometricPrompt.AuthenticationCallback() {
                    override fun onAuthenticationSucceeded(r: android.hardware.biometrics.BiometricPrompt.AuthenticationResult?) = reply(true)
                    override fun onAuthenticationError(code: Int, msg: CharSequence?) = reply(false)
                })
        } catch (_: Exception) { reply(false) }
    }

    /** Fingerprint unlock with the phone's own system prompt. Replies true only on a real match. */
    private fun bioAuth(result: MethodChannel.Result, weak: Boolean) {
        if (Build.VERSION.SDK_INT < 28) { result.success(false); return }
        var replied = false
        fun reply(v: Boolean) { if (!replied) { replied = true; result.success(v) } }
        try {
            val b = android.hardware.biometrics.BiometricPrompt.Builder(this)
                .setTitle("Unlock Satas")
                .setSubtitle(if (weak) "Use your face or fingerprint" else "Use your fingerprint")
                .setNegativeButton("Use PIN", mainExecutor) { _, _ -> reply(false) }
            if (Build.VERSION.SDK_INT >= 30) b.setAllowedAuthenticators(
                if (weak) android.hardware.biometrics.BiometricManager.Authenticators.BIOMETRIC_WEAK
                else android.hardware.biometrics.BiometricManager.Authenticators.BIOMETRIC_STRONG
            )
            if (Build.VERSION.SDK_INT >= 29) b.setConfirmationRequired(false)
            b.build().authenticate(android.os.CancellationSignal(), mainExecutor, object : android.hardware.biometrics.BiometricPrompt.AuthenticationCallback() {
                override fun onAuthenticationSucceeded(r: android.hardware.biometrics.BiometricPrompt.AuthenticationResult?) = reply(true)
                override fun onAuthenticationError(code: Int, msg: CharSequence?) = reply(false)
            })
        } catch (_: Exception) {
            reply(false)
        }
    }

    /** Which of the trusted (paired) Bluetooth devices are connected right now. */
    @android.annotation.SuppressLint("MissingPermission")
    private fun trustedConnected(addresses: List<String>): List<String> {
        if (addresses.isEmpty()) return emptyList()
        val bm = getSystemService(BLUETOOTH_SERVICE) as android.bluetooth.BluetoothManager? ?: return emptyList()
        val a = bm.adapter ?: return emptyList()
        if (!a.isEnabled) return emptyList()
        val want = addresses.map { it.uppercase() }.toSet()
        val out = LinkedHashSet<String>()
        try {
            // only devices you paired (bonded) can count
            for (d in a.bondedDevices ?: emptySet()) {
                if (d.address.uppercase() !in want) continue
                val on = try { d.javaClass.getMethod("isConnected").invoke(d) as Boolean } catch (_: Exception) { false }
                if (on) out.add(d.address.uppercase())
            }
            for (d in bm.getConnectedDevices(android.bluetooth.BluetoothProfile.GATT)) {
                if (d.bondState == android.bluetooth.BluetoothDevice.BOND_BONDED && d.address.uppercase() in want) out.add(d.address.uppercase())
            }
        } catch (_: SecurityException) {
        }
        return out.toList()
    }

    override fun onDestroy() {
        multicastLock?.release()
        multicastLock = null
        super.onDestroy()
    }
}
