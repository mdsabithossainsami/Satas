package com.satas.phone

import android.annotation.SuppressLint
import android.app.ActivityManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.graphics.drawable.Icon
import android.hardware.Sensor
import android.hardware.SensorManager
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraManager
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.VpnService
import android.opengl.EGL14
import android.opengl.GLES20
import android.os.Build
import android.os.SystemClock
import android.provider.Settings
import android.service.quicksettings.Tile
import android.service.quicksettings.TileService
import com.wireguard.android.backend.GoBackend
import com.wireguard.android.backend.Tunnel
import com.wireguard.config.Config
import org.json.JSONArray
import org.json.JSONObject
import java.io.DataInputStream
import java.io.DataOutputStream
import java.net.InetSocketAddress
import java.net.Socket
import javax.net.ssl.SNIHostName
import javax.net.ssl.SSLParameters
import javax.net.ssl.SSLSocket
import javax.net.ssl.SSLSocketFactory

/** Which DNS the phone uses, how fast a secure DNS answers, and switching Android's "Private DNS". */
object DnsTool {
    const val MODE = "private_dns_mode"
    const val HOST = "private_dns_specifier"

    /** Only true when the owner gave Satas this right once from a computer (adb). */
    fun canSet(ctx: Context) =
        ctx.checkSelfPermission("android.permission.WRITE_SECURE_SETTINGS") == android.content.pm.PackageManager.PERMISSION_GRANTED

    fun current(ctx: Context): Map<String, Any?> {
        val cm = ctx.getSystemService(ConnectivityManager::class.java)
        val lp = cm.activeNetwork?.let { cm.getLinkProperties(it) }
        return mapOf(
            "servers" to (lp?.dnsServers?.mapNotNull { it.hostAddress } ?: emptyList<String>()),
            "active" to (lp?.isPrivateDnsActive == true),
            "host" to lp?.privateDnsServerName,
            "mode" to Settings.Global.getString(ctx.contentResolver, MODE),
            "wanted" to Settings.Global.getString(ctx.contentResolver, HOST),
            "canSet" to canSet(ctx),
        )
    }

    /** [host] null = automatic. Returns false when Android does not allow it. */
    fun set(ctx: Context, host: String?): Boolean {
        if (!canSet(ctx)) return false
        if (host != null && !Regex("^[A-Za-z0-9]([A-Za-z0-9.-]{1,250})[A-Za-z0-9]$").matches(host)) return false
        val r = ctx.contentResolver
        return try {
            if (host != null) Settings.Global.putString(r, HOST, host)
            Settings.Global.putString(r, MODE, if (host == null) "opportunistic" else "hostname")
        } catch (_: SecurityException) { false }
    }

    /** Asks the server one real question over DNS-over-TLS (certificate checked). Best of 3 answers, in ms; -1 = no answer. */
    fun ping(host: String): Int {
        try {
            (SSLSocketFactory.getDefault() as SSLSocketFactory).let { f ->
                val raw = Socket()
                raw.connect(InetSocketAddress(host, 853), 3500)
                raw.soTimeout = 3500
                (f.createSocket(raw, host, 853, true) as SSLSocket).use { s ->
                    s.sslParameters = SSLParameters().apply {
                        serverNames = listOf(SNIHostName(host)); endpointIdentificationAlgorithm = "HTTPS"
                    }
                    s.startHandshake()
                    s.tcpNoDelay = true
                    val out = DataOutputStream(s.outputStream.buffered())
                    val inp = DataInputStream(s.inputStream.buffered())
                    // "A record of example.com?"
                    val name = "example.com".split(".").flatMap { l -> listOf(l.length.toByte()) + l.toByteArray().toList() } + 0.toByte()
                    val q = byteArrayOf(0x12, 0x34, 1, 0, 0, 1, 0, 0, 0, 0, 0, 0) + name.toByteArray() + byteArrayOf(0, 1, 0, 1)
                    var best = Int.MAX_VALUE
                    repeat(3) {
                        val t = SystemClock.elapsedRealtimeNanos()
                        out.writeShort(q.size); out.write(q); out.flush()
                        val n = inp.readUnsignedShort()
                        inp.readFully(ByteArray(n))
                        best = minOf(best, ((SystemClock.elapsedRealtimeNanos() - t) / 1_000_000).toInt())
                    }
                    return maxOf(1, best)
                }
            }
        } catch (_: Exception) { return -1 }
    }
}

/** Everything the phone says about itself, grouped for the "Phone details" page. */
object DeviceInfo {
    private fun gb(b: Long) = "%.1f GB".format(b / 1073741824.0)
    private fun read(p: String) = try { java.io.File(p).readText().trim().ifEmpty { null } } catch (_: Exception) { null }

    private fun gpu(): Map<String, String?> {
        return try {
            val d = EGL14.eglGetDisplay(EGL14.EGL_DEFAULT_DISPLAY)
            val v = IntArray(2); EGL14.eglInitialize(d, v, 0, v, 1)
            val cfg = arrayOfNulls<android.opengl.EGLConfig>(1); val n = IntArray(1)
            EGL14.eglChooseConfig(d, intArrayOf(EGL14.EGL_RENDERABLE_TYPE, EGL14.EGL_OPENGL_ES2_BIT, EGL14.EGL_SURFACE_TYPE, EGL14.EGL_PBUFFER_BIT, EGL14.EGL_NONE), 0, cfg, 0, 1, n, 0)
            val c = EGL14.eglCreateContext(d, cfg[0], EGL14.EGL_NO_CONTEXT, intArrayOf(EGL14.EGL_CONTEXT_CLIENT_VERSION, 2, EGL14.EGL_NONE), 0)
            val s = EGL14.eglCreatePbufferSurface(d, cfg[0], intArrayOf(EGL14.EGL_WIDTH, 1, EGL14.EGL_HEIGHT, 1, EGL14.EGL_NONE), 0)
            EGL14.eglMakeCurrent(d, s, s, c)
            val r = mapOf("GPU" to GLES20.glGetString(GLES20.GL_RENDERER), "GPU maker" to GLES20.glGetString(GLES20.GL_VENDOR), "OpenGL" to GLES20.glGetString(GLES20.GL_VERSION))
            EGL14.eglMakeCurrent(d, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_CONTEXT)
            EGL14.eglDestroySurface(d, s); EGL14.eglDestroyContext(d, c)
            r
        } catch (_: Exception) { emptyMap() }
    }

    fun all(ctx: Context): List<Map<String, Any?>> {
        val out = ArrayList<Map<String, Any?>>()
        fun sec(id: String, title: String, vararg kv: Pair<String, Any?>) {
            val rows = kv.filter { it.second != null && "${it.second}".isNotBlank() && "${it.second}" != "unknown" }.map { listOf(it.first, "${it.second}") }
            if (rows.isNotEmpty()) out.add(mapOf("id" to id, "title" to title, "rows" to rows))
        }
        val pm = ctx.packageManager
        sec("phone", "Phone", "Maker" to Build.MANUFACTURER, "Brand" to Build.BRAND, "Model" to Build.MODEL, "Code name" to Build.DEVICE,
            "Product" to Build.PRODUCT, "Board" to Build.BOARD, "Hardware" to Build.HARDWARE,
            "Running for" to SystemClock.elapsedRealtime().let { "${it / 86400000} d ${it / 3600000 % 24} h ${it / 60000 % 60} min" })

        val cores = Runtime.getRuntime().availableProcessors()
        val groups = (0 until cores).mapNotNull { read("/sys/devices/system/cpu/cpu$it/cpufreq/cpuinfo_max_freq")?.toLongOrNull() }.groupingBy { it }.eachCount()
        val feats = read("/proc/cpuinfo")?.lines()?.firstOrNull { it.startsWith("Features") }?.substringAfter(":")?.trim()
        sec("cpu", "Processor", "Chip" to if (Build.VERSION.SDK_INT >= 31) "${Build.SOC_MANUFACTURER} ${Build.SOC_MODEL}" else Build.HARDWARE,
            "Cores" to cores, "Core groups" to groups.entries.sortedByDescending { it.key }.joinToString(", ") { "${it.value} × ${"%.2f".format(it.key / 1e6)} GHz" },
            "Type" to Build.SUPPORTED_ABIS.joinToString(", "), "64-bit" to if (Build.SUPPORTED_64_BIT_ABIS.isNotEmpty()) "Yes" else "No",
            "Governor" to read("/sys/devices/system/cpu/cpu0/cpufreq/scaling_governor"),
            "Encryption in hardware" to feats?.let { if (it.contains("aes")) "Yes (AES, SHA)" else "No" })
        val g = gpu()
        val am = ctx.getSystemService(ActivityManager::class.java)
        sec("gpu", "Graphics", "GPU" to g["GPU"], "Maker" to g["GPU maker"], "OpenGL" to g["OpenGL"],
            "Vulkan" to if (pm.hasSystemFeature("android.hardware.vulkan.version")) pm.systemAvailableFeatures.firstOrNull { it.name == "android.hardware.vulkan.version" }?.version?.let { "${it shr 22}.${it shr 12 and 0x3ff}.${it and 0xfff}" } else null)
        val mi = ActivityManager.MemoryInfo().also { am.getMemoryInfo(it) }
        val st = android.os.StatFs("/data")
        sec("mem", "Memory and storage", "RAM" to gb(mi.totalMem), "RAM free now" to gb(mi.availMem), "Low-memory point" to gb(mi.threshold),
            "Heap per app" to "${am.memoryClass} MB (large ${am.largeMemoryClass} MB)", "Storage" to gb(st.totalBytes), "Storage free" to gb(st.availableBytes))

        val dm = ctx.resources.displayMetrics
        @Suppress("DEPRECATION") val dis = (ctx.getSystemService(Context.WINDOW_SERVICE) as android.view.WindowManager).defaultDisplay
        val mode = dis.mode
        val inch = Math.hypot(mode.physicalWidth / dm.xdpi.toDouble(), mode.physicalHeight / dm.ydpi.toDouble())
        @Suppress("DEPRECATION") val hdr = dis.hdrCapabilities?.supportedHdrTypes?.map { when (it) { 1 -> "Dolby Vision"; 2 -> "HDR10"; 3 -> "HLG"; 4 -> "HDR10+"; else -> "HDR" } }
        sec("display", "Screen", "Resolution" to "${mode.physicalWidth} × ${mode.physicalHeight}", "Size" to "%.1f inch".format(inch),
            "Density" to "${dm.densityDpi} dpi", "Refresh now" to "%.0f Hz".format(dis.refreshRate),
            "Refresh rates" to dis.supportedModes.map { it.refreshRate.toInt() }.distinct().sorted().joinToString(", ") { "$it Hz" },
            "HDR" to (hdr?.joinToString(", ")?.ifEmpty { "No" }), "Wide colour" to if (ctx.resources.configuration.isScreenWideColorGamut) "Yes" else "No")

        val b = ctx.registerReceiver(null, android.content.IntentFilter(Intent.ACTION_BATTERY_CHANGED))
        sec("battery", "Battery", "Level" to b?.let { "${it.getIntExtra("level", 0) * 100 / maxOf(1, it.getIntExtra("scale", 100))}%" },
            "Type" to b?.getStringExtra("technology"), "Temperature" to b?.let { "${it.getIntExtra("temperature", 0) / 10.0} °C" },
            "Voltage" to b?.let { "${it.getIntExtra("voltage", 0)} mV" }, "Design capacity" to try { StatsReader.designCapacity(ctx).takeIf { it > 0 }?.let { "${it.toInt()} mAh" } } catch (_: Exception) { null })

        try {
            val cm = ctx.getSystemService(CameraManager::class.java)
            val rows = cm.cameraIdList.map { id ->
                val c = cm.getCameraCharacteristics(id)
                val px = c.get(CameraCharacteristics.SENSOR_INFO_PIXEL_ARRAY_SIZE)
                val f = c.get(CameraCharacteristics.LENS_INFO_AVAILABLE_APERTURES)?.firstOrNull()
                val fl = c.get(CameraCharacteristics.LENS_INFO_AVAILABLE_FOCAL_LENGTHS)?.firstOrNull()
                (if (c.get(CameraCharacteristics.LENS_FACING) == 0) "Front camera $id" else "Back camera $id") to
                    listOfNotNull(px?.let { "%.1f MP".format(it.width * it.height / 1e6) }, f?.let { "f/$it" }, fl?.let { "$it mm" },
                        if (c.get(CameraCharacteristics.FLASH_INFO_AVAILABLE) == true) "flash" else null).joinToString(" · ")
            }
            sec("camera", "Cameras", *rows.toTypedArray())
        } catch (_: Exception) {}

        sec("android", "Android", "Version" to "${Build.VERSION.RELEASE} (API ${Build.VERSION.SDK_INT})", "Security update" to Build.VERSION.SECURITY_PATCH,
            "Build" to Build.DISPLAY, "Kernel" to System.getProperty("os.version"), "Bootloader" to Build.BOOTLOADER, "Baseband" to Build.getRadioVersion(),
            "Google Play system update" to try { pm.getPackageInfo("com.google.android.modulemetadata", 0).versionName } catch (_: Exception) { null },
            "WebView" to android.webkit.WebView.getCurrentWebViewPackage()?.versionName, "Language" to java.util.Locale.getDefault().displayName, "Time zone" to java.util.TimeZone.getDefault().id)

        val km = ctx.getSystemService(android.app.KeyguardManager::class.java)
        sec("security", "Security", "Screen lock" to if (km.isDeviceSecure) "On" else "Off", "Storage encryption" to if (ctx.getSystemService(android.app.admin.DevicePolicyManager::class.java).storageEncryptionStatus >= 3) "On" else "Off",
            "Separate security chip" to if (pm.hasSystemFeature("android.hardware.strongbox_keystore")) "Yes (StrongBox)" else "No",
            "Fingerprint" to if (pm.hasSystemFeature("android.hardware.fingerprint")) "Yes" else "No",
            "USB debugging" to if (Settings.Global.getInt(ctx.contentResolver, "adb_enabled", 0) == 1) "On" else "Off")

        val has = { f: String -> if (pm.hasSystemFeature(f)) "Yes" else "No" }
        sec("radio", "Connections", "5 GHz Wi-Fi" to ctx.applicationContext.getSystemService(android.net.wifi.WifiManager::class.java).let { if (it.is5GHzBandSupported) "Yes" else "No" },
            "Wi-Fi 6" to if (Build.VERSION.SDK_INT >= 30) (if (ctx.applicationContext.getSystemService(android.net.wifi.WifiManager::class.java).isWifiStandardSupported(6)) "Yes" else "No") else null,
            "Bluetooth LE" to has("android.hardware.bluetooth_le"), "NFC" to has("android.hardware.nfc"), "Ultra-wideband" to has("android.hardware.uwb"), "GPS" to has("android.hardware.location.gps"),
            "eSIM" to has("android.hardware.telephony.euicc"), "USB host (OTG)" to has("android.hardware.usb.host"), "Infrared" to has("android.hardware.consumerir"))

        val sm = ctx.getSystemService(SensorManager::class.java)
        val sensors = sm.getSensorList(Sensor.TYPE_ALL).filter { !it.isWakeUpSensor }.distinctBy { it.name }.sortedBy { it.name.lowercase() }
        sec("sensors", "Sensors (${sensors.size})", *sensors.map { it.name to it.vendor }.toTypedArray())
        return out
    }
}

/** WireGuard VPN inside Satas. Profiles (they hold a private key) are kept sealed on this phone only. */
object SatasVpn {
    private const val KEY = "vpn_list"
    private var backend: GoBackend? = null
    @Volatile var activeId: String? = null
    @Volatile var since = 0L
    @Volatile var lastError: String? = null

    private object Tun : Tunnel {
        @Volatile var st = Tunnel.State.DOWN
        override fun getName() = "satas"
        override fun onStateChange(s: Tunnel.State) {
            st = s
            if (s == Tunnel.State.DOWN) { activeId = null; since = 0 }
        }
    }

    @Synchronized private fun be(ctx: Context) = backend ?: GoBackend(ctx.applicationContext).also {
        backend = it
        // Android's "Always-on VPN" starts the service by itself: bring the last profile up
        GoBackend.setAlwaysOnCallback { Thread { try { up(ctx.applicationContext, Prefs.get(ctx, "vpn_last") ?: "") } catch (_: Exception) {} }.start() }
    }
    fun init(ctx: Context) { if (list(ctx).length() > 0) be(ctx) }

    fun list(ctx: Context): JSONArray = try { JSONArray(Prefs.get(ctx, KEY) ?: "[]") } catch (_: Exception) { JSONArray() }
    private fun find(ctx: Context, id: String): JSONObject? = list(ctx).let { a -> (0 until a.length()).map { a.getJSONObject(it) }.firstOrNull { it.optString("id") == id } }

    /** Checks and saves a WireGuard file. Returns its id. */
    fun add(ctx: Context, name: String, conf: String): String {
        val c = Config.parse(conf.byteInputStream()) // throws when the file is not a WireGuard profile
        require(c.peers.isNotEmpty()) { "No server in this file" }
        val id = "v" + System.currentTimeMillis()
        val a = list(ctx)
        a.put(JSONObject().put("id", id).put("name", name.trim().removeSuffix(".txt").removeSuffix(".conf").take(40).ifBlank { "VPN ${a.length() + 1}" }).put("conf", conf))
        Prefs.put(ctx, KEY, a.toString())
        be(ctx)
        return id
    }

    fun edit(ctx: Context, id: String, f: (JSONObject) -> Unit) {
        val a = list(ctx)
        for (i in 0 until a.length()) if (a.getJSONObject(i).optString("id") == id) f(a.getJSONObject(i))
        Prefs.put(ctx, KEY, a.toString())
    }

    fun remove(ctx: Context, id: String) {
        if (activeId == id) down(ctx)
        val a = list(ctx); val b = JSONArray()
        for (i in 0 until a.length()) if (a.getJSONObject(i).optString("id") != id) b.put(a.getJSONObject(i))
        Prefs.put(ctx, KEY, b.toString())
    }

    /** Slow: run off the main thread. The user must have allowed the VPN first (VpnService.prepare). */
    @Synchronized fun up(ctx: Context, id: String) {
        lastError = null
        if (FirewallVpn.running) FirewallVpn.stop(ctx)
        val o = find(ctx, id) ?: (if (list(ctx).length() > 0) list(ctx).getJSONObject(0) else throw Exception("Add a VPN profile first"))
        var text = o.getString("conf")
        val skip = o.optJSONArray("skip")
        if (skip != null && skip.length() > 0) { // apps that stay outside the VPN
            val line = "ExcludedApplications = " + (0 until skip.length()).joinToString(", ") { skip.getString(it) }
            text = text.lines().filterNot { it.trim().startsWith("ExcludedApplications", true) || it.trim().startsWith("IncludedApplications", true) }
                .joinToString("\n").replaceFirst(Regex("(?i)\\[Interface]"), "[Interface]\n$line")
        }
        try {
            be(ctx).setState(Tun, Tunnel.State.UP, Config.parse(text.byteInputStream()))
            activeId = o.getString("id"); since = System.currentTimeMillis()
            Prefs.put(ctx, "vpn_last", o.getString("id"))
        } catch (e: Exception) {
            lastError = (e as? com.wireguard.android.backend.BackendException)?.reason?.name?.lowercase()?.replace('_', ' ') ?: e.message
            throw Exception(lastError ?: "Could not connect")
        }
    }

    @Synchronized fun down(ctx: Context) {
        try { be(ctx).setState(Tun, Tunnel.State.DOWN, null) } catch (_: Exception) {}
        activeId = null; since = 0
    }

    fun isUp() = Tun.st == Tunnel.State.UP

    fun state(ctx: Context): Map<String, Any?> {
        val up = isUp()
        val s = if (up) try { be(ctx).getStatistics(Tun) } catch (_: Exception) { null } else null
        val hs = s?.peers()?.mapNotNull { k -> s.peer(k)?.latestHandshakeEpochMillis() }?.maxOrNull() ?: 0L
        val cm = ctx.getSystemService(ConnectivityManager::class.java)
        @Suppress("DEPRECATION") val other = !up && cm.allNetworks.any { cm.getNetworkCapabilities(it)?.hasTransport(NetworkCapabilities.TRANSPORT_VPN) == true }
        val a = list(ctx)
        return mapOf("up" to up, "id" to activeId, "since" to since, "rx" to (s?.totalRx() ?: 0L), "tx" to (s?.totalTx() ?: 0L), "handshake" to hs,
            "other" to other, "last" to Prefs.get(ctx, "vpn_last"), "error" to lastError,
            // never send the private key to the screen
            "list" to (0 until a.length()).map { i -> a.getJSONObject(i).let { o ->
                val conf = o.optString("conf")
                fun line(k: String) = conf.lines().firstOrNull { it.trim().startsWith(k, true) }?.substringAfter("=")?.trim()
                mapOf("id" to o.optString("id"), "name" to o.optString("name"), "server" to line("Endpoint"), "dns" to line("DNS"),
                    "skip" to (o.optJSONArray("skip")?.let { s2 -> (0 until s2.length()).map { s2.getString(it) } } ?: emptyList<String>()))
            } })
    }
}

/** Quick Settings tile: connect or disconnect the last VPN. */
class VpnTile : TileService() {
    override fun onStartListening() = paint()

    @SuppressLint("StartActivityAndCollapseDeprecated")
    override fun onClick() {
        val go = {
            if (SatasVpn.isUp()) Thread { SatasVpn.down(this); paint() }.start()
            else if (SatasVpn.list(this).length() == 0 || VpnService.prepare(this) != null) {
                val i = Intent(this, MainActivity::class.java).putExtra("open", "vpn").addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
                if (Build.VERSION.SDK_INT >= 34) startActivityAndCollapse(PendingIntent.getActivity(this, 8, i, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT))
                else @Suppress("DEPRECATION") startActivityAndCollapse(i)
            } else Thread { try { SatasVpn.up(this, Prefs.get(this, "vpn_last") ?: "") } catch (_: Exception) {}; paint() }.start()
        }
        if (isLocked) unlockAndRun(go) else go()
    }

    private fun paint() {
        val t = qsTile ?: return
        val on = SatasVpn.isUp()
        t.state = if (on) Tile.STATE_ACTIVE else Tile.STATE_INACTIVE
        t.label = "Satas VPN"
        if (Build.VERSION.SDK_INT >= 29) t.subtitle = if (on) "Connected" else "Off"
        t.icon = Icon.createWithResource(this, R.drawable.ic_tile_vpn)
        t.updateTile()
    }
}
