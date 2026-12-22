package com.satas.phone

import android.app.Activity
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.usage.UsageEvents
import android.app.usage.UsageStatsManager
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.ImageFormat
import android.hardware.camera2.CameraCaptureSession
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraDevice
import android.hardware.camera2.CameraManager
import android.hardware.camera2.CaptureRequest
import android.media.AudioManager
import android.media.AudioRecordingConfiguration
import android.media.ImageReader
import android.net.Uri
import android.net.VpnService
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.HandlerThread
import android.os.Looper
import android.os.ParcelFileDescriptor
import android.provider.MediaStore
import android.provider.OpenableColumns
import android.util.Base64
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import org.json.JSONArray
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.InputStream
import java.net.HttpURLConnection
import java.net.URL
import java.security.MessageDigest
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import java.util.zip.ZipEntry
import java.util.zip.ZipOutputStream
import javax.crypto.Mac
import javax.crypto.spec.SecretKeySpec

private fun hex(b: ByteArray) = b.joinToString("") { "%02x".format(it) }

/** Music mixer, scanner, duplicates and the newer security tools, called from the Flutter screens. */
class Bridge3(private val a: Activity) {
    private val bg = Executors.newCachedThreadPool()
    private val main = Handler(Looper.getMainLooper())
    private var waiting: MethodChannel.Result? = null
    private var block: List<String> = emptyList()
    // when Satas is in front it can see that something newer was copied, and leaves that alone
    private val wipe = Runnable { val cb = a.getSystemService(android.content.ClipboardManager::class.java); if (cb.primaryClipDescription?.label?.let { it == "satas" } != false) cb.clearPrimaryClip() }

    private fun async(r: MethodChannel.Result, f: () -> Any?) = bg.execute {
        try { val v = f(); main.post { r.success(v) } } catch (e: Throwable) { main.post { r.error("ERR", e.message ?: e.toString(), null) } }
    }

    private fun ask(r: MethodChannel.Result, i: Intent, code: Int) {
        waiting?.success(null); waiting = r
        try { a.startActivityForResult(i, code) } catch (e: Exception) { waiting = null; r.error("ERR", e.message, null) }
    }

    fun handle(call: MethodCall, r: MethodChannel.Result): Boolean = try { run(call, r) } catch (e: Throwable) {
        android.util.Log.w("SatasTools", call.method, e)
        r.error("ERR", e.message ?: e.javaClass.simpleName, null); true
    }

    private fun run(call: MethodCall, r: MethodChannel.Result): Boolean {
        fun s(k: String) = call.argument<String>(k) ?: ""
        fun l(k: String) = call.argument<List<String>>(k) ?: emptyList()
        when (call.method) {
            "musicMixer" -> try { r.success(MusicCore.mixer(a, call.argument<String>("set")?.let { JSONObject(it) })) } catch (e: Exception) { r.error("ERR", e.message, null) }


            "docScan" -> {
                val o = com.google.mlkit.vision.documentscanner.GmsDocumentScannerOptions.Builder().setGalleryImportAllowed(true).setPageLimit(60)
                    .setResultFormats(com.google.mlkit.vision.documentscanner.GmsDocumentScannerOptions.RESULT_FORMAT_JPEG)
                    .setScannerMode(com.google.mlkit.vision.documentscanner.GmsDocumentScannerOptions.SCANNER_MODE_FULL).build()
                com.google.mlkit.vision.documentscanner.GmsDocumentScanning.getClient(o).getStartScanIntent(a)
                    .addOnSuccessListener { i -> waiting?.success(null); waiting = r; try { a.startIntentSenderForResult(i, 95, null, 0, 0, 0) } catch (e: Exception) { waiting = null; r.error("ERR", e.message, null) } }
                    .addOnFailureListener { r.error("ERR", "Google Play services could not open the scanner: ${it.message}", null) }
            }
            "docThumb" -> async(r) { DocMaker.thumb(a, s("path"), call.argument<Int>("size") ?: 500) }
            "docSave" -> async(r) { DocMaker.save(a, l("pages"), s("name"), s("format"), s("look"), call.argument<Boolean>("ocr") == true) }
            "docText" -> async(r) { DocMaker.text(a, l("pages"), s("look")) }
            "docDrop" -> async(r) { l("pages").forEach { DocMaker.own(a, it).delete() }; null }
            "qrScan" -> com.google.mlkit.vision.codescanner.GmsBarcodeScanning.getClient(a).startScan()
                .addOnSuccessListener { r.success(it.rawValue) }.addOnCanceledListener { r.success(null) }
                .addOnFailureListener { r.error("ERR", it.message, null) }

            "notePick" -> ask(r, Intent(Intent.ACTION_OPEN_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE).setType("*/*")
                .putExtra(Intent.EXTRA_MIME_TYPES, arrayOf("image/*", "application/pdf")).putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true), 96)
            "noteAdd" -> async(r) { l("pages").map { p -> val f = DocMaker.own(a, p); val t = NoteFiles.new(a, "jpg"); f.copyTo(t, true); NoteFiles.info(t, "Scan", "image/jpeg") } }
            "noteThumb" -> async(r) { NoteFiles.thumb(a, s("file"), call.argument<Int>("size") ?: 500) }
            "notePage" -> async(r) { NoteFiles.page(a, s("file"), call.argument<Int>("page") ?: 0) }
            "noteDelete" -> async(r) { l("files").forEach { NoteFiles.get(a, it).delete() }; null }
            "noteShare" -> { share(NoteFiles.get(a, s("file")), s("mime")); r.success(null) }

            "zipPick" -> ask(r, Intent(Intent.ACTION_OPEN_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE).setType("*/*").putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true), 4441)
            "zipOpen" -> ask(r, Intent(Intent.ACTION_OPEN_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE).setType("*/*").putExtra(Intent.EXTRA_MIME_TYPES, arrayOf("application/zip", "application/x-zip-compressed", "application/x-zip", "application/octet-stream")), 4442)
            "zipMake" -> async(r) { Zips.make(a, l("uris"), s("name")) }
            "zipExtract" -> async(r) { Zips.extract(a, l("names"), s("name")) }
            "zipClose" -> async(r) { Zips.temp(a).delete(); null }
            "zipProgress" -> r.success(Zips.progress)
            "zipStop" -> { Zips.stop = true; r.success(null) }

            "dupScan" -> async(r) { Dups.scan(a, l("dirs"), call.argument<Number>("min")?.toLong() ?: 1, call.argument<Boolean>("similar") == true) }
            "dupProgress" -> r.success(Dups.progress)
            "dupStop" -> { Dups.stop = true; r.success(null) }
            "dupThumb" -> async(r) { Dups.thumb(s("path")) }
            "dupDelete" -> async(r) { Dups.delete(a, l("paths"), call.argument<Boolean>("trash") != false) }
            "dupTrash" -> async(r) { Dups.trashList(a) }
            "dupRestore" -> async(r) { Dups.restore(a, l("ids")) }
            "dupEmpty" -> async(r) { Dups.empty(a, l("ids")) }

            "copySecret" -> {
                val cb = a.getSystemService(android.content.ClipboardManager::class.java)
                cb.setPrimaryClip(android.content.ClipData.newPlainText("satas", s("text")).apply { if (Build.VERSION.SDK_INT >= 33) description.extras = android.os.PersistableBundle().apply { putBoolean(android.content.ClipDescription.EXTRA_IS_SENSITIVE, true) } })
                main.removeCallbacks(wipe); main.postDelayed(wipe, 45_000)
                r.success(null)
            }
            "totp" -> async(r) { Safe.totp(s("secret"), call.argument<Int>("digits") ?: 6, call.argument<Int>("period") ?: 30, s("algo")) }
            "pwned" -> async(r) { Safe.pwned(s("pass")) }
            "linkTrace" -> async(r) { Safe.trace(s("url")) }
            "auth" -> Safe.auth(a, s("title")) { r.success(it) }
            "photoPick" -> ask(r, Intent(Intent.ACTION_OPEN_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE).setType("image/*").putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true), 97)
            "photoClean" -> async(r) { Safe.cleanPhotos(a, l("uris")) }
            "photoShare" -> {
                val u = ArrayList(l("files").map { androidx.core.content.FileProvider.getUriForFile(a, "${a.packageName}.files", Safe.cleaned(a, it)) })
                a.startActivity(Intent.createChooser(Intent(Intent.ACTION_SEND_MULTIPLE).setType("image/*").putParcelableArrayListExtra(Intent.EXTRA_STREAM, u).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION), "Share"))
                r.success(null)
            }
            "photoSave" -> async(r) { l("files").map { Dl.saveOut(a, Safe.cleaned(a, it)) }.size }
            "apkPick" -> ask(r, Intent(Intent.ACTION_OPEN_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE).setType("*/*").putExtra(Intent.EXTRA_MIME_TYPES, arrayOf("application/vnd.android.package-archive", "application/octet-stream")), 98)
            "netCheck" -> async(r) { Safe.netCheck() }

            "sensorLog" -> async(r) { SensorLog.read(a) }
            "sensorClear" -> async(r) { Prefs.put(a, "sensor_log", "[]"); null }
            "sensorOn" -> { SensorLog.set(a, call.argument<Boolean>("on") == true); r.success(null) }
            "selfieState" -> async(r) { mapOf("on" to Intruder.on(a), "cam" to (a.checkSelfPermission(android.Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED), "list" to Intruder.list(a)) }
            "selfieOn" -> {
                val on = call.argument<Boolean>("on") == true
                Intruder.set(a, on)
                if (on && a.checkSelfPermission(android.Manifest.permission.CAMERA) != PackageManager.PERMISSION_GRANTED) a.requestPermissions(arrayOf(android.Manifest.permission.CAMERA), 4430)
                r.success(null)
            }
            "selfieShot" -> async(r) { Intruder.shot(a, s("id")) }
            "selfieClear" -> async(r) { Intruder.clear(a); null }

            "fireState" -> async(r) { mapOf("on" to FirewallVpn.running, "apps" to FirewallVpn.apps(a), "vpn" to SatasVpn.isUp()) }
            "fireOn" -> {
                block = l("apps")
                val i = VpnService.prepare(a)
                if (i != null) ask(r, i, 99) else async(r) { FirewallVpn.start(a, block); true }
            }
            "fireOff" -> { FirewallVpn.stop(a); r.success(null) }
            else -> return false
        }
        return true
    }

    private fun share(f: File, mime: String) {
        val u = androidx.core.content.FileProvider.getUriForFile(a, "${a.packageName}.files", f)
        a.startActivity(Intent.createChooser(Intent(Intent.ACTION_SEND).setType(mime).putExtra(Intent.EXTRA_STREAM, u).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION), "Share"))
    }

    fun onResult(code: Int, res: Int, data: Intent?): Boolean {
        if (code !in 95..99 && code !in 4441..4442) return false
        val r = waiting ?: return true
        waiting = null
        val ok = res == Activity.RESULT_OK
        val uris = ArrayList<Uri>()
        data?.clipData?.let { c -> for (i in 0 until c.itemCount) c.getItemAt(i).uri?.let { uris.add(it) } }
        if (uris.isEmpty()) data?.data?.let { uris.add(it) }
        when (code) {
            95 -> {
                val pages = if (ok) com.google.mlkit.vision.documentscanner.GmsDocumentScanningResult.fromActivityResultIntent(data)?.pages else null
                if (pages == null) r.success(null) else async(r) { DocMaker.take(a, pages.map { it.imageUri }) }
            }
            96 -> if (!ok || uris.isEmpty()) r.success(null) else async(r) { uris.map { NoteFiles.import(a, it) } }
            97 -> if (!ok || uris.isEmpty()) r.success(null) else async(r) { uris.map { Safe.photoInfo(a, it) } }
            98 -> if (!ok || uris.isEmpty()) r.success(null) else async(r) { Safe.apk(a, uris[0]) }
            4441 -> if (!ok || uris.isEmpty()) r.success(null) else async(r) { uris.map { Zips.info(a, it) } }
            4442 -> if (!ok || uris.isEmpty()) r.success(null) else async(r) { Zips.open(a, uris[0]) }
            99 -> if (ok) async(r) { FirewallVpn.start(a, block); true } else r.success(false)
        }
        return true
    }
}

// ================================================================ ZIP

/** Makes and opens ZIP files. Everything is written to Download/Satas; nothing is overwritten. */
object Zips {
    @Volatile var progress = ""
    @Volatile var stop = false
    fun temp(c: Context) = File(c.cacheDir, "open.zip")

    fun info(c: Context, u: Uri): Map<String, Any?> {
        var n = "file"; var size = -1L
        c.contentResolver.query(u, arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE), null, null, null)?.use { if (it.moveToFirst()) { n = it.getString(0) ?: n; if (!it.isNull(1)) size = it.getLong(1) } }
        return mapOf("uri" to u.toString(), "name" to n, "size" to size)
    }

    private fun safe(n: String) = n.replace(Regex("[\\\\/:*?\"<>|\\x00-\\x1f]"), "_").trim().trimEnd('.').take(120)

    private fun <T> save(c: Context, folder: String, name: String, write: (java.io.OutputStream) -> T): Pair<Uri, T> {
        val cr = c.contentResolver
        if (Build.VERSION.SDK_INT < 29) {
            val d = File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS), folder).apply { mkdirs() }
            var f = File(d, name); var i = 1
            while (f.exists()) f = File(d, "${name.substringBeforeLast('.')} (${i++})" + name.substringAfterLast('.', "").let { if (it.isEmpty()) "" else ".$it" })
            try { return Uri.fromFile(f) to f.outputStream().use(write) } catch (e: Throwable) { f.delete(); throw e }
        }
        val v = ContentValues().apply { put(MediaStore.Downloads.DISPLAY_NAME, name); put(MediaStore.Downloads.MIME_TYPE, Dl.mimeOf(name)); put(MediaStore.Downloads.RELATIVE_PATH, "${Environment.DIRECTORY_DOWNLOADS}/$folder"); put(MediaStore.Downloads.IS_PENDING, 1) }
        val u = cr.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, v) ?: throw IllegalStateException("Could not create $name")
        try {
            val t = cr.openOutputStream(u)!!.use(write)
            cr.update(u, ContentValues().apply { put(MediaStore.Downloads.IS_PENDING, 0) }, null, null)
            return u to t
        } catch (e: Throwable) { cr.delete(u, null, null); throw e }
    }

    private fun copy(i: InputStream, o: java.io.OutputStream, max: Long = Long.MAX_VALUE): Long {
        val b = ByteArray(1 shl 16); var t = 0L
        while (true) { if (stop) throw IllegalStateException("Stopped"); val n = i.read(b); if (n < 0) return t; t += n; check(t <= max) { "This ZIP is damaged" }; o.write(b, 0, n) }
    }

    fun make(c: Context, uris: List<String>, name: String): Map<String, Any?> {
        stop = false; progress = ""
        val file = safe(name.removeSuffix(".zip")).ifEmpty { "Satas" } + ".zip"
        val used = HashSet<String>()
        val (u, size) = save(c, "Satas", file) { out ->
            var bytes = 0L
            val count = object : java.io.FilterOutputStream(out) { override fun write(b: ByteArray, o: Int, n: Int) { this.out.write(b, o, n); bytes += n }; override fun write(b: Int) { this.out.write(b); bytes++ } }
            ZipOutputStream(count.buffered(1 shl 16)).use { z ->
                uris.forEachIndexed { i, s ->
                    progress = "${i + 1} of ${uris.size}"
                    val src = Uri.parse(s); val full = safe(info(c, src)["name"] as String).ifEmpty { "file" }
                    var n = full; var k = 1 // two files can have the same name
                    while (!used.add(n.lowercase())) n = full.substringBeforeLast('.') + " (${k++})" + full.substringAfterLast('.', "").let { if (it.isEmpty()) "" else ".$it" }
                    z.putNextEntry(ZipEntry(n)); (c.contentResolver.openInputStream(src) ?: throw IllegalStateException("Could not read $full")).use { copy(it, z) }; z.closeEntry()
                }
            }
            bytes
        }
        return mapOf("uri" to u.toString(), "name" to (info(c, u)["name"] as String).let { if (it == "file") file else it }, "size" to size)
    }

    private fun zip(f: File): java.util.zip.ZipFile = try { java.util.zip.ZipFile(f) } catch (e: Exception) {
        if (e.message?.contains("encrypted", true) == true) throw IllegalStateException("This ZIP has a password. Satas can't open those yet")
        if (e.message?.contains("entry path", true) == true) throw IllegalStateException("Not opened: this ZIP tries to write outside its own folder, which is unsafe")
        try { java.util.zip.ZipFile(f, Charsets.ISO_8859_1) } catch (_: Exception) { throw IllegalStateException("This is not a ZIP file, or it is damaged") } // old ZIPs with other letters in the names
    }

    fun open(c: Context, u: Uri): Map<String, Any?> {
        stop = false; val t = temp(c)
        (c.contentResolver.openInputStream(u) ?: throw IllegalStateException("Could not read the file")).use { i -> t.outputStream().use { copy(i, it) } }
        try {
            return zip(t).use { z -> mapOf("name" to info(c, u)["name"], "size" to t.length(), "files" to z.entries().asSequence().filter { !it.isDirectory }.map { mapOf("name" to it.name, "size" to it.size) }.toList()) }
        } catch (e: Throwable) { t.delete(); throw e }
    }

    fun extract(c: Context, names: List<String>, zipName: String): Map<String, Any?> {
        stop = false; progress = ""
        val top = safe(zipName.replace(Regex("\\.zip$", RegexOption.IGNORE_CASE), "")).ifEmpty { "ZIP" }
        zip(temp(c)).use { z ->
            val want = names.toHashSet(); val l = z.entries().asSequence().filter { !it.isDirectory && it.name in want }.toList()
            val need = l.sumOf { maxOf(0L, it.size) }
            check(need < Environment.getExternalStorageDirectory().usableSpace - 100_000_000) { "Not enough free space" }
            l.forEachIndexed { i, e ->
                progress = "${i + 1} of ${l.size}"
                // a bad ZIP can use ".." to write somewhere else: those parts are dropped
                val p = e.name.split('/', '\\').map { safe(it) }.filter { it.isNotEmpty() && it.any { ch -> ch != '.' } }
                val dir = (listOf("Satas", top) + p.dropLast(1)).joinToString("/")
                save(c, dir, p.lastOrNull() ?: "file") { o -> z.getInputStream(e).use { copy(it, o, if (e.size >= 0) e.size else need + 1_000_000_000) } }
            }
            return mapOf("count" to l.size, "folder" to "Download/Satas/$top")
        }
    }
}

// ================================================================ scanner

/** Keeps scanned pages and makes PDF, JPG, Word and PowerPoint files out of them. */
object DocMaker {
    private fun dir(c: Context) = File(c.filesDir, "scans").apply { mkdirs() }
    fun own(c: Context, n: String): File { require(Regex("^[0-9a-z]+\\.jpg$").matches(n)); return File(dir(c), n) }

    fun take(c: Context, uris: List<Uri>): List<String> = uris.mapIndexed { i, u ->
        val n = "${System.currentTimeMillis().toString(36)}x$i.jpg"
        c.contentResolver.openInputStream(u)!!.use { s -> own(c, n).outputStream().use { s.copyTo(it) } }
        n
    }

    private fun load(f: File, max: Int): Bitmap {
        val o = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(f.path, o)
        o.inSampleSize = 1
        while (maxOf(o.outWidth, o.outHeight) / (o.inSampleSize * 2) >= max) o.inSampleSize *= 2
        o.inJustDecodeBounds = false; o.inMutable = true; o.inPreferredConfig = Bitmap.Config.ARGB_8888
        return BitmapFactory.decodeFile(f.path, o) ?: throw Exception("Could not read a page")
    }

    /**
     * Makes the paper white and the ink dark, like a flatbed scanner: the light on the paper is measured in small
     * squares and divided away, so shadows go. look: "photo" = as taken, "clean" = white paper in colour, "bw" = black on white.
     */
    private fun look(b: Bitmap, look: String): Bitmap {
        if (look == "photo") return b
        val w = b.width; val h = b.height
        val cell = maxOf(16, maxOf(w, h) / 60); val gw = w / cell + 1; val gh = h / cell + 1
        val light = Array(3) { FloatArray(gw * gh) }
        val row = IntArray(w)
        val hist = Array(gw) { Array(3) { IntArray(64) } }
        for (gy in 0 until gh) {
            hist.forEach { c -> c.forEach { it.fill(0) } }
            val n = IntArray(gw)
            var y = gy * cell
            while (y < minOf(h, (gy + 1) * cell)) {
                b.getPixels(row, 0, w, 0, y, w, 1)
                var x = 0
                while (x < w) { val p = row[x]; val g = x / cell; hist[g][0][(p shr 18) and 63]++; hist[g][1][(p shr 10) and 63]++; hist[g][2][(p shr 2) and 63]++; n[g]++; x += 2 }
                y += 2
            }
            for (gx in 0 until gw) for (k in 0..2) { // the brightest 15% of a square is paper
                var left = n[gx] * 15 / 100; var v = 63
                while (v > 0) { left -= hist[gx][k][v]; if (left < 0) break; v-- }
                light[k][gy * gw + gx] = maxOf(70f, v * 4f + 3)
            }
        }
        // Only squares that look like paper (bright, hardly any colour) tell how the light falls.
        // Pictures and coloured boxes take the light of the paper around them, so their colours stay.
        val n = gw * gh
        val lum = FloatArray(n) { (light[0][it] + light[1][it] + light[2][it]) / 3 }
        val top = lum.sorted()[(n * 95) / 100]
        val paper = BooleanArray(n) { i ->
            val hi = maxOf(light[0][i], light[1][i], light[2][i]); val lo = minOf(light[0][i], light[1][i], light[2][i])
            (hi - lo) / hi < 0.2f && lum[i] > top * 0.5f
        }
        val known = paper.count { it }
        if (known < n / 8) for (k in 0..2) light[k].fill(top) // not a page: only a little more contrast
        else for (k in 0..2) {
            val s = light[k]; val ok = paper.copyOf(); var left = n - known
            while (left > 0) { // grows inward from the paper
                val add = ArrayList<Pair<Int, Float>>()
                for (y in 0 until gh) for (x in 0 until gw) { val i = y * gw + x; if (ok[i]) continue; var t = 0f; var c = 0
                    for (dy in -1..1) for (dx in -1..1) { val yy = y + dy; val xx = x + dx; if (yy in 0 until gh && xx in 0 until gw && ok[yy * gw + xx]) { t += s[yy * gw + xx]; c++ } }
                    if (c > 0) add.add(i to t / c) }
                if (add.isEmpty()) break
                add.forEach { (i, v) -> s[i] = v; ok[i] = true }; left -= add.size
            }
            repeat(2) { val d = s.copyOf()
                for (y in 0 until gh) for (x in 0 until gw) { var t = 0f; for (dy in -1..1) for (dx in -1..1) t += d[(y + dy).coerceIn(0, gh - 1) * gw + (x + dx).coerceIn(0, gw - 1)]; s[y * gw + x] = t / 9 } }
        }
        val lut = IntArray(1024) { i -> val v = i / 1023f; (((v - 0.28f) / (0.88f - 0.28f)).coerceIn(0f, 1f).let { it * it * (3 - 2 * it) } * 255).toInt() } // paper to white, ink to black
        val soft = IntArray(1024) { i -> (((i / 1023f - 0.05f) / 0.9f).coerceIn(0f, 1f) * 255).toInt() } // colours keep their tone
        for (y in 0 until h) {
            b.getPixels(row, 0, w, 0, y, w, 1)
            val fy = (y.toFloat() / cell - 0.5f).coerceIn(0f, gh - 1.001f); val y0 = fy.toInt(); val ty = fy - y0; val y1 = minOf(gh - 1, y0 + 1)
            for (x in 0 until w) {
                val fx = (x.toFloat() / cell - 0.5f).coerceIn(0f, gw - 1.001f); val x0 = fx.toInt(); val tx = fx - x0; val x1 = minOf(gw - 1, x0 + 1)
                val p = row[x]
                fun ch(k: Int, v: Int): Int {
                    val s = light[k]
                    val l = (s[y0 * gw + x0] * (1 - tx) + s[y0 * gw + x1] * tx) * (1 - ty) + (s[y1 * gw + x0] * (1 - tx) + s[y1 * gw + x1] * tx) * ty
                    return minOf(1023, (v / l * 1023).toInt())
                }
                val cr = ch(0, (p shr 16) and 255); val cg = ch(1, (p shr 8) and 255); val cb = ch(2, p and 255)
                val hi = maxOf(cr, cg, cb); val colour = if (hi < 90) 0 else (((hi - minOf(cr, cg, cb)) * 256 / hi - 36) * 4).coerceIn(0, 256) // 0 = grey, 256 = clearly coloured
                val r = (lut[cr] * (256 - colour) + soft[cr] * colour) shr 8; val g = (lut[cg] * (256 - colour) + soft[cg] * colour) shr 8; val bl = (lut[cb] * (256 - colour) + soft[cb] * colour) shr 8
                row[x] = if (look == "bw") { val v = (r * 3 + g * 6 + bl) / 10; (255 shl 24) or (v shl 16) or (v shl 8) or v } else (255 shl 24) or (r shl 16) or (g shl 8) or bl
            }
            b.setPixels(row, 0, w, 0, y, w, 1)
        }
        return b
    }

    private fun jpg(b: Bitmap, q: Int = 93) = ByteArrayOutputStream().also { b.compress(Bitmap.CompressFormat.JPEG, q, it) }.toByteArray()

    fun thumb(c: Context, p: String, size: Int): ByteArray {
        val (n, l) = p.split("|").let { it[0] to (it.getOrNull(1) ?: "photo") }
        val b = look(load(own(c, n), size), l)
        return jpg(b, 85).also { b.recycle() }
    }

    fun text(c: Context, pages: List<String>, look: String): String {
        val rec = com.google.mlkit.vision.text.TextRecognition.getClient(com.google.mlkit.vision.text.latin.TextRecognizerOptions.DEFAULT_OPTIONS)
        return pages.joinToString("\n\n") { n ->
            val b = load(own(c, n), 2600)
            try { com.google.android.gms.tasks.Tasks.await(rec.process(com.google.mlkit.vision.common.InputImage.fromBitmap(b, 0))).textBlocks.joinToString("\n\n") { t -> t.lines.joinToString("\n") { it.text } } } finally { b.recycle() }
        }.trim()
    }

    private fun esc(s: String) = s.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;").filter { it >= ' ' }

    fun save(c: Context, pages: List<String>, name: String, format: String, look: String, ocr: Boolean): String {
        require(pages.isNotEmpty()) { "No pages" }
        val safe = name.replace(Regex("[\\\\/:*?\"<>|]"), " ").trim().ifEmpty { "Scan" }
        val tmp = File(c.cacheDir, "docs").apply { deleteRecursively(); mkdirs() }
        class Pic(val data: ByteArray, val w: Int, val h: Int)
        fun pic(n: String): Pic { val b = look(load(own(c, n), 5000), look); return Pic(jpg(b), b.width, b.height).also { b.recycle() } }
        if (format == "jpg") {
            pages.forEachIndexed { i, n -> val f = File(tmp, if (pages.size == 1) "$safe.jpg" else "$safe ${i + 1}.jpg"); f.writeBytes(pic(n).data); Dl.saveOut(c, f) }
            return "${pages.size} pictures"
        }
        val f = File(tmp, "$safe.$format")
        when (format) {
            "pdf" -> { // the JPEG goes in as it is, so nothing is lost
                val o = java.io.BufferedOutputStream(f.outputStream()); var at = 0L; val pos = ArrayList<Long>()
                fun w(b: ByteArray) { o.write(b); at += b.size }
                fun w(s: String) = w(s.toByteArray(Charsets.ISO_8859_1))
                fun obj(n: Int, f2: () -> Unit) { while (pos.size < n) pos.add(0); pos[n - 1] = at; w("$n 0 obj\n"); f2(); w("\nendobj\n") }
                w("%PDF-1.4\n%âãÏÓ\n")
                obj(1) { w("<</Type/Catalog/Pages 2 0 R>>") }
                obj(2) { w("<</Type/Pages/Count ${pages.size}/Kids[${pages.indices.joinToString(" ") { "${3 + it * 3} 0 R" }}]>>") }
                pages.forEachIndexed { i, n ->
                    val p = pic(n); val k = 3 + i * 3
                    val pw = if (p.w <= p.h) 595 else 842; val ph = (pw.toLong() * p.h / p.w).toInt()
                    obj(k) { w("<</Type/Page/Parent 2 0 R/MediaBox[0 0 $pw $ph]/Resources<</XObject<</I ${k + 1} 0 R>>>>/Contents ${k + 2} 0 R>>") }
                    obj(k + 1) { w("<</Type/XObject/Subtype/Image/Width ${p.w}/Height ${p.h}/ColorSpace/DeviceRGB/BitsPerComponent 8/Filter/DCTDecode/Length ${p.data.size}>>stream\n"); w(p.data); w("\nendstream") }
                    val t = "q $pw 0 0 $ph 0 0 cm /I Do Q"
                    obj(k + 2) { w("<</Length ${t.length}>>stream\n$t\nendstream") }
                }
                val x = at
                w("xref\n0 ${pos.size + 1}\n0000000000 65535 f \n"); pos.forEach { w("%010d 00000 n \n".format(it)) }
                w("trailer<</Size ${pos.size + 1}/Root 1 0 R>>\nstartxref\n$x\n%%EOF"); o.close()
            }
            "docx", "pptx" -> ZipOutputStream(f.outputStream().buffered()).use { z ->
                fun add(n: String, b: ByteArray) { z.putNextEntry(ZipEntry(n)); z.write(b); z.closeEntry() }
                fun add(n: String, s: String) = add(n, ("<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n$s").toByteArray())
                val rel = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"; val pr = "http://schemas.openxmlformats.org/package/2006/relationships"
                val ct = "http://schemas.openxmlformats.org/package/2006/content-types"; val an = "http://schemas.openxmlformats.org/drawingml/2006/main"; val pn = "http://schemas.openxmlformats.org/drawingml/2006/picture"
                if (format == "docx") {
                    val mt = "application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"
                    add("[Content_Types].xml", "<Types xmlns=\"$ct\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"jpg\" ContentType=\"image/jpeg\"/><Override PartName=\"/word/document.xml\" ContentType=\"$mt\"/></Types>")
                    add("_rels/.rels", "<Relationships xmlns=\"$pr\"><Relationship Id=\"r1\" Type=\"$rel/officeDocument\" Target=\"word/document.xml\"/></Relationships>")
                    val body = StringBuilder(); val rels = StringBuilder()
                    pages.forEachIndexed { i, n ->
                        val words = if (ocr) text(c, listOf(n), look) else ""
                        if (words.isNotEmpty()) words.split("\n").forEach { body.append("<w:p><w:r><w:t xml:space=\"preserve\">${esc(it)}</w:t></w:r></w:p>") }
                        else { // a picture that fills the A4 page inside small margins
                            val p = pic(n); add("word/media/p$i.jpg", p.data)
                            rels.append("<Relationship Id=\"p$i\" Type=\"$rel/image\" Target=\"media/p$i.jpg\"/>")
                            val k = minOf(6840000.0 / p.w, 9900000.0 / p.h); val cx = (p.w * k).toLong(); val cy = (p.h * k).toLong()
                            body.append("<w:p><w:pPr><w:jc w:val=\"center\"/></w:pPr><w:r><w:drawing><wp:inline distT=\"0\" distB=\"0\" distL=\"0\" distR=\"0\"><wp:extent cx=\"$cx\" cy=\"$cy\"/><wp:docPr id=\"${i + 1}\" name=\"Page ${i + 1}\"/><a:graphic xmlns:a=\"$an\"><a:graphicData uri=\"$pn\"><pic:pic xmlns:pic=\"$pn\"><pic:nvPicPr><pic:cNvPr id=\"${i + 1}\" name=\"p$i.jpg\"/><pic:cNvPicPr/></pic:nvPicPr><pic:blipFill><a:blip r:embed=\"p$i\"/><a:stretch><a:fillRect/></a:stretch></pic:blipFill><pic:spPr><a:xfrm><a:off x=\"0\" y=\"0\"/><a:ext cx=\"$cx\" cy=\"$cy\"/></a:xfrm><a:prstGeom prst=\"rect\"><a:avLst/></a:prstGeom></pic:spPr></pic:pic></a:graphicData></a:graphic></wp:inline></w:drawing></w:r></w:p>")
                        }
                        if (ocr && i < pages.size - 1) body.append("<w:p><w:r><w:br w:type=\"page\"/></w:r></w:p>")
                    }
                    add("word/document.xml", "<w:document xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\" xmlns:r=\"$rel\" xmlns:wp=\"http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing\"><w:body>$body<w:sectPr><w:pgSz w:w=\"11906\" w:h=\"16838\"/><w:pgMar w:top=\"560\" w:right=\"560\" w:bottom=\"400\" w:left=\"560\" w:header=\"0\" w:footer=\"0\" w:gutter=\"0\"/></w:sectPr></w:body></w:document>")
                    add("word/_rels/document.xml.rels", "<Relationships xmlns=\"$pr\">$rels</Relationships>")
                } else {
                    val pm = "http://schemas.openxmlformats.org/presentationml/2006/main"; val ty = "application/vnd.openxmlformats-officedocument.presentationml"
                    val ns = "xmlns:a=\"$an\" xmlns:r=\"$rel\" xmlns:p=\"$pm\""
                    val tree = "<p:nvGrpSpPr><p:cNvPr id=\"1\" name=\"\"/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr><p:grpSpPr/>"
                    fun rels(vararg x: Triple<String, String, String>) = "<Relationships xmlns=\"$pr\">" + x.joinToString("") { "<Relationship Id=\"${it.first}\" Type=\"$rel/${it.second}\" Target=\"${it.third}\"/>" } + "</Relationships>"
                    val sw = 6858000L; val sh = 9702800L // an A4-shaped slide
                    add("[Content_Types].xml", "<Types xmlns=\"$ct\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"jpg\" ContentType=\"image/jpeg\"/><Override PartName=\"/ppt/presentation.xml\" ContentType=\"$ty.presentation.main+xml\"/><Override PartName=\"/ppt/slideMasters/m1.xml\" ContentType=\"$ty.slideMaster+xml\"/><Override PartName=\"/ppt/slideLayouts/l1.xml\" ContentType=\"$ty.slideLayout+xml\"/><Override PartName=\"/ppt/theme/t1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.theme+xml\"/>${pages.indices.joinToString("") { "<Override PartName=\"/ppt/slides/s$it.xml\" ContentType=\"$ty.slide+xml\"/>" }}</Types>")
                    add("_rels/.rels", rels(Triple("r1", "officeDocument", "ppt/presentation.xml")))
                    add("ppt/presentation.xml", "<p:presentation $ns><p:sldMasterIdLst><p:sldMasterId id=\"2147483648\" r:id=\"m1\"/></p:sldMasterIdLst><p:sldIdLst>${pages.indices.joinToString("") { "<p:sldId id=\"${256 + it}\" r:id=\"s$it\"/>" }}</p:sldIdLst><p:sldSz cx=\"$sw\" cy=\"$sh\"/><p:notesSz cx=\"6858000\" cy=\"9144000\"/></p:presentation>")
                    add("ppt/_rels/presentation.xml.rels", rels(Triple("m1", "slideMaster", "slideMasters/m1.xml"), Triple("t1", "theme", "theme/t1.xml"), *pages.indices.map { Triple("s$it", "slide", "slides/s$it.xml") }.toTypedArray()))
                    add("ppt/slideMasters/m1.xml", "<p:sldMaster $ns><p:cSld><p:bg><p:bgPr><a:solidFill><a:srgbClr val=\"FFFFFF\"/></a:solidFill><a:effectLst/></p:bgPr></p:bg><p:spTree>$tree</p:spTree></p:cSld><p:clrMap bg1=\"lt1\" tx1=\"dk1\" bg2=\"lt2\" tx2=\"dk2\" accent1=\"accent1\" accent2=\"accent2\" accent3=\"accent3\" accent4=\"accent4\" accent5=\"accent5\" accent6=\"accent6\" hlink=\"hlink\" folHlink=\"folHlink\"/><p:sldLayoutIdLst><p:sldLayoutId id=\"2147483649\" r:id=\"l1\"/></p:sldLayoutIdLst></p:sldMaster>")
                    add("ppt/slideMasters/_rels/m1.xml.rels", rels(Triple("l1", "slideLayout", "../slideLayouts/l1.xml"), Triple("t1", "theme", "../theme/t1.xml")))
                    add("ppt/slideLayouts/l1.xml", "<p:sldLayout $ns type=\"blank\"><p:cSld name=\"Blank\"><p:spTree>$tree</p:spTree></p:cSld><p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr></p:sldLayout>")
                    add("ppt/slideLayouts/_rels/l1.xml.rels", rels(Triple("m1", "slideMaster", "../slideMasters/m1.xml")))
                    val col = listOf("dk1" to "000000", "lt1" to "FFFFFF", "dk2" to "1F2937", "lt2" to "F3F4F6", "accent1" to "2563EB", "accent2" to "7C3AED", "accent3" to "DB2777", "accent4" to "059669", "accent5" to "D97706", "accent6" to "DC2626", "hlink" to "2563EB", "folHlink" to "7C3AED").joinToString("") { "<a:${it.first}><a:srgbClr val=\"${it.second}\"/></a:${it.first}>" }
                    val fill = "<a:solidFill><a:schemeClr val=\"phClr\"/></a:solidFill>"; val font = "<a:latin typeface=\"Calibri\"/><a:ea typeface=\"\"/><a:cs typeface=\"\"/>"; val eff = "<a:effectStyle><a:effectLst/></a:effectStyle>"
                    add("ppt/theme/t1.xml", "<a:theme xmlns:a=\"$an\" name=\"Plain\"><a:themeElements><a:clrScheme name=\"Plain\">$col</a:clrScheme><a:fontScheme name=\"Plain\"><a:majorFont>$font</a:majorFont><a:minorFont>$font</a:minorFont></a:fontScheme><a:fmtScheme name=\"Plain\"><a:fillStyleLst>$fill$fill$fill</a:fillStyleLst><a:lnStyleLst>${"<a:ln w=\"9525\">$fill</a:ln>".repeat(3)}</a:lnStyleLst><a:effectStyleLst>$eff$eff$eff</a:effectStyleLst><a:bgFillStyleLst>$fill$fill$fill</a:bgFillStyleLst></a:fmtScheme></a:themeElements></a:theme>")
                    pages.forEachIndexed { i, n ->
                        val p = pic(n); add("ppt/media/p$i.jpg", p.data)
                        val k = minOf(sw.toDouble() / p.w, sh.toDouble() / p.h); val cx = (p.w * k).toLong(); val cy = (p.h * k).toLong()
                        add("ppt/slides/s$i.xml", "<p:sld $ns><p:cSld><p:spTree>$tree<p:pic><p:nvPicPr><p:cNvPr id=\"2\" name=\"Page ${i + 1}\"/><p:cNvPicPr/><p:nvPr/></p:nvPicPr><p:blipFill><a:blip r:embed=\"p\"/><a:stretch><a:fillRect/></a:stretch></p:blipFill><p:spPr><a:xfrm><a:off x=\"${(sw - cx) / 2}\" y=\"${(sh - cy) / 2}\"/><a:ext cx=\"$cx\" cy=\"$cy\"/></a:xfrm><a:prstGeom prst=\"rect\"><a:avLst/></a:prstGeom></p:spPr></p:pic></p:spTree></p:cSld><p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr></p:sld>")
                        add("ppt/slides/_rels/s$i.xml.rels", rels(Triple("l1", "slideLayout", "../slideLayouts/l1.xml"), Triple("p", "image", "../media/p$i.jpg")))
                    }
                }
            }
            else -> throw Exception("Unknown format")
        }
        Dl.saveOut(c, f)
        return f.name
    }
}

/** Pictures and PDFs attached to study notes, kept in Satas' private folder. */
object NoteFiles {
    private fun dir(c: Context) = File(c.filesDir, "notes").apply { mkdirs() }
    fun get(c: Context, n: String): File { require(Regex("^[0-9a-z]+\\.(jpg|pdf)$").matches(n)); return File(dir(c), n) }
    fun new(c: Context, ext: String) = File(dir(c), "${System.nanoTime().toString(36)}.$ext")
    fun info(f: File, name: String, mime: String) = mapOf("file" to f.name, "name" to name, "mime" to mime, "size" to f.length())

    fun import(c: Context, u: Uri): Map<String, Any?> {
        var name = "File"
        c.contentResolver.query(u, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { if (it.moveToFirst()) name = it.getString(0) ?: name }
        val pdf = c.contentResolver.getType(u) == "application/pdf" || name.endsWith(".pdf", true)
        val f = new(c, if (pdf) "pdf" else "jpg")
        c.contentResolver.openInputStream(u)!!.use { i -> f.outputStream().use { i.copyTo(it) } }
        return info(f, name, if (pdf) "application/pdf" else "image/jpeg")
    }

    private fun pdf(f: File, page: Int, w: Int): Pair<ByteArray, Int> = ParcelFileDescriptor.open(f, ParcelFileDescriptor.MODE_READ_ONLY).use { fd ->
        android.graphics.pdf.PdfRenderer(fd).use { r -> r.openPage(page.coerceIn(0, r.pageCount - 1)).use { p ->
            val b = Bitmap.createBitmap(w, (w.toLong() * p.height / p.width).toInt().coerceAtLeast(1), Bitmap.Config.ARGB_8888); b.eraseColor(-1)
            p.render(b, null, null, android.graphics.pdf.PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)
            ByteArrayOutputStream().also { b.compress(Bitmap.CompressFormat.JPEG, 90, it); b.recycle() }.toByteArray() to r.pageCount
        } }
    }

    private fun pic(f: File, max: Int): ByteArray {
        val s = android.graphics.ImageDecoder.createSource(f)
        val b = android.graphics.ImageDecoder.decodeBitmap(s) { d, i, _ -> val k = maxOf(i.size.width, i.size.height).toFloat() / max; if (k > 1) d.setTargetSize((i.size.width / k).toInt().coerceAtLeast(1), (i.size.height / k).toInt().coerceAtLeast(1)); d.allocator = android.graphics.ImageDecoder.ALLOCATOR_SOFTWARE }
        return ByteArrayOutputStream().also { b.compress(Bitmap.CompressFormat.JPEG, 90, it); b.recycle() }.toByteArray()
    }

    fun thumb(c: Context, n: String, size: Int) = get(c, n).let { if (it.name.endsWith("pdf")) pdf(it, 0, size).first else pic(it, size) }
    fun page(c: Context, n: String, page: Int): Map<String, Any?> = get(c, n).let { f ->
        if (f.name.endsWith("pdf")) pdf(f, page, 1500).let { mapOf("img" to it.first, "pages" to it.second) } else mapOf("img" to pic(f, 2600), "pages" to 1)
    }
}

// ================================================================ duplicates

/** Finds files that are the same (checked byte by byte through SHA-256) and photos that look alike. */
object Dups {
    @Volatile var stop = false
    @Volatile var progress: Map<String, Any?> = mapOf("text" to "", "done" to 0, "all" to 0)
    private val root: File get() = Environment.getExternalStorageDirectory()
    private fun trash() = File(root, ".SatasTrash").apply { mkdirs(); File(this, ".nomedia").createNewFile() }

    private fun kind(n: String) = when (n.substringAfterLast('.', "").lowercase()) {
        "jpg", "jpeg", "png", "webp", "heic", "gif", "bmp", "dng" -> "image"
        "mp4", "mkv", "mov", "3gp", "webm", "avi", "ts", "m4v" -> "video"
        "mp3", "m4a", "aac", "ogg", "opus", "wav", "flac", "amr" -> "audio"
        "pdf", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "txt", "csv", "epub" -> "doc"
        "apk", "apks", "xapk", "apkm" -> "app"
        "zip", "rar", "7z", "tar", "gz" -> "zip"
        else -> "other"
    }

    private fun sha(f: File, part: Boolean): String {
        val d = MessageDigest.getInstance("SHA-256")
        java.io.RandomAccessFile(f, "r").use { r ->
            val b = ByteArray(if (part) 16384 else 1 shl 20)
            if (part) { var n = r.read(b); if (n > 0) d.update(b, 0, n); if (f.length() > 32768) { r.seek(f.length() - 16384); n = r.read(b); if (n > 0) d.update(b, 0, n) } }
            else while (!stop) { val n = r.read(b); if (n < 0) break; d.update(b, 0, n) }
        }
        return hex(d.digest())
    }

    /** 9x8 grey picture, each bit = "is the next dot brighter". Similar photos differ in a few bits only. */
    private fun look(f: File): Long? = try {
        val o = BitmapFactory.Options().apply { inJustDecodeBounds = true }; BitmapFactory.decodeFile(f.path, o)
        if (o.outWidth < 200 || o.outHeight < 200) null else {
            o.inSampleSize = 1; while (minOf(o.outWidth, o.outHeight) / (o.inSampleSize * 2) >= 72) o.inSampleSize *= 2
            o.inJustDecodeBounds = false
            val b = BitmapFactory.decodeFile(f.path, o); val s = Bitmap.createScaledBitmap(b, 9, 8, true)
            var h = 0L
            fun g(x: Int, y: Int) = s.getPixel(x, y).let { ((it shr 16) and 255) * 3 + ((it shr 8) and 255) * 6 + (it and 255) }
            for (y in 0 until 8) for (x in 0 until 8) h = (h shl 1) or (if (g(x, y) < g(x + 1, y)) 1L else 0L)
            if (s != b) s.recycle(); b.recycle()
            if (java.lang.Long.bitCount(h).let { it < 6 || it > 58 }) null else h // plain pictures all look alike
        }
    } catch (_: Throwable) { null }

    fun scan(ctx: Context, dirs: List<String>, min: Long, similar: Boolean): List<Map<String, Any?>> {
        check(Build.VERSION.SDK_INT < 30 || Environment.isExternalStorageManager()) { "Allow file access first (Storage › Browse files)" }
        stop = false
        val files = ArrayList<File>()
        val from = dirs.map { File(it).canonicalFile }.filter { it.path.startsWith(root.canonicalPath) }.ifEmpty { listOf(root) }
        fun walk(d: File) {
            if (stop) return
            for (f in d.listFiles() ?: return) {
                if (f.name.startsWith(".")) continue // hidden folders belong to apps
                if (f.isDirectory) { if (!(f.name == "data" || f.name == "obb") || f.parentFile?.name != "Android") walk(f) }
                else if (f.length() >= maxOf(1, min)) files.add(f)
            }
            progress = mapOf("text" to "Looking at folders", "done" to files.size, "all" to 0)
        }
        from.forEach { walk(it) }
        val out = ArrayList<Map<String, Any?>>()
        val used = HashSet<String>()
        fun group(l: List<File>, same: Boolean) {
            used.addAll(l.map { it.path })
            out.add(mapOf("same" to same, "kind" to kind(l[0].name), "size" to l.maxOf { it.length() }, "files" to l.sortedBy { it.lastModified() }.map {
                mapOf("path" to it.path, "name" to it.name, "dir" to (it.parent ?: "").removePrefix(root.path).ifEmpty { "/" }, "size" to it.length(), "at" to it.lastModified()) }))
        }
        val bySize = files.groupBy { it.length() }.values.filter { it.size > 1 }
        val all = bySize.sumOf { it.size }; var done = 0
        for (g in bySize) {
            if (stop) break
            val byPart = g.groupBy { done++; try { sha(it, true) } catch (_: Exception) { "x" + it.path } }.values.filter { it.size > 1 }
            for (p in byPart) (if (p[0].length() <= 32768) listOf(p) else p.groupBy { try { sha(it, false) } catch (_: Exception) { "x" + it.path } }.values.filter { it.size > 1 }).forEach { if (!stop) group(it, true) }
            progress = mapOf("text" to "Comparing files", "done" to done, "all" to all)
        }
        if (similar && !stop) {
            val pics = files.filter { kind(it.name) == "image" && it.path !in used }
            val n = java.util.concurrent.atomic.AtomicInteger()
            val pool = Executors.newFixedThreadPool(4)
            val h = pics.map { f -> pool.submit<Pair<File, Long>?> { if (stop) null else { val v = look(f); progress = mapOf("text" to "Comparing photos", "done" to n.incrementAndGet(), "all" to pics.size); v?.let { f to it } } } }.mapNotNull { it.get() }
            pool.shutdown()
            val gone = BooleanArray(h.size)
            for (i in h.indices) {
                if (gone[i] || stop) continue
                val g = arrayListOf(h[i].first)
                for (k in i + 1 until h.size) if (!gone[k] && java.lang.Long.bitCount(h[i].second xor h[k].second) <= 5) { gone[k] = true; g.add(h[k].first) }
                if (g.size > 1) group(g, false)
            }
        }
        progress = mapOf("text" to "", "done" to 0, "all" to 0)
        return out.sortedByDescending { (it["size"] as Long) * ((it["files"] as List<*>).size - 1) }
    }

    fun thumb(p: String): ByteArray? {
        val f = safe(p); val k = kind(f.name)
        val b = try { when { Build.VERSION.SDK_INT < 29 -> null; k == "image" -> android.media.ThumbnailUtils.createImageThumbnail(f, android.util.Size(260, 260), null)
            k == "video" -> android.media.ThumbnailUtils.createVideoThumbnail(f, android.util.Size(260, 260), null); else -> null } } catch (_: Exception) { null } ?: return null
        return ByteArrayOutputStream().also { b.compress(Bitmap.CompressFormat.JPEG, 80, it); b.recycle() }.toByteArray()
    }

    private fun safe(p: String) = File(p).canonicalFile.also { require(it.path.startsWith(root.canonicalPath + "/")) { "Not a file on this phone" } }
    private fun book(c: Context) = try { JSONArray(Prefs.get(c, "dup_trash") ?: "[]") } catch (_: Exception) { JSONArray() }
    private fun seen(c: Context, l: List<String>) = android.media.MediaScannerConnection.scanFile(c, l.toTypedArray(), null, null)

    @Synchronized fun delete(c: Context, paths: List<String>, toTrash: Boolean): Map<String, Any?> {
        val b = book(c); var n = 0; var size = 0L; val ok = ArrayList<String>()
        for (p in paths) {
            val f = safe(p); val s = f.length(); if (!f.isFile) continue
            if (toTrash) {
                val id = "${System.currentTimeMillis().toString(36)}_${n}"
                if (!f.renameTo(File(trash(), id))) continue
                b.put(JSONObject().put("id", id).put("path", f.path).put("size", s).put("at", System.currentTimeMillis()))
                Prefs.put(c, "dup_trash", b.toString())
            } else if (!f.delete()) continue
            n++; size += s; ok.add(f.path)
        }
        seen(c, ok)
        return mapOf("n" to n, "size" to size, "paths" to ok)
    }

    @Synchronized fun trashList(c: Context): List<Map<String, Any?>> {
        val b = book(c); val keep = JSONArray()
        for (i in 0 until b.length()) { val o = b.getJSONObject(i); val f = File(trash(), o.optString("id")); if (!f.exists()) continue
            if (System.currentTimeMillis() - o.optLong("at") > 30L * 86400_000) f.delete() else keep.put(o) } // 30 days, then gone
        if (keep.length() != b.length()) Prefs.put(c, "dup_trash", keep.toString())
        return (0 until keep.length()).map { keep.getJSONObject(it).let { o -> mapOf("id" to o.optString("id"), "path" to o.optString("path"), "size" to o.optLong("size"), "at" to o.optLong("at")) } }.reversed()
    }

    private fun drop(c: Context, ids: List<String>) { val b = book(c); val k = JSONArray(); for (i in 0 until b.length()) if (b.getJSONObject(i).optString("id") !in ids) k.put(b.getJSONObject(i)); Prefs.put(c, "dup_trash", k.toString()) }

    @Synchronized fun restore(c: Context, ids: List<String>): Int {
        val done = ArrayList<String>(); val back = ArrayList<String>(); val b = book(c)
        for (i in 0 until b.length()) { val o = b.getJSONObject(i); if (o.optString("id") !in ids) continue
            var t = File(o.optString("path")); t.parentFile?.mkdirs()
            if (t.exists()) t = File(t.parentFile, "${t.nameWithoutExtension} (restored).${t.extension}")
            if (!t.exists() && File(trash(), o.optString("id")).renameTo(t)) { done.add(o.optString("id")); back.add(t.path) } }
        drop(c, done); seen(c, back)
        return done.size
    }

    @Synchronized fun empty(c: Context, ids: List<String>): Int { val ok = ids.filter { Regex("^[0-9a-z_]+$").matches(it) }; ok.forEach { File(trash(), it).delete() }; drop(c, ok); return ok.size }
}

// ================================================================ small security tools

object Safe {
    fun totp(secret: String, digits: Int, period: Int, algo: String): Map<String, Any?> {
        val abc = "ABCDEFGHIJKLMNOPQRSTUVWXYZ234567"
        var buf = 0L; var bits = 0; val key = ByteArrayOutputStream()
        for (ch in secret.uppercase().filter { it != ' ' && it != '-' && it != '=' }) { val v = abc.indexOf(ch); require(v >= 0) { "This is not a valid key" }; buf = (buf shl 5) or v.toLong(); bits += 5; if (bits >= 8) { bits -= 8; key.write(((buf shr bits) and 255).toInt()) } }
        require(key.size() > 0) { "This is not a valid key" }
        val name = "Hmac" + when (algo.uppercase()) { "SHA256" -> "SHA256"; "SHA512" -> "SHA512"; else -> "SHA1" }
        val now = System.currentTimeMillis() / 1000
        fun code(step: Long): String {
            val h = Mac.getInstance(name).apply { init(SecretKeySpec(key.toByteArray(), name)) }.doFinal(java.nio.ByteBuffer.allocate(8).putLong(step).array())
            val o = h.last().toInt() and 15
            val n = ((h[o].toInt() and 127) shl 24) or ((h[o + 1].toInt() and 255) shl 16) or ((h[o + 2].toInt() and 255) shl 8) or (h[o + 3].toInt() and 255)
            var m = 1L; repeat(digits.coerceIn(6, 8)) { m *= 10 }
            return (n % m).toString().padStart(digits.coerceIn(6, 8), '0')
        }
        val p = period.coerceIn(10, 300)
        return mapOf("code" to code(now / p), "next" to code(now / p + 1), "left" to (p - now % p).toInt(), "period" to p)
    }

    /** How often a password is in known leaks. Only the first 5 letters of its SHA-1 leave the phone. */
    fun pwned(pass: String): Int {
        val h = hex(MessageDigest.getInstance("SHA-1").digest(pass.toByteArray())).uppercase()
        val c = URL("https://api.pwnedpasswords.com/range/${h.take(5)}").openConnection() as HttpURLConnection
        c.setRequestProperty("Add-Padding", "true"); c.connectTimeout = 10000; c.readTimeout = 15000
        c.inputStream.bufferedReader().useLines { l -> l.forEach { if (it.startsWith(h.drop(5), true)) return it.substringAfter(':').trim().toIntOrNull() ?: 0 } }
        return 0
    }

    /** Follows a link step by step without running the page, to show where it really ends. */
    fun trace(url: String): Map<String, Any?> {
        val hops = ArrayList<String>(); var u = url; var err: String? = null; var code = 0; var type = ""
        hops.add(u)
        try {
            for (i in 0 until 10) {
                val x = URL(u)
                if (x.protocol != "https" && x.protocol != "http") break
                // a link must not be able to reach the router or other things at home
                require(java.net.InetAddress.getAllByName(x.host).none { it.isSiteLocalAddress || it.isLoopbackAddress || it.isLinkLocalAddress || it.isAnyLocalAddress }) { "This link points inside your own network" }
                if (x.protocol == "http") { u = "https" + u.substring(4) }
                val c = URL(u).openConnection() as HttpURLConnection
                c.instanceFollowRedirects = false; c.connectTimeout = 8000; c.readTimeout = 8000; c.setRequestProperty("User-Agent", YtMusic.UA); c.setRequestProperty("Range", "bytes=0-0")
                code = c.responseCode; type = c.contentType ?: ""
                val next = c.getHeaderField("Location"); c.disconnect()
                if (code !in 300..399 || next == null) break
                u = URL(URL(u), next).toString(); hops.add(u)
            }
        } catch (e: javax.net.ssl.SSLException) { err = "Its security certificate is not valid" } catch (e: java.net.UnknownHostException) { err = "This site does not exist" } catch (e: Exception) { err = e.message }
        // when was the name registered? Public registration data (RDAP)
        val host = try { URL(u).host } catch (_: Exception) { "" }
        val born = try {
            val p = host.split('.'); val two = p.size > 2 && p[p.size - 2].length <= 3 && p.last().length == 2
            val c = URL("https://rdap.org/domain/${p.takeLast(if (two) 3 else 2).joinToString(".")}").openConnection() as HttpURLConnection
            c.connectTimeout = 8000; c.readTimeout = 10000
            val e = JSONObject(c.inputStream.reader().readText()).optJSONArray("events") ?: JSONArray()
            (0 until e.length()).map { e.getJSONObject(it) }.firstOrNull { it.optString("eventAction") == "registration" }?.optString("eventDate")
        } catch (_: Exception) { null }
        return mapOf("hops" to hops, "final" to u, "host" to host, "error" to err, "code" to code, "type" to type, "born" to born)
    }

    fun auth(a: Activity, title: String, done: (Boolean) -> Unit) {
        if (Build.VERSION.SDK_INT < 30 || !a.getSystemService(android.app.KeyguardManager::class.java).isDeviceSecure) return done(false)
        var sent = false; fun end(v: Boolean) { if (!sent) { sent = true; done(v) } }
        android.hardware.biometrics.BiometricPrompt.Builder(a).setTitle(title)
            .setAllowedAuthenticators(android.hardware.biometrics.BiometricManager.Authenticators.BIOMETRIC_STRONG or android.hardware.biometrics.BiometricManager.Authenticators.DEVICE_CREDENTIAL).build()
            .authenticate(android.os.CancellationSignal(), a.mainExecutor, object : android.hardware.biometrics.BiometricPrompt.AuthenticationCallback() {
                override fun onAuthenticationSucceeded(r: android.hardware.biometrics.BiometricPrompt.AuthenticationResult?) = end(true)
                override fun onAuthenticationError(c: Int, m: CharSequence?) = end(false)
            })
    }

    private fun name(c: Context, u: Uri): String { var n = "photo.jpg"; c.contentResolver.query(u, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { if (it.moveToFirst()) n = it.getString(0) ?: n }; return n }

    private fun original(c: Context, u: Uri): File? = try {
        val id = android.provider.DocumentsContract.getDocumentId(u)
        val p = if (id.startsWith("primary:")) android.os.Environment.getExternalStorageDirectory().path + "/" + id.substringAfter(':')
        else if (id.startsWith("image:")) c.contentResolver.query(android.provider.MediaStore.Images.Media.EXTERNAL_CONTENT_URI, arrayOf("_data"), "_id=?", arrayOf(id.substringAfter(':')), null)?.use { if (it.moveToFirst()) it.getString(0) else null }
        else null
        p?.let { File(it) }?.takeIf { it.canRead() }
    } catch (_: Exception) { null }

    fun photoInfo(c: Context, u: Uri): Map<String, Any?> {
        // Through the picker Android blanks the place to 0,0. With "all files" access the file itself still has it.
        val x = try { original(c, u)?.let { android.media.ExifInterface(it.path) } ?: c.contentResolver.openInputStream(u)!!.use { android.media.ExifInterface(it) } } catch (_: Exception) { null }
        val ll = FloatArray(2); val gps = x?.getLatLong(ll) == true
        val blank = gps && ll[0] == 0f && ll[1] == 0f
        fun t(k: String) = x?.getAttribute(k)?.trim()?.ifEmpty { null }
        return mapOf("uri" to u.toString(), "name" to name(c, u), "gps" to if (blank) "saved, but Android hides it from Satas" else if (gps) "%.5f, %.5f".format(java.util.Locale.US, ll[0], ll[1]) else null,
            "phone" to listOfNotNull(t("Make"), t("Model")).joinToString(" ").ifEmpty { null }, "date" to (t("DateTimeOriginal") ?: t("DateTime")), "app" to t("Software"))
    }

    private fun cleanDir(c: Context) = File(c.cacheDir, "clean").apply { mkdirs() }
    fun cleaned(c: Context, n: String): File { require(!n.contains('/')); return File(cleanDir(c), n) }

    /** Copies the picture's dots only. A JPEG keeps its exact quality: just the info blocks are cut out. */
    fun cleanPhotos(c: Context, uris: List<String>): List<String> {
        cleanDir(c).listFiles()?.forEach { it.delete() }
        return uris.mapIndexed { i, s ->
            val u = Uri.parse(s); val b = c.contentResolver.openInputStream(u)!!.use { it.readBytes() }
            val f = cleaned(c, "photo_${System.currentTimeMillis()}_$i.jpg")
            val turn = try { android.media.ExifInterface(b.inputStream()).getAttributeInt("Orientation", 1) } catch (_: Exception) { 1 }
            if (b.size > 4 && b[0] == 0xFF.toByte() && b[1] == 0xD8.toByte() && turn <= 1) {
                val o = ByteArrayOutputStream(b.size); o.write(0xFF); o.write(0xD8); var p = 2
                while (p + 4 <= b.size && b[p] == 0xFF.toByte()) {
                    val m = b[p + 1].toInt() and 255
                    if (m == 0xDA) break
                    val n = ((b[p + 2].toInt() and 255) shl 8) or (b[p + 3].toInt() and 255)
                    // keep the picture tables and the colour profile (APP2 ICC); drop EXIF, XMP, IPTC and comments
                    val icc = m == 0xE2 && p + 15 < b.size && String(b, p + 4, 11, Charsets.ISO_8859_1) == "ICC_PROFILE"
                    if (m !in 0xE0..0xEF && m != 0xFE || m == 0xE0 || m == 0xEE || icc) o.write(b, p, n + 2)
                    p += n + 2
                }
                o.write(b, p, b.size - p); f.writeBytes(cutTail(o.toByteArray()))
            } else { // turned photos and other formats are drawn again
                val bm = android.graphics.ImageDecoder.decodeBitmap(android.graphics.ImageDecoder.createSource(java.nio.ByteBuffer.wrap(b))) { d, _, _ -> d.allocator = android.graphics.ImageDecoder.ALLOCATOR_SOFTWARE }
                f.outputStream().use { bm.compress(Bitmap.CompressFormat.JPEG, 96, it) }; bm.recycle()
            }
            f.name
        }
    }

    /** Motion photos hide a small video (and more info) after the end mark of the picture. */
    private fun cutTail(b: ByteArray): ByteArray {
        var i = 2
        while (i + 4 < b.size && b[i] == 0xFF.toByte() && b[i + 1] != 0xDA.toByte()) i += 2 + (((b[i + 2].toInt() and 255) shl 8) or (b[i + 3].toInt() and 255))
        while (i + 1 < b.size) { if (b[i] == 0xFF.toByte() && b[i + 1] == 0xD9.toByte()) return b.copyOf(i + 2); i++ }
        return b
    }

    private val risky = mapOf("READ_SMS" to "Reads your SMS (and OTP codes)", "RECEIVE_SMS" to "Sees SMS as they arrive", "SEND_SMS" to "Sends SMS, which can cost money", "BIND_ACCESSIBILITY_SERVICE" to "Can read and control the whole screen",
        "SYSTEM_ALERT_WINDOW" to "Can draw over other apps (fake login pages)", "BIND_DEVICE_ADMIN" to "Asks to be a device admin, hard to remove", "REQUEST_INSTALL_PACKAGES" to "Can install other apps", "READ_CONTACTS" to "Reads your contacts",
        "RECORD_AUDIO" to "Uses the microphone", "CAMERA" to "Uses the camera", "ACCESS_FINE_LOCATION" to "Sees your exact place", "ACCESS_BACKGROUND_LOCATION" to "Sees your place all the time", "READ_CALL_LOG" to "Reads your call history",
        "MANAGE_EXTERNAL_STORAGE" to "Opens every file", "BIND_NOTIFICATION_LISTENER_SERVICE" to "Reads all notifications", "READ_PHONE_STATE" to "Reads phone details", "QUERY_ALL_PACKAGES" to "Sees which apps you have")

    fun apk(c: Context, u: Uri): Map<String, Any?> {
        val f = File(c.cacheDir, "check.apk")
        try {
            val name = name(c, u); val d = MessageDigest.getInstance("SHA-256")
            c.contentResolver.openInputStream(u)!!.use { i -> java.security.DigestOutputStream(f.outputStream(), d).use { i.copyTo(it) } }
            val fl = PackageManager.GET_PERMISSIONS or PackageManager.GET_SIGNING_CERTIFICATES or PackageManager.GET_SERVICES or PackageManager.GET_RECEIVERS
            @Suppress("DEPRECATION") val p = c.packageManager.getPackageArchiveInfo(f.path, fl) ?: throw Exception("This file is not an installable APK. Bundles (.xapk, .apks) can't be checked here")
            val ai = p.applicationInfo!!.apply { sourceDir = f.path; publicSourceDir = f.path }
            fun cert(x: android.content.pm.PackageInfo) = x.signingInfo?.let { s -> (if (s.hasMultipleSigners()) s.apkContentsSigners else s.signingCertificateHistory)?.map { hex(MessageDigest.getInstance("SHA-256").digest(it.toByteArray())) } } ?: emptyList()
            val mine = cert(p)
            @Suppress("DEPRECATION") val old = try { c.packageManager.getPackageInfo(p.packageName, PackageManager.GET_SIGNING_CERTIFICATES) } catch (_: Exception) { null }
            val wants = (p.requestedPermissions ?: emptyArray()).toList() + (p.services ?: emptyArray()).mapNotNull { it.permission } + (p.receivers ?: emptyArray()).mapNotNull { it.permission }
            val test = mine.isNotEmpty() && p.signingInfo?.apkContentsSigners?.any { s -> try { (java.security.cert.CertificateFactory.getInstance("X.509").generateCertificate(s.toByteArray().inputStream()) as java.security.cert.X509Certificate).subjectX500Principal.name.contains("Android Debug") } catch (_: Exception) { false } } == true
            return mapOf("file" to name, "name" to ai.loadLabel(c.packageManager).toString(), "pkg" to p.packageName, "version" to p.versionName, "size" to f.length(), "target" to ai.targetSdkVersion, "sha" to hex(d.digest()), "cert" to mine.firstOrNull(),
                "debug" to ((ai.flags and android.content.pm.ApplicationInfo.FLAG_DEBUGGABLE) != 0), "testKey" to test, "installed" to (old != null), "sameMaker" to (old?.let { o -> cert(o).any { it in mine } }), "perms" to risky.filterKeys { k -> wants.any { it.endsWith(".$k") } }.map { listOf(it.key, it.value) }, "all" to (p.requestedPermissions?.size ?: 0))
        } finally { f.delete() }
    }

    /** Is somebody between this phone and the internet? */
    fun netCheck(): Map<String, Any?> {
        val tls = try { (URL("https://www.google.com/generate_204").openConnection() as HttpURLConnection).run { connectTimeout = 8000; readTimeout = 8000; if (responseCode == 204) "ok" else "login" } } catch (e: javax.net.ssl.SSLException) { "bad" } catch (_: Exception) { "off" }
        val fake = try { java.net.InetAddress.getByName("no-such-name-${System.nanoTime().toString(36)}.com"); true } catch (_: Exception) { false } // a made-up name must not exist
        return mapOf("tls" to tls, "dnsLies" to (fake && tls != "off"))
    }
}

// ================================================================ camera and microphone log

/** Notes when the camera or microphone starts. Android hides which app it is, so the app on screen at that moment is written down. */
object SensorLog {
    private var cam: CameraManager.AvailabilityCallback? = null
    private var mic: AudioManager.AudioRecordingCallback? = null
    private val open = HashMap<String, Long>()
    private val h by lazy { Handler(HandlerThread("sensorlog").apply { start() }.looper) }

    fun on(c: Context) = Prefs.get(c, "sensor_on") != "0"
    fun set(c: Context, v: Boolean) { Prefs.put(c, "sensor_on", if (v) "1" else "0"); if (v) start(c) else stop(c) }

    private fun top(c: Context): String? {
        val m = c.getSystemService(UsageStatsManager::class.java); val now = System.currentTimeMillis()
        val e = m.queryEvents(now - 3 * 3600_000, now); val x = UsageEvents.Event(); var p: String? = null
        while (e.hasNextEvent()) { e.getNextEvent(x); if (x.eventType == UsageEvents.Event.ACTIVITY_RESUMED) p = x.packageName }
        return p
    }

    private fun begin(c: Context, k: String) { if (!open.containsKey(k)) { open[k] = System.currentTimeMillis(); h.postDelayed({ if (open.containsKey(k)) who[k] = try { top(c) } catch (_: Exception) { null } }, 600) } }
    private val who = HashMap<String, String?>()
    private fun end(c: Context, k: String) {
        val t = open.remove(k) ?: return; val p = who.remove(k); val ms = System.currentTimeMillis() - t
        if (ms < 700) return // apps that only check if a camera exists
        val a = try { JSONArray(Prefs.get(c, "sensor_log") ?: "[]") } catch (_: Exception) { JSONArray() }
        a.put(JSONObject().put("k", if (k == "mic") "mic" else "cam").put("at", t).put("ms", ms).put("pkg", p ?: ""))
        val b = tidy(a); while (b.length() > 400) b.remove(0)
        Prefs.put(c, "sensor_log", b.toString())
    }

    /** A phone has many lenses and each one reports by itself: what happens together is one use. */
    private fun tidy(a: JSONArray): JSONArray {
        val l = (0 until a.length()).map { a.getJSONObject(it) }.sortedBy { it.optLong("at") }; val out = ArrayList<JSONObject>()
        for (o in l) {
            val p = out.lastOrNull { it.optString("k") == o.optString("k") }
            if (p != null && p.optString("pkg") == o.optString("pkg") && o.optLong("at") <= p.optLong("at") + p.optLong("ms") + 5000)
                p.put("ms", maxOf(p.optLong("ms"), o.optLong("at") + o.optLong("ms") - p.optLong("at")))
            else out.add(o)
        }
        return JSONArray(out)
    }

    @Synchronized fun start(ctx: Context) {
        val c = ctx.applicationContext
        if (cam != null || !on(c)) return
        cam = object : CameraManager.AvailabilityCallback() {
            override fun onCameraUnavailable(id: String) = begin(c, "cam$id")
            override fun onCameraAvailable(id: String) = end(c, "cam$id")
        }
        mic = object : AudioManager.AudioRecordingCallback() { override fun onRecordingConfigChanged(l: MutableList<AudioRecordingConfiguration>?) = if (l.isNullOrEmpty()) end(c, "mic") else begin(c, "mic") }
        try { c.getSystemService(CameraManager::class.java).registerAvailabilityCallback(cam!!, h); c.getSystemService(AudioManager::class.java).registerAudioRecordingCallback(mic!!, h) } catch (_: Exception) {}
    }

    @Synchronized private fun stop(ctx: Context) {
        val c = ctx.applicationContext
        cam?.let { c.getSystemService(CameraManager::class.java).unregisterAvailabilityCallback(it) }; mic?.let { c.getSystemService(AudioManager::class.java).unregisterAudioRecordingCallback(it) }
        cam = null; mic = null
    }

    fun read(c: Context): Map<String, Any?> {
        val a = try { tidy(JSONArray(Prefs.get(c, "sensor_log") ?: "[]")) } catch (_: Exception) { JSONArray() }; val pm = c.packageManager; val names = HashMap<String, String>()
        return mapOf("on" to on(c), "list" to (a.length() - 1 downTo 0).map { i -> a.getJSONObject(i).let { o -> val p = o.optString("pkg")
            mapOf("k" to o.optString("k"), "at" to o.optLong("at"), "ms" to o.optLong("ms"), "pkg" to p, "name" to names.getOrPut(p) { try { pm.getApplicationLabel(pm.getApplicationInfo(p, 0)).toString() } catch (_: Exception) { p.ifEmpty { "Unknown" } } }) } })
    }
}

/** Once an hour, if turned on: are there devices on this checked Wi-Fi that were never seen? */
object WifiWatch {
    private var last = 0L
    private val pool = Executors.newSingleThreadExecutor()
    fun tick(c: Context, now: Long, found: (Int, String) -> Unit) {
        if (Prefs.get(c, "wifi_watch") != "1" || now - last < 3600_000) return
        last = now
        pool.execute { try {
            val known = JSONObject(Prefs.get(c, "wifi_known") ?: "{}")
            val w = NetInfo.wifiInfo(c)
            val k = known.optJSONObject(w["ssid"] as? String ?: return@execute) ?: return@execute
            val dev = k.optJSONObject("dev") ?: return@execute
            @Suppress("UNCHECKED_CAST") val l = (NetInfo.lanScan(c)["devices"] as List<Map<String, Any?>>).filter { it["self"] != true && it["gateway"] != true }
                .filter { !dev.has((it["mac"] ?: it["name"] ?: it["ip"]).toString()) }
            val told = (Prefs.get(c, "wifi_told") ?: "").split("|").toMutableSet()
            val fresh = l.filter { told.add((it["mac"] ?: it["name"] ?: it["ip"]).toString()) }
            if (fresh.isEmpty()) return@execute
            Prefs.put(c, "wifi_told", told.toList().takeLast(200).joinToString("|"))
            found(fresh.size, fresh.take(3).joinToString(", ") { (it["name"] ?: it["model"] ?: it["ip"]).toString() })
        } catch (_: Exception) {} }
    }
}

// ================================================================ photo of whoever types a wrong password

object Intruder {
    private fun dir(c: Context) = File(c.filesDir, "intruders").apply { mkdirs() }
    fun on(c: Context) = Prefs.get(c, "selfie_on") == "1"
    fun set(c: Context, v: Boolean) = Prefs.put(c, "selfie_on", if (v) "1" else "0")
    fun list(c: Context) = (dir(c).listFiles() ?: emptyArray()).sortedByDescending { it.name }.map { it.name }
    fun shot(c: Context, n: String): ByteArray { require(Regex("^\\d+\\.jpg$").matches(n)); return File(dir(c), n).readBytes() }
    fun clear(c: Context) { dir(c).listFiles()?.forEach { it.delete() } }

    private val h by lazy { Handler(HandlerThread("intruder").apply { start() }.looper) }
    @Volatile private var busy = false

    /** One quiet picture with the front camera. Satas is on screen at that moment, so Android allows it (and shows its green dot). */
    @Suppress("DEPRECATION") fun snap(ctx: Context) {
        val c = ctx.applicationContext
        if (!on(c) || busy || c.checkSelfPermission(android.Manifest.permission.CAMERA) != PackageManager.PERMISSION_GRANTED) return
        busy = true
        var dev: CameraDevice? = null; var rd: ImageReader? = null
        fun end() { try { dev?.close(); rd?.close() } catch (_: Exception) {}; dev = null; rd = null; busy = false }
        h.postDelayed({ if (busy) end() }, 8000)
        h.post { try {
            val m = c.getSystemService(CameraManager::class.java)
            val id = m.cameraIdList.first { m.getCameraCharacteristics(it).get(CameraCharacteristics.LENS_FACING) == CameraCharacteristics.LENS_FACING_FRONT }
            val ch = m.getCameraCharacteristics(id)
            val sz = ch.get(CameraCharacteristics.SCALER_STREAM_CONFIGURATION_MAP)!!.getOutputSizes(ImageFormat.JPEG).filter { it.width <= 2000 }.maxByOrNull { it.width * it.height }!!
            val r = ImageReader.newInstance(sz.width, sz.height, ImageFormat.JPEG, 6); rd = r
            var n = 0
            r.setOnImageAvailableListener({ x -> x.acquireNextImage()?.use { im -> if (++n == 5) { // the first ones are still dark
                val b = im.planes[0].buffer; val d = ByteArray(b.remaining()); b.get(d); File(dir(c), "${System.currentTimeMillis()}.jpg").writeBytes(d)
                dir(c).listFiles()?.sortedByDescending { it.name }?.drop(30)?.forEach { it.delete() }; h.post { end() } } } }, h)
            m.openCamera(id, object : CameraDevice.StateCallback() {
                override fun onOpened(d: CameraDevice) { dev = d
                    d.createCaptureSession(listOf(r.surface), object : CameraCaptureSession.StateCallback() {
                        override fun onConfigured(s: CameraCaptureSession) {
                            val q = d.createCaptureRequest(CameraDevice.TEMPLATE_PREVIEW).apply { addTarget(r.surface); set(CaptureRequest.JPEG_ORIENTATION, ch.get(CameraCharacteristics.SENSOR_ORIENTATION) ?: 270) }.build()
                            h.postDelayed({ if (busy) try { s.captureBurst(List(5) { q }, null, h) } catch (_: Exception) { end() } }, 250)
                        }
                        override fun onConfigureFailed(s: CameraCaptureSession) = end()
                    }, h) }
                override fun onDisconnected(d: CameraDevice) = end()
                override fun onError(d: CameraDevice, e: Int) = end()
            }, h)
        } catch (_: Exception) { end() } }
    }
}

// ================================================================ firewall

/** Blocks internet for chosen apps: their traffic goes into a local "VPN" that leads nowhere. Other apps are not touched, nothing is read. */
class FirewallVpn : VpnService() {
    companion object {
        @Volatile var running = false
        fun apps(c: Context): List<String> = try { JSONArray(Prefs.get(c, "fire_apps") ?: "[]").let { a -> (0 until a.length()).map { a.getString(it) } } } catch (_: Exception) { emptyList() }
        fun start(c: Context, l: List<String>) {
            require(l.isNotEmpty()) { "Choose at least one app" }
            if (SatasVpn.isUp()) SatasVpn.down(c) // Android runs one VPN at a time
            Prefs.put(c, "fire_apps", JSONArray(l).toString())
            c.startForegroundService(Intent(c, FirewallVpn::class.java))
            for (i in 0 until 20) { if (running) break; Thread.sleep(100) }
        }
        fun stop(c: Context) { running = false; try { c.startService(Intent(c, FirewallVpn::class.java).setAction("stop")) } catch (_: Exception) {} }
    }

    private var tun: ParcelFileDescriptor? = null

    override fun onStartCommand(i: Intent?, f: Int, id: Int): Int {
        val nm = getSystemService(NotificationManager::class.java)
        nm.createNotificationChannel(NotificationChannel("firewall", "Firewall", NotificationManager.IMPORTANCE_LOW).apply { setShowBadge(false) })
        val open = PendingIntent.getActivity(this, 77, Intent(this, MainActivity::class.java).putExtra("open", "security"), PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        val l = apps(this)
        val n = Notification.Builder(this, "firewall").setSmallIcon(R.drawable.ic_tile_vpn).setContentTitle("Firewall is on").setContentText(if (l.size == 1) "1 app has no internet" else "${l.size} apps have no internet").setContentIntent(open).setOngoing(true).build()
        if (Build.VERSION.SDK_INT >= 34) startForeground(7701, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE) else startForeground(7701, n)
        if (i?.action == "stop" || l.isEmpty()) { close(); return START_NOT_STICKY }
        val b = Builder().setSession("Satas Firewall").addAddress("10.111.222.1", 32).addAddress("fd00:111:222::1", 128).addRoute("0.0.0.0", 0).addRoute("::", 0).setBlocking(false)
        var k = 0
        for (p in l) try { if (p != packageName) { b.addAllowedApplication(p); k++ } } catch (_: Exception) {}
        if (k == 0) { close(); return START_NOT_STICKY }
        val old = tun
        tun = try { b.establish() } catch (_: Exception) { null }
        old?.close()
        running = tun != null
        if (!running) close()
        return START_STICKY
    }

    private fun close() { running = false; try { tun?.close() } catch (_: Exception) {}; tun = null; stopForeground(STOP_FOREGROUND_REMOVE); stopSelf() }
    override fun onRevoke() = close() // another VPN took over
    override fun onDestroy() { running = false; try { tun?.close() } catch (_: Exception) {}; super.onDestroy() }
}
