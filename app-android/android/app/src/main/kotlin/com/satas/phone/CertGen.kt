package com.satas.phone

import android.content.Context
import android.util.Base64
import java.io.ByteArrayOutputStream
import java.io.File
import java.math.BigInteger
import java.security.KeyPairGenerator
import java.security.MessageDigest
import java.security.SecureRandom
import java.security.Signature
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone

/**
 * The LocalSend desktop app only talks to devices that show a TLS certificate,
 * and our "fingerprint" must be the SHA-256 of that certificate.
 * This makes a self-signed certificate once and keeps it in the app's private files.
 */
object CertGen {
    private fun len(n: Int): ByteArray = when {
        n < 0x80 -> byteArrayOf(n.toByte())
        n < 0x100 -> byteArrayOf(0x81.toByte(), n.toByte())
        n < 0x10000 -> byteArrayOf(0x82.toByte(), (n shr 8).toByte(), n.toByte())
        else -> byteArrayOf(0x83.toByte(), (n shr 16).toByte(), (n shr 8).toByte(), n.toByte())
    }

    private fun tlv(tag: Int, body: ByteArray): ByteArray {
        val o = ByteArrayOutputStream()
        o.write(tag); o.write(len(body.size)); o.write(body)
        return o.toByteArray()
    }

    private fun cat(vararg parts: ByteArray): ByteArray {
        val o = ByteArrayOutputStream()
        parts.forEach { o.write(it) }
        return o.toByteArray()
    }

    private fun seq(vararg parts: ByteArray) = tlv(0x30, cat(*parts))
    private fun set(vararg parts: ByteArray) = tlv(0x31, cat(*parts))
    private fun int(v: BigInteger) = tlv(0x02, v.toByteArray())
    private fun utf8(s: String) = tlv(0x0C, s.toByteArray(Charsets.UTF_8))
    private fun utc(d: Date): ByteArray {
        val f = SimpleDateFormat("yyMMddHHmmss'Z'", Locale.US).apply { timeZone = TimeZone.getTimeZone("UTC") }
        return tlv(0x17, f.format(d).toByteArray(Charsets.US_ASCII))
    }

    private val SHA256_RSA = byteArrayOf(0x06, 0x09, 0x2A, 0x86.toByte(), 0x48, 0x86.toByte(), 0xF7.toByte(), 0x0D, 0x01, 0x01, 0x0B)
    private val CN = byteArrayOf(0x06, 0x03, 0x55, 0x04, 0x03)
    private val NULL = byteArrayOf(0x05, 0x00)

    private fun pem(type: String, der: ByteArray) =
        "-----BEGIN $type-----\n" + Base64.encodeToString(der, Base64.NO_WRAP).chunked(64).joinToString("\n") + "\n-----END $type-----\n"

    private fun hex(b: ByteArray) = b.joinToString("") { "%02X".format(it) }

    @Synchronized
    fun identity(ctx: Context): Map<String, String> {
        val certFile = File(ctx.filesDir, "ls_cert.der")
        val keyFile = File(ctx.filesDir, "ls_key.der")
        if (!certFile.exists() || !keyFile.exists()) {
            val kpg = KeyPairGenerator.getInstance("RSA")
            kpg.initialize(2048, SecureRandom())
            val kp = kpg.generateKeyPair()
            val alg = seq(SHA256_RSA, NULL)
            val name = seq(set(seq(CN, utf8("Phone Stats"))))
            val now = System.currentTimeMillis()
            val tbs = seq(
                tlv(0xA0, int(BigInteger.valueOf(2))),
                int(BigInteger(64, SecureRandom()).add(BigInteger.ONE)),
                alg,
                name,
                seq(utc(Date(now - 86_400_000L)), utc(Date(now + 20L * 365 * 86_400_000L))),
                name,
                kp.public.encoded,
            )
            val sig = Signature.getInstance("SHA256withRSA").run {
                initSign(kp.private)
                update(tbs)
                sign()
            }
            val cert = seq(tbs, alg, tlv(0x03, cat(byteArrayOf(0), sig)))
            certFile.writeBytes(cert)
            keyFile.writeBytes(Vault.sealBytes(kp.private.encoded)) // PKCS#8, encrypted
        }
        val cert = certFile.readBytes()
        val key = Vault.openBytes(keyFile.readBytes()) ?: throw IllegalStateException("LocalSend key unreadable")
        return mapOf(
            "cert" to pem("CERTIFICATE", cert),
            "key" to pem("PRIVATE KEY", key),
            "fingerprint" to hex(MessageDigest.getInstance("SHA-256").digest(cert)),
        )
    }
}
