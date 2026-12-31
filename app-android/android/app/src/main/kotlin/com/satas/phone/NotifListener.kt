package com.satas.phone

import android.app.Notification
import android.content.ComponentName
import android.content.Context
import android.media.AudioDeviceInfo
import android.media.AudioManager
import android.media.MediaMetadata
import android.media.session.MediaController
import android.media.session.MediaSessionManager
import android.media.session.PlaybackState
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification
import org.json.JSONObject
import java.io.File

/**
 * Needs "Notification access" (the user turns it on in Settings).
 * Used for two things only, and everything stays on the phone:
 *  - counting how many notifications each app sends
 *  - seeing which song is playing (any music app, including Spotify), to build the music report
 */
class NotifListener : NotificationListenerService() {
    override fun onListenerConnected() {
        super.onListenerConnected()
        MusicTracker.attach(this)
    }

    override fun onListenerDisconnected() {
        MusicTracker.detach()
        MusicCore.tellTracker(this) // a song still playing in Satas goes on being counted
        super.onListenerDisconnected()
    }

    override fun onNotificationPosted(sbn: StatusBarNotification) {
        try { NotifCounter.onPosted(this, sbn) } catch (_: Exception) {}
    }

    companion object {
        fun enabled(ctx: Context): Boolean {
            val flat = Settings.Secure.getString(ctx.contentResolver, "enabled_notification_listeners") ?: return false
            val me = ComponentName(ctx, NotifListener::class.java)
            return flat.split(':').any { ComponentName.unflattenFromString(it) == me }
        }
    }
}

/** notif/2026-12-13.json  ->  {"com.whatsapp": 42, ...} */
object NotifCounter {
    private val lastWhen = HashMap<String, Long>()
    private var day = ""
    private val today = HashMap<String, Int>()

    private fun dir(ctx: Context) = File(ctx.filesDir, "notif").apply { mkdirs() }

    @Synchronized
    fun onPosted(ctx: Context, sbn: StatusBarNotification) {
        val n = sbn.notification
        if (sbn.packageName == ctx.packageName) return
        if (n.flags and (Notification.FLAG_ONGOING_EVENT or Notification.FLAG_FOREGROUND_SERVICE or Notification.FLAG_GROUP_SUMMARY) != 0) return
        // Updates of the same notification (progress, silent edits) are not new notifications.
        val prev = lastWhen[sbn.key]
        if (prev != null && (prev == n.`when` || n.flags and Notification.FLAG_ONLY_ALERT_ONCE != 0)) return
        lastWhen[sbn.key] = n.`when`
        if (lastWhen.size > 2000) lastWhen.clear()

        val key = HistoryStore.dayKey()
        if (key != day) {
            day = key
            today.clear()
            today.putAll(read(ctx, key))
        }
        today[sbn.packageName] = (today[sbn.packageName] ?: 0) + 1
        File(dir(ctx), "$key.json").sWrite(JSONObject(today as Map<*, *>).toString())
    }

    @Synchronized
    fun read(ctx: Context, dayKey: String): Map<String, Int> {
        if (dayKey == day && today.isNotEmpty()) return HashMap(today)
        val f = File(dir(ctx), "$dayKey.json")
        if (!f.exists()) return emptyMap()
        return try {
            val o = JSONObject(f.sRead())
            o.keys().asSequence().associateWith { o.optInt(it) }
        } catch (_: Exception) {
            emptyMap()
        }
    }

    /** Sum over the last [days] days (0 = today only). */
    fun range(ctx: Context, fromDaysAgo: Int, toDaysAgo: Int = 0): Map<String, Int> {
        val out = HashMap<String, Int>()
        for (d in toDaysAgo..fromDaysAgo) {
            read(ctx, HistoryStore.dayKey(d)).forEach { (k, v) -> out[k] = (out[k] ?: 0) + v }
        }
        return out
    }
}

/**
 * Follows the phone's media sessions. Each listen is written as one line:
 *   music/2026-12-13.tsv   start \t end \t listenedMs \t app \t title \t artist \t album \t output
 * A song counts as "played" when it was listened to for at least 30 seconds.
 * Without Notification access only Satas' own player is counted (it reports itself through [own]).
 */
object MusicTracker {
    private val main = Handler(Looper.getMainLooper())
    private var ctx: Context? = null
    private var msm: MediaSessionManager? = null
    private val callbacks = HashMap<MediaController, MediaController.Callback>()

    private class Play(
        val pkg: String, val title: String, val artist: String, val album: String,
        val start: Long, val output: String,
    ) {
        var listenedMs = 0L
        var playingSince: Long? = null
        var lastActive = start
    }

    private val current = HashMap<String, Play>() // by app package

    private val sessionsListener = MediaSessionManager.OnActiveSessionsChangedListener { list -> refresh(list) }

    @Synchronized
    fun attach(c: Context) {
        ctx = c.applicationContext
        try {
            val m = c.getSystemService(Context.MEDIA_SESSION_SERVICE) as MediaSessionManager
            msm = m
            val comp = ComponentName(c, NotifListener::class.java)
            m.addOnActiveSessionsChangedListener(sessionsListener, comp, main)
            refresh(m.getActiveSessions(comp))
        } catch (_: Exception) {
            msm = null
        }
    }

    /** Satas' own player tells what it plays. Ignored while Android reports every player, this one included. */
    @Synchronized
    fun own(c: Context, title: String, artist: String, album: String, playing: Boolean) {
        if (msm != null) return
        ctx = c.applicationContext
        step(c.packageName, title.trim(), artist.trim(), album.trim(), playing)
    }

    @Synchronized
    fun detach() {
        try { msm?.removeOnActiveSessionsChangedListener(sessionsListener) } catch (_: Exception) {}
        callbacks.forEach { (mc, cb) -> try { mc.unregisterCallback(cb) } catch (_: Exception) {} }
        callbacks.clear()
        msm = null
        // nobody tells us any more when these stop, so they end here
        current.values.forEach { finish(it) }
        current.clear()
    }

    @Synchronized
    private fun refresh(list: List<MediaController>?) {
        val now = list ?: emptyList()
        // drop controllers that went away
        callbacks.keys.filter { old -> now.none { it.sessionToken == old.sessionToken } }.forEach { old ->
            try { old.unregisterCallback(callbacks[old]!!) } catch (_: Exception) {}
            callbacks.remove(old)
            current.remove(old.packageName)?.let { finish(it) }
        }
        for (mc in now) {
            if (callbacks.keys.any { it.sessionToken == mc.sessionToken }) continue
            val cb = object : MediaController.Callback() {
                override fun onMetadataChanged(metadata: MediaMetadata?) = update(mc)
                override fun onPlaybackStateChanged(state: PlaybackState?) = update(mc)
                override fun onSessionDestroyed() {
                    synchronized(this@MusicTracker) { current.remove(mc.packageName)?.let { finish(it) } }
                }
            }
            mc.registerCallback(cb, main)
            callbacks[mc] = cb
            update(mc)
        }
    }

    private fun outputNow(): String {
        val c = ctx ?: return "Unknown"
        return try {
            val am = c.getSystemService(Context.AUDIO_SERVICE) as AudioManager
            val types = am.getDevices(AudioManager.GET_DEVICES_OUTPUTS).map { it.type }.toSet()
            when {
                types.any { it == AudioDeviceInfo.TYPE_BLUETOOTH_A2DP || it == AudioDeviceInfo.TYPE_BLE_HEADSET || it == AudioDeviceInfo.TYPE_BLE_SPEAKER } -> "Bluetooth headphones"
                types.any { it == AudioDeviceInfo.TYPE_WIRED_HEADPHONES || it == AudioDeviceInfo.TYPE_WIRED_HEADSET || it == AudioDeviceInfo.TYPE_USB_HEADSET } -> "Wired headphones"
                else -> "Phone speaker"
            }
        } catch (_: Exception) {
            "Unknown"
        }
    }

    @Synchronized
    private fun update(mc: MediaController) {
        val md = mc.metadata
        val title = md?.getString(MediaMetadata.METADATA_KEY_TITLE)?.trim().orEmpty()
        val artist = (md?.getString(MediaMetadata.METADATA_KEY_ARTIST) ?: md?.getString(MediaMetadata.METADATA_KEY_ALBUM_ARTIST))?.trim().orEmpty()
        val album = md?.getString(MediaMetadata.METADATA_KEY_ALBUM)?.trim().orEmpty()
        step(mc.packageName, title, artist, album, mc.playbackState?.state == PlaybackState.STATE_PLAYING)
    }

    private fun step(pkg: String, title: String, artist: String, album: String, playing: Boolean) {
        val now = System.currentTimeMillis()
        var p = current[pkg]

        if (title.isEmpty()) return
        // a video in a web browser names the website as the artist (m.facebook.com): that is not music
        if (Regex("^([a-z0-9-]+\\.)+[a-z]{2,6}$").matches(artist)) return
        // A different song started: close the old one.
        if (p != null && (p.title != title || p.artist != artist)) {
            finish(p, now)
            current.remove(pkg)
            p = null
        }
        // Paused for more than 30 minutes: treat the next play as a new listen.
        if (p != null && p.playingSince == null && now - p.lastActive > 30 * 60_000L) {
            finish(p, now)
            current.remove(pkg)
            p = null
        }
        if (p == null) {
            if (!playing) return
            p = Play(pkg, title, artist, album, now, outputNow())
            current[pkg] = p
        }
        if (playing && p.playingSince == null) p.playingSince = now
        if (!playing && p.playingSince != null) {
            p.listenedMs += now - p.playingSince!!
            p.playingSince = null
        }
        p.lastActive = now
    }

    private fun finish(p: Play, now: Long = System.currentTimeMillis()) {
        p.playingSince?.let { p.listenedMs += now - it; p.playingSince = null }
        if (p.listenedMs < 5_000) return
        val c = ctx ?: return
        fun clean(s: String) = s.replace('\t', ' ').replace('\n', ' ')
        val line = listOf(p.start, now, p.listenedMs, p.pkg, clean(p.title), clean(p.artist), clean(p.album), p.output).joinToString("\t")
        synchronized(HistoryStore) {
            File(File(c.filesDir, "music").apply { mkdirs() }, HistoryStore.dayKey(0) + ".tsv").sAppend(line)
        }
    }

    /** Saves listens that are still going (called before reading, so reports are up to date). */
    @Synchronized
    fun flushAll() {
        val now = System.currentTimeMillis()
        for (p in current.values.toList()) {
            val wasPlaying = p.playingSince != null
            // under 5 s nothing is written, so leave it running instead of losing it
            if (p.listenedMs + (p.playingSince?.let { now - it } ?: 0L) < 5_000) continue
            finish(p, now)
            // keep tracking it as a continuation
            current[p.pkg] = Play(p.pkg, p.title, p.artist, p.album, now, p.output).apply {
                if (wasPlaying) playingSince = now
                lastActive = now
            }
        }
    }

    fun nowPlaying(): Map<String, Any?>? {
        synchronized(this) {
            val p = current.values.firstOrNull { it.playingSince != null } ?: return null
            return mapOf("title" to p.title, "artist" to p.artist, "app" to p.pkg, "output" to p.output)
        }
    }

    private val dayMs = HashMap<String, Long>() // finished days do not change any more

    /** Listening time of every day that has any: day -> ms. */
    fun perDay(c: Context): java.util.SortedMap<String, Long> {
        val out = java.util.TreeMap<String, Long>()
        val today = HistoryStore.dayKey()
        for (f in File(c.filesDir, "music").listFiles() ?: emptyArray()) {
            if (!f.name.endsWith(".tsv")) continue
            val day = f.name.removeSuffix(".tsv")
            val id = "$day ${f.length()} ${f.lastModified()}"
            val known = synchronized(dayMs) { dayMs[id] }
            val ms = known ?: try { f.sLines().sumOf { it.split('\t').getOrNull(2)?.toLongOrNull() ?: 0L } } catch (_: Exception) { 0L }
            if (known == null && day != today) synchronized(dayMs) { dayMs[id] = ms }
            if (ms > 0) out[day] = ms
        }
        return out
    }

    /** All listens from [fromDaysAgo] up to today. */
    fun read(c: Context, fromDaysAgo: Int): List<Map<String, Any>> {
        val out = ArrayList<Map<String, Any>>()
        val dir = File(c.filesDir, "music")
        for (d in fromDaysAgo downTo 0) {
            val f = File(dir, HistoryStore.dayKey(d) + ".tsv")
            if (!f.exists()) continue
            f.sLines().forEach { l ->
                val p = l.split('\t')
                if (p.size < 8) return@forEach
                out.add(
                    mapOf(
                        "start" to (p[0].toLongOrNull() ?: 0L), "end" to (p[1].toLongOrNull() ?: 0L),
                        "ms" to (p[2].toLongOrNull() ?: 0L), "app" to p[3], "title" to p[4],
                        "artist" to p[5], "album" to p[6], "output" to p[7],
                    )
                )
            }
        }
        return out
    }
}
