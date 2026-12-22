package com.satas.phone

import android.app.usage.UsageEvents
import android.app.usage.UsageStatsManager
import android.content.Context
import org.json.JSONObject
import java.io.File

/**
 * Battery history like the big battery apps:
 *  - every charging session (start/stop %, time, mAh)  -> history/charge_sessions.tsv
 *  - record lows/highs (temperature, %, voltage, current, power)
 *  - how often Android reported battery errors (cold, overheat, ...)
 */
object BatteryTracker {
    private fun sp(ctx: Context) = ctx.getSharedPreferences("phone_stats", Context.MODE_PRIVATE)
    private fun file(ctx: Context) = File(File(ctx.filesDir, "history").apply { mkdirs() }, "charge_sessions.tsv")

    data class Session(val start: Long, val end: Long, val startLevel: Int, val endLevel: Int, val mah: Double)

    // ---------------- sessions ----------------

    @Synchronized
    fun onPlug(ctx: Context, plugged: Boolean, b: Map<String, Any?>) {
        val s = sp(ctx)
        val open = s.getLong("cs_start", 0L)
        val level = b["level"] as Int
        val counter = b["counterUah"] as Long
        val now = System.currentTimeMillis()
        if (plugged && open == 0L) {
            s.edit().putLong("cs_start", now).putInt("cs_level", level).putLong("cs_counter", counter).apply()
        } else if (!plugged && open != 0L) {
            val startLevel = s.getInt("cs_level", level)
            val startCounter = s.getLong("cs_counter", -1L)
            val mah = if (startCounter > 0 && counter > startCounter) (counter - startCounter) / 1000.0 else 0.0
            synchronized(HistoryStore) { file(ctx).sAppend("$open\t$now\t$startLevel\t$level\t${"%.1f".format(java.util.Locale.US, mah)}") }
            s.edit().remove("cs_start").remove("cs_level").remove("cs_counter").putLong("last_unplug", now).apply()
        }
    }

    fun sessions(ctx: Context): List<Session> {
        backfill(ctx)
        val f = file(ctx)
        if (!f.exists()) return emptyList()
        return f.sLines().mapNotNull { l ->
            val p = l.split('\t')
            if (p.size < 5) return@mapNotNull null
            Session(p[0].toLongOrNull() ?: return@mapNotNull null, p[1].toLongOrNull() ?: 0, p[2].toIntOrNull() ?: 0, p[3].toIntOrNull() ?: 0, p[4].toDoubleOrNull() ?: 0.0)
        }.sortedBy { it.start }
    }

    /** First run: rebuild past sessions from the minute-by-minute history that is already saved. */
    @Synchronized
    private fun backfill(ctx: Context) {
        val s = sp(ctx)
        if (s.getBoolean("cs_backfilled", false)) return
        val dir = File(ctx.filesDir, "history")
        val csvs = dir.listFiles { f -> f.name.matches(Regex("\\d{4}-\\d{2}-\\d{2}\\.csv")) }?.sortedBy { it.name } ?: emptyList()
        val out = StringBuilder()
        var open: List<String>? = null
        var last: List<String>? = null
        for (f in csvs) for (l in f.sLines()) {
            val p = l.split(',')
            if (p.size < 9) continue
            val plugged = p[2] == "1"
            if (plugged && open == null) open = p
            if (!plugged && open != null && last != null) {
                val c0 = open[4].toLongOrNull() ?: -1
                val c1 = last[4].toLongOrNull() ?: -1
                val mah = if (c0 > 0 && c1 > c0) (c1 - c0) / 1000.0 else 0.0
                out.append("${open[0]}\t${last[0]}\t${open[1]}\t${last[1]}\t${"%.1f".format(java.util.Locale.US, mah)}\n")
                open = null
            }
            last = p
        }
        val target = file(ctx)
        val existing = if (target.exists()) target.sLines() else emptyList()
        target.sWriteLines(out.toString().split('\n') + existing)
        // still charging from the backfill: keep it open
        if (open != null && s.getLong("cs_start", 0L) == 0L) {
            s.edit().putLong("cs_start", open[0].toLong()).putInt("cs_level", open[1].toInt()).putLong("cs_counter", open[4].toLongOrNull() ?: -1).apply()
        }
        s.edit().putBoolean("cs_backfilled", true).apply()
    }

    // ---------------- records + errors (called once a minute) ----------------

    @Synchronized
    fun onSample(ctx: Context, b: Map<String, Any?>) {
        val s = sp(ctx)
        val plugged = b["plugged"] == true
        // service may have been started while already charging
        if (plugged && s.getLong("cs_start", 0L) == 0L) onPlug(ctx, true, b)
        if (!plugged && s.getLong("cs_start", 0L) != 0L) onPlug(ctx, false, b)

        val now = System.currentTimeMillis()
        val mm = try { JSONObject(s.getString("bat_minmax", "{}")!!) } catch (_: Exception) { JSONObject() }
        val ma = b["currentMa"] as Double
        val v = (b["voltageMv"] as Int) / 1000.0
        val values = mapOf(
            "temp" to (b["tempC"] as Double),
            "level" to (b["level"] as Int).toDouble(),
            "voltage" to v,
            "current" to ma,
            "power" to ma / 1000.0 * v,
        )
        for ((k, x) in values) {
            if (k == "voltage" && x <= 0) continue
            val lo = mm.optJSONObject("${k}_min")
            val hi = mm.optJSONObject("${k}_max")
            if (lo == null || x < lo.optDouble("v")) mm.put("${k}_min", JSONObject().put("v", x).put("t", now))
            if (hi == null || x > hi.optDouble("v")) mm.put("${k}_max", JSONObject().put("v", x).put("t", now))
        }
        val edit = s.edit().putString("bat_minmax", mm.toString())

        // battery errors: count each time the state changes into an error
        val health = b["health"] as String
        val lastHealth = s.getString("bat_last_health", "Good")
        if (health != lastHealth) {
            val key = when (health) {
                "Cold" -> "cold"; "Overheat" -> "overheat"; "Over voltage" -> "overVoltage"
                "Failure" -> "failure"; "Dead" -> "dead"; else -> null
            }
            if (key != null) {
                val e = try { JSONObject(s.getString("bat_errors", "{}")!!) } catch (_: Exception) { JSONObject() }
                e.put(key, e.optInt(key) + 1)
                edit.putString("bat_errors", e.toString())
            }
            edit.putString("bat_last_health", health)
        }
        edit.apply()
    }

    // ---------------- user alerts ----------------

    /** Returns (id, title, text) alerts to show now. Settings: Prefs "bat_alerts" {chargeLimit, lowBattery, tempLimit}. */
    @Synchronized
    fun checkAlerts(ctx: Context, b: Map<String, Any?>): List<Triple<Int, String, String>> {
        val cfg = try { JSONObject(Prefs.get(ctx, "bat_alerts") ?: "{}") } catch (_: Exception) { JSONObject() }
        val s = sp(ctx)
        val out = ArrayList<Triple<Int, String, String>>()
        val level = b["level"] as Int
        val plugged = b["plugged"] == true
        val temp = b["tempC"] as Double
        val edit = s.edit()

        val limit = cfg.optInt("chargeLimit", 0)
        if (limit > 0) {
            if (plugged && level >= limit && !s.getBoolean("al_charge", false)) {
                out += Triple(6001, "Battery reached $level%", "Unplug now to protect the battery (limit $limit%)")
                edit.putBoolean("al_charge", true)
            } else if (!plugged) edit.putBoolean("al_charge", false)
        }
        val low = cfg.optInt("lowBattery", 0)
        if (low > 0) {
            if (!plugged && level <= low && !s.getBoolean("al_low", false)) {
                out += Triple(6002, "Battery low: $level%", "Plug in your charger")
                edit.putBoolean("al_low", true)
            } else if (plugged || level > low + 3) edit.putBoolean("al_low", false)
        }
        val tl = cfg.optInt("tempLimit", 0)
        if (tl > 0) {
            if (temp >= tl && !s.getBoolean("al_temp", false)) {
                out += Triple(6003, "Phone is hot: ${"%.1f".format(java.util.Locale.US, temp)}°C", "Above your limit of $tl°C. Let it cool down.")
                edit.putBoolean("al_temp", true)
            } else if (temp < tl - 2) edit.putBoolean("al_temp", false)
        }
        edit.apply()
        return out
    }

    // ---------------- everything for the Battery page ----------------

    private fun screenBetween(ctx: Context, start: Long, end: Long): Pair<Long, Long> {
        if (end <= start) return 0L to 0L
        var on = 0L
        try {
            val usm = ctx.getSystemService(Context.USAGE_STATS_SERVICE) as UsageStatsManager
            val ev = usm.queryEvents(start, end)
            val e = UsageEvents.Event()
            var onAt: Long? = null
            var seen = false
            while (ev.hasNextEvent()) {
                ev.getNextEvent(e)
                when (e.eventType) {
                    15 -> { onAt = e.timeStamp; seen = true }
                    16 -> {
                        val from = onAt ?: if (!seen) start else null
                        if (from != null) on += e.timeStamp - from
                        onAt = null; seen = true
                    }
                }
            }
            onAt?.let { on += end - it }
        } catch (_: Exception) {}
        return on to (end - start - on).coerceAtLeast(0)
    }

    fun stats(ctx: Context): Map<String, Any?> {
        val all = sessions(ctx)
        val s = sp(ctx)
        val now = System.currentTimeMillis()
        val b = StatsReader.battery(ctx)
        val openStart = s.getLong("cs_start", 0L)
        val openLevel = s.getInt("cs_level", 0)

        val firstT = all.firstOrNull()?.start ?: openStart.takeIf { it > 0 } ?: now
        val days = ((now - firstT) / 86_400_000.0).coerceAtLeast(1.0)
        val count = all.size + if (openStart > 0) 1 else 0
        val gained = all.sumOf { (it.endLevel - it.startLevel).coerceAtLeast(0) } +
            if (openStart > 0) ((b["level"] as Int) - openLevel).coerceAtLeast(0) else 0
        val good = all.filter { it.endLevel - it.startLevel >= 5 && it.end > it.start }
        val last = all.lastOrNull()
        val last90 = all.lastOrNull { it.endLevel >= 90 }
        val lastUnplug = s.getLong("last_unplug", last?.end ?: 0L)
        val since = if (lastUnplug > 0 && openStart == 0L) screenBetween(ctx, lastUnplug, now) else null
        val today = screenBetween(ctx, DataUsage.startOfDay(0), now)

        fun obj(key: String) = try { JSONObject(s.getString(key, "{}")!!) } catch (_: Exception) { JSONObject() }
        val mm = obj("bat_minmax")
        val err = obj("bat_errors")

        return mapOf(
            "chargerConnected" to count,
            "perDay" to count / days,
            "cycles" to gained / 100.0,
            "trackedDays" to days,
            "since" to firstT,
            "last" to last?.let { mapOf("start" to it.start, "end" to it.end, "from" to it.startLevel, "to" to it.endLevel, "mah" to it.mah) },
            "charging" to if (openStart > 0) mapOf("start" to openStart, "from" to openLevel) else null,
            "last90" to last90?.let { mapOf("t" to it.end, "level" to it.endLevel) },
            "avgSpeed" to if (good.isEmpty()) null else good.map { (it.endLevel - it.startLevel) / ((it.end - it.start) / 3_600_000.0) }.average(),
            "avgAmount" to if (good.isEmpty()) null else good.map { it.endLevel - it.startLevel }.average(),
            "avgStart" to if (good.isEmpty()) null else good.map { it.startLevel }.average(),
            "avgStop" to if (good.isEmpty()) null else good.map { it.endLevel }.average(),
            "sessions" to all.takeLast(30).reversed().map {
                mapOf("start" to it.start, "end" to it.end, "from" to it.startLevel, "to" to it.endLevel, "mah" to it.mah)
            },
            "minmax" to mm.keys().asSequence().associateWith { k -> mm.getJSONObject(k).let { mapOf("v" to it.optDouble("v"), "t" to it.optLong("t")) } },
            "errors" to mapOf(
                "cold" to err.optInt("cold"), "overheat" to err.optInt("overheat"), "overVoltage" to err.optInt("overVoltage"),
                "failure" to err.optInt("failure"), "dead" to err.optInt("dead"),
            ),
            "screenOnToday" to today.first, "screenOffToday" to today.second,
            "screenOnSince" to since?.first, "screenOffSince" to since?.second, "lastUnplug" to lastUnplug.takeIf { it > 0 },
        )
    }
}
