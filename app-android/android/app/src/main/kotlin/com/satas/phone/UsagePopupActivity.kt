package com.satas.phone

import android.app.Activity
import android.content.Intent
import android.graphics.Color
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.text.TextUtils
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.TextView
import androidx.recyclerview.widget.LinearLayoutManager
import androidx.recyclerview.widget.RecyclerView
import androidx.viewpager2.widget.ViewPager2
import java.util.Locale
import java.util.concurrent.Executors

/**
 * Small window that opens from the speed-meter notification:
 * today's data per app, Wi-Fi on the first page and mobile data on the second (swipe between them).
 */
class UsagePopupActivity : Activity() {
    private val main = Handler(Looper.getMainLooper())
    private val io = Executors.newSingleThreadExecutor()
    private lateinit var pager: ViewPager2
    private lateinit var tabs: List<TextView>
    private lateinit var total: TextView
    private var lists: List<List<Row>> = listOf(emptyList(), emptyList())
    private var totals = longArrayOf(0, 0)

    private data class Row(val name: String, val rx: Long, val tx: Long) {
        val sum get() = rx + tx
    }

    private fun dp(v: Float) = TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, v, resources.displayMetrics).toInt()

    private fun fmt(b: Long): String = when {
        b < 1024 -> "$b B"
        b < 1024 * 1024 -> String.format(Locale.US, "%.0f KB", b / 1024.0)
        b < 1024L * 1024 * 1024 -> String.format(Locale.US, "%.1f MB", b / 1048576.0)
        else -> String.format(Locale.US, "%.2f GB", b / 1073741824.0)
    }

    private fun text(size: Float, color: Int, bold: Boolean = false) = TextView(this).apply {
        setTextSize(TypedValue.COMPLEX_UNIT_SP, size)
        setTextColor(color)
        if (bold) typeface = Typeface.create("sans-serif-medium", Typeface.BOLD)
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // With the app lock on, the quick popup is private too: open Satas (which asks for the PIN) instead.
        if (AppPin.has(this)) {
            startActivity(android.content.Intent(this, MainActivity::class.java).addFlags(android.content.Intent.FLAG_ACTIVITY_NEW_TASK))
            finish()
            return
        }
        val root = FrameLayout(this).apply {
            setBackgroundColor(0x99000000.toInt())
            setOnClickListener { finish() }
        }
        val card = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(20f), dp(20f), dp(20f), dp(14f))
            background = GradientDrawable(
                GradientDrawable.Orientation.TL_BR, intArrayOf(0xF2201A46.toInt(), 0xF20C1228.toInt())
            ).apply {
                cornerRadius = dp(28f).toFloat()
                setStroke(dp(1f), 0x33FFFFFF)
            }
            isClickable = true // taps inside the card don't close it
        }
        val h = (resources.displayMetrics.heightPixels * 0.62).toInt()
        root.addView(card, FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, h, Gravity.CENTER).apply {
            setMargins(dp(18f), 0, dp(18f), 0)
        })

        // header
        val header = LinearLayout(this).apply { orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL }
        header.addView(text(19f, Color.WHITE, true).apply { text = "Today's data" }, LinearLayout.LayoutParams(0, -2, 1f))
        total = text(15f, 0xFF4DE1FF.toInt(), true)
        header.addView(total)
        card.addView(header)

        // tabs
        val tabRow = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            setPadding(dp(4f), dp(4f), dp(4f), dp(4f))
            background = GradientDrawable().apply { cornerRadius = dp(20f).toFloat(); setColor(0x14FFFFFF) }
        }
        tabs = listOf("Wi-Fi", "Mobile data").mapIndexed { i, label ->
            text(14f, Color.WHITE, true).apply {
                text = label
                gravity = Gravity.CENTER
                setPadding(0, dp(9f), 0, dp(9f))
                setOnClickListener { pager.currentItem = i }
            }.also { tabRow.addView(it, LinearLayout.LayoutParams(0, -2, 1f)) }
        }
        card.addView(tabRow, LinearLayout.LayoutParams(-1, -2).apply { topMargin = dp(14f); bottomMargin = dp(8f) })

        // pages
        pager = ViewPager2(this)
        pager.adapter = PageAdapter()
        pager.registerOnPageChangeCallback(object : ViewPager2.OnPageChangeCallback() {
            override fun onPageSelected(position: Int) = selectTab(position)
        })
        card.addView(pager, LinearLayout.LayoutParams(-1, 0, 1f))

        // footer
        val open = text(14f, 0xFF4DE1FF.toInt(), true).apply {
            text = "Open Satas  ›"
            gravity = Gravity.CENTER
            setPadding(0, dp(12f), 0, dp(4f))
            setOnClickListener {
                startActivity(Intent(this@UsagePopupActivity, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                finish()
            }
        }
        card.addView(open, LinearLayout.LayoutParams(-1, -2))
        setContentView(root)
        selectTab(0)
        load()
    }

    private fun selectTab(i: Int) {
        tabs.forEachIndexed { k, t ->
            t.background = if (k == i) GradientDrawable(
                GradientDrawable.Orientation.LEFT_RIGHT, intArrayOf(0xFF4DE1FF.toInt(), 0xFF9B7BFF.toInt())
            ).apply { cornerRadius = dp(16f).toFloat() } else null
            t.setTextColor(if (k == i) 0xFF07101F.toInt() else 0xB8E6E9FF.toInt())
        }
        total.text = fmt(totals[i])
    }

    @Suppress("UNCHECKED_CAST")
    private fun load() {
        io.execute {
            val wifi = ArrayList<Row>()
            val mobile = ArrayList<Row>()
            var tw = 0L
            var tm = 0L
            try {
                if (DataUsage.hasAccess(this)) {
                    val d = DataUsage.query(this, "today", icons = false, extras = false)
                    for (a in d["apps"] as List<Map<String, Any?>>) {
                        val name = a["name"] as String
                        val w = Row(name, a["wifiRx"] as Long, a["wifiTx"] as Long)
                        val m = Row(name, a["mobileRx"] as Long, a["mobileTx"] as Long)
                        if (w.sum > 0) wifi.add(w)
                        if (m.sum > 0) mobile.add(m)
                    }
                    val dev = d["device"] as Map<String, Long>
                    tw = (dev["wifiRx"] ?: 0) + (dev["wifiTx"] ?: 0)
                    tm = (dev["mobileRx"] ?: 0) + (dev["mobileTx"] ?: 0)
                }
            } catch (_: Exception) {
            }
            main.post {
                lists = listOf(wifi.sortedByDescending { it.sum }, mobile.sortedByDescending { it.sum })
                totals = longArrayOf(tw, tm)
                pager.adapter?.notifyDataSetChanged()
                selectTab(pager.currentItem)
            }
        }
    }

    override fun onDestroy() {
        io.shutdownNow()
        super.onDestroy()
    }

    // ---- page = one list ----

    private inner class PageAdapter : RecyclerView.Adapter<RecyclerView.ViewHolder>() {
        override fun getItemCount() = 2
        override fun onCreateViewHolder(parent: ViewGroup, viewType: Int): RecyclerView.ViewHolder {
            val rv = RecyclerView(parent.context).apply {
                layoutParams = ViewGroup.LayoutParams(-1, -1)
                layoutManager = LinearLayoutManager(parent.context)
                overScrollMode = View.OVER_SCROLL_NEVER
            }
            return object : RecyclerView.ViewHolder(rv) {}
        }

        override fun onBindViewHolder(holder: RecyclerView.ViewHolder, position: Int) {
            (holder.itemView as RecyclerView).adapter = RowAdapter(lists[position])
        }
    }

    private inner class RowAdapter(val rows: List<Row>) : RecyclerView.Adapter<RecyclerView.ViewHolder>() {
        override fun getItemCount() = if (rows.isEmpty()) 1 else rows.size
        override fun onCreateViewHolder(parent: ViewGroup, viewType: Int): RecyclerView.ViewHolder {
            val row = LinearLayout(parent.context).apply {
                orientation = LinearLayout.VERTICAL
                setPadding(dp(6f), dp(10f), dp(6f), dp(10f))
                layoutParams = RecyclerView.LayoutParams(-1, -2)
            }
            val top = LinearLayout(parent.context).apply { orientation = LinearLayout.HORIZONTAL }
            top.addView(text(14.5f, Color.WHITE).apply { id = 1; maxLines = 1; ellipsize = TextUtils.TruncateAt.END }, LinearLayout.LayoutParams(0, -2, 1f))
            top.addView(text(14.5f, Color.WHITE, true).apply { id = 2 })
            row.addView(top)
            row.addView(text(12f, 0x8CE6E9FF.toInt()).apply { id = 3 })
            return object : RecyclerView.ViewHolder(row) {}
        }

        override fun onBindViewHolder(holder: RecyclerView.ViewHolder, position: Int) {
            val v = holder.itemView
            val name = v.findViewById<TextView>(1)
            val amount = v.findViewById<TextView>(2)
            val detail = v.findViewById<TextView>(3)
            if (rows.isEmpty()) {
                name.text = "No data used yet today"
                amount.text = ""
                detail.text = ""
                return
            }
            val r = rows[position]
            name.text = r.name
            amount.text = fmt(r.sum)
            detail.text = "↓ ${fmt(r.rx)}    ↑ ${fmt(r.tx)}"
        }
    }
}
