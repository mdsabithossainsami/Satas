package com.satas.phone

import android.animation.Animator
import android.animation.AnimatorListenerAdapter
import android.animation.ValueAnimator
import android.content.Context
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.PixelFormat
import android.graphics.RectF
import android.graphics.Shader
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.os.Handler
import android.os.Looper
import android.util.TypedValue
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.ViewConfiguration
import android.view.WindowManager
import android.view.animation.BounceInterpolator
import android.view.animation.DecelerateInterpolator
import android.view.animation.OvershootInterpolator
import android.widget.LinearLayout
import android.widget.TextView
import android.widget.Toast
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min

/**
 * The live reel counter that floats over the reel apps.
 *  - Drag it anywhere; let go and it slides to the nearest side (the spot is remembered).
 *  - Drag it onto the ✕ at the bottom to hide it until you leave the reels.
 *  - Tap it for today's numbers and "Hide" / "Turn off".
 * Looks (reel_cfg "bubbleStyle"): pill, ring, neon, minimal, bar. Moves on each new reel ("bubbleMotion"):
 * pop, pulse, flip, slide, bounce, none. Size ("bubbleSize"): s, m, l.
 */
class ReelBubble(private val ctx: Context, private val wm: WindowManager) {
    private val main = Handler(Looper.getMainLooper())
    private val dm = ctx.resources.displayMetrics
    private fun dp(v: Float) = TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, v, dm)

    private var view: BubbleView? = null
    private var lp: WindowManager.LayoutParams? = null
    private var target: View? = null
    private var panel: View? = null

    /** Dragged onto the ✕: stays hidden until the reel app is left. */
    var dismissed = false

    val showing get() = view != null

    private fun params(w: Int, h: Int, touchable: Boolean) = WindowManager.LayoutParams(
        w, h,
        WindowManager.LayoutParams.TYPE_ACCESSIBILITY_OVERLAY,
        WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN or
            WindowManager.LayoutParams.FLAG_LAYOUT_NO_LIMITS or (if (touchable) 0 else WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE),
        PixelFormat.TRANSLUCENT,
    ).apply { gravity = Gravity.TOP or Gravity.START }

    private fun screenW() = dm.widthPixels
    private fun screenH() = dm.heightPixels

    /** Shows or refreshes the counter. animate = a new reel was just counted. */
    fun update(n: Int, limit: Int, animate: Boolean) {
        val cfg = Reels.cfg
        if (!cfg.optBoolean("bubble") || dismissed) { hide(); return }
        val style = cfg.optString("bubbleStyle", "pill").ifBlank { "pill" }
        val size = when (cfg.optString("bubbleSize", "m")) { "s" -> 0.82f; "l" -> 1.22f; else -> 1f }
        var v = view
        if (v == null || v.style != style || v.sizeF != size) {
            hide()
            v = BubbleView(ctx, style, size)
            v.set(n, limit, false)
            val p = params(WindowManager.LayoutParams.WRAP_CONTENT, WindowManager.LayoutParams.WRAP_CONTENT, true)
            v.measure(View.MeasureSpec.UNSPECIFIED, View.MeasureSpec.UNSPECIFIED)
            placeSaved(p, v.measuredWidth, v.measuredHeight)
            v.setOnTouchListener(Dragger())
            try { wm.addView(v, p) } catch (_: Exception) { return }
            view = v
            lp = p
            v.alpha = 0f
            v.scaleX = 0.6f
            v.scaleY = 0.6f
            v.animate().alpha(1f).scaleX(1f).scaleY(1f).setDuration(260).setInterpolator(OvershootInterpolator()).start()
            return
        }
        val changed = v.n != n || v.limit != limit
        v.set(n, limit, animate && changed)
        if (changed) {
            // the text may be wider now: keep the bubble against its side
            v.measure(View.MeasureSpec.UNSPECIFIED, View.MeasureSpec.UNSPECIFIED)
            lp?.let { p -> if (p.x > screenW() / 2) { p.x = screenW() - v.measuredWidth - dp(10f).toInt(); safeUpdate(v, p) } }
        }
        if (animate && changed) motion(v, cfg.optString("bubbleMotion", "pop").ifBlank { "pop" })
    }

    fun hide() {
        hidePanel()
        hideTarget()
        view?.let { try { wm.removeView(it) } catch (_: Exception) {} }
        view = null
        lp = null
    }

    /** Back to the default spot (top right). */
    fun resetPosition() {
        Reels.state.remove("bubbleSide")
        Reels.state.remove("bubbleY")
        Reels.saveNow()
        val v = view ?: return
        val p = lp ?: return
        placeSaved(p, v.width, v.height)
        safeUpdate(v, p)
    }

    private fun placeSaved(p: WindowManager.LayoutParams, w: Int, h: Int) {
        val st = Reels.state
        val right = st.optInt("bubbleSide", 1) == 1
        val yf = st.optDouble("bubbleY", -1.0)
        val margin = dp(10f).toInt()
        p.x = if (right) screenW() - w - margin else margin
        p.y = if (yf in 0.0..1.0) (yf * screenH()).toInt().coerceIn(dp(24f).toInt(), screenH() - h - dp(24f).toInt()) else dp(96f).toInt()
    }

    private fun safeUpdate(v: View, p: WindowManager.LayoutParams) {
        try { wm.updateViewLayout(v, p) } catch (_: Exception) {}
    }

    // ---------------------------------------------------------------- motion

    private fun motion(v: BubbleView, kind: String) {
        v.animate().cancel()
        when (kind) {
            "pop" -> {
                v.scaleX = 1f; v.scaleY = 1f
                v.animate().scaleX(1.28f).scaleY(1.28f).setDuration(120).withEndAction {
                    v.animate().scaleX(1f).scaleY(1f).setDuration(260).setInterpolator(OvershootInterpolator(3f)).start()
                }.start()
            }
            "pulse" -> v.pulse()
            "flip" -> {
                v.rotationX = 0f
                v.animate().rotationX(90f).setDuration(140).withEndAction {
                    v.rotationX = -90f
                    v.animate().rotationX(0f).setDuration(220).setInterpolator(DecelerateInterpolator()).start()
                }.start()
            }
            "slide" -> v.slide()
            "bounce" -> {
                v.translationY = -dp(16f)
                v.animate().translationY(0f).setDuration(600).setInterpolator(BounceInterpolator()).start()
            }
        }
    }

    // ---------------------------------------------------------------- drag, snap, dismiss, tap

    private inner class Dragger : View.OnTouchListener {
        private var downX = 0f
        private var downY = 0f
        private var startX = 0
        private var startY = 0
        private var dragging = false
        private val slop = ViewConfiguration.get(ctx).scaledTouchSlop

        override fun onTouch(v: View, e: MotionEvent): Boolean {
            val p = lp ?: return false
            when (e.actionMasked) {
                MotionEvent.ACTION_DOWN -> {
                    downX = e.rawX; downY = e.rawY; startX = p.x; startY = p.y; dragging = false
                    v.animate().scaleX(0.92f).scaleY(0.92f).setDuration(90).start()
                }
                MotionEvent.ACTION_MOVE -> {
                    val dx = e.rawX - downX
                    val dy = e.rawY - downY
                    if (!dragging && hypot(dx, dy) > slop) {
                        dragging = true
                        hidePanel()
                        showTarget()
                    }
                    if (dragging) {
                        p.x = (startX + dx).toInt().coerceIn(-v.width / 3, screenW() - v.width * 2 / 3)
                        p.y = (startY + dy).toInt().coerceIn(0, screenH() - v.height)
                        safeUpdate(v, p)
                        target?.let { t ->
                            val near = overTarget(e.rawX, e.rawY)
                            t.animate().scaleX(if (near) 1.25f else 1f).scaleY(if (near) 1.25f else 1f).setDuration(120).start()
                        }
                    }
                }
                MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                    v.animate().scaleX(1f).scaleY(1f).setDuration(120).start()
                    if (!dragging) {
                        if (e.actionMasked == MotionEvent.ACTION_UP) togglePanel()
                        return true
                    }
                    val drop = overTarget(e.rawX, e.rawY)
                    hideTarget()
                    if (drop) dismiss(v) else snap(v, p)
                }
            }
            return true
        }
    }

    private fun overTarget(x: Float, y: Float): Boolean {
        val cx = screenW() / 2f
        val cy = screenH() - dp(110f)
        return hypot(x - cx, y - cy) < dp(70f)
    }

    private fun snap(v: View, p: WindowManager.LayoutParams) {
        val margin = dp(10f).toInt()
        val right = p.x + v.width / 2 > screenW() / 2
        val endX = if (right) screenW() - v.width - margin else margin
        ValueAnimator.ofInt(p.x, endX).apply {
            duration = 280
            interpolator = OvershootInterpolator(1.2f)
            addUpdateListener { p.x = it.animatedValue as Int; safeUpdate(v, p) }
            start()
        }
        Reels.state.put("bubbleSide", if (right) 1 else 0)
        Reels.state.put("bubbleY", p.y.toDouble() / screenH())
        Reels.saveNow()
    }

    private fun dismiss(v: View) {
        dismissed = true
        v.animate().scaleX(0f).scaleY(0f).alpha(0f).setDuration(200).setListener(object : AnimatorListenerAdapter() {
            override fun onAnimationEnd(a: Animator) { hide() }
        }).start()
        Toast.makeText(ctx, "Counter hidden until you leave reels. Turn it off in Satas › Reels.", Toast.LENGTH_SHORT).show()
    }

    private fun showTarget() {
        if (target != null) return
        val s = dp(64f).toInt()
        val t = TextView(ctx).apply {
            text = "✕"
            textSize = 24f
            gravity = Gravity.CENTER
            setTextColor(Color.WHITE)
            background = GradientDrawable().apply {
                shape = GradientDrawable.OVAL
                setColor(Color.parseColor("#CC1A1F35"))
                setStroke(dp(2f).toInt(), Color.parseColor("#FF5A6E"))
            }
        }
        val p = params(s, s, false).apply {
            x = (screenW() - s) / 2
            y = (screenH() - dp(110f) - s / 2).toInt()
        }
        try { wm.addView(t, p); target = t } catch (_: Exception) {}
        t.alpha = 0f
        t.translationY = dp(30f)
        t.animate().alpha(1f).translationY(0f).setDuration(180).start()
    }

    private fun hideTarget() {
        target?.let { try { wm.removeView(it) } catch (_: Exception) {} }
        target = null
    }

    private val autoClose = Runnable { hidePanel() }

    private fun togglePanel() {
        if (panel != null) { hidePanel(); return }
        val v = view ?: return
        val p = lp ?: return
        val n = Reels.today()
        val limit = Reels.cfg.optInt("limit")
        val secs = Reels.todaySeconds()
        val box = LinearLayout(ctx).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(16f).toInt(), dp(14f).toInt(), dp(16f).toInt(), dp(12f).toInt())
            background = GradientDrawable().apply {
                cornerRadius = dp(18f)
                setColor(Color.parseColor("#F00B1430"))
                setStroke(dp(1f).toInt(), Color.parseColor("#443EE6C8"))
            }
            elevation = dp(8f)
        }
        fun tv(s: String, size: Float, color: Int, bold: Boolean = false) = TextView(ctx).apply {
            text = s
            textSize = size
            setTextColor(color)
            if (bold) typeface = Typeface.create(Typeface.DEFAULT, Typeface.BOLD)
        }
        box.addView(tv("$n reels today", 17f, Color.WHITE, true))
        val left = if (limit > 0) (if (n >= limit) "Limit reached ($limit)" else "${limit - n} left of $limit") else "No daily limit"
        box.addView(tv("$left · ${fmtTime(secs)} watched", 13f, Color.parseColor("#B8E6E9FF")))
        val row = LinearLayout(ctx).apply { orientation = LinearLayout.HORIZONTAL; setPadding(0, dp(10f).toInt(), 0, 0) }
        fun btn(label: String, onTap: () -> Unit) = TextView(ctx).apply {
            text = label
            textSize = 13f
            setTextColor(Color.parseColor("#3EE6C8"))
            typeface = Typeface.create(Typeface.DEFAULT, Typeface.BOLD)
            setPadding(0, dp(6f).toInt(), dp(18f).toInt(), dp(6f).toInt())
            setOnClickListener { onTap() }
        }
        row.addView(btn("Hide for now") { hidePanel(); view?.let { dismiss(it) } })
        row.addView(btn("Turn off") {
            Reels.cfg.put("bubble", false)
            Prefs.put(ctx, "reel_cfg", Reels.cfg.toString())
            hide()
            Toast.makeText(ctx, "Live counter off. Turn it on again in Satas › Reels.", Toast.LENGTH_SHORT).show()
        })
        box.addView(row)
        box.measure(View.MeasureSpec.makeMeasureSpec((screenW() * 0.8).toInt(), View.MeasureSpec.AT_MOST), View.MeasureSpec.UNSPECIFIED)
        val pp = params(WindowManager.LayoutParams.WRAP_CONTENT, WindowManager.LayoutParams.WRAP_CONTENT, true)
        val right = p.x > screenW() / 2
        pp.x = if (right) max(dp(8f).toInt(), p.x + v.width - box.measuredWidth) else min(p.x, screenW() - box.measuredWidth - dp(8f).toInt())
        pp.y = if (p.y + v.height + box.measuredHeight + dp(8f) < screenH()) p.y + v.height + dp(8f).toInt() else max(0, p.y - box.measuredHeight - dp(8f).toInt())
        try { wm.addView(box, pp); panel = box } catch (_: Exception) { return }
        box.alpha = 0f
        box.scaleY = 0.85f
        box.pivotY = 0f
        box.animate().alpha(1f).scaleY(1f).setDuration(160).start()
        main.postDelayed(autoClose, 5000)
    }

    private fun hidePanel() {
        main.removeCallbacks(autoClose)
        panel?.let { try { wm.removeView(it) } catch (_: Exception) {} }
        panel = null
    }

    private fun fmtTime(s: Int): String = when {
        s < 60 -> "${s}s"
        s < 3600 -> "${s / 60} min"
        else -> "${s / 3600} h ${s % 3600 / 60} min"
    }
}

/** Draws the counter in the chosen look. */
class BubbleView(ctx: Context, val style: String, val sizeF: Float) : View(ctx) {
    var n = 0; private set
    var limit = 0; private set
    private var oldN = -1
    private var slideT = 1f // 0..1 while the number slides in
    private var pulseT = 1f // 0..1 while the glow ring grows
    private val dm = ctx.resources.displayMetrics
    private fun dp(v: Float) = TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, v * sizeF, dm)

    private val cyan = Color.parseColor("#3EE6C8")
    private val pink = Color.parseColor("#FF5FA2")
    private val amber = Color.parseColor("#FFC857")
    private val red = Color.parseColor("#FF5A6E")
    private val bgPaint = Paint(Paint.ANTI_ALIAS_FLAG)
    private val stroke = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.STROKE }
    private val textP = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = Color.WHITE
        typeface = Typeface.create(Typeface.DEFAULT, Typeface.BOLD)
        textAlign = Paint.Align.CENTER
    }
    private val smallP = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = Color.parseColor("#B8E6E9FF")
        typeface = Typeface.create(Typeface.DEFAULT, Typeface.BOLD)
        textAlign = Paint.Align.CENTER
    }
    private val r = RectF()

    init {
        // the neon look draws a soft glow, which needs software drawing
        if (style == "neon") setLayerType(LAYER_TYPE_SOFTWARE, null)
        contentDescription = "Reel counter"
    }

    private var secs = 0
    private val week = IntArray(7) // 6 days ago .. today

    fun set(n: Int, limit: Int, animate: Boolean) {
        oldN = if (animate) this.n else -1
        this.n = n
        this.limit = limit
        try {
            secs = Reels.todaySeconds()
            if (style == "graph") {
                val now = System.currentTimeMillis()
                for (i in 0 until 7) week[i] = if (i == 6) n else Reels.count(Reels.dayKey(now - (6 - i) * 86_400_000L))
            }
        } catch (_: Exception) {}
        requestLayout()
        invalidate()
    }

    private fun ratio() = if (limit > 0) n.toFloat() / limit else 0f
    private fun stateColor() = when {
        limit <= 0 -> cyan
        ratio() >= 1f -> red
        ratio() >= 0.8f -> amber
        else -> cyan
    }

    private fun mood(v: Int): String {
        val x = if (limit > 0) v.toFloat() / limit else v / 100f
        return when {
            x < 0.25f -> "😊"
            x < 0.5f -> "🙂"
            x < 0.8f -> "😐"
            x < 1f -> "😬"
            else -> "😵"
        }
    }

    private fun mins(): String {
        val m = secs / 60
        return if (m < 60) "${m}m" else "${m / 60}h ${"%02d".format(m % 60)}m"
    }

    private fun label(v: Int) = when (style) {
        "pill", "neon" -> if (limit > 0) "▶ $v / $limit" else "▶ $v"
        "emoji" -> if (limit > 0) "${mood(v)} $v / $limit" else "${mood(v)} $v"
        "timer" -> "⏱ ${mins()} · $v"
        else -> "$v"
    }

    fun slide() {
        ValueAnimator.ofFloat(0f, 1f).apply {
            duration = 320
            interpolator = DecelerateInterpolator()
            addUpdateListener { slideT = it.animatedValue as Float; invalidate() }
            start()
        }
    }

    fun pulse() {
        ValueAnimator.ofFloat(0f, 1f).apply {
            duration = 650
            addUpdateListener { pulseT = it.animatedValue as Float; invalidate() }
            start()
        }
    }

    private val pad get() = dp(10f) // room for the glow and pulse ring

    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        val w: Float
        val h: Float
        when (style) {
            "ring" -> { w = dp(58f); h = dp(58f) }
            "minimal" -> { w = dp(40f); h = dp(40f) }
            "graph" -> { w = dp(84f); h = dp(52f) }
            "bar" -> {
                textP.textSize = dp(18f)
                w = max(dp(64f), textP.measureText(label(n)) + dp(28f)); h = dp(50f)
            }
            else -> {
                textP.textSize = dp(14f)
                w = textP.measureText(label(n)) + dp(26f); h = dp(34f)
            }
        }
        setMeasuredDimension((w + pad * 2).toInt(), (h + pad * 2).toInt())
    }

    override fun onDraw(c: Canvas) {
        val p = pad
        r.set(p, p, width - p, height - p)
        val col = stateColor()
        val round = style == "ring" || style == "minimal"
        val corner = if (round) r.height() / 2 else if (style == "bar") dp(16f) else if (style == "graph") dp(14f) else r.height() / 2

        // pulse ring
        if (pulseT < 1f) {
            stroke.strokeWidth = dp(2.5f)
            stroke.color = col
            stroke.alpha = ((1f - pulseT) * 200).toInt()
            stroke.shader = null
            val g = pulseT * p
            val rr = RectF(r.left - g, r.top - g, r.right + g, r.bottom + g)
            c.drawRoundRect(rr, corner + g, corner + g, stroke)
        }

        when (style) {
            "neon" -> {
                bgPaint.shader = null
                bgPaint.color = Color.parseColor("#B3060A1A")
                c.drawRoundRect(r, corner, corner, bgPaint)
                stroke.strokeWidth = dp(2f)
                stroke.alpha = 255
                stroke.shader = LinearGradient(r.left, 0f, r.right, 0f, cyan, pink, Shader.TileMode.CLAMP)
                stroke.setShadowLayer(dp(7f), 0f, 0f, cyan)
                c.drawRoundRect(r, corner, corner, stroke)
                stroke.clearShadowLayer()
                stroke.shader = null
            }
            "ring" -> {
                bgPaint.shader = null
                bgPaint.color = Color.parseColor("#E60B1430")
                c.drawOval(r, bgPaint)
                val inset = dp(4f)
                val ring = RectF(r.left + inset, r.top + inset, r.right - inset, r.bottom - inset)
                stroke.strokeWidth = dp(4f)
                stroke.alpha = 255
                stroke.color = Color.parseColor("#26FFFFFF")
                c.drawOval(ring, stroke)
                stroke.color = col
                stroke.strokeCap = Paint.Cap.ROUND
                val sweep = if (limit > 0) min(1f, ratio()) * 360f else 360f
                if (limit <= 0) stroke.alpha = 120
                c.drawArc(ring, -90f, sweep, false, stroke)
                stroke.strokeCap = Paint.Cap.BUTT
            }
            "minimal" -> {
                bgPaint.shader = null
                bgPaint.color = Color.parseColor("#8C000000")
                c.drawOval(r, bgPaint)
            }
            "graph" -> {
                bgPaint.shader = null
                bgPaint.color = Color.parseColor("#E60B1430")
                c.drawRoundRect(r, dp(14f), dp(14f), bgPaint)
                // 7 small bars: the last 6 days and today
                val top = r.top + dp(26f)
                val bottom = r.bottom - dp(7f)
                val gap = dp(3f)
                val bw = (r.width() - dp(16f) - gap * 6) / 7
                val mx = max(1, week.maxOrNull() ?: 1)
                for (i in 0 until 7) {
                    val x = r.left + dp(8f) + i * (bw + gap)
                    val hgt = max(dp(2f), (bottom - top) * week[i] / mx)
                    bgPaint.color = if (i == 6) col else Color.parseColor("#4DFFFFFF")
                    c.drawRoundRect(RectF(x, bottom - hgt, x + bw, bottom), dp(1.5f), dp(1.5f), bgPaint)
                }
            }
            "bar" -> {
                bgPaint.shader = null
                bgPaint.color = Color.parseColor("#E60B1430")
                c.drawRoundRect(r, corner, corner, bgPaint)
                stroke.strokeWidth = dp(1f)
                stroke.alpha = 255
                stroke.color = Color.parseColor("#33FFFFFF")
                c.drawRoundRect(r, corner, corner, stroke)
                // progress bar along the bottom
                val bh = dp(4f)
                val track = RectF(r.left + dp(10f), r.bottom - dp(10f), r.right - dp(10f), r.bottom - dp(10f) + bh)
                bgPaint.color = Color.parseColor("#26FFFFFF")
                c.drawRoundRect(track, bh, bh, bgPaint)
                val f = if (limit > 0) min(1f, ratio()) else 1f
                bgPaint.color = col
                if (limit <= 0) bgPaint.alpha = 110
                c.drawRoundRect(RectF(track.left, track.top, track.left + track.width() * f, track.bottom), bh, bh, bgPaint)
            }
            else -> { // pill
                bgPaint.shader = null
                bgPaint.color = Color.parseColor("#E60B1430")
                c.drawRoundRect(r, corner, corner, bgPaint)
                stroke.strokeWidth = dp(1f)
                stroke.alpha = 255
                stroke.color = col
                stroke.alpha = 140
                c.drawRoundRect(r, corner, corner, stroke)
            }
        }

        // the number (slides up when the slide motion is on)
        textP.textSize = when (style) {
            "ring" -> dp(19f)
            "minimal" -> dp(15f)
            "bar" -> dp(18f)
            "graph" -> dp(13f)
            else -> dp(14f)
        }
        if (style == "neon") textP.shader = LinearGradient(r.left, 0f, r.right, 0f, Color.WHITE, Color.parseColor("#BFFFF4"), Shader.TileMode.CLAMP)
        else textP.shader = null
        val cx = r.centerX()
        var cy = r.centerY() - (textP.descent() + textP.ascent()) / 2
        if (style == "ring" && limit > 0) cy -= dp(5f)
        if (style == "bar") cy -= dp(4f)
        if (style == "graph") cy = r.top + dp(18f)
        c.save()
        c.clipRect(r)
        if (oldN >= 0 && slideT < 1f) {
            val shift = r.height() * 0.6f
            textP.alpha = ((1f - slideT) * 255).toInt()
            c.drawText(label(oldN), cx, cy - shift * slideT, textP)
            textP.alpha = (slideT * 255).toInt()
            c.drawText(label(n), cx, cy + shift * (1f - slideT), textP)
            textP.alpha = 255
        } else {
            c.drawText(label(n), cx, cy, textP)
        }
        c.restore()
        if (style == "ring" && limit > 0) {
            smallP.textSize = dp(9.5f)
            c.drawText("/ $limit", cx, cy + dp(13f), smallP)
        }
    }
}

