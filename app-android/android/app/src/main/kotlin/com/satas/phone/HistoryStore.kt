package com.satas.phone

import android.content.Context
import org.json.JSONObject
import java.io.File
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Locale

/**
 * Files per day inside the app:
 *   history/2026-12-13.csv         one sample per minute
 *   history/events-2026-12-13.tsv  USB, charger, Bluetooth, alerts
 */
object HistoryStore {
    private const val KEEP_DAYS = 35 // minute-by-minute samples
    private const val KEEP_LOG_DAYS = 3650 // events, daily summaries, music, notifications

    fun dayKey(daysAgo: Int = 0): String {
        val c = Calendar.getInstance()
        c.add(Calendar.DAY_OF_YEAR, -daysAgo)
        return SimpleDateFormat("yyyy-MM-dd", Locale.US).format(c.time)
    }

    fun dayKeyOf(ms: Long): String = SimpleDateFormat("yyyy-MM-dd", Locale.US).format(java.util.Date(ms))

    private fun dir(ctx: Context): File = File(ctx.filesDir, "history").apply { mkdirs() }

    @Synchronized
    fun append(ctx: Context, line: String) {
        File(dir(ctx), "${dayKey()}.csv").sAppend(line)
    }

    @Synchronized
    fun read(ctx: Context, daysAgo: Int): List<String> {
        val f = File(dir(ctx), "${dayKey(daysAgo)}.csv")
        return if (f.exists()) f.sLines() else emptyList()
    }

    private fun clean(s: String) = s.replace('\t', ' ').replace('\n', ' ').replace('\r', ' ')

    @Synchronized
    fun event(ctx: Context, type: String, title: String, detail: String = "") {
        File(dir(ctx), "events-${dayKey()}.tsv")
            .sAppend("${System.currentTimeMillis()}\t$type\t${clean(title)}\t${clean(detail)}")
    }

    @Synchronized
    fun events(ctx: Context, daysAgo: Int): List<Map<String, Any>> {
        val f = File(dir(ctx), "events-${dayKey(daysAgo)}.tsv")
        if (!f.exists()) return emptyList()
        return f.sLines().mapNotNull { line ->
            val p = line.split('\t')
            if (p.size < 3) return@mapNotNull null
            val t = p[0].toLongOrNull() ?: return@mapNotNull null
            mapOf("t" to t, "type" to p[1], "title" to p[2], "detail" to (p.getOrNull(3) ?: ""))
        }
    }

    /** Events of the given types over the last [days] days, newest first. */
    fun eventsRange(ctx: Context, days: Int, types: Set<String>?): List<Map<String, Any>> =
        (0 until days).flatMap { d -> events(ctx, d).filter { types == null || it["type"] in types }.reversed() }

    // ---------- daily charging summary ----------

    /** Same maths as the app's day view: mAh and % gained while plugged in, % used on battery. */
    private fun computeSummary(lines: List<String>): Map<String, Any?> {
        var mah = 0.0
        var pct = 0
        var used = 0
        var plugIns = 0
        var pluggedMs = 0L
        var maxBat = -1.0
        var maxCpu = -1.0
        var first: Long? = null
        var startLevel = -1
        var endLevel = -1
        var prev: List<String>? = null
        var n = 0
        for (l in lines) {
            val p = l.split(',')
            if (p.size < 9) continue
            n++
            val t = p[0].toLongOrNull() ?: continue
            val level = p[1].toIntOrNull() ?: continue
            val plugged = p[2] == "1"
            val counter = p[4].toLongOrNull() ?: -1L
            val bt = p[7].toDoubleOrNull() ?: -1.0
            val ct = p.getOrNull(9)?.toDoubleOrNull() ?: -1.0
            if (bt > maxBat) maxBat = bt
            if (ct > maxCpu) maxCpu = ct
            if (first == null) { first = t; startLevel = level; if (plugged) plugIns++ }
            endLevel = level
            val q = prev
            if (q != null) {
                val pPlugged = q[2] == "1"
                val pLevel = q[1].toIntOrNull() ?: level
                val pCounter = q[4].toLongOrNull() ?: -1L
                val pt = q[0].toLongOrNull() ?: t
                if (plugged && !pPlugged) plugIns++
                val dl = level - pLevel
                if (plugged || pPlugged) {
                    if (counter > 0 && pCounter > 0 && counter > pCounter) mah += (counter - pCounter) / 1000.0
                    if (dl > 0) pct += dl
                } else if (dl < 0) used += -dl
                if (plugged && pPlugged && t - pt <= 5 * 60_000L) pluggedMs += t - pt // ignore gaps when the recorder was off
            }
            prev = p
        }
        return mapOf(
            "chargedMah" to mah, "chargedPct" to pct, "usedPct" to used, "plugIns" to plugIns,
            "pluggedMs" to pluggedMs, "maxBatteryTemp" to maxBat, "maxCpuTemp" to maxCpu,
            "first" to first, "samples" to n, "startLevel" to startLevel, "endLevel" to endLevel,
        )
    }

    private fun summaryFile(ctx: Context, key: String) = File(dir(ctx), "summary-$key.json")

    @Synchronized
    fun daySummary(ctx: Context, daysAgo: Int): Map<String, Any?> {
        val key = dayKey(daysAgo)
        val cached = summaryFile(ctx, key)
        if (daysAgo >= 1 && cached.exists()) {
            try {
                val o = JSONObject(cached.sRead())
                return o.keys().asSequence().associateWith { if (o.isNull(it)) null else o.get(it) } + ("day" to key)
            } catch (_: Exception) {}
        }
        val csv = File(dir(ctx), "$key.csv")
        val s = computeSummary(if (csv.exists()) csv.sLines() else emptyList())
        if (daysAgo >= 1 && csv.exists()) cached.sWrite(JSONObject(s).toString())
        return s + ("day" to key)
    }

    fun calendar(ctx: Context, days: Int): List<Map<String, Any?>> = (0 until days).map { daySummary(ctx, it) }

    @Synchronized
    fun cleanup(ctx: Context) {
        val now = System.currentTimeMillis()
        val cutoff = now - KEEP_DAYS * 24L * 3600 * 1000
        val logCutoff = now - KEEP_LOG_DAYS * 24L * 3600 * 1000
        dir(ctx).listFiles()?.forEach { f ->
            if (f.name.endsWith(".csv") && f.lastModified() < cutoff) {
                // keep the day's charging summary before the minute samples go
                val key = f.name.removeSuffix(".csv")
                val sf = summaryFile(ctx, key)
                if (!sf.exists()) try { sf.sWrite(JSONObject(computeSummary(f.sLines())).toString()) } catch (_: Exception) {}
                f.delete()
            } else if (f.lastModified() < logCutoff) f.delete()
        }
        for (sub in listOf("music", "notif")) {
            File(ctx.filesDir, sub).listFiles()?.forEach { if (it.lastModified() < logCutoff) it.delete() }
        }
    }
}

object Prefs {
    private fun sp(ctx: Context) = ctx.getSharedPreferences("phone_stats", Context.MODE_PRIVATE)
    fun meterOn(ctx: Context) = sp(ctx).getBoolean("meter", false)
    fun setMeter(ctx: Context, v: Boolean) = sp(ctx).edit().putBoolean("meter", v).apply()
    fun recordingOn(ctx: Context) = sp(ctx).getBoolean("recording", true)
    fun setRecording(ctx: Context, v: Boolean) = sp(ctx).edit().putBoolean("recording", v).apply()
    /** Saved values are sealed with the [Vault] key; old plain values are sealed the first time they are read. */
    fun get(ctx: Context, key: String): String? {
        val raw = sp(ctx).getString("s_$key", null) ?: return null
        if (!Vault.isSealed(raw)) {
            try { sp(ctx).edit().putString("s_$key", Vault.seal(raw)).apply() } catch (_: Exception) {}
            return raw
        }
        return Vault.open(raw)
    }

    fun put(ctx: Context, key: String, v: String) {
        val s = try { Vault.seal(v) } catch (_: Exception) { v }
        sp(ctx).edit().putString("s_$key", s).apply()
    }

    /** How many saved values are sealed / still plain (for the Security page). */
    fun sealedCount(ctx: Context): Pair<Int, Int> {
        var sealed = 0
        var plain = 0
        for ((k, v) in sp(ctx).all) if (k.startsWith("s_") && v is String) { if (Vault.isSealed(v)) sealed++ else plain++ }
        return sealed to plain
    }

    /** Seals every value that is still plain. */
    fun sealAll(ctx: Context) {
        val e = sp(ctx).edit()
        for ((k, v) in sp(ctx).all) if (k.startsWith("s_") && v is String && !Vault.isSealed(v)) {
            try { e.putString(k, Vault.seal(v)) } catch (_: Exception) {}
        }
        e.apply()
    }
}
