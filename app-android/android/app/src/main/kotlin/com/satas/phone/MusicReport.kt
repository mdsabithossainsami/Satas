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

    /** [days] = 1 for today, 7 for the last week, 30 for the last month. */
    fun build(ctx: Context, days: Int): Map<String, Any?> {
        MusicTracker.flushAll()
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
        val byDay = (days - 1 downTo 0).map { d ->
            val start = DataUsage.startOfDay(d)
            val end = if (d == 0) Long.MAX_VALUE else DataUsage.startOfDay(d - 1)
            mapOf("day" to HistoryStore.dayKey(d), "ms" to listens.filter { it.start in start until end }.sumOf { it.ms })
        }
        return mapOf(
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
