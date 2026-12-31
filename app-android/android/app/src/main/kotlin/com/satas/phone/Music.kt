package com.satas.phone

import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.ComponentName
import android.content.ContentUris
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.common.Player
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.session.MediaSession
import androidx.media3.session.MediaSessionService
import org.json.JSONArray
import org.json.JSONObject

/**
 * Satas Music: plays the songs saved in Download/Satas, also in the background and from the lock screen.
 * Everything plays from files on this phone.
 */
object MusicCore {
    private var player: ExoPlayer? = null
    private val main = Handler(Looper.getMainLooper())
    var sleepAt = 0L
    private val sleep = Runnable { player?.pause(); sleepAt = 0L }

    fun player(ctx: Context): ExoPlayer = player ?: ExoPlayer.Builder(ctx.applicationContext)
        // "ytm://<id>" items get their audio link from YouTube only when they are about to play
        .setMediaSourceFactory(androidx.media3.exoplayer.source.DefaultMediaSourceFactory(source(ctx.applicationContext)))
        .setLoadControl(androidx.media3.exoplayer.DefaultLoadControl.Builder()
            .setBufferDurationsMs(30_000, 90_000, 700, 1_500).setPrioritizeTimeOverSizeThresholds(true).build()) // starts after 0.7 s of sound
        .setHandleAudioBecomingNoisy(true) // headphones out = pause
        .setAudioAttributes(androidx.media3.common.AudioAttributes.Builder()
            .setUsage(androidx.media3.common.C.USAGE_MEDIA).setContentType(androidx.media3.common.C.AUDIO_CONTENT_TYPE_MUSIC).build(), true)
        .build().also { p ->
            player = p
            applyFx(ctx)
            p.addListener(object : Player.Listener {
                /** A link YouTube no longer accepts is fetched once more; if that fails too, the next song plays. */
                override fun onPlayerError(e: androidx.media3.common.PlaybackException) {
                    val id = p.currentMediaItem?.mediaId ?: return
                    android.util.Log.w("SatasDl", "ytm error $id ${e.errorCodeName} ${e.cause?.message}")
                    if (id.length == 11 && YtMusic.refresh(id)) { p.prepare(); p.play(); return }
                    fails++
                    if (fails < 3 && p.hasNextMediaItem()) { p.seekToNextMediaItem(); p.prepare(); p.play() }
                    else { problem = if (id.length == 11) "YouTube did not give this song. Try again later, or update the engine in Downloader › Settings." else "This file could not be played."; fails = 0 }
                }
                override fun onIsPlayingChanged(on: Boolean) { if (on) { fails = 0; problem = "" }; tellTracker(ctx) }
                override fun onMediaItemTransition(m: MediaItem?, reason: Int) {
                    tellTracker(ctx)
                    m?.let { mi ->
                        if (mi.mediaId.length == 11) Thread { YtMusic.played(ctx.applicationContext, mapOf("id" to mi.mediaId,
                            "title" to mi.mediaMetadata.title?.toString(), "artist" to mi.mediaMetadata.artist?.toString(),
                            "thumb" to mi.mediaMetadata.artworkUri?.toString())) }.start()
                    }
                    extend(ctx.applicationContext, p)
                    readyNext(ctx.applicationContext, p)
                }
                override fun onShuffleModeEnabledChanged(on: Boolean) = readyNext(ctx.applicationContext, p)
                override fun onPlaybackStateChanged(s: Int) {
                    if (s == Player.STATE_READY && !readyOnce) { readyOnce = true; readyNext(ctx.applicationContext, p) }
                }
            })
        }

    fun current(): ExoPlayer? = player

    /** Listening time without Notification access: the player reports itself. Main thread only. */
    fun tellTracker(ctx: Context) {
        val p = player ?: return
        val m = p.currentMediaItem?.mediaMetadata ?: return
        try { MusicTracker.own(ctx, m.title?.toString() ?: "", m.artist?.toString() ?: "", "", p.isPlaying) } catch (_: Exception) {}
    }

    private var fails = 0
    private var readyOnce = false
    @Volatile private var problem = ""

    // ---- sound settings, remembered in the sealed pref "music_fx" ----
    private var eq: android.media.audiofx.Equalizer? = null
    private var eqNames: List<String>? = null
    private fun fx(ctx: Context) = try { JSONObject(Prefs.get(ctx, "music_fx") ?: "{}") } catch (_: Exception) { JSONObject() }
    @Volatile private var fxNow = JSONObject()

    private fun setFx(ctx: Context, k: String, v: Any) { fxNow = fx(ctx).put(k, v); Prefs.put(ctx, "music_fx", fxNow.toString()); applyFx(ctx) }

    /** The mixer: bands in millibel, bass/wide/loud 0..1000, room 0..6. Only made when the user turns something on. */
    private var bass: android.media.audiofx.BassBoost? = null
    private var wide: android.media.audiofx.Virtualizer? = null
    private var loud: android.media.audiofx.LoudnessEnhancer? = null
    private var room: android.media.audiofx.PresetReverb? = null

    private fun applyFx(ctx: Context) {
        val p = player ?: return
        fxNow = fx(ctx)
        p.setPlaybackSpeed(fxNow.optDouble("speed", 1.0).toFloat())
        p.skipSilenceEnabled = fxNow.optBoolean("skip")
        val n = fxNow.optInt("eq", -1)
        val bands = fxNow.optJSONArray("bands")
        val on = fxNow.optBoolean("mix", true)
        try {
            if (p.audioSessionId == 0) p.audioSessionId = ctx.getSystemService(android.media.AudioManager::class.java).generateAudioSessionId()
            val sid = p.audioSessionId
            if (eq == null) {
                eq = android.media.audiofx.Equalizer(0, sid)
                eqNames = (0 until eq!!.numberOfPresets).map { eq!!.getPresetName(it.toShort()) }
            }
            eq?.let { e ->
                if (bands != null && bands.length() == e.numberOfBands.toInt()) {
                    val r = e.bandLevelRange
                    for (b in 0 until bands.length()) e.setBandLevel(b.toShort(), bands.optInt(b).coerceIn(r[0].toInt(), r[1].toInt()).toShort())
                    e.enabled = on
                } else if (n in 0 until e.numberOfPresets) { e.usePreset(n.toShort()); e.enabled = on } else e.enabled = false
            }
            val b = fxNow.optInt("bass"); val w = fxNow.optInt("wide"); val l = fxNow.optInt("loud"); val rm = fxNow.optInt("room")
            if (b > 0 && bass == null) bass = android.media.audiofx.BassBoost(0, sid)
            bass?.let { if (b > 0) it.setStrength(b.toShort()); it.enabled = on && b > 0 }
            if (w > 0 && wide == null) wide = android.media.audiofx.Virtualizer(0, sid)
            wide?.let { if (w > 0) it.setStrength(w.toShort()); it.enabled = on && w > 0 }
            if (l > 0 && loud == null) loud = android.media.audiofx.LoudnessEnhancer(sid)
            loud?.let { it.setTargetGain(l); it.enabled = on && l > 0 }
            if (rm > 0 && room == null) room = android.media.audiofx.PresetReverb(0, sid)
            room?.let { if (rm > 0) it.preset = rm.toShort(); it.enabled = on && rm > 0 }
        } catch (e: Exception) { android.util.Log.w("SatasDl", "mixer ${e.message}"); if (eqNames == null) eqNames = emptyList() } // some phones lack an effect
    }

    /** What the mixer screen shows. Main thread only. */
    fun mixer(ctx: Context, set: JSONObject?): Map<String, Any?> {
        player(ctx)
        if (set != null) {
            fxNow = fx(ctx)
            set.keys().forEach { k -> if (set.isNull(k)) fxNow.remove(k) else fxNow.put(k, set.get(k)) }
            Prefs.put(ctx, "music_fx", fxNow.toString())
            applyFx(ctx)
        }
        val e = eq
        val nb = e?.numberOfBands?.toInt() ?: 0
        return mapOf("on" to fxNow.optBoolean("mix", true), "eq" to fxNow.optInt("eq", -1), "eqs" to (eqNames ?: emptyList<String>()),
            "hz" to (0 until nb).map { e!!.getCenterFreq(it.toShort()) / 1000 }, "min" to (e?.bandLevelRange?.get(0)?.toInt() ?: -1500), "max" to (e?.bandLevelRange?.get(1)?.toInt() ?: 1500),
            "levels" to (0 until nb).map { e!!.getBandLevel(it.toShort()).toInt() }, "own" to fxNow.has("bands"),
            "bass" to fxNow.optInt("bass"), "wide" to fxNow.optInt("wide"), "loud" to fxNow.optInt("loud"), "room" to fxNow.optInt("room"))
    }

    // ---- songs you heard stay in a 400 MB cache, so going back or playing again starts at once and uses no data ----
    private var store: androidx.media3.datasource.cache.SimpleCache? = null
    @Synchronized private fun cache(ctx: Context) = store ?: androidx.media3.datasource.cache.SimpleCache(java.io.File(ctx.cacheDir, "songs"),
        androidx.media3.datasource.cache.LeastRecentlyUsedCacheEvictor(400L * 1024 * 1024), androidx.media3.database.StandaloneDatabaseProvider(ctx)).also { store = it }

    private fun web() = androidx.media3.datasource.DefaultHttpDataSource.Factory().setAllowCrossProtocolRedirects(true).setUserAgent(YtMusic.UA)

    private fun songSource(ctx: Context) = androidx.media3.datasource.cache.CacheDataSource.Factory().setCache(cache(ctx))
        .setCacheKeyFactory { s -> YtMusic.cacheKey(s.uri.host ?: "") }
        .setFlags(androidx.media3.datasource.cache.CacheDataSource.FLAG_IGNORE_CACHE_ON_ERROR)
        // "ytm://<id>" items get their audio link only when a part is missing from the cache
        .setUpstreamDataSourceFactory(androidx.media3.datasource.ResolvingDataSource.Factory(web()) { s ->
            s.withUri(android.net.Uri.parse(YtMusic.stream(ctx, s.uri.host ?: ""))) })

    private fun source(ctx: Context): androidx.media3.datasource.DataSource.Factory {
        val phone = androidx.media3.datasource.DefaultDataSource.Factory(ctx, web())
        val online = songSource(ctx)
        return androidx.media3.datasource.DataSource.Factory { object : androidx.media3.datasource.DataSource {
            private var d: androidx.media3.datasource.DataSource? = null
            private val l = ArrayList<androidx.media3.datasource.TransferListener>()
            override fun addTransferListener(t: androidx.media3.datasource.TransferListener) { l.add(t) }
            override fun open(s: androidx.media3.datasource.DataSpec): Long {
                val x = if (s.uri.scheme == "ytm") online.createDataSource() else phone.createDataSource()
                l.forEach { x.addTransferListener(it) }; d = x
                return x.open(s)
            }
            override fun read(b: ByteArray, o: Int, n: Int) = d!!.read(b, o, n)
            override fun getUri() = d?.uri
            override fun close() { d?.close(); d = null }
        } }
    }

    private val ahead = java.util.concurrent.Executors.newSingleThreadExecutor()

    /** Gets the next songs' first seconds ready, so a swipe starts them at once. */
    private fun readyNext(ctx: Context, p: ExoPlayer) {
        val ids = ArrayList<String>()
        var i = p.currentMediaItemIndex
        repeat(2) {
            i = if (i >= 0) p.currentTimeline.getNextWindowIndex(i, p.repeatMode.let { r -> if (r == Player.REPEAT_MODE_ONE) Player.REPEAT_MODE_OFF else r }, p.shuffleModeEnabled) else -1
            if (i >= 0) p.getMediaItemAt(i).mediaId.takeIf { it.length == 11 }?.let { ids.add(it) }
        }
        ahead.execute {
            for (id in ids) try {
                androidx.media3.datasource.cache.CacheWriter(songSource(ctx).createDataSource() as androidx.media3.datasource.cache.CacheDataSource,
                    androidx.media3.datasource.DataSpec.Builder().setUri("ytm://$id").setLength(400_000).build(), null, null).cache()
            } catch (e: Exception) { android.util.Log.d("SatasDl", "ahead $id ${e.message}") }
        }
    }

    @Volatile private var extending = false

    /** Near the end of the list: adds songs like the last one, so the music does not stop. */
    private fun extend(ctx: Context, p: ExoPlayer) {
        if (extending || !fxNow.optBoolean("auto", true) || p.repeatMode != Player.REPEAT_MODE_OFF) return
        if (p.mediaItemCount == 0 || p.currentMediaItemIndex < p.mediaItemCount - 2) return
        val id = p.getMediaItemAt(p.mediaItemCount - 1).mediaId
        if (id.length != 11) return
        extending = true
        Thread {
            val l = try { YtMusic.radio(ctx, id) } catch (_: Exception) { emptyList() }
            main.post { addNext(l, true); extending = false }
        }.start()
    }

    /** Songs in Download/Satas (newest first). */
    fun songs(ctx: Context): List<Map<String, Any?>> {
        val out = ArrayList<Map<String, Any?>>()
        val col = MediaStore.Audio.Media.EXTERNAL_CONTENT_URI
        val proj = arrayOf(MediaStore.Audio.Media._ID, MediaStore.Audio.Media.TITLE, MediaStore.Audio.Media.ARTIST,
            MediaStore.Audio.Media.DURATION, MediaStore.Audio.Media.DISPLAY_NAME, MediaStore.Audio.Media.DATE_ADDED,
            if (Build.VERSION.SDK_INT >= 29) MediaStore.Audio.Media.RELATIVE_PATH else MediaStore.Audio.Media.DATA)
        // every song on the phone: music only, 30 s or longer, not call/voice recordings, ringtones or WhatsApp voice notes
        val skip = Regex("(?i)(record|call|voice|ptt|notification|ringtone|alarm|/sounds/|whatsapp audio|whatsapp voice|telegram audio)")
        // Satas' own downloads always show, whatever their length
        val sel = "(${MediaStore.Audio.Media.IS_MUSIC} != 0 AND ${MediaStore.Audio.Media.DURATION} >= 30000) OR ${if (Build.VERSION.SDK_INT >= 29) MediaStore.Audio.Media.RELATIVE_PATH else MediaStore.Audio.Media.DATA} LIKE ?"
        val args = arrayOf("%Download/Satas%")
        try {
            ctx.contentResolver.query(col, proj, sel, args, "${MediaStore.Audio.Media.DATE_ADDED} DESC")?.use { c ->
                while (c.moveToNext()) {
                    val path = c.getString(6) ?: ""
                    val satas = path.contains("Download/Satas")
                    if (!satas && skip.containsMatchIn(path)) continue
                    val id = c.getLong(0)
                    val artist = c.getString(2)
                    out.add(mapOf(
                        "uri" to ContentUris.withAppendedId(col, id).toString(),
                        "title" to (c.getString(1) ?: c.getString(4) ?: "Song"),
                        "artist" to (if (artist == null || artist == "<unknown>") "" else artist),
                        "ms" to c.getLong(3),
                        "satas" to satas,
                    ))
                }
            }
        } catch (_: Exception) {}
        return out.sortedByDescending { it["satas"] == true } // Satas downloads first, then newest
    }

    /** Deletes saved songs. Returns the ones Android wants the user to confirm (files from an older install). */
    fun delete(ctx: Context, uris: List<String>): List<String> = uris.filter { u ->
        try { ctx.contentResolver.delete(android.net.Uri.parse(u), null, null) <= 0 } catch (_: SecurityException) { true } catch (_: Exception) { false }
    }

    /** True when Satas may read every song on the phone (not only its own downloads). */
    fun canReadAll(ctx: Context): Boolean =
        (Build.VERSION.SDK_INT >= 30 && android.os.Environment.isExternalStorageManager()) ||
            ctx.checkSelfPermission(if (Build.VERSION.SDK_INT >= 33) "android.permission.READ_MEDIA_AUDIO" else "android.permission.READ_EXTERNAL_STORAGE") == android.content.pm.PackageManager.PERMISSION_GRANTED

    fun play(ctx: Context, items: List<Map<String, Any?>>, index: Int, shuffle: Boolean) {
        val p = player(ctx)
        p.setMediaItems(items.map { item(it) }, index.coerceIn(0, maxOf(0, items.size - 1)), 0L)
        p.shuffleModeEnabled = shuffle
        p.prepare()
        p.play()
        try { ctx.startService(Intent(ctx, MusicService::class.java)) } catch (_: Exception) {}
        extend(ctx.applicationContext, p)
    }

    private fun item(it: Map<String, Any?>): MediaItem {
        val id = it["id"] as? String
        val md = MediaMetadata.Builder().setTitle(it["title"] as? String).setArtist(it["artist"] as? String)
        (it["thumb"] as? String)?.let { t -> md.setArtworkUri(android.net.Uri.parse(t)) }
        return MediaItem.Builder().setMediaId(id ?: (it["uri"] as String))
            .setUri(if (id != null) "ytm://$id" else it["uri"] as String).setMediaMetadata(md.build()).build()
    }

    /** Adds songs after the current one (radio / play next). */
    fun addNext(items: List<Map<String, Any?>>, end: Boolean) {
        val p = player ?: return
        val have = (0 until p.mediaItemCount).map { p.getMediaItemAt(it).mediaId }.toHashSet()
        val list = items.filter { (it["id"] as? String ?: it["uri"]) !in have }.map { item(it) }
        main.post { p.addMediaItems(if (end) p.mediaItemCount else p.currentMediaItemIndex + 1, list) }
    }

    fun cmd(ctx: Context, c: String, v: Long) {
        val p = player ?: return
        when (c) {
            "toggle" -> if (p.isPlaying) p.pause() else {
                if (p.playbackState == Player.STATE_IDLE) p.prepare() // after an error or a lost connection
                p.play()
                try { ctx.startService(Intent(ctx, MusicService::class.java)) } catch (_: Exception) {}
            }
            "speed" -> setFx(ctx, "speed", v / 100.0)
            "skip" -> setFx(ctx, "skip", v == 1L)
            "auto" -> setFx(ctx, "auto", v == 1L)
            "eq" -> { fxNow = fx(ctx); fxNow.remove("bands"); Prefs.put(ctx, "music_fx", fxNow.toString()); setFx(ctx, "eq", v.toInt()) }
            "next" -> p.seekToNextMediaItem()
            "prevsong" -> p.seekToPreviousMediaItem()
            "prev" -> p.seekToPrevious()
            "seek" -> p.seekTo(v)
            "jump" -> if (v in 0 until p.mediaItemCount) { p.seekTo(v.toInt(), 0L); p.play() }
            "remove" -> if (v in 0 until p.mediaItemCount) p.removeMediaItem(v.toInt())
            "shuffle" -> p.shuffleModeEnabled = !p.shuffleModeEnabled
            "repeat" -> p.repeatMode = when (p.repeatMode) { Player.REPEAT_MODE_OFF -> Player.REPEAT_MODE_ALL; Player.REPEAT_MODE_ALL -> Player.REPEAT_MODE_ONE; else -> Player.REPEAT_MODE_OFF }
            "sleep" -> { main.removeCallbacks(sleep); sleepAt = 0L; if (v > 0) { sleepAt = System.currentTimeMillis() + v; main.postDelayed(sleep, v) } }
            "stop" -> { p.stop(); p.clearMediaItems(); ctx.stopService(Intent(ctx, MusicService::class.java)) }
        }
    }

    fun queue(): List<Map<String, Any?>> {
        val p = player ?: return emptyList()
        return (0 until p.mediaItemCount).map { i -> p.getMediaItemAt(i).let { m ->
            mapOf("id" to m.mediaId, "title" to m.mediaMetadata.title?.toString(), "artist" to m.mediaMetadata.artist?.toString(),
                "thumb" to m.mediaMetadata.artworkUri?.toString()) } }
    }

    fun state(): Map<String, Any?> {
        val p = player ?: return mapOf("on" to false)
        val m = p.currentMediaItem?.mediaMetadata
        return mapOf(
            "on" to (p.mediaItemCount > 0),
            "playing" to p.isPlaying, "problem" to problem,
            "loading" to (p.playWhenReady && p.playbackState == Player.STATE_BUFFERING),
            "speed" to fxNow.optDouble("speed", 1.0), "skip" to fxNow.optBoolean("skip"), "auto" to fxNow.optBoolean("auto", true),
            "eq" to fxNow.optInt("eq", -1), "eqs" to (eqNames ?: emptyList<String>()),
            "title" to (m?.title?.toString() ?: ""),
            "artist" to (m?.artist?.toString() ?: ""),
            "uri" to (p.currentMediaItem?.localConfiguration?.uri?.toString() ?: ""),
            "id" to (p.currentMediaItem?.mediaId ?: ""),
            "thumb" to (m?.artworkUri?.toString() ?: ""),
            "nextThumb" to p.nextMediaItemIndex.let { if (it >= 0) p.getMediaItemAt(it).mediaMetadata.artworkUri?.toString() else null },
            "prevThumb" to p.previousMediaItemIndex.let { if (it >= 0) p.getMediaItemAt(it).mediaMetadata.artworkUri?.toString() else null },
            "index" to p.currentMediaItemIndex,
            "count" to p.mediaItemCount,
            "pos" to p.currentPosition,
            "dur" to maxOf(0L, p.duration),
            "shuffle" to p.shuffleModeEnabled,
            "repeat" to p.repeatMode,
            "sleepLeft" to (if (sleepAt > 0) sleepAt - System.currentTimeMillis() else 0L),
        )
    }
}

/** Keeps the music going with the screen off and shows the controls in the notification and on the lock screen. */
class MusicService : MediaSessionService() {
    private var session: MediaSession? = null

    override fun onCreate() {
        super.onCreate()
        val open = android.app.PendingIntent.getActivity(this, 51,
            Intent(this, MainActivity::class.java).putExtra("open", "music"), android.app.PendingIntent.FLAG_IMMUTABLE)
        session = MediaSession.Builder(this, MusicCore.player(this)).setSessionActivity(open).build()
        setMediaNotificationProvider(androidx.media3.session.DefaultMediaNotificationProvider.Builder(this).setChannelId("music")
            .setChannelName(R.string.music_channel).build().apply { setSmallIcon(R.drawable.ic_music_note) })
        addSession(session!!) // without this Android never shows the player in the notification panel
    }

    /** Only Satas and the phone's own system may control the player; other apps get nothing. */
    override fun onGetSession(info: MediaSession.ControllerInfo): MediaSession? =
        session.takeIf { info.packageName == packageName || info.uid == android.os.Process.myUid() || info.uid == android.os.Process.SYSTEM_UID }

    override fun onTaskRemoved(rootIntent: Intent?) {
        val p = session?.player
        if (p == null || !p.playWhenReady || p.mediaItemCount == 0) stopSelf()
    }

    override fun onDestroy() {
        session?.release() // the player itself stays in MusicCore
        session = null
        super.onDestroy()
    }
}

/**
 * Auto-download: playlists you follow (YouTube Music or YouTube). New songs are saved as MP3 on Wi-Fi.
 * Sealed pref "music_follow" = [{url, name, done:[ids]}]. Off when the list is empty.
 */
object MusicSync {
    private const val KEY = "music_follow"
    private const val JOB = 4420

    fun list(ctx: Context): JSONArray = try { JSONArray(Prefs.get(ctx, KEY) ?: "[]") } catch (_: Exception) { JSONArray() }

    private fun save(ctx: Context, a: JSONArray) { Prefs.put(ctx, KEY, a.toString()); schedule(ctx) }

    fun add(ctx: Context, url: String, name: String) {
        val a = list(ctx)
        for (i in 0 until a.length()) if (a.getJSONObject(i).optString("url") == url) return
        a.put(JSONObject().put("url", url).put("name", name).put("done", JSONArray()))
        save(ctx, a)
    }

    fun remove(ctx: Context, url: String) {
        val a = list(ctx)
        val b = JSONArray()
        for (i in 0 until a.length()) if (a.getJSONObject(i).optString("url") != url) b.put(a.getJSONObject(i))
        save(ctx, b)
    }

    fun schedule(ctx: Context) {
        val js = ctx.getSystemService(JobScheduler::class.java) ?: return
        if (list(ctx).length() == 0) { js.cancel(JOB); return }
        js.schedule(JobInfo.Builder(JOB, ComponentName(ctx, MusicSyncJob::class.java))
            .setRequiredNetworkType(JobInfo.NETWORK_TYPE_UNMETERED)
            .setRequiresBatteryNotLow(true)
            .setPeriodic(6 * 3600_000L)
            .setPersisted(true)
            .build())
    }

    /** Checks every followed playlist and queues the new songs. Returns how many were queued. */
    @Synchronized
    fun run(ctx: Context): Int {
        Dl.ensure(ctx)
        val a = list(ctx)
        var queued = 0
        for (i in 0 until a.length()) {
            val f = a.getJSONObject(i)
            val done = f.optJSONArray("done") ?: JSONArray().also { f.put("done", it) }
            val seen = HashSet<String>().apply { for (k in 0 until done.length()) add(done.optString(k)) }
            val info = try {
                JSONObject(Engine.run(YtArgs(f.optString("url")).opt("--flat-playlist").opt("-J")
                    .opt("--no-warnings").opt("--extractor-args", "youtube:player_client=visionos")).out)
            } catch (e: Exception) {
                android.util.Log.w("SatasDl", "music sync failed: ${e.message?.take(160)}"); continue
            }
            if (f.optString("name").isBlank()) f.put("name", info.optString("title"))
            val entries = info.optJSONArray("entries") ?: continue
            for (k in 0 until entries.length()) {
                val e = entries.optJSONObject(k) ?: continue
                val id = e.optString("id").ifBlank { null } ?: continue
                if (id in seen) continue
                Dl.add(ctx, Dl.jobFrom(mapOf(
                    "url" to "https://music.youtube.com/watch?v=$id", "kind" to "audio", "quality" to "mp3",
                    "title" to e.optString("title"), "opts" to "{}"), null))
                done.put(id); seen.add(id); queued++
            }
            f.put("last", System.currentTimeMillis())
        }
        Prefs.put(ctx, KEY, a.toString())
        android.util.Log.d("SatasDl", "music sync queued $queued")
        return queued
    }
}

class MusicSyncJob : JobService() {
    override fun onStartJob(p: JobParameters): Boolean {
        Thread { try { MusicSync.run(this) } catch (_: Exception) {}; jobFinished(p, false) }.start()
        return true
    }
    override fun onStopJob(p: JobParameters) = true
}


/** YouTube Music inside Satas: search, radio and ad-free streaming, all through the yt-dlp engine. */
object YtMusic {
    const val UA = "Mozilla/5.0 (Linux; Android 15) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0 Mobile Safari/537.36"
    private val links = java.util.concurrent.ConcurrentHashMap<String, Pair<String, Long>>()

    private fun json(ctx: Context, url: String, max: Int): JSONObject {
        Dl.ensure(ctx)
        return JSONObject(Engine.run(YtArgs(url).opt("--flat-playlist").opt("-J")
            .opt("--playlist-end", max.toString()).opt("--no-warnings")).out)
    }

    private fun entries(o: JSONObject): List<Map<String, Any?>> {
        val a = o.optJSONArray("entries") ?: return emptyList()
        val out = ArrayList<Map<String, Any?>>()
        for (i in 0 until a.length()) {
            val e = a.optJSONObject(i) ?: continue
            val id = e.optString("id")
            if (id.length != 11) continue // songs and videos only
            val th = e.optJSONArray("thumbnails")
            val thumb = th?.optJSONObject(th.length() - 1)?.optString("url")?.ifBlank { null } ?: "https://i.ytimg.com/vi/$id/hqdefault.jpg"
            val artists = e.optJSONArray("artists")
            val artist = if (artists != null && artists.length() > 0) (0 until artists.length()).joinToString(", ") { artists.optString(it) }
                else e.optString("channel").ifBlank { e.optString("uploader") }
            out.add(mapOf("id" to id, "title" to e.optString("title"), "artist" to artist.removeSuffix(" - Topic"),
                "ms" to (e.optDouble("duration", 0.0) * 1000).toLong(), "thumb" to thumb))
        }
        return out
    }

    // ---- YouTube Music's own web API (the one its website uses): fast and gives artist, length and cover ----
    @Volatile var gl = "BD"
    private fun api(endpoint: String, body: JSONObject): JSONObject =
        try { api1(endpoint, JSONObject(body.toString())) } catch (e: java.io.IOException) { Thread.sleep(600); api1(endpoint, body) } // one retry for a flaky network

    private fun api1(endpoint: String, body: JSONObject): JSONObject {
        body.put("context", JSONObject().put("client", JSONObject().put("clientName", "WEB_REMIX")
            .put("clientVersion", "1.20241211.01.00").put("hl", "en").put("gl", gl)))
        val c = java.net.URL("https://music.youtube.com/youtubei/v1/$endpoint?prettyPrint=false").openConnection() as java.net.HttpURLConnection
        c.requestMethod = "POST"; c.doOutput = true; c.connectTimeout = 12000; c.readTimeout = 15000
        c.setRequestProperty("Content-Type", "application/json")
        c.setRequestProperty("User-Agent", "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0 Safari/537.36")
        c.setRequestProperty("Origin", "https://music.youtube.com")
        c.setRequestProperty("X-Youtube-Client-Name", "67")
        c.setRequestProperty("X-Youtube-Client-Version", "1.20241211.01.00")
        c.outputStream.use { it.write(body.toString().toByteArray()) }
        return c.inputStream.bufferedReader().use { JSONObject(it.readText()) }.also { c.disconnect() }
    }

    private fun findAll(o: Any?, key: String, out: MutableList<JSONObject>) {
        when (o) {
            is JSONObject -> { o.keys().forEach { k -> val v = o.opt(k); if (k == key && v is JSONObject) out.add(v) else findAll(v, key, out) } }
            is JSONArray -> for (i in 0 until o.length()) findAll(o.opt(i), key, out)
        }
    }

    private fun firstString(o: Any?, key: String): String? {
        when (o) {
            is JSONObject -> { o.optString(key).ifBlank { null }?.let { if (o.opt(key) is String) return it }; o.keys().forEach { k -> firstString(o.opt(k), key)?.let { return it } } }
            is JSONArray -> for (i in 0 until o.length()) firstString(o.opt(i), key)?.let { return it }
        }
        return null
    }

    private fun runs(o: JSONObject?): String {
        val r = o?.optJSONArray("runs") ?: return o?.optString("simpleText") ?: ""
        return (0 until r.length()).joinToString("") { r.optJSONObject(it)?.optString("text") ?: "" }
    }

    private fun ms(t: String): Long = t.trim().split(":").fold(0L) { a, p -> a * 60 + (p.toLongOrNull() ?: return 0L) } * 1000

    private fun thumbs(o: Any?): JSONArray? {
        when (o) {
            is JSONObject -> { (o.opt("thumbnails") as? JSONArray)?.takeIf { it.length() > 0 }?.let { return it }; o.keys().forEach { k -> thumbs(o.opt(k))?.let { return it } } }
            is JSONArray -> for (i in 0 until o.length()) thumbs(o.opt(i))?.let { return it }
        }
        return null
    }

    private fun bigThumb(o: JSONObject?): String? {
        val arr = thumbs(o) ?: return null
        return arr.optJSONObject(arr.length() - 1)?.optString("url")?.replace(Regex("=w\\d+-h\\d+"), "=w400-h400")
    }

    private fun apiSearch(q: String): List<Map<String, Any?>> =
        // params = "Songs" filter
        songs(api("search", JSONObject().put("query", q).put("params", "EgWKAQIIAWoKEAkQBRAKEAMQBA%3D%3D")))

    private fun song(it: JSONObject): Map<String, Any?>? = songs(JSONObject().put("x", JSONObject().put("musicResponsiveListItemRenderer", it))).firstOrNull()

    private fun songs(r: JSONObject, fallbackArtist: String = "", fallbackThumb: String? = null): List<Map<String, Any?>> {
        val items = ArrayList<JSONObject>(); findAll(r, "musicResponsiveListItemRenderer", items)
        return items.mapNotNull { it ->
            val id = it.optJSONObject("playlistItemData")?.optString("videoId")?.ifBlank { null } ?: firstString(it, "videoId") ?: return@mapNotNull null
            val cols = it.optJSONArray("flexColumns") ?: return@mapNotNull null
            fun col(i: Int) = runs(cols.optJSONObject(i)?.optJSONObject("musicResponsiveListItemFlexColumnRenderer")?.optJSONObject("text"))
            val parts = col(1).split(" • ").map { p -> p.trim() }.filter { p -> p.isNotEmpty() }
            val fixed = runs(it.optJSONArray("fixedColumns")?.optJSONObject(0)?.optJSONObject("musicResponsiveListItemFixedColumnRenderer")?.optJSONObject("text"))
            val dur = parts.lastOrNull { p -> Regex("^\\d+(:\\d+)+$").matches(p) } ?: fixed
            val artist = parts.firstOrNull { p -> p != "Song" && p != "Video" && !Regex("^\\d+(:\\d+)+$").matches(p) && !p.endsWith(" plays") } ?: ""
            mapOf("id" to id, "title" to col(0), "artist" to artist.ifBlank { fallbackArtist },
                "ms" to ms(dur), "thumb" to (bigThumb(it) ?: fallbackThumb ?: "https://i.ytimg.com/vi/$id/hqdefault.jpg"))
        }.distinctBy { it["id"] }
    }

    private fun apiRadio(id: String): List<Map<String, Any?>> {
        val r = api("next", JSONObject().put("videoId", id).put("playlistId", "RDAMVM$id").put("isAudioOnly", true))
        val items = ArrayList<JSONObject>(); findAll(r, "playlistPanelVideoRenderer", items)
        return items.mapNotNull {
            val vid = it.optString("videoId").ifBlank { null } ?: return@mapNotNull null
            mapOf("id" to vid, "title" to runs(it.optJSONObject("title")), "artist" to runs(it.optJSONObject("shortBylineText")).substringBefore(" • "),
                "ms" to ms(runs(it.optJSONObject("lengthText"))), "thumb" to (bigThumb(it) ?: "https://i.ytimg.com/vi/$vid/hqdefault.jpg"))
        }.distinctBy { it["id"] }
    }

    fun search(ctx: Context, q: String): List<Map<String, Any?>> {
        try { apiSearch(q).let { if (it.isNotEmpty()) return it } } catch (e: Exception) { android.util.Log.w("SatasDl", "ytm api search: ${e.message?.take(160)}") }
        val enc = java.net.URLEncoder.encode(q, "UTF-8")
        val r = try { entries(json(ctx, "https://music.youtube.com/search?q=$enc#songs", 25)) } catch (e: Exception) {
            android.util.Log.w("SatasDl", "ytm search: ${e.message?.take(200)}"); emptyList() }
        if (r.isNotEmpty()) return r
        return entries(json(ctx, "ytsearch20:$q song", 20)) // fallback: normal YouTube search
    }

    /** Songs like this one (YouTube Music's own radio mix). */
    fun radio(ctx: Context, id: String): List<Map<String, Any?>> = try {
        apiRadio(id).ifEmpty { null } ?: entries(json(ctx, "https://music.youtube.com/watch?v=$id&list=RDAMVM$id", 30))
    } catch (e: Exception) { android.util.Log.w("SatasDl", "ytm radio: ${e.message?.take(200)}"); emptyList() }

    fun playlist(ctx: Context, url: String): List<Map<String, Any?>> = entries(json(ctx, url, 200))

    private fun twoRow(it: JSONObject): Map<String, Any?>? {
        val nav = it.optJSONObject("navigationEndpoint")
        val watch = nav?.optJSONObject("watchEndpoint")
        val browse = nav?.optJSONObject("browseEndpoint")?.optString("browseId")?.ifBlank { null }
        val vid = watch?.optString("videoId")?.ifBlank { null }
        val list = watch?.optString("playlistId")?.ifBlank { null }
        if (vid == null && browse == null && list == null) return null
        val title = runs(it.optJSONObject("title"))
        val sub = runs(it.optJSONObject("subtitle"))
        return mapOf("kind" to (if (vid != null) "song" else "list"), "id" to vid, "browseId" to (browse ?: list?.let { l -> "VL$l" }),
            "title" to title, "artist" to sub.substringAfter("Song • ").substringAfter("Single • ").substringAfter("Album • "),
            "sub" to sub, "thumb" to bigThumb(it.optJSONObject("thumbnailRenderer") ?: it), "ms" to 0L,
            "round" to (browse?.startsWith("UC") == true))
    }

    /** YouTube Music's own Home: its suggestions for this region (and a mood, when chosen). */
    fun home(params: String?): Map<String, Any?> {
        val b = JSONObject().put("browseId", "FEmusic_home")
        if (!params.isNullOrBlank()) b.put("params", params)
        val r = api("browse", b)
        val chips = ArrayList<JSONObject>(); findAll(r, "chipCloudChipRenderer", chips)
        return mapOf("chips" to chips.map { c ->
            mapOf("title" to runs(c.optJSONObject("text")),
                "params" to c.optJSONObject("navigationEndpoint")?.optJSONObject("browseEndpoint")?.optString("params"))
        }.filter { (it["params"] as? String).isNullOrBlank().not() }, "sections" to shelves(r))
    }

    /** Charts, new releases, moods and one mood's playlists. */
    fun page(id: String, params: String?): Map<String, Any?> {
        val b = JSONObject().put("browseId", id)
        if (!params.isNullOrBlank()) b.put("params", params)
        val r = api("browse", b)
        val grids = ArrayList<JSONObject>(); findAll(r, "gridRenderer", grids)
        val extra = grids.mapNotNull { g ->
            val two = ArrayList<JSONObject>(); findAll(g, "musicTwoRowItemRenderer", two)
            val items = two.mapNotNull { twoRow(it) }
            if (items.isEmpty()) null else mapOf("title" to runs(g.optJSONObject("header")?.optJSONObject("gridHeaderRenderer")?.optJSONObject("title")), "items" to items, "grid" to false)
        }
        val nav = ArrayList<JSONObject>(); findAll(r, "musicNavigationButtonRenderer", nav)
        val buttons = nav.mapNotNull { n ->
            val e = n.optJSONObject("clickCommand")?.optJSONObject("browseEndpoint") ?: return@mapNotNull null
            mapOf("title" to runs(n.optJSONObject("buttonText")), "id" to e.optString("browseId"), "params" to e.optString("params"))
        }.distinctBy { it["params"] }
        return mapOf("sections" to shelves(r) + extra, "buttons" to buttons)
    }

    /** Every sideways row on a page, with its title and items. */
    private fun shelves(r: JSONObject): List<Map<String, Any?>> {
        val shelves = ArrayList<JSONObject>(); findAll(r, "musicCarouselShelfRenderer", shelves)
        return shelves.mapNotNull { sh ->
            val head = sh.optJSONObject("header")?.optJSONObject("musicCarouselShelfBasicHeaderRenderer")
            val title = runs(head?.optJSONObject("title"))
            val cont = sh.optJSONArray("contents") ?: return@mapNotNull null
            val items = (0 until cont.length()).mapNotNull { i ->
                val c = cont.optJSONObject(i) ?: return@mapNotNull null
                c.optJSONObject("musicTwoRowItemRenderer")?.let { twoRow(it) }
                    ?: c.optJSONObject("musicResponsiveListItemRenderer")?.let { li -> song(li)?.plus("kind" to "song") }
            }
            if (items.isEmpty()) null else mapOf("title" to title, "items" to items,
                "grid" to items.all { it["kind"] == "song" && cont.optJSONObject(0)?.has("musicResponsiveListItemRenderer") == true })
        }
    }

    /** Songs of an album, playlist or artist page. */
    fun browse(id: String): Map<String, Any?> {
        val r = api("browse", JSONObject().put("browseId", id))
        val heads = ArrayList<JSONObject>()
        listOf("musicResponsiveHeaderRenderer", "musicImmersiveHeaderRenderer", "musicDetailHeaderRenderer", "musicVisualHeaderRenderer").forEach { findAll(r, it, heads) }
        val h = heads.firstOrNull()
        val title = runs(h?.optJSONObject("title"))
        val sub = runs(h?.optJSONObject("straplineTextOne")).ifBlank { runs(h?.optJSONObject("subtitle")) }
        val thumb = bigThumb(h)
        val list = songs(r, if (id.startsWith("MPRE")) sub else "", if (id.startsWith("MPRE")) thumb else null)
        return mapOf("title" to title, "sub" to sub, "thumb" to thumb, "songs" to list, "shelves" to shelves(r))
    }

    // ---- your history and likes ----
    private fun load(ctx: Context, k: String) = try { JSONArray(Prefs.get(ctx, k) ?: "[]") } catch (_: Exception) { JSONArray() }
    private fun asList(a: JSONArray) = (0 until a.length()).map { i -> a.getJSONObject(i).let { o -> o.keys().asSequence().associateWith { k -> o.opt(k) } } }

    fun histOn(ctx: Context) = Prefs.get(ctx, "music_hist_on") != "0"
    fun setHistOn(ctx: Context, on: Boolean) { Prefs.put(ctx, "music_hist_on", if (on) "1" else "0"); if (!on) { Prefs.put(ctx, "music_hist", "[]"); Prefs.put(ctx, "music_searches", "[]") } }

    @Synchronized fun played(ctx: Context, m: Map<String, Any?>) {
        if (!histOn(ctx)) return
        val id = m["id"] as? String ?: return
        val a = load(ctx, "music_hist"); val b = JSONArray()
        b.put(JSONObject(m).put("at", System.currentTimeMillis()))
        for (i in 0 until a.length()) if (a.getJSONObject(i).optString("id") != id && b.length() < 300) b.put(a.getJSONObject(i))
        Prefs.put(ctx, "music_hist", b.toString())
    }
    fun history(ctx: Context) = asList(load(ctx, "music_hist"))
    fun likes(ctx: Context) = asList(load(ctx, "music_likes"))

    @Synchronized fun remove(ctx: Context, key: String, ids: Collection<String>) {
        val a = load(ctx, key); val b = JSONArray()
        for (i in 0 until a.length()) if (a.getJSONObject(i).optString("id") !in ids) b.put(a.getJSONObject(i))
        Prefs.put(ctx, key, b.toString())
    }

    @Synchronized fun like(ctx: Context, m: Map<String, Any?>, on: Boolean) {
        val id = m["id"] as? String ?: return
        remove(ctx, "music_likes", listOf(id))
        if (!on) return
        val a = load(ctx, "music_likes"); val b = JSONArray().put(JSONObject(m).put("at", System.currentTimeMillis()))
        for (i in 0 until a.length()) b.put(a.getJSONObject(i))
        Prefs.put(ctx, "music_likes", b.toString())
    }

    /** "Quick picks": YouTube Music's radio for what you played last, so it follows your taste. */
    fun quickPicks(ctx: Context): List<Map<String, Any?>> {
        val h = history(ctx).take(3).mapNotNull { it["id"] as? String }
        if (h.isEmpty()) return emptyList()
        val seen = HashSet(history(ctx).take(30).mapNotNull { it["id"] as? String })
        return h.flatMap { try { radioOf(it).drop(1).take(12) } catch (_: Exception) { emptyList() } }
            .filter { it["id"] !in seen }.distinctBy { it["id"] }.shuffled().take(20)
    }

    private fun radioOf(id: String) = apiRadio(id)

    /** Suggestions while typing, from YouTube Music. */
    fun suggest(q: String): List<String> {
        val r = api("music/get_search_suggestions", JSONObject().put("input", q))
        val l = ArrayList<JSONObject>(); findAll(r, "searchSuggestionRenderer", l)
        return l.map { runs(it.optJSONObject("suggestion")) }.filter { it.isNotBlank() }.distinct().take(8)
    }

    private val FILTERS = mapOf(
        "songs" to "EgWKAQIIAWoKEAkQBRAKEAMQBA%3D%3D",
        "videos" to "EgWKAQIQAWoKEAkQChAFEAMQBA%3D%3D",
        "albums" to "EgWKAQIYAWoKEAkQChAFEAMQBA%3D%3D",
        "artists" to "EgWKAQIgAWoKEAkQChAFEAMQBA%3D%3D",
        "playlists" to "EgeKAQQoAEABagoQAxAEEAoQCRAF",
    )

    /** Search with YouTube Music's filters: songs, videos, albums, artists, playlists. */
    fun searchKind(ctx: Context, q: String, kind: String): List<Map<String, Any?>> {
        if (kind == "songs") return search(ctx, q)
        val r = api("search", JSONObject().put("query", q).put("params", FILTERS[kind] ?: FILTERS["songs"]))
        if (kind == "videos") return songs(r)
        val items = ArrayList<JSONObject>(); findAll(r, "musicResponsiveListItemRenderer", items)
        return items.mapNotNull {
            val browse = it.optJSONObject("navigationEndpoint")?.optJSONObject("browseEndpoint")?.optString("browseId")?.ifBlank { null } ?: return@mapNotNull null
            val cols = it.optJSONArray("flexColumns") ?: return@mapNotNull null
            fun col(i: Int) = runs(cols.optJSONObject(i)?.optJSONObject("musicResponsiveListItemFlexColumnRenderer")?.optJSONObject("text"))
            mapOf("kind" to "list", "browseId" to browse, "title" to col(0), "sub" to col(1), "artist" to col(1),
                "thumb" to bigThumb(it), "round" to (kind == "artists"))
        }.distinctBy { it["browseId"] }
    }

    /** Song words, from YouTube Music's Lyrics tab (when it has them). */
    fun lyrics(id: String): Map<String, Any?> {
        val n = api("next", JSONObject().put("videoId", id))
        val tabs = ArrayList<JSONObject>(); findAll(n, "tabRenderer", tabs)
        val b = tabs.firstNotNullOfOrNull { t -> t.optJSONObject("endpoint")?.optJSONObject("browseEndpoint")?.optString("browseId")?.takeIf { it.startsWith("MPLY") } }
            ?: return mapOf("text" to "")
        val r = api("browse", JSONObject().put("browseId", b))
        val sh = ArrayList<JSONObject>(); findAll(r, "musicDescriptionShelfRenderer", sh)
        val d = sh.firstOrNull()
        return mapOf("text" to runs(d?.optJSONObject("description")), "source" to runs(d?.optJSONObject("footer")))
    }

    // recent searches (follow the "Remember what I play" switch)
    fun searches(ctx: Context): List<String> = try { JSONArray(Prefs.get(ctx, "music_searches") ?: "[]").let { a -> (0 until a.length()).map { a.optString(it) } } } catch (_: Exception) { emptyList() }
    @Synchronized fun searched(ctx: Context, q: String) {
        if (!histOn(ctx) || q.isBlank() || q.contains("list=")) return
        Prefs.put(ctx, "music_searches", JSONArray((listOf(q.trim()) + searches(ctx).filter { !it.equals(q.trim(), true) }).take(20)).toString())
    }
    @Synchronized fun forgetSearch(ctx: Context, q: String?) =
        Prefs.put(ctx, "music_searches", if (q == null) "[]" else JSONArray(searches(ctx).filter { it != q }).toString())

    /** Direct audio link for one song, kept for 4 hours. */
    /** Songs whose quick link was refused: these are read the full (slower) way, like the downloader's safe retry. */
    private val slow = java.util.concurrent.ConcurrentHashMap.newKeySet<String>()

    /** Forgets a refused link. False when the full way was already tried. */
    fun refresh(id: String): Boolean { links.remove(id); return slow.add(id) }

    /** The slow way can give another audio format, so it must not be mixed with what is already in the cache. */
    fun cacheKey(id: String) = if (id in slow) "$id-b" else id

    private val locks = java.util.concurrent.ConcurrentHashMap<String, Any>()

    /** One song is only looked up once at a time: before, "get the next ready" and "play it" both did the same 4 s work. */
    fun stream(ctx: Context, id: String): String = synchronized(locks.getOrPut(id) { Any() }) { find(ctx, id) }

    private fun find(ctx: Context, id: String): String {
        links[id]?.let { if (System.currentTimeMillis() - it.second < 4 * 3600_000L) return it.first }
        Dl.ensure(ctx)
        val t = System.currentTimeMillis()
        val out = Engine.run(YtArgs("https://music.youtube.com/watch?v=$id")
            .opt("-f", "bestaudio[ext=m4a]/bestaudio/best").opt("-g").opt("--no-warnings")
            .apply { if (id !in slow) opt("--extractor-args", "youtube:player_client=visionos") }).out.trim().lines().first { it.startsWith("http") }
        android.util.Log.d("SatasDl", "ytm stream $id in ${System.currentTimeMillis() - t} ms")
        links[id] = out to System.currentTimeMillis()
        return out
    }

    /** Gets the next songs ready so they start without waiting. */
    fun warm(ctx: Context, ids: List<String>) = Thread { ids.take(2).forEach { try { stream(ctx, it) } catch (_: Exception) {} } }.start()
}

