package com.satas.phone

import android.content.Context
import android.net.Uri
import android.util.Base64
import android.util.JsonReader
import android.util.JsonToken
import android.util.JsonWriter
import java.io.File
import java.io.InputStream
import java.io.OutputStreamWriter
import java.security.SecureRandom
import java.util.zip.GZIPInputStream
import java.util.zip.GZIPOutputStream
import javax.crypto.Cipher
import javax.crypto.CipherInputStream
import javax.crypto.CipherOutputStream
import javax.crypto.SecretKeyFactory
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.PBEKeySpec
import javax.crypto.spec.SecretKeySpec

/**
 * Backup file for moving Satas data to a reinstall or a new phone.
 *
 * The phone's own vault key can't leave the secure hardware (and is gone after an uninstall), so the
 * backup is opened with the vault and sealed again with a key made from a password you choose:
 * "SATASBK1" + salt(16) + iv(12) + AES-256-GCM( gzip( JSON ) ), key = PBKDF2-SHA256(password, 210 000 rounds).
 * Without the password the file is useless. App-lock PIN, trusted devices and the LocalSend identity
 * are never put in a backup.
 */
object Backup {
    private const val MAGIC = "SATASBK1"
    private const val ROUNDS = 210_000
    private val skipPrefs = setOf("s_lock_bt")

    private fun key(pw: String, salt: ByteArray): SecretKeySpec {
        val spec = PBEKeySpec(pw.toCharArray(), salt, ROUNDS, 256)
        try {
            return SecretKeySpec(SecretKeyFactory.getInstance("PBKDF2WithHmacSHA256").generateSecret(spec).encoded, "AES")
        } finally {
            spec.clearPassword()
        }
    }

    private fun skipFile(rel: String) = rel == "ls_key.der" || rel == "ls_cert.der" || rel.startsWith("backup/") || rel.startsWith("box") || rel.startsWith("scans/") || rel.startsWith("intruders/")

    /** Writes the encrypted backup to a private temp file and returns it with what's inside. */
    fun export(ctx: Context, password: String): Map<String, Any?> {
        require(password.length >= 6) { "Password is too short" }
        val dir = File(ctx.cacheDir, "backup").apply { mkdirs(); listFiles()?.forEach { it.delete() } }
        val out = File(dir, "satas.bak")
        val salt = ByteArray(16).also { SecureRandom().nextBytes(it) }
        val iv = ByteArray(12).also { SecureRandom().nextBytes(it) }
        val c = Cipher.getInstance("AES/GCM/NoPadding").apply { init(Cipher.ENCRYPT_MODE, key(password, salt), GCMParameterSpec(128, iv)) }
        var prefs = 0
        var files = 0
        out.outputStream().use { raw ->
            raw.write(MAGIC.toByteArray(Charsets.US_ASCII)); raw.write(salt); raw.write(iv)
            JsonWriter(OutputStreamWriter(GZIPOutputStream(CipherOutputStream(raw, c)), Charsets.UTF_8)).use { w ->
                w.beginObject()
                w.name("v").value(1)
                w.name("created").value(System.currentTimeMillis())
                // saved settings and everything you typed
                w.name("prefs").beginObject()
                for ((k, v) in ctx.getSharedPreferences("phone_stats", Context.MODE_PRIVATE).all) {
                    if (k in skipPrefs) continue
                    val plain: Any? = when {
                        k.startsWith("s_") && v is String -> if (Vault.isSealed(v)) Vault.open(v) else v
                        v is Boolean || v is Int || v is Long || v is Float || v is String -> v
                        else -> null
                    } ?: continue
                    w.name(k).beginObject()
                    when (plain) {
                        is Boolean -> w.name("b").value(plain)
                        is Int -> w.name("i").value(plain.toLong())
                        is Long -> w.name("l").value(plain)
                        is Float -> w.name("f").value(plain.toDouble())
                        else -> w.name("s").value(plain.toString())
                    }
                    w.endObject()
                    prefs++
                }
                w.endObject()
                // recorded history (battery, screen time, data, music…) and the profile photo
                w.name("files").beginObject()
                val root = ctx.filesDir
                root.walkTopDown().filter { it.isFile }.forEach { f ->
                    val rel = f.relativeTo(root).invariantSeparatorsPath
                    if (skipFile(rel)) return@forEach
                    try {
                        when {
                            f.name.endsWith(".csv") || f.name.endsWith(".tsv") -> {
                                val lines = synchronized(HistoryStore) { f.sLines() }
                                w.name(rel).beginObject().name("lines").beginArray()
                                lines.forEach { w.value(it) }
                                w.endArray().endObject()
                            }
                            f.name.endsWith(".json") -> w.name(rel).beginObject().name("text").value(f.sRead()).endObject()
                            f.length() <= 8L * 1024 * 1024 -> {
                                w.name(rel).beginObject().name("bin").value(Base64.encodeToString(f.readBytes(), Base64.NO_WRAP)).endObject()
                            }
                            else -> return@forEach
                        }
                        files++
                    } catch (_: Exception) {}
                }
                w.endObject()
                w.endObject()
            }
        }
        return mapOf("path" to out.absolutePath, "prefs" to prefs, "files" to files, "bytes" to out.length())
    }

    /** Reads a backup, checks the password, and only then replaces the saved data. */
    fun restore(ctx: Context, uri: Uri, password: String): Map<String, Any?> {
        val input: InputStream = ctx.contentResolver.openInputStream(uri) ?: throw IllegalStateException("Can't open the file")
        val prefs = LinkedHashMap<String, Any>()
        val files = LinkedHashMap<String, Any>() // rel -> List<String> | String(text) | ByteArray
        var created = 0L
        input.buffered().use { inp ->
            val head = ByteArray(MAGIC.length + 28)
            var got = 0
            while (got < head.size) {
                val n = inp.read(head, got, head.size - got)
                if (n < 0) break
                got += n
            }
            if (got < head.size || String(head, 0, MAGIC.length, Charsets.US_ASCII) != MAGIC) throw IllegalStateException("This is not a Satas backup file")
            val salt = head.copyOfRange(MAGIC.length, MAGIC.length + 16)
            val iv = head.copyOfRange(MAGIC.length + 16, head.size)
            val c = Cipher.getInstance("AES/GCM/NoPadding").apply { init(Cipher.DECRYPT_MODE, key(password, salt), GCMParameterSpec(128, iv)) }
            try {
                JsonReader(GZIPInputStream(CipherInputStream(inp, c)).reader(Charsets.UTF_8)).use { r ->
                    r.beginObject()
                    while (r.hasNext()) {
                        when (r.nextName()) {
                            "created" -> created = r.nextLong()
                            "prefs" -> {
                                r.beginObject()
                                while (r.hasNext()) {
                                    val k = r.nextName()
                                    r.beginObject()
                                    var v: Any? = null
                                    while (r.hasNext()) {
                                        v = when (r.nextName()) {
                                            "b" -> r.nextBoolean()
                                            "i" -> r.nextLong().toInt()
                                            "l" -> r.nextLong()
                                            "f" -> r.nextDouble().toFloat()
                                            "s" -> r.nextString()
                                            else -> { r.skipValue(); null }
                                        }
                                    }
                                    r.endObject()
                                    if (v != null && k !in skipPrefs) prefs[k] = v
                                }
                                r.endObject()
                            }
                            "files" -> {
                                r.beginObject()
                                while (r.hasNext()) {
                                    val rel = r.nextName()
                                    r.beginObject()
                                    while (r.hasNext()) {
                                        when (r.nextName()) {
                                            "lines" -> {
                                                val l = ArrayList<String>()
                                                r.beginArray(); while (r.hasNext()) l.add(r.nextString()); r.endArray()
                                                files[rel] = l
                                            }
                                            "text" -> files[rel] = r.nextString()
                                            "bin" -> files[rel] = Base64.decode(r.nextString(), Base64.NO_WRAP)
                                            else -> r.skipValue()
                                        }
                                    }
                                    r.endObject()
                                }
                                r.endObject()
                            }
                            else -> r.skipValue()
                        }
                    }
                    r.endObject()
                    if (r.peek() != JsonToken.END_DOCUMENT) throw IllegalStateException("Backup file is damaged")
                }
            } catch (e: Exception) {
                val bad = generateSequence<Throwable>(e) { it.cause }.any { it is javax.crypto.AEADBadTagException || it.javaClass.simpleName.contains("BadTag") }
                throw IllegalStateException(if (bad || e is java.util.zip.ZipException) "Wrong password, or the file is damaged" else (e.message ?: "Could not read the backup"))
            }
        }
        // Everything was read and the password was right: now write it, sealed with this phone's key.
        val root = ctx.filesDir.canonicalFile
        synchronized(HistoryStore) {
            val e = ctx.getSharedPreferences("phone_stats", Context.MODE_PRIVATE).edit()
            for ((k, v) in prefs) {
                when {
                    k.startsWith("s_") && v is String -> e.putString(k, Vault.seal(v))
                    v is Boolean -> e.putBoolean(k, v)
                    v is Int -> e.putInt(k, v)
                    v is Long -> e.putLong(k, v)
                    v is Float -> e.putFloat(k, v)
                    v is String -> e.putString(k, v)
                }
            }
            e.commit()
            for ((rel, v) in files) {
                if (skipFile(rel)) continue
                val f = File(root, rel).canonicalFile
                if (!f.path.startsWith(root.path + File.separator)) continue // never write outside the app's folder
                f.parentFile?.mkdirs()
                @Suppress("UNCHECKED_CAST")
                when (v) {
                    is List<*> -> f.sWriteLines(v as List<String>)
                    is String -> f.sWrite(v)
                    is ByteArray -> f.writeBytes(v)
                }
            }
        }
        return mapOf("prefs" to prefs.size, "files" to files.size, "created" to created)
    }
}
