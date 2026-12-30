package io.github.nahida4479.ripplo.calls

import androidx.core.graphics.toColorInt
import android.app.Activity
import android.content.Intent
import android.graphics.Color
import android.graphics.drawable.GradientDrawable
import android.os.Bundle
import android.os.SystemClock
import android.view.Gravity
import android.view.View
import android.graphics.BitmapFactory
import android.graphics.Outline
import android.util.Base64
import android.view.ViewOutlineProvider
import android.widget.ImageView
import android.widget.ImageButton
import android.widget.FrameLayout
import io.github.nahida4479.ripplo.mesh.Shared
import android.widget.LinearLayout
import android.widget.TextView
import io.github.nahida4479.ripplo.MainActivity
import io.github.nahida4479.ripplo.R
import io.github.nahida4479.ripplo.platform.Notifier
import io.github.nahida4479.ripplo.platform.Opener
import java.lang.ref.WeakReference

class CallActivity : Activity() {
    companion object {
        const val EXTRA_TITLE = "title"
        const val EXTRA_CALL = "callId"
        const val EXTRA_PEER = "peer"
        const val EXTRA_UNTIL = "until"
        const val EXTRA_TOKEN = "token"
        @Volatile private var current: WeakReference<CallActivity>? = null

        @JvmStatic
        fun dismiss() {
            val activity = current?.get() ?: return
            val presentation = activity.presentation ?: return
            activity.runOnUiThread {
                if (current?.get() === activity && activity.presentation === presentation &&
                    !activity.isFinishing) activity.finish()
            }
        }
    }

    @Volatile private var presentation: Intent? = null

    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        current = WeakReference(this)
        setShowWhenLocked(true)
        setTurnScreenOn(true)
        render(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        render(intent)
    }

    private fun render(incoming: Intent) {
        val callId = incoming.getStringExtra(EXTRA_CALL)
        val peer = incoming.getStringExtra(EXTRA_PEER)
        val token = incoming.getStringExtra(EXTRA_TOKEN)
        val title = incoming.getStringExtra(EXTRA_TITLE)
        if (callId == null || peer == null || token == null || !Opener.matches(token, peer, callId)) {
            // An obsolete full-screen intent cannot replace a newer live offer.
            if (presentation == null) finish()
            return
        }
        presentation = incoming
        setIntent(incoming)
        fun dp(value: Int) = (value * resources.displayMetrics.density).toInt()
        val density = resources.displayMetrics.density
        val root = LinearLayout(this)
        root.setOrientation(LinearLayout.VERTICAL)
        root.setGravity(Gravity.CENTER_HORIZONTAL)
        root.setBackgroundColor("#101418".toColorInt())
        val pad = (24 * density).toInt()
        root.setPadding(pad, dp(36), pad, dp(40))
        val portrait = ImageView(this).apply {
            setImageResource(R.drawable.ic_notification_large)
            scaleType = ImageView.ScaleType.CENTER_CROP
            outlineProvider = object : ViewOutlineProvider() {
                override fun getOutline(view: View, outline: Outline) {
                    outline.setOval(0, 0, view.width, view.height)
                }
            }
            clipToOutline = true
        }
        val holder = FrameLayout(this)
        holder.addView(portrait, FrameLayout.LayoutParams(dp(112), dp(112), Gravity.CENTER))
        root.addView(holder, LinearLayout.LayoutParams(-1, 0, 2f))
        // Only use the locally saved photo for this still-ringing contact.
        Thread {
            val photo = runCatching {
                val ctx = applicationContext
                val key = Shared.dbKey(ctx)
                try {
                    val prefs = Shared.readRow(ctx, key, "kv", "settings") ?: return@runCatching null
                    if (prefs.opt("privateAlerts") != false ||
                        (prefs.has("appLock") && prefs.opt("appLock") != false) ||
                        prefs.optString("securityProfile", "balanced") !in setOf("balanced", "performance")
                    ) return@runCatching null
                    val chat = Shared.readRow(ctx, key, "chats", peer) ?: return@runCatching null
                    if (chat.optBoolean("vaultHidden")) return@runCatching null
                    val entry = Shared.readRow(ctx, key, "contacts", peer) ?: return@runCatching null
                    if (entry.optString("request") == "in") return@runCatching null
                    val raw = entry.optString("avatar")
                    if (raw.length !in 1..524288) return@runCatching null
                    val bytes = Base64.decode(raw, Base64.DEFAULT)
                    val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
                    BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
                    if (bounds.outWidth !in 1..2048 || bounds.outHeight !in 1..2048) return@runCatching null
                    val opts = BitmapFactory.Options().apply {
                        inSampleSize = 1
                        while (maxOf(bounds.outWidth, bounds.outHeight) / inSampleSize > 512) inSampleSize *= 2
                    }
                    BitmapFactory.decodeByteArray(bytes, 0, bytes.size, opts)
                } finally {
                    key.fill(0)
                }
            }.getOrNull()
            if (photo != null) runOnUiThread {
                if (!isDestroyed && !isFinishing && intent === incoming && Opener.matches(token, peer, callId)) {
                    portrait.setImageBitmap(photo)
                }
            }
        }.start()
        val name = TextView(this)
        name.setText(title ?: getString(R.string.app_name))
        name.setTextColor(Color.WHITE)
        name.setTextSize(30f)
        name.maxLines = 1
        name.ellipsize = android.text.TextUtils.TruncateAt.END
        name.setGravity(Gravity.CENTER)
        val sub = TextView(this)
        sub.setText(R.string.incoming_call)
        sub.setTextColor("#9AA4AE".toColorInt())
        sub.setTextSize(16f)
        sub.setGravity(Gravity.CENTER)
        sub.setPadding(0, pad / 2, 0, 0)
        val gap = View(this)
        val grow = LinearLayout.LayoutParams(0, 0, 1f)
        val buttons = LinearLayout(this)
        buttons.setOrientation(LinearLayout.HORIZONTAL)
        buttons.setGravity(Gravity.CENTER)
        val (declineColumn, decline) = button(R.string.call_decline, "#D93F3F")
        val (answerColumn, answer) = button(R.string.call_answer, "#2E9E5B")
        val bp = LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f)
        bp.setMargins(pad / 2, 0, pad / 2, 0)
        buttons.addView(declineColumn, bp)
        buttons.addView(answerColumn, bp)
        root.addView(name)
        root.addView(sub)
        root.addView(gap, grow)
        root.addView(buttons, LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT))
        setContentView(root)
        val until = incoming.getLongExtra(EXTRA_UNTIL, 0)
        root.postDelayed({
            if (intent === incoming && !isFinishing) finish()
        }, (until - SystemClock.elapsedRealtime()).coerceAtLeast(1L))
        fun claim(): Boolean {
            if (intent !== incoming || isFinishing || !answer.isEnabled || !decline.isEnabled) return false
            if (!Opener.matches(token, peer, callId)) {
                finish()
                return false
            }
            answer.isEnabled = false
            decline.isEnabled = false
            return true
        }
        decline.setOnClickListener {
            if (!claim()) return@setOnClickListener
            CallActionReceiver.decline(this, token, peer, callId)
            finish()
        }
        answer.setOnClickListener {
            if (!claim()) return@setOnClickListener
            try {
                answerCall(peer, token)
            } catch (_: android.content.ActivityNotFoundException) {
                answer.isEnabled = true
                decline.isEnabled = true
            } catch (_: SecurityException) {
                answer.isEnabled = true
                decline.isEnabled = true
            }
        }
    }

    private fun button(text: Int, color: String): Pair<LinearLayout, ImageButton> {
        fun dp(v: Int) = (v * resources.displayMetrics.density).toInt()
        val column = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER_HORIZONTAL
        }
        val action = ImageButton(this).apply {
            contentDescription = getString(text)
            setImageResource(android.R.drawable.sym_action_call)
            setColorFilter(Color.WHITE)
            scaleType = ImageView.ScaleType.FIT_CENTER
            setPadding(dp(20), dp(20), dp(20), dp(20))
            if (text == R.string.call_decline) rotation = 135f
            val circle = GradientDrawable().apply {
                shape = GradientDrawable.OVAL
                setColor(color.toColorInt())
            }
            background = android.graphics.drawable.RippleDrawable(
                android.content.res.ColorStateList.valueOf(0x44FFFFFF), circle, null
            )
        }
        column.addView(action, LinearLayout.LayoutParams(dp(76), dp(76)))
        column.addView(TextView(this).apply {
            setText(text)
            setTextColor(Color.WHITE)
            textSize = 15f
            gravity = Gravity.CENTER
            setPadding(0, dp(10), 0, 0)
            importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
        })
        return column to action
    }

    private fun answerCall(peer: String, token: String) {
        startActivity(
            Intent(this, MainActivity::class.java)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
                .putExtra(Notifier.EXTRA_CHAT, peer)
                .putExtra(Notifier.EXTRA_ANSWER, token)
        )
        finish()
    }

    override fun onDestroy() {
        super.onDestroy()
        if (current?.get() === this) current = null
    }
}
