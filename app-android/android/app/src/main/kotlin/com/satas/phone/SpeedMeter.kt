package com.satas.phone

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Typeface
import android.graphics.drawable.Icon
import java.util.Locale

/** Draws the live speed as the status-bar icon (number on top, unit below). */
object SpeedMeter {
    private val numPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = Color.WHITE
        textAlign = Paint.Align.CENTER
        typeface = Typeface.create("sans-serif-condensed", Typeface.BOLD)
    }
    private val unitPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = Color.WHITE
        textAlign = Paint.Align.CENTER
        typeface = Typeface.create("sans-serif-condensed", Typeface.BOLD)
    }

    fun split(bytesPerSec: Double): Pair<String, String> {
        val kb = bytesPerSec / 1024.0
        if (kb < 1000) return "${kb.toInt()}" to "KB/s"
        val mb = kb / 1024.0
        return if (mb < 10) String.format(Locale.US, "%.1f", mb) to "MB/s" else "${mb.toInt()}" to "MB/s"
    }

    fun text(bytesPerSec: Double): String {
        val (n, u) = split(bytesPerSec)
        return "$n $u"
    }

    /**
     * Makes [text] as tall as [height] allows. If it is too wide, squeeze the letters a little
     * (down to 75 %) before making them smaller, so the number stays big and readable.
     */
    private fun fit(p: Paint, text: String, maxW: Float, height: Float) {
        p.textScaleX = 1f
        p.textSize = height
        var w = p.measureText(text)
        if (w > maxW) {
            p.textScaleX = (maxW / w).coerceAtLeast(0.75f)
            w = p.measureText(text)
            while (w > maxW && p.textSize > 6f) {
                p.textSize -= 1f
                w = p.measureText(text)
            }
        }
    }

    private var cacheKey = ""
    private var cacheIcon: Icon? = null

    fun icon(ctx: Context, bytesPerSec: Double): Icon {
        val (num, unit) = split(bytesPerSec)
        val key = "$num|$unit"
        cacheIcon?.let { if (key == cacheKey) return it }
        val size = (24 * ctx.resources.displayMetrics.density).toInt().coerceAtLeast(48)
        val bmp = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
        val c = Canvas(bmp)
        val s = size.toFloat()
        // Number fills the top ~64 % of the square, unit the bottom ~30 %.
        fit(numPaint, num, s * 1.02f, s * 0.84f)
        c.drawText(num, s / 2f, s * 0.64f, numPaint)
        fit(unitPaint, unit, s * 1.0f, s * 0.40f)
        c.drawText(unit, s / 2f, s * 0.99f, unitPaint)
        return Icon.createWithBitmap(bmp).also { cacheIcon = it; cacheKey = key }
    }
}
