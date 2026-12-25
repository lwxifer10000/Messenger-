package io.github.nahida4479.ripplo.platform

import android.app.*
import android.content.Context
import android.graphics.Color
import android.graphics.drawable.GradientDrawable
import android.os.Bundle
import android.text.InputFilter
import android.text.InputType
import android.view.*
import android.view.inputmethod.EditorInfo
import android.widget.*
import io.github.nahida4479.ripplo.R
import java.lang.ref.WeakReference

/** No second Flutter isolate, database or session. The active engine authorizes every operation. */
class BubbleActivity : Activity() {
    private lateinit var tag: String
    private lateinit var photo: ImageView
    private lateinit var title: TextView
    private lateinit var root: LinearLayout
    private lateinit var history: LinearLayout
    private lateinit var scroll: ScrollView
    private lateinit var open: Button
    private lateinit var message: TextView
    private fun unlocked() = getSystemService(KeyguardManager::class.java)?.isDeviceLocked == false
    private lateinit var input: EditText
    private lateinit var reply: Button
    private lateinit var compose: LinearLayout
    private var epoch = 0
    private var active = false
    private var sending = false
    private lateinit var quote: TextView
    private var replyTo: String? = null
    private val reported = mutableSetOf<String>()
    private fun clearQuote() {
        replyTo = null
        quote.text = ""
        quote.visibility = View.GONE
    }
    private val visibleRows = Runnable {
        if (!active || !hasWindowFocus() || !unlocked() || !scroll.isShown) return@Runnable
        val ids = mutableListOf<String>()
        val bounds = android.graphics.Rect()
        for (i in 0 until history.childCount) {
            val view = history.getChildAt(i)
            val id = view.tag as? String ?: continue
            if (view.height > 0 && view.getLocalVisibleRect(bounds) &&
                bounds.height() == view.height && reported.add(id)) ids.add(id)
        }
        if (ids.isNotEmpty()) ChatBubbles.reportVisible(this, tag, ids)
    }
    private fun checkVisible() {
        scroll.removeCallbacks(visibleRows)
        if (active) scroll.postDelayed(visibleRows, 350)
    }
    private fun dp(value: Int) = (value * resources.displayMetrics.density).toInt()
    private fun panel(color: Int) = GradientDrawable().apply {
        setColor(color)
        cornerRadius = dp(18).toFloat()
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        window.setBackgroundDrawable(android.graphics.drawable.ColorDrawable(Color.rgb(27, 28, 32)))
        tag = intent.identifier.orEmpty()
        if (!isLaunchedFromBubble || !tag.startsWith("messenger.chat.") || !ChatBubbles.enabled(this)) {
            finish()
            return
        }
        root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setBackgroundColor(Color.rgb(27, 28, 32))
            setPadding(dp(14), dp(12), dp(14), dp(12))
            importantForAutofill = View.IMPORTANT_FOR_AUTOFILL_NO_EXCLUDE_DESCENDANTS
            importantForContentCapture = View.IMPORTANT_FOR_CONTENT_CAPTURE_NO_EXCLUDE_DESCENDANTS
        }
        fun label(size: Float) = TextView(this).apply {
            textSize = size
            setTextColor(Color.WHITE)
            isSaveEnabled = false
        }
        fun button(res: Int) = Button(this).apply {
            setText(res)
            isAllCaps = false
            setTextColor(Color.WHITE)
            background = panel(Color.rgb(49, 92, 245))
            minHeight = dp(48)
        }
        title = label(19f).apply { maxLines = 2 }
        photo = ImageView(this).apply {
            isSaveEnabled = false
            scaleType = ImageView.ScaleType.CENTER_CROP
            background = android.graphics.drawable.GradientDrawable().apply {
                shape = GradientDrawable.OVAL
                setColor(Color.DKGRAY)
            }
            clipToOutline = true
        }
        root.addView(LinearLayout(this).apply {
            gravity = Gravity.CENTER_VERTICAL
            addView(photo, LinearLayout.LayoutParams(dp(42), dp(42)).apply { marginEnd = dp(12) })
            addView(title, LinearLayout.LayoutParams(0, -2, 1f))
        })
        message = label(16f).apply {
            setPadding(dp(14), dp(12), dp(14), dp(12))
            background = panel(Color.rgb(45, 48, 56))
        }
        history = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL }
        scroll = ScrollView(this).apply { addView(history) }
        root.addView(scroll,
            LinearLayout.LayoutParams(-1, 0, 1f).apply { setMargins(0, dp(12), 0, dp(12)) })
        input = EditText(this).apply {
            setHint(R.string.bubble_reply)
            setTextColor(Color.WHITE)
            setHintTextColor(Color.LTGRAY)
            isSaveEnabled = false
            inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_CAP_SENTENCES or
                InputType.TYPE_TEXT_FLAG_MULTI_LINE or InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS
            imeOptions = EditorInfo.IME_FLAG_NO_PERSONALIZED_LEARNING or EditorInfo.IME_FLAG_NO_EXTRACT_UI
            filters = arrayOf(InputFilter.LengthFilter(1000))
            maxLines = 3
        }
        reply = button(R.string.bubble_send).apply { setOnClickListener { send() } }
        compose = LinearLayout(this).apply {
            gravity = Gravity.CENTER_VERTICAL
            addView(input, LinearLayout.LayoutParams(0, -2, 1f))
            addView(reply, LinearLayout.LayoutParams(-2,-2).apply { marginStart = dp(8) })
        }
        scroll.setOnScrollChangeListener { _, _, _, _, _ -> checkVisible() }
        quote = label(14f).apply {
            maxLines = 2
            ellipsize = android.text.TextUtils.TruncateAt.END
            setPadding(dp(12), dp(8), dp(12), dp(8))
            setOnClickListener { clearQuote() }
        }
        root.addView(quote, LinearLayout.LayoutParams(-1,-2).apply { bottomMargin = dp(6) })
        root.addView(compose, LinearLayout.LayoutParams(-1, -2))
        open = button(R.string.bubble_open).apply {
            background = panel(Color.rgb(49, 52, 61))
            setOnClickListener {
                try { notice()?.contentIntent?.send() }
                catch (_: PendingIntent.CanceledException) { Toast.makeText(context, R.string.bubble_failed, Toast.LENGTH_SHORT).show() }
                finish()
            }
        }
        root.addView(open, LinearLayout.LayoutParams(-1, -2).apply { topMargin = dp(8) })
        mask()
        setContentView(root)
    }

    private fun notice(): Notification? = try {
        getSystemService(NotificationManager::class.java)?.activeNotifications
            ?.firstOrNull { it.tag == tag && it.notification.shortcutId == tag }?.notification
    } catch (_: RuntimeException) { null }

    private fun mask() {
        scroll.removeCallbacks(visibleRows)
        reported.clear()
        clearQuote()
        photo.setImageDrawable(null)
        photo.visibility = View.GONE
        title.setText(R.string.app_name)
        history.removeAllViews()
        history.addView(message)
        message.setText(R.string.bubble_unavailable)
        compose.visibility = View.GONE
        input.text.clear()
    }

    override fun onResume() {
        super.onResume()
        if (isFinishing) return
        active = true
        ChatBubbles.visible = WeakReference(this)
        refresh()
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus && active && !isFinishing) {
            if (compose.visibility != View.VISIBLE) refresh() else checkVisible()
        }
    }

    override fun onPause() {
        active = false
        epoch++
        if (ChatBubbles.visible.get() === this) { ChatBubbles.visible.clear(); ChatBubbles.closed() }
        if (::input.isInitialized) mask()
        super.onPause()
    }

    fun refresh() {
        if (!active) return
        if (!unlocked()) { epoch++; mask(); return }
        if (!ChatBubbles.enabled(this) || notice() == null) { finish(); return }
        val request = ++epoch
        ChatBubbles.request(tag, null) { result ->
            if (!active || epoch != request) return@request
            val data = result as? Map<*, *>
            if (data == null || !unlocked()) { mask(); return@request }
            val portrait = ChatBubbles.portrait(data["avatar"] as? String)
            photo.setImageBitmap(portrait)
            photo.visibility = if (portrait == null) View.GONE else View.VISIBLE
            title.text = data["name"] as? String
            fun color(key: String, fallback: Int) = (data[key] as? Number)?.toInt() ?: fallback
            val fg = color("fg", Color.WHITE)
            val surface = color("surface", Color.DKGRAY)
            val accent = color("accent", Color.BLUE)
            val onAccent = color("onAccent", Color.WHITE)
            root.setBackgroundColor(color("bg", Color.BLACK))
            title.setTextColor(fg)
            input.setTextColor(fg)
            input.setHintTextColor((fg and 0xffffff) or 0x99000000.toInt())
            input.background = panel(surface)
            input.setPadding(dp(12), dp(10), dp(12), dp(10))
            reply.background = panel(accent)
            reply.setTextColor(onAccent)
            open.background = panel(surface)
            open.setTextColor(fg)
            quote.setTextColor(fg)
            quote.background = panel(surface)
            val follow = !scroll.canScrollVertically(1)
            history.removeAllViews()
            val rows = data["history"] as? List<*>
            val items = rows.orEmpty().filterIsInstance<Map<*, *>>()
            val writable = data["canReply"] == true
            val selected = items.firstOrNull { it["id"] == replyTo }
            if (!writable || selected == null) clearQuote()
            else quote.text = "↩  ×   " + selected["text"]
            reported.retainAll(items.mapNotNull { it["id"] as? String }.toSet())
            val clock = android.text.format.DateFormat.getTimeFormat(this)
            for (row in items) {
                val mid = row["id"] as? String ?: continue
                val out = row["out"] == true
                val author = row["sender"] as? String
                history.addView(TextView(this).apply {
                    isSaveEnabled = false
                    if (row["readable"] == true) this.tag = mid
                    if (writable) setOnLongClickListener {
                        if (!active || !unlocked() || sending || request != epoch) return@setOnLongClickListener false
                        replyTo = mid
                        quote.text = "↩  ×   " + row["text"]
                        quote.visibility = View.VISIBLE
                        input.requestFocus()
                        true
                    }
                    textSize = 16f
                    setTextColor(if (out) onAccent else fg)
                    background = panel(if (out) accent else surface)
                    setPadding(dp(12), dp(8), dp(12), dp(8))
                    val body = (if (author.isNullOrBlank()) "" else "$author\n") + (row["text"] as? String).orEmpty()
                    val time = (row["ts"] as? Number)?.toLong()?.let { clock.format(java.util.Date(it)) }.orEmpty()
                    val checks = when (row["checks"]) { 2 -> "  ✓✓"; 1 -> "  ✓"; else -> "" }
                    text = android.text.SpannableString("$body   $time$checks").apply {
                        setSpan(android.text.style.RelativeSizeSpan(0.75f), body.length, length, 0)
                    }
                }, LinearLayout.LayoutParams(-2,-2).apply {
                    gravity = if (out) Gravity.END else Gravity.START
                    topMargin = dp(4)
                    if (out) marginStart = dp(30) else marginEnd = dp(30)
                })
            }
            if (history.childCount == 0) {
                message.text = data["preview"] as? String ?: getString(R.string.new_message)
                history.addView(message)
            }
            if (follow) scroll.post { if (active && request == epoch) scroll.scrollTo(0, history.height) }
            compose.visibility = if (writable) View.VISIBLE else View.GONE
            checkVisible()
        }
    }

    private fun send() {
        val text = input.text.toString().trim()
        if (!unlocked()) { mask(); return }
        if (!active || sending || text.isEmpty() || compose.visibility != View.VISIBLE) return
        if (!ChatBubbles.enabled(this) || notice() == null) { finish(); return }
        sending = true
        reply.isEnabled = false
        input.isEnabled = false
        ChatBubbles.request(tag, text, replyTo) { result ->
            if (isDestroyed) return@request
            sending = false
            reply.isEnabled = true
            input.isEnabled = true
            if (result == true) { input.text.clear(); clearQuote() }
            if (active) {
                Toast.makeText(this, if (result == true) R.string.bubble_queued else R.string.bubble_failed, Toast.LENGTH_SHORT).show()
                refresh()
            }
        }
    }
}
