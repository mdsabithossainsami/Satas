package com.satas.phone

import android.app.usage.UsageEvents
import android.app.usage.UsageStatsManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.util.Calendar

/** Unlocks, screen time and per-app use for a day, from Android's usage events. */
object ScreenActivity {
    private const val RESUMED = 1
    private const val PAUSED = 2
    private const val SCREEN_ON = 15
    private const val SCREEN_OFF = 16
    private const val KEYGUARD_SHOWN = 17
    private const val KEYGUARD_HIDDEN = 18
    private const val SHUTDOWN = 26
    private const val STARTUP = 27

    private fun hourOf(t: Long): Int = Calendar.getInstance().apply { timeInMillis = t }.get(Calendar.HOUR_OF_DAY)

    private fun compute(ctx: Context, daysAgo: Int): Map<String, Any?> {
        val start = DataUsage.startOfDay(daysAgo)
        val end = if (daysAgo == 0) System.currentTimeMillis() else DataUsage.startOfDay(daysAgo - 1)
        val usm = ctx.getSystemService(Context.USAGE_STATS_SERVICE) as UsageStatsManager
        val events = usm.queryEvents(start, end)
        val e = UsageEvents.Event()

        val pm = ctx.packageManager
        val launcher = pm.resolveActivity(
            Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME), PackageManager.MATCH_DEFAULT_ONLY
        )?.activityInfo?.packageName
        val ignore = setOf(launcher, "com.android.systemui", ctx.packageName)

        var unlocks = 0
        var locks = 0
        var screenOns = 0
        var firstUnlock: Long? = null
        var lastUnlock: Long? = null
        val hourlyUnlocks = IntArray(24)
        val hourlyScreenMs = LongArray(24)
        var screenOnAt: Long? = null
        var seenScreenEvent = false
        var screenMs = 0L
        val appMs = HashMap<String, Long>()
        val appOpens = HashMap<String, Int>()
        var curPkg: String? = null
        var lastOpened: String? = null
        var curStart = 0L
        val power = ArrayList<Map<String, Any>>()

        fun addScreen(from: Long, to: Long) {
            if (to <= from) return
            screenMs += to - from
            var t = from
            while (t < to) {
                val c = Calendar.getInstance().apply { timeInMillis = t; set(Calendar.MINUTE, 0); set(Calendar.SECOND, 0); set(Calendar.MILLISECOND, 0); add(Calendar.HOUR_OF_DAY, 1) }
                val next = minOf(c.timeInMillis, to)
                hourlyScreenMs[hourOf(t)] += next - t
                t = next
            }
        }

        fun closeApp(t: Long) {
            val p = curPkg ?: return
            if (t > curStart && p !in ignore) appMs[p] = (appMs[p] ?: 0L) + (t - curStart)
            curPkg = null
        }

        while (events.hasNextEvent()) {
            events.getNextEvent(e)
            val t = e.timeStamp
            when (e.eventType) {
                KEYGUARD_HIDDEN -> {
                    unlocks++
                    hourlyUnlocks[hourOf(t)]++
                    if (firstUnlock == null) firstUnlock = t
                    lastUnlock = t
                }
                KEYGUARD_SHOWN -> locks++
                SCREEN_ON -> {
                    screenOns++
                    seenScreenEvent = true
                    screenOnAt = t
                }
                SCREEN_OFF -> {
                    val from = screenOnAt ?: if (!seenScreenEvent) start else null
                    if (from != null) addScreen(from, t)
                    seenScreenEvent = true
                    screenOnAt = null
                    closeApp(t)
                    lastOpened = null
                }
                RESUMED -> {
                    val same = e.packageName == curPkg
                    closeApp(t)
                    curPkg = e.packageName
                    curStart = t
                    if (!same && e.packageName != lastOpened && e.packageName !in ignore) {
                        appOpens[e.packageName] = (appOpens[e.packageName] ?: 0) + 1
                    }
                    lastOpened = e.packageName
                }
                PAUSED -> if (e.packageName == curPkg) closeApp(t)
                SHUTDOWN -> power.add(mapOf("t" to t, "type" to "shutdown"))
                STARTUP -> power.add(mapOf("t" to t, "type" to "startup"))
            }
        }
        screenOnAt?.let { addScreen(it, end) }
        if (!seenScreenEvent && daysAgo == 0) addScreen(start, end)
        closeApp(end)

        val top = appMs.entries.filter { it.value >= 1000 }.sortedByDescending { it.value }.map { (pkg, ms) ->
            mapOf("pkg" to pkg, "name" to label(pm, pkg), "ms" to ms, "opens" to (appOpens[pkg] ?: 0))
        }

        return mapOf(
            "unlocks" to unlocks,
            "locks" to locks,
            "screenOns" to screenOns,
            "screenMs" to screenMs,
            "firstUnlock" to firstUnlock,
            "lastUnlock" to lastUnlock,
            "hourlyUnlocks" to hourlyUnlocks.toList(),
            "hourlyScreenMs" to hourlyScreenMs.toList(),
            "topApps" to top,
            // Some phones also log a "startup" when an app is updated; keep only startups that follow a shutdown.
            "power" to power.filterIndexed { i, p -> p["type"] == "shutdown" || (i > 0 && power[i - 1]["type"] == "shutdown") },
            "day" to HistoryStore.dayKey(daysAgo),
        )
    }

    private fun label(pm: PackageManager, pkg: String): String = try {
        pm.getApplicationLabel(pm.getApplicationInfo(pkg, 0)).toString()
    } catch (_: Exception) {
        pkg
    }

    // ---------- cache: finished days never change, so they are saved once ----------

    private fun cacheFile(ctx: Context, daysAgo: Int) =
        File(File(ctx.filesDir, "usage").apply { mkdirs() }, HistoryStore.dayKey(daysAgo) + ".v2.json")

    private fun toKotlin(v: Any?): Any? = when (v) {
        is JSONObject -> v.keys().asSequence().associateWith { toKotlin(v.get(it)) }
        is JSONArray -> (0 until v.length()).map { toKotlin(v.get(it)) }
        JSONObject.NULL -> null
        else -> v
    }

    @Suppress("UNCHECKED_CAST")
    fun data(ctx: Context, daysAgo: Int): Map<String, Any?> {
        if (daysAgo >= 1) {
            val f = cacheFile(ctx, daysAgo)
            if (f.exists()) {
                try { return toKotlin(JSONObject(f.sRead())) as Map<String, Any?> } catch (_: Exception) {}
            }
        }
        val d = compute(ctx, daysAgo)
        if (daysAgo >= 1 && DataUsage.hasAccess(ctx)) {
            try { cacheFile(ctx, daysAgo).sWrite(JSONObject(d).toString()) } catch (_: Exception) {}
        }
        return d
    }

    /** One day, with app icons and notification counts, for the app's screens. */
    @Suppress("UNCHECKED_CAST")
    fun summary(ctx: Context, daysAgo: Int): Map<String, Any?> {
        val d = data(ctx, daysAgo).toMutableMap()
        val notifs = NotifCounter.read(ctx, HistoryStore.dayKey(daysAgo))
        val apps = (d["topApps"] as? List<Map<String, Any?>> ?: emptyList()).mapIndexed { i, a ->
            val pkg = a["pkg"] as String
            a + mapOf("icon" to (if (i < 40) DataUsage.icon(ctx, pkg) else null), "notifications" to (notifs[pkg] ?: 0))
        }
        d["topApps"] = apps
        d["notificationsTotal"] = notifs.values.sum()
        d["notificationApps"] = notifs.entries.sortedByDescending { it.value }.take(30).map { (pkg, n) ->
            mapOf("pkg" to pkg, "name" to label(ctx.packageManager, pkg), "count" to n, "icon" to DataUsage.icon(ctx, pkg))
        }
        return d
    }

    /** Unlocks and screen time for each of the last [days] days (today first). */
    fun trend(ctx: Context, days: Int): List<Map<String, Any?>> = (0 until days).map { i ->
        val d = data(ctx, i)
        mapOf(
            "day" to HistoryStore.dayKey(i), "daysAgo" to i,
            "unlocks" to d["unlocks"], "screenMs" to d["screenMs"], "screenOns" to d["screenOns"],
            "firstUnlock" to d["firstUnlock"],
        )
    }

    /** How many times each app was opened between [start] and [end]. */
    fun opens(ctx: Context, start: Long, end: Long): Map<String, Int> {
        val out = HashMap<String, Int>()
        try {
            val usm = ctx.getSystemService(Context.USAGE_STATS_SERVICE) as UsageStatsManager
            val ev = usm.queryEvents(maxOf(start, end - 60L * 86_400_000), end)
            val e = UsageEvents.Event()
            var last: String? = null
            while (ev.hasNextEvent()) {
                ev.getNextEvent(e)
                if (e.eventType == RESUMED) {
                    // switching between screens inside the same app is not a new open
                    if (e.packageName != last) out[e.packageName] = (out[e.packageName] ?: 0) + 1
                    last = e.packageName
                } else if (e.eventType == SCREEN_OFF) {
                    last = null
                }
            }
        } catch (_: Exception) {
        }
        return out
    }
}
