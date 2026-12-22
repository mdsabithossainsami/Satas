package com.satas.phone

import android.app.Activity
import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.net.Uri
import android.os.Build
import android.provider.DocumentsContract
import android.provider.OpenableColumns
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import android.webkit.MimeTypeMap
import org.json.JSONArray
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.InputStream
import java.io.OutputStream
import java.io.RandomAccessFile
import java.security.KeyStore
import java.security.SecureRandom
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.Mac
import javax.crypto.SecretKey
import javax.crypto.SecretKeyFactory
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.PBEKeySpec
import javax.crypto.spec.SecretKeySpec

/**
 * Secure Folder: photos, videos, audio, documents and app files, encrypted with their own password.
 *
 * A random 256-bit master key encrypts everything. That key is stored only wrapped twice: by a key made from your
 * password (PBKDF2) and by a key inside the phone's security hardware. So a copy of the files is useless on another
 * machine, and the phone without the password is useless too. The open key lives in memory only and is wiped on lock.
 */
object SecureBox {
    private const val CHUNK = 65536
    private const val HEAD = 20
    private const val ITER = 400_000
    private val MAGIC = "SBX1".toByteArray()
    private val rnd = SecureRandom()

    @Volatile private var mk: ByteArray? = null
    @Volatile var hold = false // our own file picker or player is open: do not lock yet
    @Volatile var busy: String? = null

    private fun sp(ctx: Context) = ctx.getSharedPreferences("satas_box", Context.MODE_PRIVATE)
    /** True while the fake password is in use: another key, another folder, nothing that points to the real one. */
    @Volatile private var decoy = false
    private fun dir(ctx: Context, d: Boolean = decoy) = File(ctx.filesDir, if (d) "box2" else "box").apply { mkdirs() }
    fun isDecoy() = decoy
    fun hasDecoy(ctx: Context) = sp(ctx).contains("w2")
    private fun b64(b: ByteArray) = Base64.encodeToString(b, Base64.NO_WRAP)
    private fun unb(s: String) = Base64.decode(s, Base64.NO_WRAP)
    private fun random(n: Int) = ByteArray(n).also { rnd.nextBytes(it) }

    fun exists(ctx: Context) = sp(ctx).contains("w")
    fun isOpen() = mk != null
    @Volatile private var visible = true
    @Volatile private var lockLater = false

    /** Wipes the key. While files are being encrypted it waits until that is finished. */
    fun lock() { if (busy != null) { lockLater = true; return }; lockLater = false; mk?.fill(0); mk = null; hold = false }
    fun back() { visible = true; hold = false }
    fun leave() { visible = false; if (!hold) lock() }
    private fun settled() { busy = null; if (lockLater || !visible) lock() }

    // ---------------------------------------------------------------- keys

    private fun hwKey(alias: String, bio: Boolean): SecretKey {
        val ks = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (ks.getKey(alias, null) as? SecretKey)?.let { return it }
        fun make(strong: Boolean): SecretKey {
            val b = KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM).setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE).setKeySize(256)
            if (Build.VERSION.SDK_INT >= 28 && strong) b.setIsStrongBoxBacked(true)
            if (bio) {
                b.setUserAuthenticationRequired(true).setInvalidatedByBiometricEnrollment(true) // a new fingerprint cannot open it
                if (Build.VERSION.SDK_INT >= 30) b.setUserAuthenticationParameters(0, KeyProperties.AUTH_BIOMETRIC_STRONG)
            }
            return KeyGenerator.getInstance("AES", "AndroidKeyStore").apply { init(b.build()) }.generateKey()
        }
        return try { make(true) } catch (_: Exception) { make(false) }
    }

    private fun passKey(pass: String, salt: ByteArray): SecretKeySpec {
        val spec = PBEKeySpec(pass.toCharArray(), salt, ITER, 256)
        try { return SecretKeySpec(SecretKeyFactory.getInstance("PBKDF2WithHmacSHA256").generateSecret(spec).encoded, "AES") } finally { spec.clearPassword() }
    }

    private fun gcmSeal(k: SecretKey, data: ByteArray): ByteArray {
        val c = Cipher.getInstance("AES/GCM/NoPadding"); c.init(Cipher.ENCRYPT_MODE, k)
        return c.iv + c.doFinal(data)
    }

    private fun gcmOpen(k: SecretKey, data: ByteArray): ByteArray {
        val c = Cipher.getInstance("AES/GCM/NoPadding"); c.init(Cipher.DECRYPT_MODE, k, GCMParameterSpec(128, data, 0, 12))
        return c.doFinal(data, 12, data.size - 12)
    }

    private fun wrap(ctx: Context, key: ByteArray, pass: String, d: Boolean = false) {
        val salt = random(16)
        val w = gcmSeal(hwKey("satas_box", false), gcmSeal(passKey(pass, salt), key))
        sp(ctx).edit().putString(if (d) "s2" else "s", b64(salt)).putString(if (d) "w2" else "w", b64(w)).putInt("tries", 0).putLong("until", 0).commit()
    }

    fun create(ctx: Context, pass: String) {
        require(!exists(ctx)) { "The Secure Folder already exists" }
        require(pass.length >= 6) { "Use at least 6 characters" }
        val k = random(32)
        wrap(ctx, k, pass)
        decoy = false
        mk = k
        takeOldVault(ctx)
    }

    fun waitMs(ctx: Context) = maxOf(0L, sp(ctx).getLong("until", 0) - System.currentTimeMillis())

    /** "ok", "wrong" or "wait". After 5 wrong tries every next one waits longer (30 s, 1 min, 2 min … 1 hour). */
    @Synchronized fun unlock(ctx: Context, pass: String): String {
        if (waitMs(ctx) > 0) return "wait"
        val p = sp(ctx)
        val n = p.getInt("tries", 0) + 1
        // counted before the check, so killing the app does not give free tries
        p.edit().putInt("tries", n).putLong("until", if (n >= 5) System.currentTimeMillis() + minOf(3600_000L, 30_000L shl minOf(n - 5, 7)) else 0L).commit()
        fun open(x: String) = try { gcmOpen(passKey(pass, unb(p.getString("s$x", "")!!)), gcmOpen(hwKey("satas_box", false), unb(p.getString("w$x", "")!!))) } catch (_: Exception) { null }
        val real = open(""); val fake = if (hasDecoy(ctx)) open("2") else null // both are always tried, so the time tells nothing
        val k = real ?: fake ?: run { if (n >= 2) Intruder.snap(ctx); return "wrong" }
        decoy = real == null
        p.edit().putInt("tries", 0).putLong("until", 0).commit()
        mk = k
        takeOldVault(ctx)
        return "ok"
    }

    fun changePass(ctx: Context, old: String, new: String): String {
        require(new.length >= 6) { "Use at least 6 characters" }
        val r = unlock(ctx, old)
        if (r == "ok") wrap(ctx, mk!!, new, decoy)
        return r
    }

    /** Makes (or replaces) the fake password. Only from the real folder. */
    fun makeDecoy(ctx: Context, pass: String) {
        check(mk != null && !decoy) { "Open the folder first" }
        require(pass.length >= 6) { "Use at least 6 characters" }
        val p = sp(ctx)
        val same = try { gcmOpen(passKey(pass, unb(p.getString("s", "")!!)), gcmOpen(hwKey("satas_box", false), unb(p.getString("w", "")!!))); true } catch (_: Exception) { false }
        require(!same) { "This is your real password. Choose another one" }
        dir(ctx, true).deleteRecursively()
        wrap(ctx, random(32), pass, true)
    }

    fun dropDecoy(ctx: Context) { check(!decoy) { "Not allowed" }; sp(ctx).edit().remove("s2").remove("w2").commit(); dir(ctx, true).deleteRecursively() }

    /** Forgotten password or a fresh start: the key and every encrypted file are destroyed. Files not taken in yet stay. */
    @Synchronized fun wipe(ctx: Context) {
        check(busy == null) { "Wait until the files are done" }
        if (mk != null && decoy) { saveIndex(ctx, JSONArray()); dir(ctx).listFiles()?.filter { it.name != "index" }?.forEach { it.delete() }; return } // the fake folder only empties itself
        lock()
        dir(ctx, true).deleteRecursively()
        bioOff(ctx)
        sp(ctx).edit().clear().commit()
        try { KeyStore.getInstance("AndroidKeyStore").apply { load(null) }.deleteEntry("satas_box") } catch (_: Exception) {}
        dir(ctx).deleteRecursively()
    }

    fun bioOn(ctx: Context) = sp(ctx).contains("b")
    fun bioOff(ctx: Context) { sp(ctx).edit().remove("b").apply(); try { KeyStore.getInstance("AndroidKeyStore").apply { load(null) }.deleteEntry("satas_box_bio") } catch (_: Exception) {} }

    /** Fingerprint: the security hardware only releases the key after a real fingerprint match. [turnOn] stores it, else it unlocks. */
    fun bio(a: Activity, turnOn: Boolean, done: (Boolean) -> Unit) {
        if (Build.VERSION.SDK_INT < 28) { done(false); return }
        val c = Cipher.getInstance("AES/GCM/NoPadding")
        val saved = sp(a).getString("b", null)?.let { unb(it) }
        try {
            if (turnOn) c.init(Cipher.ENCRYPT_MODE, hwKey("satas_box_bio", true))
            else { saved ?: run { done(false); return }; c.init(Cipher.DECRYPT_MODE, hwKey("satas_box_bio", true), GCMParameterSpec(128, saved, 0, 12)) }
        } catch (_: Exception) { bioOff(a); done(false); return } // fingerprints changed: the password is needed again
        hold = true
        android.hardware.biometrics.BiometricPrompt.Builder(a).setTitle(if (turnOn) "Use your fingerprint" else "Open Secure Folder")
            .setNegativeButton("Use password", a.mainExecutor) { _, _ -> hold = false; done(false) }.build()
            .authenticate(android.hardware.biometrics.BiometricPrompt.CryptoObject(c), android.os.CancellationSignal(), a.mainExecutor,
                object : android.hardware.biometrics.BiometricPrompt.AuthenticationCallback() {
                    override fun onAuthenticationSucceeded(r: android.hardware.biometrics.BiometricPrompt.AuthenticationResult) {
                        hold = false
                        done(try {
                            if (turnOn) { sp(a).edit().putString("b", b64(c.iv + c.doFinal(mk!!))).apply() }
                            else { decoy = false; mk = c.doFinal(saved!!, 12, saved.size - 12); Thread { takeOldVault(a) }.start() }
                            true
                        } catch (_: Exception) { false })
                    }
                    override fun onAuthenticationError(code: Int, msg: CharSequence?) { if (hold) { hold = false; done(false) } }
                })
    }

    // ---------------------------------------------------------------- files: 64 KB blocks, each sealed with AES-256-GCM

    private fun fileKey(id: ByteArray): SecretKeySpec {
        val k = mk ?: throw IllegalStateException("locked")
        return SecretKeySpec(Mac.getInstance("HmacSHA256").apply { init(SecretKeySpec(k, "HmacSHA256")) }.doFinal(id), "AES")
    }

    private fun chunk(mode: Int, k: SecretKeySpec, i: Int, last: Boolean): Cipher {
        val nonce = ByteArray(12)
        for (b in 0..3) nonce[8 + b] = (i ushr (24 - 8 * b)).toByte()
        return Cipher.getInstance("AES/GCM/NoPadding").apply {
            init(mode, k, GCMParameterSpec(128, nonce))
            updateAAD(byteArrayOf(if (last) 1 else 0)) // a cut-off file is noticed
        }
    }

    private fun encrypt(inp: InputStream, out: OutputStream): Long {
        val id = random(16); val k = fileKey(id)
        out.write(MAGIC); out.write(id)
        var cur = ByteArray(CHUNK); var next = ByteArray(CHUNK)
        fun fill(b: ByteArray): Int { var n = 0; while (n < CHUNK) { val r = inp.read(b, n, CHUNK - n); if (r < 0) break; n += r }; return n }
        var n = fill(cur); var i = 0; var total = 0L
        while (true) {
            val m = if (n == CHUNK) fill(next) else 0
            out.write(chunk(Cipher.ENCRYPT_MODE, k, i++, m == 0).doFinal(cur, 0, n))
            total += n
            if (m == 0) break
            val t = cur; cur = next; next = t; n = m
        }
        return total
    }

    /** Random access reader, so a video can be played and skipped without ever writing it unencrypted. */
    class Reader(f: File) : java.io.Closeable {
        private val raf = RandomAccessFile(f, "r")
        private val key: SecretKeySpec
        private val chunks: Int
        val size: Long
        private var have = -1
        private var buf = ByteArray(0)

        init {
            val h = ByteArray(HEAD); raf.readFully(h)
            require(h.copyOf(4).contentEquals(MAGIC)) { "Damaged file" }
            key = fileKey(h.copyOfRange(4, HEAD))
            val body = raf.length() - HEAD
            chunks = ((body + CHUNK + 15) / (CHUNK + 16)).toInt()
            size = body - chunks * 16L
        }

        fun read(pos: Long, b: ByteArray, off: Int, len: Int): Int {
            if (pos >= size) return -1
            val i = (pos / CHUNK).toInt()
            if (i != have) {
                val at = HEAD + i * (CHUNK + 16L)
                val enc = ByteArray(minOf(CHUNK + 16L, raf.length() - at).toInt())
                raf.seek(at); raf.readFully(enc)
                buf = chunk(Cipher.DECRYPT_MODE, key, i, i == chunks - 1).doFinal(enc); have = i
            }
            val o = (pos % CHUNK).toInt()
            val n = minOf(len, buf.size - o)
            System.arraycopy(buf, o, b, off, n)
            return n
        }

        override fun close() { buf.fill(0); raf.close() }
    }

    private fun bytes(f: File, max: Long = 200L * 1024 * 1024): ByteArray = Reader(f).use { r ->
        require(r.size <= max) { "Too big to open here" }
        val b = ByteArray(r.size.toInt()); var p = 0
        while (p < b.size) p += r.read(p.toLong(), b, p, b.size - p)
        b
    }

    // ---------------------------------------------------------------- the list (names, types, sizes) is encrypted too

    @Synchronized private fun index(ctx: Context): JSONArray {
        val f = File(dir(ctx), "index")
        return if (f.exists()) JSONArray(String(bytes(f))) else JSONArray()
    }

    @Synchronized private fun saveIndex(ctx: Context, a: JSONArray) {
        val t = File(dir(ctx), "index.new")
        t.outputStream().use { o -> encrypt(a.toString().byteInputStream(), o); o.fd.sync() }
        if (!t.renameTo(File(dir(ctx), "index"))) throw Exception("Could not save the list")
    }

    private fun mime(name: String) = MimeTypeMap.getSingleton().getMimeTypeFromExtension(name.substringAfterLast('.', "").lowercase()) ?: "application/octet-stream"
    private fun kind(mime: String, name: String): String {
        val e = name.substringAfterLast('.', "").lowercase()
        return when {
            e in setOf("apk", "apks", "xapk", "apkm") -> "app"
            mime.startsWith("image/") -> "photo"
            mime.startsWith("video/") -> "video"
            mime.startsWith("audio/") -> "audio"
            else -> "doc"
        }
    }

    private fun jpeg(b: Bitmap, q: Int) = ByteArrayOutputStream().also { b.compress(Bitmap.CompressFormat.JPEG, q, it) }.toByteArray()

    private fun shrink(data: ByteArray, max: Int): Bitmap? {
        val o = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(data, 0, data.size, o)
        var s = 1
        while (maxOf(o.outWidth, o.outHeight) / (s * 2) >= max) s *= 2
        val b = BitmapFactory.decodeByteArray(data, 0, data.size, BitmapFactory.Options().apply { inSampleSize = s }) ?: return null
        val rot = try { when (android.media.ExifInterface(data.inputStream()).getAttributeInt("Orientation", 1)) { 6 -> 90f; 3 -> 180f; 8 -> 270f; else -> 0f } } catch (_: Exception) { 0f }
        return if (rot == 0f) b else Bitmap.createBitmap(b, 0, 0, b.width, b.height, android.graphics.Matrix().apply { postRotate(rot) }, true)
    }

    private fun put(ctx: Context, name: String, mimeIn: String?, open: () -> InputStream): String {
        val id = random(12).joinToString("") { "%02x".format(it) }
        val mime = mimeIn?.takeIf { it != "application/octet-stream" } ?: mime(name)
        val kind = kind(mime, name)
        val f = File(dir(ctx), id)
        val size = try {
            open().use { i -> f.outputStream().use { o -> encrypt(i, o).also { _ -> o.fd.sync() } } }
        } catch (e: Exception) { f.delete(); throw e }
        // read the sealed copy back once, before any original may be deleted
        Reader(f).use { r -> check(r.size == size); val b = ByteArray(CHUNK); var p = 0L; while (p < size) p += r.read(p, b, 0, CHUNK) }
        try {
            val th = when (kind) {
                "photo" -> shrink(bytes(f), 320)
                "video" -> android.media.MediaMetadataRetriever().use { m -> m.setDataSource(Media(f)); m.getFrameAtTime(1_000_000)?.let { Bitmap.createScaledBitmap(it, 320, maxOf(1, 320 * it.height / it.width), true) } }
                else -> null
            }
            if (th != null) File(dir(ctx), "$id.t").outputStream().use { encrypt(jpeg(th, 80).inputStream(), it) }
        } catch (_: Exception) {}
        synchronized(this) {
            val a = index(ctx)
            a.put(JSONObject().put("id", id).put("name", name).put("mime", mime).put("kind", kind).put("size", size).put("at", System.currentTimeMillis()))
            saveIndex(ctx, a)
        }
        return id
    }

    private class Media(f: File) : android.media.MediaDataSource() {
        private val r = Reader(f)
        override fun readAt(p: Long, b: ByteArray, o: Int, n: Int) = if (n == 0) 0 else r.read(p, b, o, n)
        override fun getSize() = r.size
        override fun close() = r.close()
    }

    fun list(ctx: Context): List<Map<String, Any?>> {
        if (mk == null) throw IllegalStateException("locked")
        val a = index(ctx)
        return (a.length() - 1 downTo 0).map { i -> a.getJSONObject(i).let { o -> o.keys().asSequence().associateWith { k -> o.opt(k) } } }
    }

    fun meta(ctx: Context, id: String) = list(ctx).firstOrNull { it["id"] == id }
    fun file(ctx: Context, id: String): File { require(Regex("^[0-9a-f]{24}$").matches(id)); return File(dir(ctx), id) }
    fun thumb(ctx: Context, id: String): ByteArray? = File(dir(ctx), file(ctx, id).name + ".t").let { if (it.exists()) bytes(it) else null }
    fun image(ctx: Context, id: String): ByteArray? = shrink(bytes(file(ctx, id)), 2400)?.let { jpeg(it, 92) }
    fun text(ctx: Context, id: String): String = String(bytes(file(ctx, id), 2L * 1024 * 1024))

    /** One page of a PDF as a picture. The open copy is removed from disk before anything is drawn. */
    fun pdf(ctx: Context, id: String, page: Int): Map<String, Any?> {
        val f = File(ctx.cacheDir, "box.pdf")
        val fd = try { copyTo(ctx, id, f); android.os.ParcelFileDescriptor.open(f, android.os.ParcelFileDescriptor.MODE_READ_ONLY) } finally { f.delete() }
        return fd.use { android.graphics.pdf.PdfRenderer(it).use { r ->
            r.openPage(page.coerceIn(0, r.pageCount - 1)).use { p ->
                val b = Bitmap.createBitmap(1400, maxOf(1, 1400 * p.height / p.width), Bitmap.Config.ARGB_8888)
                b.eraseColor(android.graphics.Color.WHITE)
                p.render(b, null, null, android.graphics.pdf.PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)
                mapOf("pages" to r.pageCount, "image" to jpeg(b, 90))
            }
        } }
    }

    /** Brings files in. With [move] the original is deleted after the encrypted copy was read back correctly. */
    fun import(ctx: Context, uris: List<Uri>, move: Boolean): Map<String, Int> {
        var ok = 0; var kept = 0; var bad = 0
        try {
            uris.forEachIndexed { i, u ->
                busy = "Encrypting ${i + 1} of ${uris.size}"
                var name = "file"
                try {
                    ctx.contentResolver.query(u, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { c -> if (c.moveToFirst()) c.getString(0)?.let { name = it } }
                    put(ctx, name, ctx.contentResolver.getType(u)) { ctx.contentResolver.openInputStream(u) ?: throw Exception("Cannot read") }
                    ok++
                    if (move && !(try { DocumentsContract.deleteDocument(ctx.contentResolver, u) } catch (_: Exception) { false })) kept++
                } catch (_: Exception) { bad++ }
            }
        } finally { settled() }
        return mapOf("ok" to ok, "kept" to kept, "bad" to bad)
    }

    /** Decrypts into Download/Satas and takes it out of the folder. */
    fun moveOut(ctx: Context, ids: List<String>): Int {
        var n = 0
        val tmp = File(ctx.cacheDir, "boxout").apply { deleteRecursively(); mkdirs() }
        try {
            for (id in ids) {
                val m = meta(ctx, id) ?: continue
                busy = "Taking out ${++n} of ${ids.size}"
                val f = File(tmp, File("${m["name"]}").name.ifBlank { "file" })
                copyTo(ctx, id, f)
                Dl.saveOut(ctx, f)
                delete(ctx, listOf(id))
            }
        } finally { tmp.deleteRecursively(); settled() }
        return n
    }

    fun copyTo(ctx: Context, id: String, f: File) = Reader(file(ctx, id)).use { r ->
        f.outputStream().use { o -> val b = ByteArray(CHUNK); var p = 0L; while (p < r.size) { val k = r.read(p, b, 0, CHUNK); o.write(b, 0, k); p += k } }
    }

    @Synchronized fun delete(ctx: Context, ids: List<String>) {
        val a = index(ctx); val b = JSONArray()
        for (i in 0 until a.length()) if (a.getJSONObject(i).optString("id") !in ids) b.put(a.getJSONObject(i))
        saveIndex(ctx, b)
        ids.forEach { file(ctx, it).delete(); File(dir(ctx), "$it.t").delete() }
    }

    @Synchronized fun rename(ctx: Context, id: String, name: String) {
        val a = index(ctx)
        for (i in 0 until a.length()) if (a.getJSONObject(i).optString("id") == id) a.getJSONObject(i).put("name", File(name).name.take(120))
        saveIndex(ctx, a)
    }

    /** Files hidden by the downloader while the folder was locked are encrypted at the next unlock. */
    @Synchronized fun takeOldVault(ctx: Context) {
        if (mk == null || decoy) return
        HiddenFiles.dir(ctx).listFiles()?.filter { it.isFile }?.forEach { f ->
            try { put(ctx, f.name, null) { f.inputStream() }; f.delete() } catch (_: Exception) {}
        }
    }
}

/** Lets the player read a Secure Folder video straight from its encrypted file. */
class BoxSource(private val ctx: Context, private val id: String) : androidx.media3.datasource.BaseDataSource(false) {
    private var r: SecureBox.Reader? = null
    private var pos = 0L
    private var left = 0L
    override fun open(s: androidx.media3.datasource.DataSpec): Long {
        transferInitializing(s)
        r = SecureBox.Reader(SecureBox.file(ctx, id))
        pos = s.position
        left = if (s.length == androidx.media3.common.C.LENGTH_UNSET.toLong()) r!!.size - pos else s.length
        transferStarted(s)
        return left
    }
    override fun read(b: ByteArray, off: Int, len: Int): Int {
        if (len == 0) return 0
        if (left <= 0) return androidx.media3.common.C.RESULT_END_OF_INPUT
        val n = try { r!!.read(pos, b, off, minOf(len.toLong(), left).toInt()) } catch (e: Exception) { throw java.io.IOException("locked") }
        if (n < 0) return androidx.media3.common.C.RESULT_END_OF_INPUT
        pos += n; left -= n
        bytesTransferred(n)
        return n
    }
    override fun getUri(): Uri = Uri.parse("box://$id")
    override fun close() { r?.close(); r = null; transferEnded() }
}
