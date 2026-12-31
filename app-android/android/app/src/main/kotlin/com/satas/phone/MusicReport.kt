package com.satas.phone

import android.content.Context
import android.content.pm.PackageManager
import java.util.Locale

/** Turns the raw listen log into a report: top songs, artists, apps, listening time per day. */
object MusicReport {
    private const val PLAY_MIN_MS = 30_000L

    private fun appName(pm: PackageManager, pkg: String): String = try {
        pm.getApplicationLabel(pm.getApplicationInfo(pkg, 0)).toString()
    } catch (_: Exception) {
        pkg
    }

    /** [asked] = 1 for today, 7 for the last week, 30 for the last month, 365 for a year, 0 for everything. */
    fun build(ctx: Context, asked: Int): Map<String, Any?> {
        MusicTracker.flushAll()
        val perDay = MusicTracker.perDay(ctx)
        val first = perDay.keys.firstOrNull()
        val sinceFirst = if (first == null) 1 else try {
            val f = java.text.SimpleDateFormat("yyyy-MM-dd", Locale.US)
            (Math.round((f.parse(HistoryStore.dayKey())!!.time - f.parse(first)!!.time) / 86_400_000.0).toInt() + 1).coerceIn(1, 3650)
        } catch (_: Exception) { 1 }
        val days = if (asked <= 0) sinceFirst else asked
        fun sum(n: Int): Long { val from = HistoryStore.dayKey(n - 1); return perDay.filterKeys { it >= from }.values.sum() }
        val raw = MusicTracker.read(ctx, days - 1).sortedBy { it["start"] as Long }

        // Glue pieces of the same listen back together (pause/resume, or the log being saved mid-song).
        data class Listen(val title: String, val artist: String, val app: String, val output: String, var start: Long, var end: Long, var ms: Long)
        val listens = ArrayList<Listen>()
        for (r in raw) {
            val title = r["title"] as String
            val artist = r["artist"] as String
            val start = r["start"] as Long
            val last = listens.lastOrNull()
            if (last != null && last.title == title && last.artist == artist && start - last.end < 60_000) {
                last.end = r["end"] as Long
                last.ms += r["ms"] as Long
            } else {
                listens.add(Listen(title, artist, r["app"] as String, r["output"] as String, start, r["end"] as Long, r["ms"] as Long))
            }
        }

        val pm = ctx.packageManager
        val totalMs = listens.sumOf { it.ms }
        val plays = listens.count { it.ms >= PLAY_MIN_MS }
        val songs = listens.groupBy { it.title.lowercase(Locale.ROOT) + "\u0000" + it.artist.lowercase(Locale.ROOT) }.map { (_, l) ->
            mapOf(
                "title" to l.first().title, "artist" to l.first().artist,
                "plays" to l.count { it.ms >= PLAY_MIN_MS }, "ms" to l.sumOf { it.ms },
                "app" to appName(pm, l.last().app), "last" to l.maxOf { it.end },
            )
        }.sortedWith(compareByDescending<Map<String, Any?>> { it["plays"] as Int }.thenByDescending { it["ms"] as Long })
        val artists = listens.filter { it.artist.isNotEmpty() }.groupBy { it.artist }.map { (a, l) ->
            mapOf("artist" to a, "ms" to l.sumOf { it.ms }, "plays" to l.count { it.ms >= PLAY_MIN_MS })
        }.sortedByDescending { it["ms"] as Long }
        val apps = listens.groupBy { it.app }.map { (a, l) -> mapOf("app" to appName(pm, a), "pkg" to a, "ms" to l.sumOf { it.ms }) }
            .sortedByDescending { it["ms"] as Long }
        val outputs = listens.groupBy { it.output }.mapValues { (_, l) -> l.sumOf { it.ms } }
        // a year or more is shown by month
        val byDay = if (days <= 31) (days - 1 downTo 0).map { HistoryStore.dayKey(it).let { k -> mapOf("day" to k, "ms" to (perDay[k] ?: 0L)) } }
            else perDay.filterKeys { it >= HistoryStore.dayKey(days - 1) }.entries.groupBy { it.key.take(7) }.map { (m, l) -> mapOf("day" to m, "ms" to l.sumOf { it.value }) }
        return mapOf(
            "totals" to mapOf("today" to sum(1), "week" to sum(7), "month" to sum(30), "year" to sum(365), "all" to perDay.values.sum()),
            "since" to first, "activeDays" to perDay.size, "best" to perDay.maxByOrNull { it.value }?.let { mapOf("day" to it.key, "ms" to it.value) },
            "days" to days, "totalMs" to totalMs, "plays" to plays, "uniqueSongs" to songs.size,
            "songs" to songs.take(50), "artists" to artists.take(20), "apps" to apps, "outputs" to outputs,
            "byDay" to byDay, "nowPlaying" to MusicTracker.nowPlaying(),
            "recent" to listens.takeLast(30).reversed().map {
                mapOf("title" to it.title, "artist" to it.artist, "start" to it.start, "ms" to it.ms, "app" to appName(pm, it.app))
            },
        )
    }

    fun fmtDuration(ms: Long): String {
        val m = ms / 60_000
        return if (m >= 60) "${m / 60}h ${m % 60}m" else "${m}m"
    }

    /** Short text for a report notification. */
    @Suppress("UNCHECKED_CAST")
    fun text(ctx: Context, days: Int): Pair<String, String>? {
        val r = build(ctx, days)
        val total = r["totalMs"] as Long
        if (total < 60_000) return null
        val songs = r["songs"] as List<Map<String, Any?>>
        val top = songs.take(3).joinToString("\n") { "• ${it["title"]}${if ((it["artist"] as String).isNotEmpty()) " — ${it["artist"]}" else ""} (${it["plays"]}×)" }
        val label = when (days) { 1 -> "Today"; 7 -> "This week"; else -> "This month" }
        return "$label: ${fmtDuration(total)} of music, ${r["plays"]} plays" to "Most played:\n$top"
    }
}
