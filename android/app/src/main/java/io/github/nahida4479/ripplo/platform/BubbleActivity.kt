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
    private lateinit var message: TextView
    private lateinit var input: EditText
    private lateinit var reply: Button
    private lateinit var compose: LinearLayout
    private var epoch = 0
    private var active = false
    private var sending = false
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
        val root = LinearLayout(this).apply {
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
        root.addView(ScrollView(this).apply { addView(message) },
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
            addView(reply)
        }
        root.addView(compose, LinearLayout.LayoutParams(-1, -2))
        root.addView(button(R.string.bubble_open).apply {
            background = panel(Color.rgb(49, 52, 61))
            setOnClickListener {
                try { notice()?.contentIntent?.send() }
                catch (_: PendingIntent.CanceledException) { Toast.makeText(context, R.string.bubble_failed, Toast.LENGTH_SHORT).show() }
                finish()
            }
        }, LinearLayout.LayoutParams(-1, -2).apply { topMargin = dp(8) })
        mask()
        setContentView(root)
    }

    private fun notice(): Notification? = try {
        getSystemService(NotificationManager::class.java)?.activeNotifications
            ?.firstOrNull { it.tag == tag && it.notification.shortcutId == tag }?.notification
    } catch (_: RuntimeException) { null }

    private fun mask() {
        photo.setImageDrawable(null)
        photo.visibility = View.GONE
        title.setText(R.string.app_name)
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
        if (hasFocus && active && !isFinishing && compose.visibility != View.VISIBLE) refresh()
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
        if (!ChatBubbles.enabled(this) || notice() == null) { finish(); return }
        val request = ++epoch
        ChatBubbles.request(tag, null) { result ->
            if (!active || epoch != request) return@request
            val data = result as? Map<*, *>
            if (data == null) { mask(); return@request }
            val portrait = ChatBubbles.portrait(data["avatar"] as? String)
            photo.setImageBitmap(portrait)
            photo.visibility = if (portrait == null) View.GONE else View.VISIBLE
            title.text = data["name"] as? String
            message.text = (data["preview"] as? String)?.takeIf { it.isNotBlank() } ?: getString(R.string.new_message)
            compose.visibility = if (data["canReply"] == true) View.VISIBLE else View.GONE
        }
    }

    private fun send() {
        val text = input.text.toString().trim()
        if (!active || sending || text.isEmpty() || compose.visibility != View.VISIBLE) return
        if (!ChatBubbles.enabled(this) || notice() == null) { finish(); return }
        sending = true
        reply.isEnabled = false
        input.isEnabled = false
        ChatBubbles.request(tag, text) { result ->
            if (isDestroyed) return@request
            sending = false
            reply.isEnabled = true
            input.isEnabled = true
            if (result == true) input.text.clear()
            if (active) {
                Toast.makeText(this, if (result == true) R.string.bubble_queued else R.string.bubble_failed, Toast.LENGTH_SHORT).show()
                refresh()
            }
        }
    }
}
