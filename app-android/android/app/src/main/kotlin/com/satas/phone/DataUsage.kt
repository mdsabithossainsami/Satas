package com.satas.phone

import android.app.AppOpsManager
import android.app.usage.NetworkStats
import android.app.usage.NetworkStatsManager
import android.content.Context
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.Canvas
import android.net.ConnectivityManager
import android.os.Build
import android.os.Process
import android.util.LruCache
import java.io.ByteArrayOutputStream
import java.util.Calendar

/**
 * Data usage from Android's own network statistics — the same numbers
 * Settings › Connections › Data usage shows.
 */
object DataUsage {

    fun hasAccess(ctx: Context): Boolean {
        val aom = ctx.getSystemService(Context.APP_OPS_SERVICE) as AppOpsManager
        val mode = if (Build.VERSION.SDK_INT >= 29) {
            aom.unsafeCheckOpNoThrow(AppOpsManager.OPSTR_GET_USAGE_STATS, Process.myUid(), ctx.packageName)
        } else {
            @Suppress("DEPRECATION")
            aom.checkOpNoThrow(AppOpsManager.OPSTR_GET_USAGE_STATS, Process.myUid(), ctx.packageName)
        }
        return mode == AppOpsManager.MODE_ALLOWED
    }

    fun startOfDay(daysAgo: Int = 0): Long = Calendar.getInstance().apply {
        add(Calendar.DAY_OF_YEAR, -daysAgo)
        set(Calendar.HOUR_OF_DAY, 0); set(Calendar.MINUTE, 0)
        set(Calendar.SECOND, 0); set(Calendar.MILLISECOND, 0)
    }.timeInMillis

    fun range(period: String): Pair<Long, Long> {
        val now = System.currentTimeMillis()
        return when (period) {
            "yesterday" -> startOfDay(1) to startOfDay(0)
            "week" -> startOfDay(6) to now
            "30days" -> startOfDay(29) to now
            "all" -> 0L to now
            "month" -> Calendar.getInstance().apply {
                set(Calendar.DAY_OF_MONTH, 1)
                set(Calendar.HOUR_OF_DAY, 0); set(Calendar.MINUTE, 0)
                set(Calendar.SECOND, 0); set(Calendar.MILLISECOND, 0)
            }.timeInMillis to now
            else -> startOfDay(0) to now
        }
    }

    /** [wifiRx, wifiTx, mobileRx, mobileTx] for the whole phone. */
    fun deviceTotals(ctx: Context, start: Long, end: Long): LongArray {
        val out = LongArray(4)
        val nsm = ctx.getSystemService(Context.NETWORK_STATS_SERVICE) as NetworkStatsManager
        for ((type, off) in listOf(ConnectivityManager.TYPE_WIFI to 0, ConnectivityManager.TYPE_MOBILE to 2)) {
            try {
                val b = nsm.querySummaryForDevice(type, null, start, end)
                out[off] = b.rxBytes
                out[off + 1] = b.txBytes
            } catch (_: Exception) {
            }
        }
        return out
    }

    fun query(ctx: Context, period: String, icons: Boolean = true, extras: Boolean = true): Map<String, Any?> {
        val (start, end) = range(period)
        val nsm = ctx.getSystemService(Context.NETWORK_STATS_SERVICE) as NetworkStatsManager

        // uid -> [wifiRx, wifiTx, mobileRx, mobileTx]
        val agg = HashMap<Int, LongArray>()
        for ((type, off) in listOf(ConnectivityManager.TYPE_WIFI to 0, ConnectivityManager.TYPE_MOBILE to 2)) {
            try {
                val stats = nsm.querySummary(type, null, start, end)
                val b = NetworkStats.Bucket()
                while (stats.hasNextBucket()) {
                    stats.getNextBucket(b)
                    val a = agg.getOrPut(b.uid) { LongArray(4) }
                    a[off] += b.rxBytes
                    a[off + 1] += b.txBytes
                }
                stats.close()
            } catch (_: Exception) {
            }
        }

        val pm = ctx.packageManager
        val days = when (period) {
            "yesterday" -> 1 to 1; "week" -> 6 to 0; "30days" -> 29 to 0; "month" -> (Calendar.getInstance().get(Calendar.DAY_OF_MONTH) - 1) to 0
            "all" -> (Extras.allDays(ctx) - 1) to 0; else -> 0 to 0
        }
        val times = if (extras) Extras.appTimes(ctx, period) else emptyMap()
        val notifs = if (extras) NotifCounter.range(ctx, days.first, days.second) else emptyMap()
        // one row per app: data, screen time, opens and notifications together
        val rows = ArrayList<MutableMap<String, Any?>>()
        val seen = HashSet<String>()
        for ((uid, a) in agg.filter { it.value.sum() > 0 }.entries.sortedByDescending { it.value.sum() }) {
            val (name, pkg) = nameFor(pm, uid)
            val pkgs = (if (uid >= 10000) pm.getPackagesForUid(uid)?.toList() else null) ?: listOfNotNull(pkg.ifEmpty { null })
            var ms = 0L; var opens = 0L; var n = 0
            for (p in pkgs) {
                times[p]?.let { ms += it[0]; opens += it[1] }
                n += notifs[p] ?: 0
                seen.add(p)
            }
            rows.add(mutableMapOf("uid" to uid, "name" to name, "pkg" to pkg,
                "wifiRx" to a[0], "wifiTx" to a[1], "mobileRx" to a[2], "mobileTx" to a[3],
                "ms" to ms, "opens" to opens, "notifications" to n))
        }
        for (p in (times.keys + notifs.keys).toSet()) {
            if (p in seen) continue
            val t = times[p]
            val n = notifs[p] ?: 0
            if ((t == null || (t[0] == 0L && t[1] == 0L)) && n == 0) continue
            val label = try { pm.getApplicationLabel(pm.getApplicationInfo(p, 0)).toString() } catch (_: Exception) { p }
            rows.add(mutableMapOf("uid" to -1, "name" to label, "pkg" to p,
                "wifiRx" to 0L, "wifiTx" to 0L, "mobileRx" to 0L, "mobileTx" to 0L,
                "ms" to (t?.get(0) ?: 0L), "opens" to (t?.get(1) ?: 0L), "notifications" to n))
        }
        // icons for the apps most likely to be on screen
        val ranked = rows.sortedByDescending {
            ((it["wifiRx"] as Long) + (it["wifiTx"] as Long) + (it["mobileRx"] as Long) + (it["mobileTx"] as Long)) / 1048576 +
                (it["ms"] as Long) / 60000 + (it["opens"] as Long) * 3 + (it["notifications"] as Int)
        }
        ranked.forEachIndexed { i, r ->
            val pkg = r["pkg"] as String
            r["icon"] = if (icons && i < 150 && pkg.isNotEmpty()) icon(ctx, pkg) else null
        }
        val apps = ranked
        val d = deviceTotals(ctx, start, end)
        // Data other devices used through this phone (USB tethering, Wi-Fi hotspot, Bluetooth tethering).
        val tether = agg[NetworkStats.Bucket.UID_TETHERING] ?: LongArray(4)
        return mapOf(
            "start" to start, "end" to end, "apps" to apps,
            "device" to mapOf("wifiRx" to d[0], "wifiTx" to d[1], "mobileRx" to d[2], "mobileTx" to d[3]),
            "tether" to mapOf("wifiRx" to tether[0], "wifiTx" to tether[1], "mobileRx" to tether[2], "mobileTx" to tether[3]),
            "opens" to if (extras) times.mapValues { it.value[1] } else null,
            "notifications" to if (extras) notifs else null,
        )
    }

    /**
     * Mobile and Wi-Fi bytes for each of the last [days] days (today first).
     * Finished days are saved in files/data_daily.json, so the history keeps growing
     * even after Android throws its own old numbers away (it keeps about 3 months).
     */
    @Synchronized
    fun dailyHistory(ctx: Context, days: Int): List<Map<String, Any>> {
        val f = java.io.File(ctx.filesDir, "data_daily.json")
        val cache = try { org.json.JSONObject(if (f.exists()) f.sRead() else "{}") } catch (_: Exception) { org.json.JSONObject() }
        var changed = false
        val out = ArrayList<Map<String, Any>>()
        val access = hasAccess(ctx)
        for (d in 0 until days) {
            val key = HistoryStore.dayKey(d)
            val cached = cache.optJSONArray(key)
            val mobile: Long
            val wifi: Long
            if (d >= 1 && cached != null) {
                mobile = cached.optLong(0); wifi = cached.optLong(1)
            } else {
                if (!access) break
                val start = startOfDay(d)
                val end = if (d == 0) System.currentTimeMillis() else startOfDay(d - 1)
                val t = deviceTotals(ctx, start, end)
                wifi = t[0] + t[1]; mobile = t[2] + t[3]
                if (d >= 1) { cache.put(key, org.json.JSONArray().put(mobile).put(wifi)); changed = true }
            }
            out.add(mapOf("day" to key, "mobile" to mobile, "wifi" to wifi))
        }
        // older days we saved earlier but did not ask for this time
        if (changed) f.sWrite(cache.toString())
        return out
    }

    fun nameFor(pm: PackageManager, uid: Int): Pair<String, String> {
        when (uid) {
            NetworkStats.Bucket.UID_REMOVED -> return "Uninstalled apps" to ""
            NetworkStats.Bucket.UID_TETHERING -> return "Hotspot (other devices)" to ""
            0 -> return "Android system (kernel)" to ""
            1000 -> return "Android system" to "android"
            1001 -> return "Phone & SIM services" to ""
            1013 -> return "Media server" to ""
            1051 -> return "DNS (finding website addresses)" to ""
            1052 -> return "Network services" to ""
            1073 -> return "Android network stack" to ""
        }
        val pkgs = pm.getPackagesForUid(uid) ?: return "System process ($uid)" to ""
        val labels = pkgs.mapNotNull { p ->
            try {
                pm.getApplicationLabel(pm.getApplicationInfo(p, 0)).toString()
            } catch (_: Exception) {
                null
            }
        }.distinct()
        val name = when {
            labels.isEmpty() -> pkgs.first()
            labels.size == 1 -> labels.first()
            else -> "${labels.first()} & ${labels.size - 1} more"
        }
        return name to pkgs.first()
    }

    private val iconCache = LruCache<String, ByteArray>(200)

    fun icon(ctx: Context, pkg: String): ByteArray? {
        iconCache.get(pkg)?.let { return it }
        return try {
            val d = ctx.packageManager.getApplicationIcon(pkg)
            val size = 96
            val bmp = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
            val c = Canvas(bmp)
            d.setBounds(0, 0, size, size)
            d.draw(c)
            val out = ByteArrayOutputStream()
            bmp.compress(Bitmap.CompressFormat.PNG, 100, out)
            out.toByteArray().also { iconCache.put(pkg, it) }
        } catch (_: Exception) {
            null
        }
    }
}
