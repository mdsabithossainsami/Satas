package com.satas.phone

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.ComponentName
import android.net.ConnectivityManager
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.provider.MediaStore
import android.webkit.MimeTypeMap
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors

/**
 * The downloader engine.
 * - Sites (YouTube, Facebook, Instagram, TikTok, X and 1000+ more) go through yt-dlp, which runs on
 *   the bundled Python, with ffmpeg to join video + audio and make MP3s.
 * - Plain file links (pdf, zip, jpg…) are fetched directly.
 * Finished files are moved into Download/Satas. Nothing runs until the user starts a download.
 */
object Dl {
    @Volatile private var ready = false
    private val initLock = Any()
    private const val UA =
        "Mozilla/5.0 (Linux; Android 14; SM-G991B) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0 Mobile Safari/537.36"

    fun ensure(ctx: Context) {
        if (ready) return
        synchronized(initLock) {
            if (ready) return
            Engine.init(ctx.applicationContext)
            ready = true
        }
    }

    /** yt-dlp version, e.g. "2025.11.12". */
    fun version(ctx: Context): String {
        return Engine.version(ctx)
    }

    /** Downloads the newest yt-dlp from its GitHub releases. Sites change often, so this fixes most "unsupported" errors. */
    fun update(ctx: Context): String {
        ensure(ctx)
        return if (Engine.update(ctx)) "updated" else "latest"
    }

    private val updLock = Any()

    /**
     * Sites (YouTube most of all) change every few weeks and an old engine then gets "403 Forbidden".
     * When "Keep the engine up to date" is on (default), this checks GitHub at most once a day, and only
     * right before a download. force = a download just failed: check again if the last check is over an hour old.
     */
    fun maybeUpdate(ctx: Context, force: Boolean = false): Boolean {
        val cfg = try { JSONObject(Prefs.get(ctx, "dl_cfg") ?: "{}") } catch (_: Exception) { JSONObject() }
        if (!cfg.optBoolean("autoUpdate", true)) return false
        synchronized(updLock) {
            val last = Prefs.get(ctx, "dl_upd_at")?.toLongOrNull() ?: 0L
            val gap = if (force) 3_600_000L else 86_400_000L
            if (System.currentTimeMillis() - last < gap) return false
            Prefs.put(ctx, "dl_upd_at", System.currentTimeMillis().toString())
            return try {
                val r = update(ctx)
                android.util.Log.d("SatasDl", "engine check: $r ${Engine.version(ctx)}")
                r == "updated"
            } catch (e: Throwable) {
                android.util.Log.w("SatasDl", "engine check failed: ${e.message?.take(200)}")
                false
            }
        }
    }

    /** Netscape cookie file for yt-dlp, from the in-app browser's cookies (only when the user turns it on). */
    fun cookieFile(ctx: Context, url: String, cookie: String?): File? {
        if (cookie.isNullOrBlank()) return null
        val host = try { Uri.parse(url).host ?: return null } catch (_: Exception) { return null }
        val parts = host.split('.')
        val domain = if (parts.size >= 2) "." + parts.takeLast(2).joinToString(".") else host
        val sb = StringBuilder("# Netscape HTTP Cookie File\n")
        val exp = System.currentTimeMillis() / 1000 + 86400 * 30
        for (c in cookie.split(';')) {
            val i = c.indexOf('=')
            if (i <= 0) continue
            sb.append("$domain\tTRUE\t/\tTRUE\t$exp\t${c.substring(0, i).trim()}\t${c.substring(i + 1).trim()}\n")
        }
        val f = File(ctx.cacheDir, "dl_cookies_${System.nanoTime()}.txt")
        f.writeText(sb.toString())
        return f
    }

    /** Everything yt-dlp knows about a link (title, formats, playlist entries) as JSON text. */
    /**
     * YouTube: the phone's JavaScript engine needs 20–40 s to solve YouTube's puzzle, while the clients that
     * don't need it give the same formats in a few seconds. So try without it first.
     */
    /** YouTube's visionOS client gives the full format list (up to 4K, all languages) without JS puzzles. */
    private const val FAST_YT = "youtube:player_client=visionos"

    fun cacheDir(ctx: Context): String = File(ctx.cacheDir, "ytdlp").apply { mkdirs() }.absolutePath

    fun isYt(url: String) = Regex("""(^|\.|//)(youtube\.com|youtu\.be)""").containsMatchIn(url)

    fun info(ctx: Context, url: String, playlist: Boolean, cookie: String?): String {
        ensure(ctx)
        maybeUpdate(ctx)
        if (isYt(url)) {
            try {
                return info1(ctx, url, playlist, cookie, fast = true)
            } catch (e: Throwable) {
                android.util.Log.w("SatasDl", "fast info failed, trying the full way: ${e.message?.take(200)}")
            }
        }
        return info1(ctx, url, playlist, cookie, fast = false)
    }

    private fun info1(ctx: Context, url: String, playlist: Boolean, cookie: String?, fast: Boolean): String {
        val t0 = System.currentTimeMillis()
        val r = YtArgs(url)
            .opt("-J")
            .opt("--no-warnings")
            .opt("--socket-timeout", "20")
        // QuickJS is always on, so pick a YouTube client that needs no puzzle solving instead
        if (fast) r.opt("--extractor-args", FAST_YT)
        // Without a cache folder YouTube's puzzle is solved again on
        // every link (~20 s with the phone's QuickJS). With the cache, only a new YouTube player version is slow.
        r.opt("--cache-dir", cacheDir(ctx))
        if (playlist) r.opt("--flat-playlist").opt("--yes-playlist") else r.opt("--no-playlist")
        val cf = cookieFile(ctx, url, cookie)
        if (cf != null) r.opt("--cookies", cf.absolutePath)
        try {
            val out = Engine.run(r).out
            android.util.Log.d("SatasDl", "info ok, ${out.length} chars, ${System.currentTimeMillis() - t0} ms, fast=$fast")
            return out
        } catch (e: Throwable) {
            android.util.Log.w("SatasDl", "info failed: ${e.message?.take(300)}")
            throw e
        } finally {
            cf?.delete()
        }
    }

    // ---------------------------------------------------------------- jobs

    class Job(
        val id: String,
        val url: String,
        val kind: String, // video | audio | image | file
        val quality: String, // video: max height ("1080", "best"); audio: mp3 | m4a | opus | best
        val title: String,
        val thumb: String?,
        val subs: Boolean,
        val cookie: String?,
        val name: String?, // file name for direct files
        /**
         * Extra choices: audioIds (format ids of the sound tracks to keep, for several languages),
         * subs (subtitle languages), autoSubs, subFiles (also save .srt files), container (mp4|mkv),
         * referer + ua (for a video found inside a web page).
         */
        val opts: JSONObject = JSONObject(),
    ) {
        @Volatile var status = "queued" // queued | running | done | failed | canceled
        @Volatile var progress = 0f
        @Volatile var phase = ""
        @Volatile var speed = ""
        @Volatile var eta = -1L
        @Volatile var error = ""
        @Volatile var total = 0L
        @Volatile var lastPct = 0f
        /** Scheduled jobs: when to start (ms). Also used for "next time on Wi-Fi". */
        @Volatile var startAt = 0L

        fun toJson(): JSONObject = JSONObject()
            .put("id", id).put("url", url).put("kind", kind).put("quality", quality).put("title", title)
            .put("thumb", thumb ?: "").put("subs", subs).put("name", name ?: "").put("opts", opts)
            .put("status", status).put("startAt", startAt)

        fun toMap(): Map<String, Any?> = mapOf(
            "id" to id, "url" to url, "kind" to kind, "quality" to quality, "title" to title, "thumb" to thumb,
            "status" to status, "progress" to progress.toDouble(), "phase" to phase, "speed" to speed,
            "eta" to eta, "error" to error, "startAt" to startAt,
        )
    }

    val jobs = ConcurrentHashMap<String, Job>()
    private val order = java.util.Collections.synchronizedList(ArrayList<String>())

    fun list(): List<Map<String, Any?>> = synchronized(order) { order.mapNotNull { jobs[it]?.toMap() } }

    /** A job from what the Dart screen sent (dlStart). */
    fun jobFrom(args: Map<String, Any?>, cookie: String?): Job = Job(
        id = "d" + System.currentTimeMillis() + (0..999).random(),
        url = args["url"] as? String ?: "",
        kind = args["kind"] as? String ?: "video",
        quality = args["quality"] as? String ?: "best",
        title = args["title"] as? String ?: "",
        thumb = args["thumb"] as? String,
        subs = args["subs"] == true,
        cookie = cookie,
        name = args["name"] as? String,
        opts = try { JSONObject(args["opts"] as? String ?: "{}") } catch (_: Exception) { JSONObject() },
    )

    private fun strings(a: JSONArray?): List<String> = if (a == null) emptyList() else (0 until a.length()).mapNotNull { a.optString(it).ifBlank { null } }

    @Volatile var app: Context? = null

    fun add(ctx: Context, j: Job) {
        app = ctx.applicationContext
        jobs[j.id] = j
        if (j.id !in order) order.add(0, j.id)
        val at = j.opts.optLong("startAt")
        if (at > 0 && j.status == "queued") {
            // "Tonight" or "next time on Wi-Fi": wait for the system to wake Satas
            j.status = "scheduled"
            j.startAt = at
            j.phase = if (j.opts.optBoolean("wifi")) "Waits for Wi-Fi" else "Starts at " + java.text.SimpleDateFormat("h:mm a", java.util.Locale.US).format(java.util.Date(at))
            persist(ctx)
            DlJob.schedule(ctx)
            return
        }
        persist(ctx)
        startService(ctx)
    }

    fun startService(ctx: Context) {
        val i = Intent(ctx, DlService::class.java)
        if (Build.VERSION.SDK_INT >= 26) ctx.startForegroundService(i) else ctx.startService(i)
    }

    fun cancel(id: String) {
        val j = jobs[id] ?: return
        if (j.status == "queued" || j.status == "paused" || j.status == "scheduled" || j.status == "waiting") j.status = "canceled"
        if (j.status == "running") {
            j.status = "canceled"
            try { Engine.stop(id) } catch (_: Exception) {}
        }
        app?.let { persist(it) }
    }

    /** Stops a download but keeps what came down, so it can go on later. */
    fun pause(id: String) {
        val j = jobs[id] ?: return
        when (j.status) {
            "running" -> { j.status = "paused"; try { Engine.stop(id) } catch (_: Exception) {} }
            "queued", "waiting", "scheduled" -> j.status = "paused"
        }
        j.phase = "Paused"
        j.speed = ""
        app?.let { persist(it) }
    }

    fun resume(ctx: Context, id: String) {
        val j = jobs[id] ?: return
        if (j.status !in listOf("paused", "waiting", "scheduled")) return
        j.status = "queued"
        j.phase = "Waiting"
        j.opts.remove("startAt")
        persist(ctx)
        startService(ctx)
    }

    // ---- unfinished downloads survive closing Satas or restarting the phone (sealed pref "dl_queue")

    private val live = setOf("queued", "running", "paused", "scheduled", "waiting")
    @Volatile private var restored = false

    fun persist(ctx: Context) {
        val a = JSONArray()
        synchronized(order) { order.mapNotNull { jobs[it] }.filter { it.status in live }.forEach { a.put(it.toJson()) } }
        try { Prefs.put(ctx, "dl_queue", a.toString()) } catch (_: Exception) {}
    }

    /** Brings back the unfinished downloads after Satas was closed. Running ones come back paused. */
    fun restore(ctx: Context) {
        if (restored) return
        restored = true
        app = ctx.applicationContext
        val a = try { JSONArray(Prefs.get(ctx, "dl_queue") ?: "[]") } catch (_: Exception) { JSONArray() }
        for (k in 0 until a.length()) {
            val o = a.optJSONObject(k) ?: continue
            val id = o.optString("id")
            if (id.isBlank() || jobs.containsKey(id)) continue
            val j = Job(id, o.optString("url"), o.optString("kind", "video"), o.optString("quality", "best"), o.optString("title"),
                o.optString("thumb").ifBlank { null }, o.optBoolean("subs"), null, o.optString("name").ifBlank { null },
                o.optJSONObject("opts") ?: JSONObject())
            j.startAt = o.optLong("startAt")
            if (o.optString("status") == "scheduled") {
                j.status = "scheduled"
                j.phase = if (j.opts.optBoolean("wifi")) "Waits for Wi-Fi" else "Starts at " + java.text.SimpleDateFormat("h:mm a", java.util.Locale.US).format(java.util.Date(j.startAt))
            } else {
                j.status = "paused"
                j.phase = "Paused, tap ▶ to go on"
            }
            jobs[id] = j
            order.add(j.id)
        }
    }

    fun cfg(ctx: Context): JSONObject = try { JSONObject(Prefs.get(ctx, "dl_cfg") ?: "{}") } catch (_: Exception) { JSONObject() }

    fun onWifi(ctx: Context): Boolean {
        val cm = ctx.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
        return cm.activeNetwork != null && !cm.isActiveNetworkMetered
    }

    /** Forget finished/failed jobs from the live list (history keeps finished ones). */
    fun clearDone() {
        synchronized(order) {
            order.removeAll { val s = jobs[it]?.status; s == "done" || s == "failed" || s == "canceled" }
        }
        jobs.entries.removeAll { it.value.status == "done" || it.value.status == "failed" || it.value.status == "canceled" }
        app?.let { persist(it) }
    }

    fun retry(ctx: Context, id: String) {
        val o = jobs[id] ?: return
        val j = Job(id + "r", o.url, o.kind, o.quality, o.title, o.thumb, o.subs, o.cookie, o.name, o.opts)
        synchronized(order) { order.remove(id) }
        jobs.remove(id)
        add(ctx, j)
    }

    private val speedRe = Regex("""at\s+~?\s*([\d.]+\s*[KMGk]?i?B/s)""")

    /** Runs one job on the calling thread. */
    fun run(ctx: Context, j: Job) {
        if (j.status == "canceled") return
        j.status = "running"
        app = ctx.applicationContext
        // the folder is kept while a download is paused, so it goes on where it stopped
        val dir = File(ctx.getExternalFilesDir(null) ?: ctx.filesDir, "dl/${j.id}").apply { mkdirs() }
        try {
            if (j.kind == "file") {
                directDownload(j, dir)
            } else {
                ensure(ctx)
                j.phase = "Starting"
                try {
                    ytdlp(ctx, j, dir, safe = false)
                } catch (e: Throwable) {
                    if (j.status == "canceled" || j.status == "paused" || e is Engine.Stopped) throw e
                    val m = e.message ?: ""
                    if (j.progress >= 0.99f && dir.listFiles()?.any { it.length() > 50_000 && !it.name.endsWith(".part") } == true) throw e
                    val fixable = m.contains("403") || m.contains("Requested format is not available") || m.contains("fragment", true) ||
                        m.contains("Unable to download", true) || m.contains("HTTP Error", true)
                    if (!fixable) throw e
                    // second try: newest engine, simplest format, one connection
                    android.util.Log.w("SatasDl", "job ${j.id} retrying safely: ${m.take(200)}")
                    j.phase = "Retrying another way"
                    j.progress = 0f; j.lastPct = 0f
                    maybeUpdate(ctx, force = true)
                    dir.listFiles()?.forEach { it.delete() }
                    ytdlp(ctx, j, dir, safe = true)
                }
            }
            if (j.status == "canceled") throw Engine.Stopped()
            save(ctx, j, dir)
        } catch (e: Throwable) {
            if (j.status == "paused") {
                j.phase = "Paused"
                j.speed = ""
            } else if (j.status == "canceled" || e is Engine.Stopped) {
                j.status = "canceled"
                j.phase = "Canceled"
            } else if (j.kind != "file" && j.progress >= 0.99f && trySave(ctx, j, dir)) {
                // the video came down but an extra (cover picture, subtitles) couldn't be added: keep the video
                android.util.Log.w("SatasDl", "job ${j.id} saved without some extras: ${(e.message ?: "").take(300)}")
                j.phase = "Saved (some extras were skipped)"
            } else {
                j.status = "failed"
                android.util.Log.w("SatasDl", "job ${j.id} failed: ${(e.message ?: e.toString()).take(400)}")
                j.error = friendlyError(e.message ?: e.toString())
                j.phase = "Failed"
            }
        } finally {
            if (j.status != "paused") dir.deleteRecursively()
            persist(ctx)
        }
    }

    /** One yt-dlp run. safe = the plain fallback (best video + best sound, one connection, no picked tracks). */
    private fun ytdlp(ctx: Context, j: Job, dir: File, safe: Boolean) {
        var cf: File? = null
        try {
                val r = YtArgs(j.url)
                    .opt("-o", dir.absolutePath + "/%(title).90B [%(id)s].%(ext)s")
                    .opt("--no-playlist")
                    .opt("--no-mtime")
                    .opt("--no-warnings")
                    .opt("--newline")
                    .opt("--socket-timeout", "20")
                    .opt("--retries", "5")
                    .opt("--fragment-retries", "10")
                if (!safe) r.opt("-N", "4")
                if (!safe && isYt(j.url) && j.opts.optBoolean("fastYt", true)) r.opt("--extractor-args", FAST_YT)
                r.opt("--cache-dir", cacheDir(ctx))
                // speed limit from settings (e.g. "1M" = 1 MB/s)
                cfg(ctx).optString("rate").ifBlank { null }?.let { r.opt("-r", it) }
                when (j.kind) {
                    "video" -> {
                        val o = j.opts
                        val h = j.quality.toIntOrNull()
                        val container = if (o.optString("container") == "mkv") "mkv" else "mp4"
                        val aids = if (safe) emptyList() else strings(o.optJSONArray("audioIds"))
                        // chosen sound tracks (several languages) or the best one; fall back to best if a track is gone
                        // "bv" = picture only, so the picked sound tracks aren't doubled by a stream that already has sound
                        val a = aids.joinToString("+")
                        r.opt("-f", if (aids.isNotEmpty()) "bv+$a/bv*+$a/bv+ba/bv*+ba/b" else "bv+ba/bv*+ba/b")
                        if (aids.size > 1) r.opt("--audio-multistreams")
                        val sort = if (container == "mp4") "fps,vcodec:h264,acodec:aac" else "fps"
                        r.opt("-S", if (h != null) "res:$h,$sort" else "res,$sort")
                        r.opt("--merge-output-format", container)
                        // only a part of the video, e.g. "1:20-2:05"
                        o.optString("section").ifBlank { null }?.let { r.opt("--download-sections", "*$it") }
                        val langs = strings(o.optJSONArray("subs"))
                        if (langs.isNotEmpty() || j.subs) {
                            r.opt("--write-subs")
                            if (o.optBoolean("autoSubs")) r.opt("--write-auto-subs")
                            r.opt("--sub-langs", if (langs.isNotEmpty()) langs.joinToString(",") else "en.*,bn.*,hi.*")
                            r.opt("--convert-subs", "srt")
                            r.opt("--embed-subs")
                        }
                        // title, artist, date, description, chapters and the cover picture go inside the file
                        r.opt("--embed-metadata")
                        r.opt("--embed-chapters")
                        r.opt("--embed-thumbnail").opt("--convert-thumbnails", "jpg")
                    }
                    "audio" -> {
                        val aids = if (safe) emptyList() else strings(j.opts.optJSONArray("audioIds"))
                        r.opt("-f", if (aids.isNotEmpty()) "${aids.first()}/ba/b" else "ba/b")
                        r.opt("-x")
                        r.opt("--audio-format", if (j.quality == "best") "best" else j.quality)
                        r.opt("--audio-quality", "0")
                        j.opts.optString("section").ifBlank { null }?.let { r.opt("--download-sections", "*$it") }
                        r.opt("--embed-metadata")
                        if (j.quality == "mp3" || j.quality == "m4a") r.opt("--embed-thumbnail").opt("--convert-thumbnails", "jpg")
                    }
                    "image" -> {
                        r.opt("--skip-download")
                        r.opt("--write-thumbnail")
                        r.opt("--convert-thumbnails", "jpg")
                    }
                }
                cf = cookieFile(ctx, j.url, j.cookie)
                if (cf != null) r.opt("--cookies", cf.absolutePath)
                j.opts.optString("referer").ifBlank { null }?.let { r.opt("--referer", it) }
                j.opts.optString("ua").ifBlank { null }?.let { r.opt("--add-header", "User-Agent:$it") }
                var part = 0
                Engine.run(r, j.id) { p, eta, line ->
                    when {
                        line.startsWith("[download]") && p >= 0 -> {
                            if (p + 20 < j.lastPct) part++ // a second stream (audio) started
                            j.lastPct = p
                            j.progress = p / 100f
                            j.eta = eta
                            speedRe.find(line)?.let { j.speed = it.groupValues[1].replace(" ", "") }
                            j.phase = when {
                                j.kind == "audio" -> "Downloading audio"
                                part == 0 -> "Downloading"
                                else -> "Downloading audio"
                            }
                        }
                        line.startsWith("[Merger]") -> { j.phase = "Joining video and sound"; j.progress = 1f; j.speed = "" }
                        line.startsWith("[ExtractAudio]") -> { j.phase = "Making ${j.quality.uppercase()}"; j.progress = 1f; j.speed = "" }
                        line.startsWith("[EmbedSubtitle]") -> j.phase = "Adding subtitles"
                        line.startsWith("[EmbedThumbnail]") || line.startsWith("[Metadata]") -> j.phase = "Adding details"
                        line.startsWith("[ThumbnailsConvertor]") -> j.phase = "Saving picture"
                    }
                }
        } finally {
            cf?.delete()
        }
    }

    private val subExt = listOf("srt", "vtt", "ass", "ssa", "lrc")

    /** Moves the finished file(s) into Download/Satas. */
    private fun save(ctx: Context, j: Job, dir: File) {
        val files = dir.listFiles()?.filter { it.isFile && !it.name.endsWith(".part") && !it.name.endsWith(".ytdl") && it.length() > 0 && !it.name.contains(".temp.") }.orEmpty()
        val keep = when (j.kind) {
            "image" -> files.filter { it.extension.lowercase() in listOf("jpg", "jpeg", "png", "webp") }
            "file" -> files
            else -> {
                val media = files.filter { it.extension.lowercase() !in subExt + listOf("webp", "jpg", "jpeg", "png", "json") }
                    .sortedByDescending { it.length() }.take(1)
                val subs = if (j.opts.optBoolean("subFiles")) files.filter { it.extension.lowercase() in subExt } else emptyList()
                media + subs
            }
        }
        if (keep.isEmpty()) throw IllegalStateException("Nothing was saved")
        j.phase = "Saving to Downloads"
        val hide = j.opts.optBoolean("vault")
        if (hide) j.phase = "Hiding in the Satas vault"
        for (f in keep) {
            if (hide) { HiddenFiles.add(ctx, f); SecureBox.takeOldVault(ctx); continue } // vault files stay out of the history list too
            val uri = saveToDownloads(ctx, f, if (cfg(ctx).optBoolean("siteFolders", true)) siteName(j.opts.optString("referer").ifBlank { j.url }) else null)
            if (f.extension.lowercase() !in subExt) History.add(ctx, j, f.name, f.length(), uri, mimeOf(f.name))
        }
        android.util.Log.d("SatasDl", "job ${j.id} saved ${keep.size} file(s)")
        j.status = "done"
        j.progress = 1f
        j.phase = if (hide) "Hidden in the Satas vault" else "Saved"
        j.speed = ""
    }

    private fun trySave(ctx: Context, j: Job, dir: File): Boolean = try {
        val media = dir.listFiles()?.any { it.isFile && it.extension.lowercase() in listOf("mp4", "mkv", "webm", "mp3", "m4a", "opus", "ogg", "mov") && it.length() > 50_000 } == true
        if (media) { save(ctx, j, dir); true } else false
    } catch (_: Throwable) { false }

    fun friendlyError(raw: String): String {
        val m = raw.lines().lastOrNull { it.contains("ERROR") }?.substringAfter("ERROR:")?.trim() ?: raw.lines().firstOrNull { it.isNotBlank() } ?: raw
        return when {
            m.contains("Unsupported URL", true) -> "This site isn't supported for video. Try \"Pictures on this page\" or a direct file link."
            m.contains("login", true) || m.contains("cookies", true) || m.contains("authentication", true) ->
                "This needs a login. Sign in with the Satas browser, turn on \"Use browser login\", then try again."
            m.contains("Private video", true) -> "This video is private."
            m.contains("not available", true) -> "This video isn't available (removed, private or blocked in your country)."
            m.contains("Unable to resolve", true) || m.contains("Failed to resolve", true) || m.contains("Network is unreachable", true) -> "No internet connection."
            m.contains("Sign in to confirm", true) -> "YouTube wants a sign-in for this one. Update the engine, or sign in with the Satas browser."
            m.contains("HTTP Error 403", true) -> "The site refused the download (403). Update the engine and try again."
            m.contains("No space", true) -> "Phone storage is full."
            else -> m.take(300)
        }
    }

    private fun rateBytes(r: String): Long {
        val m = Regex("""^([\d.]+)([KkMm]?)$""").find(r.trim()) ?: return 0
        val v = m.groupValues[1].toDoubleOrNull() ?: return 0
        return (v * when (m.groupValues[2].lowercase()) { "k" -> 1024.0; "m" -> 1048576.0; else -> 1.0 }).toLong()
    }

    private fun directDownload(j: Job, dir: File) {
        var url = j.url
        var conn: HttpURLConnection? = null
        for (hop in 0 until 8) {
            val c = URL(url).openConnection() as HttpURLConnection
            c.instanceFollowRedirects = false
            c.connectTimeout = 20000
            c.readTimeout = 30000
            c.setRequestProperty("User-Agent", j.opts.optString("ua").ifBlank { UA })
            j.opts.optString("referer").ifBlank { null }?.let { c.setRequestProperty("Referer", it) }
            if (!j.cookie.isNullOrBlank()) c.setRequestProperty("Cookie", j.cookie)
            val code = c.responseCode
            if (code in 300..399) {
                val loc = c.getHeaderField("Location") ?: break
                url = URL(URL(url), loc).toString()
                c.disconnect()
                continue
            }
            if (code >= 400) throw IllegalStateException("The server said $code")
            conn = c
            break
        }
        val c = conn ?: throw IllegalStateException("Too many redirects")
        val name = safeName(j.name ?: nameFrom(c, url))
        val out = File(dir, name)
        val total = c.contentLengthLong
        j.total = total
        j.phase = "Downloading"
        var done = 0L
        val capBps = rateBytes(app?.let { cfg(it).optString("rate") } ?: "")
        val startT = System.currentTimeMillis()
        var lastT = System.currentTimeMillis()
        var lastB = 0L
        c.inputStream.use { inp ->
            out.outputStream().use { o ->
                val buf = ByteArray(64 * 1024)
                while (true) {
                    if (j.status == "canceled" || j.status == "paused") throw Engine.Stopped()
                    val n = inp.read(buf)
                    if (n < 0) break
                    o.write(buf, 0, n)
                    done += n
                    if (capBps > 0) {
                        // speed limit: sleep until the average is back under the cap
                        val ahead = done * 1000 / capBps - (System.currentTimeMillis() - startT)
                        if (ahead > 0) Thread.sleep(minOf(ahead, 2000))
                    }
                    val now = System.currentTimeMillis()
                    if (now - lastT >= 700) {
                        val bps = (done - lastB) * 1000.0 / (now - lastT)
                        j.speed = fmtBytes(bps) + "/s"
                        if (total > 0) {
                            j.progress = done.toFloat() / total
                            j.eta = if (bps > 0) ((total - done) / bps).toLong() else -1
                        } else {
                            j.phase = "Downloading " + fmtBytes(done.toDouble())
                        }
                        lastT = now
                        lastB = done
                    }
                }
            }
        }
        c.disconnect()
    }

    private fun nameFrom(c: HttpURLConnection, url: String): String {
        c.getHeaderField("Content-Disposition")?.let { cd ->
            Regex("""filename\*=(?:UTF-8'')?([^;]+)""", RegexOption.IGNORE_CASE).find(cd)?.let {
                return Uri.decode(it.groupValues[1].trim('"', ' '))
            }
            Regex("""filename="?([^";]+)"?""", RegexOption.IGNORE_CASE).find(cd)?.let { return it.groupValues[1].trim() }
        }
        var n = Uri.parse(url).lastPathSegment ?: "file"
        if (!n.contains('.')) {
            val ext = MimeTypeMap.getSingleton().getExtensionFromMimeType(c.contentType?.substringBefore(';')?.trim())
            if (ext != null) n = "$n.$ext"
        }
        return n
    }

    private fun safeName(n: String) = n.replace(Regex("""[\\/:*?"<>|\u0000-\u001f]"""), "_").take(150).ifBlank { "file" }

    fun fmtBytes(b: Double): String = when {
        b >= 1e9 -> String.format("%.2f GB", b / 1e9)
        b >= 1e6 -> String.format("%.1f MB", b / 1e6)
        b >= 1e3 -> String.format("%.0f KB", b / 1e3)
        else -> String.format("%.0f B", b)
    }

    fun mimeOf(name: String): String = when (val e = name.substringAfterLast('.', "").lowercase()) {
        "srt" -> "application/x-subrip"
        "vtt" -> "text/vtt"
        "mkv" -> "video/x-matroska"
        else -> MimeTypeMap.getSingleton().getMimeTypeFromExtension(e) ?: "application/octet-stream"
    }

    /** Moves a finished file into Download/Satas and returns its content:// address. */
    /** The folder name for a site: Download/Satas/YouTube, /Facebook … */
    fun siteName(url: String): String? {
        val h = try { Uri.parse(url).host?.lowercase()?.removePrefix("www.")?.removePrefix("m.") } catch (_: Exception) { null } ?: return null
        return when {
            h.contains("youtube") || h == "youtu.be" -> "YouTube"
            h.contains("facebook") || h == "fb.watch" -> "Facebook"
            h.contains("instagram") -> "Instagram"
            h.contains("tiktok") -> "TikTok"
            h == "x.com" || h.contains("twitter") -> "X"
            h.contains("reddit") -> "Reddit"
            h.contains("vimeo") -> "Vimeo"
            h.contains("dailymotion") -> "Dailymotion"
            else -> h.split('.').let { p -> if (p.size >= 2) p[p.size - 2] else p[0] }.replaceFirstChar { it.uppercase() }.take(30)
        }
    }

    fun saveOut(ctx: Context, f: File): String = saveToDownloads(ctx, f, null)

    private fun saveToDownloads(ctx: Context, f: File, sub: String? = null): String {
        val folder = "Satas" + (sub?.let { "/" + it.replace(Regex("[^A-Za-z0-9 ._-]"), "") } ?: "")
        val cr = ctx.contentResolver
        if (Build.VERSION.SDK_INT >= 29) {
            val v = ContentValues().apply {
                put(MediaStore.Downloads.DISPLAY_NAME, f.name)
                put(MediaStore.Downloads.MIME_TYPE, mimeOf(f.name))
                put(MediaStore.Downloads.RELATIVE_PATH, Environment.DIRECTORY_DOWNLOADS + "/" + folder)
                put(MediaStore.Downloads.IS_PENDING, 1)
            }
            val uri = cr.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, v) ?: throw IllegalStateException("Could not create the file in Downloads")
            try {
                cr.openOutputStream(uri)!!.use { o -> f.inputStream().use { it.copyTo(o, 1 shl 16) } }
            } catch (e: Exception) {
                cr.delete(uri, null, null)
                throw e
            }
            v.clear()
            v.put(MediaStore.Downloads.IS_PENDING, 0)
            cr.update(uri, v, null, null)
            return uri.toString()
        }
        val d = File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS), folder).apply { mkdirs() }
        val dest = File(d, f.name)
        f.copyTo(dest, overwrite = true)
        return Uri.fromFile(dest).toString()
    }

    // ---------------------------------------------------------------- history (sealed pref "downloads")

    object History {
        private const val KEY = "downloads"
        private val lock = Any()

        fun read(ctx: Context): JSONArray = try { JSONArray(Prefs.get(ctx, KEY) ?: "[]") } catch (_: Exception) { JSONArray() }

        fun add(ctx: Context, j: Job, name: String, size: Long, uri: String, mime: String) = synchronized(lock) {
            val a = read(ctx)
            val o = JSONObject()
                .put("id", j.id + "_" + a.length())
                .put("url", j.url)
                .put("kind", j.kind)
                .put("quality", j.quality)
                .put("title", j.title.ifBlank { name })
                .put("name", name)
                .put("size", size)
                .put("uri", uri)
                .put("mime", mime)
                .put("at", System.currentTimeMillis())
            j.thumb?.let { o.put("thumb", it) }
            val n = JSONArray().put(o)
            for (i in 0 until minOf(a.length(), 999)) n.put(a.get(i))
            Prefs.put(ctx, KEY, n.toString())
        }

        fun remove(ctx: Context, id: String, deleteFile: Boolean): Boolean = synchronized(lock) {
            val a = read(ctx)
            val n = JSONArray()
            var ok = true
            for (i in 0 until a.length()) {
                val o = a.getJSONObject(i)
                if (o.optString("id") == id) {
                    if (deleteFile) ok = try {
                        val u = Uri.parse(o.optString("uri"))
                        if (u.scheme == "file") File(u.path!!).delete() else ctx.contentResolver.delete(u, null, null) > 0
                    } catch (_: Exception) { false }
                    continue
                }
                n.put(o)
            }
            Prefs.put(ctx, KEY, n.toString())
            ok
        }

        /** Drops entries whose file was deleted outside Satas. */
        fun exists(ctx: Context, uri: String): Boolean = try {
            val u = Uri.parse(uri)
            if (u.scheme == "file") File(u.path!!).exists()
            else ctx.contentResolver.query(u, arrayOf(MediaStore.MediaColumns._ID), null, null, null)?.use { it.count > 0 } ?: false
        } catch (_: Exception) { false }
    }
}

/** Keeps downloads going when Satas is in the background, with a progress notification. */
class DlService : Service() {
    private val pool = Executors.newFixedThreadPool(2)
    private val main = Handler(Looper.getMainLooper())
    private lateinit var nm: NotificationManager
    private val running = java.util.Collections.synchronizedSet(HashSet<String>())

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        nm = getSystemService(NOTIFICATION_SERVICE) as NotificationManager
        if (Build.VERSION.SDK_INT >= 26) {
            nm.createNotificationChannel(NotificationChannel(CH, "Downloads", NotificationManager.IMPORTANCE_LOW).apply { setShowBadge(false) })
            nm.createNotificationChannel(NotificationChannel(CH_DONE, "Finished downloads", NotificationManager.IMPORTANCE_DEFAULT))
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_CANCEL_ALL) {
            Dl.jobs.values.forEach { if (it.status == "queued" || it.status == "running") Dl.cancel(it.id) }
        }
        val n = notification()
        if (Build.VERSION.SDK_INT >= 34) startForeground(ID, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC) else startForeground(ID, n)
        Dl.app = applicationContext
        if (Dl.cfg(this).optBoolean("wifiOnly") && !Dl.onWifi(this)) {
            // "Wi-Fi only" is on and the phone is on mobile data: wait, the system wakes Satas on Wi-Fi
            for (j in Dl.jobs.values) if (j.status == "queued") { j.status = "waiting"; j.phase = "Waiting for Wi-Fi" }
            Dl.persist(this)
            DlJob.schedule(this)
        }
        for (j in Dl.jobs.values) {
            if (j.status == "queued" && running.add(j.id)) {
                pool.execute {
                    try { Dl.run(this, j) } finally {
                        running.remove(j.id)
                        main.post { finished(j) }
                    }
                }
            }
        }
        main.removeCallbacks(tick)
        main.post(tick)
        return START_NOT_STICKY
    }

    private val tick = object : Runnable {
        override fun run() {
            if (running.isEmpty()) {
                stopForeground(STOP_FOREGROUND_REMOVE)
                stopSelf()
                return
            }
            nm.notify(ID, notification())
            main.postDelayed(this, 1000)
        }
    }

    private fun openApp(): PendingIntent = PendingIntent.getActivity(
        this, 31, Intent(this, MainActivity::class.java).putExtra("open", "downloads").addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
        PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
    )

    private fun notification(): Notification {
        val act = Dl.jobs.values.filter { it.status == "running" || it.status == "queued" }
        val cur = act.firstOrNull { it.status == "running" }
        val b = (if (Build.VERSION.SDK_INT >= 26) Notification.Builder(this, CH) else @Suppress("DEPRECATION") Notification.Builder(this))
            .setSmallIcon(R.drawable.ic_stat_satas)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setContentIntent(openApp())
            .setContentTitle(if (act.size > 1) "Downloading ${act.size} items" else (cur?.title?.ifBlank { "Downloading" } ?: "Starting download"))
            .setContentText(cur?.let { listOf(it.phase, it.speed, (it.progress * 100).toInt().toString() + "%").filter { s -> s.isNotBlank() }.joinToString(" · ") } ?: "Waiting")
            .addAction(Notification.Action.Builder(null, "Cancel all",
                PendingIntent.getService(this, 32, Intent(this, DlService::class.java).setAction(ACTION_CANCEL_ALL), PendingIntent.FLAG_IMMUTABLE)).build())
        if (cur != null) b.setProgress(100, (cur.progress * 100).toInt(), cur.progress <= 0f)
        return b.build()
    }

    private fun finished(j: Dl.Job) {
        if (j.status != "done" && j.status != "failed") return
        val b = (if (Build.VERSION.SDK_INT >= 26) Notification.Builder(this, CH_DONE) else @Suppress("DEPRECATION") Notification.Builder(this))
            .setSmallIcon(R.drawable.ic_stat_satas)
            .setAutoCancel(true)
            .setContentIntent(openApp())
            .setContentTitle(if (j.status == "done") "Downloaded" else "Download failed")
            .setContentText(if (j.status == "done") j.title else j.error)
        try { nm.notify(j.id.hashCode(), b.build()) } catch (_: Exception) {}
    }

    override fun onDestroy() {
        pool.shutdownNow()
        super.onDestroy()
    }

    companion object {
        const val CH = "downloads"
        const val CH_DONE = "downloads_done"
        const val ID = 4401
        const val ACTION_CANCEL_ALL = "cancel_all"
    }
}

/**
 * Wakes Satas for "Download tonight", "next time on Wi-Fi" and "Wi-Fi only" downloads.
 * JobScheduler waits for the time and the network, even after a restart.
 */
class DlJob : JobService() {
    override fun onStartJob(params: JobParameters): Boolean {
        Dl.restore(this)
        val now = System.currentTimeMillis()
        val wifiOnly = Dl.cfg(this).optBoolean("wifiOnly")
        val wifi = Dl.onWifi(this)
        for (j in Dl.jobs.values) {
            val ready = when (j.status) {
                "scheduled" -> j.startAt <= now + 60_000 && (wifi || !(j.opts.optBoolean("wifi") || wifiOnly))
                "waiting" -> wifi || !wifiOnly
                else -> false
            }
            if (ready) { j.status = "queued"; j.phase = "Waiting"; j.opts.remove("startAt") }
        }
        Dl.persist(this)
        if (Dl.jobs.values.none { it.status == "queued" }) {
            schedule(this)
            return false
        }
        return try {
            Dl.startService(this)
            schedule(this)
            false
        } catch (e: Exception) {
            // Android may not let a background app start the download service: run them here instead
            Thread {
                for (j in Dl.jobs.values.filter { it.status == "queued" }) Dl.run(this, j)
                schedule(this)
                jobFinished(params, false)
            }.start()
            true
        }
    }

    override fun onStopJob(params: JobParameters): Boolean {
        Dl.jobs.values.filter { it.status == "running" }.forEach { Dl.pause(it.id) }
        return true
    }

    companion object {
        private const val JOB_ID = 4410

        /** (Re)plans the next wake-up from the scheduled and waiting downloads. */
        fun schedule(ctx: Context) {
            val js = ctx.getSystemService(Context.JOB_SCHEDULER_SERVICE) as JobScheduler
            val wifiOnly = Dl.cfg(ctx).optBoolean("wifiOnly")
            val pend = Dl.jobs.values.filter { it.status == "scheduled" || it.status == "waiting" }
            if (pend.isEmpty()) { js.cancel(JOB_ID); return }
            val now = System.currentTimeMillis()
            val first = pend.minOf { if (it.status == "waiting") now else it.startAt }
            val needWifi = wifiOnly || pend.all { it.status == "waiting" || it.opts.optBoolean("wifi") }
            val b = JobInfo.Builder(JOB_ID, ComponentName(ctx, DlJob::class.java))
                .setRequiredNetworkType(if (needWifi) JobInfo.NETWORK_TYPE_UNMETERED else JobInfo.NETWORK_TYPE_ANY)
                .setMinimumLatency(maxOf(0L, first - now))
                .setPersisted(true)
            try { js.schedule(b.build()) } catch (e: Exception) { android.util.Log.w("SatasDl", "schedule failed: ${e.message}") }
        }
    }
}
