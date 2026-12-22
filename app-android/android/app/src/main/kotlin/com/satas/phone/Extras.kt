package com.satas.phone

import android.app.ActivityManager
import android.app.usage.NetworkStats
import android.app.usage.NetworkStatsManager
import android.content.Context
import android.net.ConnectivityManager
import android.opengl.EGL14
import android.opengl.GLES20
import android.os.BatteryManager
import android.os.Build
import java.io.File
import java.util.Locale
import java.util.TimeZone

/** Extra readings: what websites can see, per-app time over longer periods, one app in detail. */
object Extras {

    // ---------- what a website can learn about this phone ----------

    private var gpuCache: Pair<String, String>? = null

    /** GPU name and maker, the same "WebGL renderer" string browsers expose. */
    fun gpu(): Pair<String, String> {
        gpuCache?.let { return it }
        var out = "" to ""
        try {
            val dpy = EGL14.eglGetDisplay(EGL14.EGL_DEFAULT_DISPLAY)
            val v = IntArray(2)
            EGL14.eglInitialize(dpy, v, 0, v, 1)
            val cfgAttr = intArrayOf(EGL14.EGL_RENDERABLE_TYPE, EGL14.EGL_OPENGL_ES2_BIT, EGL14.EGL_SURFACE_TYPE, EGL14.EGL_PBUFFER_BIT, EGL14.EGL_NONE)
            val cfgs = arrayOfNulls<android.opengl.EGLConfig>(1)
            val n = IntArray(1)
            EGL14.eglChooseConfig(dpy, cfgAttr, 0, cfgs, 0, 1, n, 0)
            val ctx = EGL14.eglCreateContext(dpy, cfgs[0], EGL14.EGL_NO_CONTEXT, intArrayOf(EGL14.EGL_CONTEXT_CLIENT_VERSION, 2, EGL14.EGL_NONE), 0)
            val surf = EGL14.eglCreatePbufferSurface(dpy, cfgs[0], intArrayOf(EGL14.EGL_WIDTH, 1, EGL14.EGL_HEIGHT, 1, EGL14.EGL_NONE), 0)
            EGL14.eglMakeCurrent(dpy, surf, surf, ctx)
            out = (GLES20.glGetString(GLES20.GL_RENDERER) ?: "") to (GLES20.glGetString(GLES20.GL_VENDOR) ?: "")
            EGL14.eglMakeCurrent(dpy, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_CONTEXT)
            EGL14.eglDestroySurface(dpy, surf)
            EGL14.eglDestroyContext(dpy, ctx)
            EGL14.eglTerminate(dpy)
        } catch (_: Exception) {
        }
        gpuCache = out
        return out
    }

    /** [ua] must be read on the main thread (WebSettings), the rest is safe anywhere. */
    fun browserInfo(ctx: Context, ua: String): Map<String, Any?> {
        val dm = ctx.resources.displayMetrics
        val am = ctx.getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
        val mi = ActivityManager.MemoryInfo().also { am.getMemoryInfo(it) }
        val gb = mi.totalMem / 1073741824.0
        // browsers round memory down to 0.25/0.5/1/2/4/8 GB
        val deviceMemory = listOf(8.0, 4.0, 2.0, 1.0, 0.5, 0.25).firstOrNull { gb >= it } ?: 0.25
        val chrome = Regex("Chrome/([0-9.]+)").find(ua)?.groupValues?.get(1)
        val bm = ctx.getSystemService(Context.BATTERY_SERVICE) as BatteryManager
        val (renderer, vendor) = gpu()
        val cm = ctx.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
        val caps = cm.getNetworkCapabilities(cm.activeNetwork)
        return mapOf(
            "userAgent" to ua,
            "browserEngine" to (chrome?.let { "Chrome $it" } ?: "Unknown"),
            "model" to Build.MODEL,
            "maker" to Build.MANUFACTURER,
            "android" to Build.VERSION.RELEASE,
            "screen" to "${dm.widthPixels} × ${dm.heightPixels} px",
            "cssScreen" to "${(dm.widthPixels / dm.density).toInt()} × ${(dm.heightPixels / dm.density).toInt()}",
            "pixelRatio" to dm.density,
            "cores" to Runtime.getRuntime().availableProcessors(),
            "deviceMemory" to deviceMemory,
            "language" to Locale.getDefault().toLanguageTag(),
            "timezone" to TimeZone.getDefault().id,
            "gpu" to renderer,
            "gpuVendor" to vendor,
            "battery" to bm.getIntProperty(BatteryManager.BATTERY_PROPERTY_CAPACITY),
            "charging" to bm.isCharging,
            "downlinkMbps" to ((caps?.linkDownstreamBandwidthKbps ?: 0) / 1000.0),
            "touchPoints" to 5,
        )
    }

    // ---------- screen time / opens per app over a period ----------

    private fun installDays(ctx: Context): Int = try {
        val t = ctx.packageManager.getPackageInfo(ctx.packageName, 0).firstInstallTime
        ((System.currentTimeMillis() - t) / 86_400_000L).toInt() + 1
    } catch (_: Exception) {
        30
    }

    /** How many days back "All time" goes: everything saved, at least 30 days, at most 400. */
    fun allDays(ctx: Context): Int {
        val dir = File(ctx.filesDir, "usage")
        val oldest = dir.listFiles()?.mapNotNull { f ->
            try { java.text.SimpleDateFormat("yyyy-MM-dd", Locale.US).parse(f.name.take(10))?.time } catch (_: Exception) { null }
        }?.minOrNull()
        val fromCache = if (oldest == null) 0 else ((System.currentTimeMillis() - oldest) / 86_400_000L).toInt() + 1
        return maxOf(30, fromCache, installDays(ctx) + 10).coerceAtMost(400)
    }

    fun daysFor(ctx: Context, period: String): IntRange = when (period) {
        "yesterday" -> 1..1
        "week" -> 0..6
        "30days" -> 0..29
        "month" -> 0 until java.util.Calendar.getInstance().get(java.util.Calendar.DAY_OF_MONTH)
        "all" -> 0 until allDays(ctx)
        else -> 0..0
    }

    /** pkg -> [screen ms, opens] summed over the days of [period]. */
    @Suppress("UNCHECKED_CAST")
    fun appTimes(ctx: Context, period: String): Map<String, LongArray> {
        val out = HashMap<String, LongArray>()
        for (d in daysFor(ctx, period)) {
            val day = try { ScreenActivity.data(ctx, d) } catch (_: Exception) { continue }
            for (a in day["topApps"] as? List<Map<String, Any?>> ?: emptyList()) {
                val pkg = a["pkg"] as? String ?: continue
                val e = out.getOrPut(pkg) { LongArray(2) }
                e[0] += (a["ms"] as? Number)?.toLong() ?: 0
                e[1] += (a["opens"] as? Number)?.toLong() ?: 0
            }
        }
        return out
    }

    // ---------- one app in detail ----------

    @Suppress("UNCHECKED_CAST")
    fun appDetail(ctx: Context, pkg: String, days: Int): Map<String, Any?> {
        val pm = ctx.packageManager
        val info = try { pm.getPackageInfo(pkg, 0) } catch (_: Exception) { null }
        val uid = info?.applicationInfo?.uid ?: -1
        val name = try { pm.getApplicationLabel(pm.getApplicationInfo(pkg, 0)).toString() } catch (_: Exception) { pkg }
        // data per day for this app
        val perDay = HashMap<String, LongArray>()
        if (uid >= 0 && DataUsage.hasAccess(ctx)) {
            val nsm = ctx.getSystemService(Context.NETWORK_STATS_SERVICE) as NetworkStatsManager
            for ((type, off) in listOf(ConnectivityManager.TYPE_WIFI to 0, ConnectivityManager.TYPE_MOBILE to 1)) {
                try {
                    val s = nsm.queryDetailsForUid(type, null, DataUsage.startOfDay(days - 1), System.currentTimeMillis(), uid)
                    val b = NetworkStats.Bucket()
                    while (s.hasNextBucket()) {
                        s.getNextBucket(b)
                        perDay.getOrPut(HistoryStore.dayKeyOf(b.startTimeStamp)) { LongArray(2) }[off] += b.rxBytes + b.txBytes
                    }
                    s.close()
                } catch (_: Exception) {
                }
            }
        }
        val list = (0 until days).map { d ->
            val key = HistoryStore.dayKey(d)
            val day = try { ScreenActivity.data(ctx, d) } catch (_: Exception) { emptyMap() }
            val a = (day["topApps"] as? List<Map<String, Any?>> ?: emptyList()).firstOrNull { it["pkg"] == pkg }
            val data = perDay[key] ?: LongArray(2)
            mapOf(
                "day" to key, "daysAgo" to d,
                "ms" to ((a?.get("ms") as? Number)?.toLong() ?: 0L),
                "opens" to ((a?.get("opens") as? Number)?.toInt() ?: 0),
                "notifications" to (NotifCounter.read(ctx, key)[pkg] ?: 0),
                "wifi" to data[0], "mobile" to data[1],
            )
        }
        return mapOf(
            "pkg" to pkg, "name" to name, "icon" to DataUsage.icon(ctx, pkg),
            "version" to info?.versionName,
            "installed" to info?.firstInstallTime, "updated" to info?.lastUpdateTime,
            "system" to ((info?.applicationInfo?.flags ?: 0) and android.content.pm.ApplicationInfo.FLAG_SYSTEM != 0),
            "days" to list,
        )
    }
}
