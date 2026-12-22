package com.satas.phone

import android.content.Context
import android.util.Log
import org.apache.commons.compress.archivers.zip.ZipFile
import org.json.JSONObject
import java.io.File
import java.io.InputStream
import java.net.HttpURLConnection
import java.net.URL
import java.security.MessageDigest
import java.util.concurrent.ConcurrentHashMap
import java.util.zip.ZipInputStream

/** One command for yt-dlp: options first, the link last. */
class YtArgs(private val link: String? = null) {
    private val list = ArrayList<String>()
    fun opt(name: String, value: String? = null): YtArgs {
        list += name
        if (value != null) list += value
        return this
    }
    fun has(name: String) = name in list
    fun build(): List<String> = if (link == null) list else list + listOf("--", link)
}

/**
 * Satas' own runner for yt-dlp. yt-dlp, Python, FFmpeg and QuickJS are separate programs that lie beside the app
 * (nativeLibraryDir, the only place Android lets an app start programs from). Satas starts them and reads what they print.
 */
object Engine {
    class Stopped : Exception("Stopped")
    class Failed(m: String) : Exception(m)
    class Result(val out: String, val err: String)

    /** The yt-dlp inside the APK. A newer one from GitHub is used as soon as there is one. */
    private const val BUNDLED = "2025.11.12"
    private const val REPO = "yt-dlp/yt-dlp"

    @Volatile private var script: File? = null
    private lateinit var bin: File
    private lateinit var py: File
    private lateinit var ff: File
    private lateinit var tmp: File

    private fun root(ctx: Context) = File(ctx.noBackupFilesDir, "engine").apply { mkdirs() }

    @Synchronized
    fun init(ctx: Context) {
        if (script != null) return
        val root = root(ctx)
        bin = File(ctx.applicationInfo.nativeLibraryDir)
        tmp = ctx.cacheDir
        py = File(libs(root, "python"), "usr")
        ff = File(libs(root, "ffmpeg"), "usr")
        // half-unpacked folders of a run that was cut off
        root.listFiles()?.filter { it.name.endsWith(".new") }?.forEach { it.deleteRecursively() }
        if (installed(root).none { it.second >= BUNDLED }) {
            ctx.resources.openRawResource(R.raw.ytdlp).use { unpackScript(it, root, BUNDLED) }
        }
        val all = installed(root)
        script = all.first().first
        all.drop(1).forEach { it.first.deleteRecursively() }
    }

    /** Every complete yt-dlp folder with its version, newest first. Versions are dates, so text order is right. */
    private fun installed(root: File): List<Pair<File, String>> = root.listFiles().orEmpty()
        .filter { it.name.startsWith("yt-dlp-") && !it.name.endsWith(".new") && File(it, "__main__.py").exists() }
        .map { it to it.name.removePrefix("yt-dlp-") }.sortedByDescending { it.second }

    fun version(ctx: Context): String {
        init(ctx)
        return script!!.name.removePrefix("yt-dlp-")
    }

    /** Unpacks libpython.zip.so / libffmpeg.zip.so once per version of the file. */
    private fun libs(root: File, name: String): File {
        val zip = File(bin, "lib$name.zip.so")
        val dir = File(root, "$name-${zip.length()}")
        if (dir.isDirectory) return dir
        root.listFiles()?.filter { it.name.startsWith("$name-") }?.forEach { it.deleteRecursively() }
        val part = File(root, "$name-${zip.length()}.new").apply { mkdirs() }
        val base = part.canonicalPath + File.separator
        ZipFile(zip).use { z ->
            for (e in z.entries) {
                val out = File(part, e.name)
                if (!(out.absolutePath + File.separator).startsWith(part.absolutePath + File.separator) || ".." in e.name) continue
                if (e.isDirectory) { out.mkdirs(); continue }
                out.parentFile?.mkdirs()
                if (e.isUnixSymlink) {
                    val to = z.getUnixSymlink(e)
                    if (!File(out.parentFile, to).canonicalPath.startsWith(base)) continue
                    out.delete()
                    android.system.Os.symlink(to, out.absolutePath)
                } else {
                    z.getInputStream(e).use { i -> out.outputStream().use { i.copyTo(it) } }
                }
            }
        }
        if (!part.renameTo(dir)) throw Failed("Could not unpack $name. Is the storage full?")
        return dir
    }

    /**
     * yt-dlp comes as one zip with a "#!" line in front. Python can't keep compiled code inside a zip, so it would
     * compile everything on every run; from a folder the second run starts in a few seconds.
     */
    private fun unpackScript(src: InputStream, root: File, version: String): File {
        val part = File(root, "yt-dlp-$version.new").apply { deleteRecursively(); mkdirs() }
        val base = part.canonicalPath + File.separator
        val inp = src.buffered(1 shl 16)
        inp.mark(1 shl 14)
        val head = ByteArray(4096)
        var n = 0
        while (n < head.size) { val k = inp.read(head, n, head.size - n); if (k < 0) break; n += k }
        val at = (0 until n - 4).firstOrNull { head[it] == 0x50.toByte() && head[it + 1] == 0x4B.toByte() && head[it + 2] == 3.toByte() && head[it + 3] == 4.toByte() }
            ?: throw Failed("This is not a yt-dlp file")
        inp.reset()
        var left = at.toLong()
        while (left > 0) { val k = inp.skip(left); if (k <= 0) break; left -= k }
        ZipInputStream(inp).use { z ->
            while (true) {
                val e = z.nextEntry ?: break
                val out = File(part, e.name)
                if (!out.canonicalPath.startsWith(base)) continue
                if (e.isDirectory) { out.mkdirs(); continue }
                out.parentFile?.mkdirs()
                out.outputStream().use { z.copyTo(it) }
            }
        }
        if (!File(part, "__main__.py").exists()) throw Failed("The yt-dlp file is not complete")
        val dir = File(root, "yt-dlp-$version")
        dir.deleteRecursively()
        if (!part.renameTo(dir)) throw Failed("Could not unpack yt-dlp. Is the storage full?")
        return dir
    }

    // ---------------------------------------------------------------- run

    private val running = ConcurrentHashMap<String, Process>()
    private val stopped: MutableSet<String> = ConcurrentHashMap.newKeySet()
    private val pct = Regex("""^\[download]\s+([\d.]+)%""")
    private val etaRe = Regex("""ETA\s+(?:(\d+):)?(\d+):(\d+)""")

    /** Ends the run that was started with this id; that run() then throws [Stopped]. */
    fun stop(id: String) {
        val p = running[id] ?: return
        stopped += id
        p.destroy()
    }

    /** onLine gets: percent (-1 if the line has none), seconds left (-1 if not known), the line. */
    fun run(args: YtArgs, id: String? = null, onLine: ((Float, Long, String) -> Unit)? = null): Result {
        val main = script ?: throw Failed("The download engine is not ready")
        val cmd = arrayListOf(File(bin, "libpython.so").path, main.path)
        cmd += listOf("--js-runtimes", "quickjs:" + File(bin, "libqjs.so").path)
        cmd += listOf("--ffmpeg-location", File(bin, "libffmpeg.so").path)
        if (!args.has("--cache-dir")) cmd += listOf("--cache-dir", File(tmp, "ytdlp").apply { mkdirs() }.path)
        cmd += args.build()
        val pb = ProcessBuilder(cmd).directory(tmp)
        pb.environment().apply {
            put("LD_LIBRARY_PATH", "$py/lib:$ff/lib")
            put("PYTHONHOME", py.path)
            put("SSL_CERT_FILE", "$py/etc/tls/cert.pem")
            put("HOME", py.path)
            put("TMPDIR", tmp.path)
            put("PYTHONIOENCODING", "utf-8")
            put("PATH", (System.getenv("PATH") ?: "/system/bin") + ":" + bin.path)
        }
        val p = pb.start()
        if (id != null) running[id] = p
        try {
            p.outputStream.close()
            val err = StringBuilder()
            val reader = Thread {
                try {
                    p.errorStream.bufferedReader().forEachLine { synchronized(err) { if (err.length < 200_000) err.append(it).append('\n') } }
                } catch (_: Exception) { /* closed when the run is stopped */ }
            }.apply { isDaemon = true; start() }
            val out = StringBuilder()
            try {
                p.inputStream.bufferedReader().forEachLine { line ->
                    out.append(line).append('\n')
                    if (onLine != null) {
                        val f = pct.find(line)?.groupValues?.get(1)?.toFloatOrNull() ?: -1f
                        val eta = etaRe.find(line)?.groupValues?.let { (it[1].toLongOrNull() ?: 0) * 3600 + it[2].toLong() * 60 + it[3].toLong() } ?: -1L
                        onLine(f, eta, line)
                    }
                }
            } catch (e: java.io.IOException) {
                if (id == null || id !in stopped) throw e
            }
            val code = p.waitFor()
            reader.join(2000)
            if (id != null && id in stopped) throw Stopped()
            val e = synchronized(err) { err.toString() }
            if (code != 0) throw Failed(e.ifBlank { "yt-dlp stopped with code $code" })
            return Result(out.toString(), e)
        } catch (e: InterruptedException) {
            p.destroy()
            throw Stopped()
        } finally {
            if (id != null) { running.remove(id); stopped.remove(id) }
            if (p.isAlive) p.destroy()
        }
    }

    // ---------------------------------------------------------------- update

    private fun open(url: String): HttpURLConnection = (URL(url).openConnection() as HttpURLConnection).apply {
        connectTimeout = 15_000
        readTimeout = 30_000
        setRequestProperty("User-Agent", "Satas")
        if (responseCode != 200) { disconnect(); throw Failed("GitHub answered $responseCode") }
    }

    private fun text(url: String) = open(url).let { c -> try { c.inputStream.bufferedReader().readText() } finally { c.disconnect() } }

    /** Gets the newest yt-dlp from its own GitHub page, checks its fingerprint and uses it from the next run on. */
    fun update(ctx: Context): Boolean {
        init(ctx)
        val tag = JSONObject(text("https://api.github.com/repos/$REPO/releases/latest")).optString("tag_name")
        if (!Regex("""\d{4}\.\d{2}\.\d{2}(\.\d+)?""").matches(tag)) throw Failed("GitHub did not name a version")
        if (tag <= version(ctx)) return false
        val from = "https://github.com/$REPO/releases/download/$tag"
        val want = text("$from/SHA2-256SUMS").lines().map { it.trim().split(Regex("\\s+")) }
            .firstOrNull { it.size == 2 && it[1].removePrefix("*") == "yt-dlp" }?.get(0) ?: throw Failed("No fingerprint for yt-dlp $tag")
        val f = File.createTempFile("ytdlp", ".new", ctx.cacheDir)
        try {
            val md = MessageDigest.getInstance("SHA-256")
            val c = open("$from/yt-dlp")
            try {
                c.inputStream.use { i -> f.outputStream().use { o ->
                    val b = ByteArray(1 shl 16)
                    while (true) { val n = i.read(b); if (n < 0) break; md.update(b, 0, n); o.write(b, 0, n) }
                } }
            } finally { c.disconnect() }
            if (!md.digest().joinToString("") { "%02x".format(it) }.equals(want, true)) throw Failed("The new yt-dlp did not arrive whole")
            // the old folder stays until the next start: a download may still be using it
            script = f.inputStream().use { unpackScript(it, root(ctx), tag) }
            Log.d("SatasDl", "yt-dlp is now $tag")
            return true
        } finally {
            f.delete()
        }
    }
}
