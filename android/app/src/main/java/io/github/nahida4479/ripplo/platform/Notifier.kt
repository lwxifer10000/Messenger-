package io.github.nahida4479.ripplo.platform

import androidx.core.content.edit
import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import io.github.nahida4479.ripplo.MainActivity
import io.github.nahida4479.ripplo.mesh.Shared
import io.github.nahida4479.ripplo.R
import io.github.nahida4479.ripplo.calls.CallActionReceiver
import io.github.nahida4479.ripplo.calls.CallActivity
import io.github.nahida4479.ripplo.calls.VoiceService

internal object Notifier {
    const val CH_RELAY = "mesh_relay"
    const val CH_MESSAGES = "messages"
    private const val CH_BUZZ = "buzz_v2"
    // Android alternates delay and vibration, beginning with a delay.
    private val buzzPattern = longArrayOf(
        0, 65, 75, 65, 75, 65,
        240, 65, 75, 65, 75, 65,
        240, 65, 75, 65, 75, 65
    )

    private fun buzzAllowed(ctx: Context): Boolean {
        val nm = ctx.getSystemService(NotificationManager::class.java) ?: return false
        val audio = ctx.getSystemService(android.media.AudioManager::class.java) ?: return false
        val parent = nm.getNotificationChannel(CH_MESSAGES) ?: return false
        val channel = nm.getNotificationChannel(CH_BUZZ) ?: return false
        return parent.group?.let { nm.getNotificationChannelGroup(it)?.isBlocked } != true &&
            channel.group?.let { nm.getNotificationChannelGroup(it)?.isBlocked } != true &&
            parent.importance >= NotificationManager.IMPORTANCE_DEFAULT &&
            channel.importance >= NotificationManager.IMPORTANCE_DEFAULT && channel.shouldVibrate() &&
            nm.currentInterruptionFilter == NotificationManager.INTERRUPTION_FILTER_ALL &&
            audio.ringerMode != android.media.AudioManager.RINGER_MODE_SILENT
    }

    private fun pulse(ctx: Context, pattern: LongArray, strength: String) {
        val vibrator = ctx.getSystemService(android.os.VibratorManager::class.java)?.defaultVibrator ?: return
        if (!vibrator.hasVibrator()) return
        val timings = pattern
        val amplitude = when (strength) {
            "soft" -> 80
            "strong" -> 255
            else -> android.os.VibrationEffect.DEFAULT_AMPLITUDE
        }
        val effect = if (vibrator.hasAmplitudeControl()) {
            val amplitudes = IntArray(timings.size) { if (it % 2 == 0) 0 else amplitude }
            android.os.VibrationEffect.createWaveform(timings, amplitudes, -1)
        } else android.os.VibrationEffect.createWaveform(timings, -1)
        if (Build.VERSION.SDK_INT >= 33) {
            vibrator.vibrate(effect, android.os.VibrationAttributes.createForUsage(android.os.VibrationAttributes.USAGE_NOTIFICATION))
        } else {
            @Suppress("DEPRECATION")
            vibrator.vibrate(effect, android.media.AudioAttributes.Builder()
                .setUsage(android.media.AudioAttributes.USAGE_NOTIFICATION).build())
        }
    }
    const val CH_UPDATES = "updates"
    const val ID_RELAY = 4101
    const val ID_MESSAGE = 4102
    const val ID_UPDATED = 4103
    const val ID_UPDATE_INFO = 4104
    // A pending system confirmation must survive ordinary app resumes.
    private const val ID_AUTO_CONFIRM = 4107
    private const val ID_MANUAL_CONFIRM = 4108
    const val CH_RADIO = "meshtastic"
    const val EXTRA_RADIO = "messenger.radio"
    private const val ID_RADIO = 4106
    const val ID_CALL = 4105
    const val ID_VOICE = 4110
    const val CH_CALLS = "calls"
    const val EXTRA_CHAT = "ripplo.chat"
    const val EXTRA_ANSWER = "ripplo.answer"
    const val RING_MS = 45000L

    private const val ACCENT = 0xFF4F9CF9.toInt()
    private var largeIcon: Bitmap? = null

    @Synchronized
    private fun large(ctx: Context): Bitmap? {
        if (largeIcon == null) largeIcon = BitmapFactory.decodeResource(ctx.resources, R.drawable.ic_notification_large)
        return largeIcon
    }

    private fun builder(ctx: Context, channel: String): NotificationCompat.Builder =
        NotificationCompat.Builder(ctx, channel)
            .setSmallIcon(R.drawable.ic_stat_ripplo)
            .setLargeIcon(large(ctx))
            .setColor(ACCENT)

    private fun retireShortcuts(ctx: Context, nm: NotificationManager) {
        try {
            val prefs = ctx.getSharedPreferences("chat_bubbles", Context.MODE_PRIVATE)
            if (!prefs.contains("enabled")) return
            val manager = ctx.getSystemService(android.content.pm.ShortcutManager::class.java) ?: return
            val ids = manager.getShortcuts(android.content.pm.ShortcutManager.FLAG_MATCH_DYNAMIC or
                android.content.pm.ShortcutManager.FLAG_MATCH_CACHED)
                .map { it.id }.filter { it.startsWith("messenger.chat.") }
            if (ids.isNotEmpty()) {
                manager.removeDynamicShortcuts(ids)
                manager.removeLongLivedShortcuts(ids)
            }
            for (notice in nm.activeNotifications) {
                if (notice.id == CHAT_ID && notice.tag?.startsWith("messenger.chat.") == true &&
                    notice.notification.bubbleMetadata != null) nm.cancel(notice.tag, notice.id)
            }
            prefs.edit { remove("enabled") }
        } catch (_: RuntimeException) { Diag.w("Conversation shortcut cleanup deferred") }
    }

    fun createChannels(ctx: Context) {
        val nm = ctx.getSystemService(NotificationManager::class.java)!!
        retireShortcuts(ctx, nm)
        nm.createNotificationChannel(
            NotificationChannel(CH_RELAY, ctx.getString(R.string.channel_relay), NotificationManager.IMPORTANCE_MIN).apply {
                setShowBadge(false)
            }
        )
        // Vibration patterns are immutable after channel creation. Carry over
        // restrictions when migrating users of the original Buzz channel.
        val oldBuzz = nm.getNotificationChannel("buzz_v1")
        val priority = oldBuzz?.importance?.coerceIn(0, NotificationManager.IMPORTANCE_DEFAULT)
            ?: NotificationManager.IMPORTANCE_DEFAULT
        nm.createNotificationChannel(NotificationChannel(CH_BUZZ, "Buzz", priority).apply {
            setSound(null, null)
            vibrationPattern = buzzPattern
            enableVibration(oldBuzz?.shouldVibrate() != false)
            lockscreenVisibility = Notification.VISIBILITY_PRIVATE
        })
        nm.createNotificationChannel(NotificationChannel(CH_MESSAGES, ctx.getString(R.string.channel_messages), NotificationManager.IMPORTANCE_HIGH))
        nm.createNotificationChannel(
            NotificationChannel(CH_CALLS, ctx.getString(R.string.channel_calls), NotificationManager.IMPORTANCE_HIGH).apply {
                setSound(null, null)
                enableVibration(false)
                lockscreenVisibility = Notification.VISIBILITY_PUBLIC
            }
        )
        nm.createNotificationChannel(NotificationChannel(CH_UPDATES, ctx.getString(R.string.channel_updates), NotificationManager.IMPORTANCE_DEFAULT))
    }

    private fun open(ctx: Context) = openChat(ctx, 0, null, null)

    fun voice(ctx: Context, token: String, cameraLabel: String? = null): Notification {
        createChannels(ctx)
        val stop = Intent(ctx, CallActionReceiver::class.java).setAction(VoiceService.END)
            .putExtra(VoiceService.TOKEN, token)
        val end = PendingIntent.getBroadcast(ctx, ID_VOICE, stop,
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_CANCEL_CURRENT)
        return builder(ctx, CH_CALLS)
            .setContentTitle(ctx.getString(R.string.app_name))
            .setContentText(cameraLabel ?: ctx.getString(R.string.voice_active))
            .setCategory(NotificationCompat.CATEGORY_CALL)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)
            .setOngoing(true)
            .setSilent(true)
            .setOnlyAlertOnce(true)
            .setUsesChronometer(true)
            .setContentIntent(open(ctx))
            .addAction(0, ctx.getString(R.string.voice_hangup), end)
            .build()
    }

    fun relay(ctx: Context): Notification {
        createChannels(ctx)
        return builder(ctx, CH_RELAY)
            .setContentTitle(ctx.getString(R.string.app_name))
            .setContentText(ctx.getString(R.string.relay_text))
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setPriority(NotificationCompat.PRIORITY_MIN)
            .setCategory(NotificationCompat.CATEGORY_SERVICE)
            .setContentIntent(open(ctx))
            .build()
    }

    private fun openChat(ctx: Context, req: Int, chat: String?, answer: String?, action: String? = null): PendingIntent? {
        val i = Intent(ctx, MainActivity::class.java).setFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        if (action != null) i.action = action
        if (chat != null) i.putExtra(EXTRA_CHAT, chat)
        if (answer != null) i.putExtra(EXTRA_ANSWER, answer)
        val flags = if (answer != null) PendingIntent.FLAG_CANCEL_CURRENT else PendingIntent.FLAG_UPDATE_CURRENT
        return PendingIntent.getActivity(ctx, req, i, PendingIntent.FLAG_IMMUTABLE or flags)
    }

    private fun allowed(ctx: Context): Boolean =
        Build.VERSION.SDK_INT < 33 ||
            ContextCompat.checkSelfPermission(ctx, Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED

    fun radioEnabled(ctx: Context): Boolean {
        if (!allowed(ctx) || !NotificationManagerCompat.from(ctx).areNotificationsEnabled()) return false
        val nm = ctx.getSystemService(NotificationManager::class.java) ?: return false
        return nm.getNotificationChannel(CH_RADIO)?.importance != NotificationManager.IMPORTANCE_NONE
    }

    fun radio(ctx: Context) {
        if (!allowed(ctx)) return
        val nm = ctx.getSystemService(NotificationManager::class.java) ?: return
        nm.createNotificationChannel(NotificationChannel(CH_RADIO, "Meshtastic", NotificationManager.IMPORTANCE_DEFAULT))
        val intent = Intent(ctx, MainActivity::class.java)
            .setFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
            .putExtra(EXTRA_RADIO,true)
        val tap = PendingIntent.getActivity(ctx, ID_RADIO, intent,
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        val notice = builder(ctx, CH_RADIO)
            .setContentTitle("Meshtastic")
            .setContentText(ctx.getString(R.string.new_message))
            .setVisibility(NotificationCompat.VISIBILITY_SECRET)
            .setCategory(NotificationCompat.CATEGORY_MESSAGE)
            .setContentIntent(tap)
            .setAutoCancel(true)
            .build()
        try {
            NotificationManagerCompat.from(ctx).notify(ID_RADIO, notice)
        } catch (_: SecurityException) {
            Diag.w("radio notification permission revoked")
        }
    }

    fun cancelRadio(ctx: Context) {
        try { NotificationManagerCompat.from(ctx).cancel(ID_RADIO) } catch (_: SecurityException) {}
    }

    private const val CHAT_ID = 5000
    private var maskMessages = false
    private var maskBody = false

    @Synchronized
    fun maskPreviews(ctx: Context, mask: Boolean, senderOnly: Boolean = false) {
        maskMessages = mask
        maskBody = senderOnly
        if (!mask && !senderOnly) return
        // A preview posted before enabling the lock may still be visible.
        // Leave generic alerts, active calls and foreground services alone.
        try {
            val manager = ctx.getSystemService(NotificationManager::class.java) ?: return
            for (notice in manager.activeNotifications) {
                if (notice.id != CHAT_ID || notice.tag?.startsWith("messenger.chat.") != true) continue
                val extras = notice.notification.extras
                if (extras.getCharSequence(Notification.EXTRA_TITLE)?.toString() != ctx.getString(R.string.app_name) ||
                    extras.getCharSequence(Notification.EXTRA_TEXT)?.toString() != ctx.getString(R.string.new_message)) {
                    manager.cancel(notice.tag, notice.id)
                }
            }
        } catch (_: RuntimeException) {}
    }

    @Synchronized
    fun dismissConversation(ctx: Context, chatId: String) {
        if (chatId.isBlank()) return
        val tag = Shared.db(ctx).alertTag(chatId)
        try {
            NotificationManagerCompat.from(ctx).cancel(tag, CHAT_ID)
        } catch (_: RuntimeException) {
            Diag.w("Could not dismiss conversation notification")
        }
    }

    @Synchronized
    fun message(ctx: Context, chatId: String, title: String?, body: String?, buzz: Boolean = false, pulseOnly: Boolean = false, pulses: Int = 3, rounds: Int = 3, strength: String = "default") {
        if (!allowed(ctx)) return
        createChannels(ctx)
        val vibrate = buzz && runCatching {
            NotificationManagerCompat.from(ctx).areNotificationsEnabled() && buzzAllowed(ctx)
        }.getOrDefault(false)
        val count = pulses.coerceIn(1, 5)
        val series = rounds.coerceIn(1, 3)
        val pattern = if (!vibrate || (count == 3 && series == 3)) buzzPattern else
            LongArray(count * series * 2) { index ->
                when {
                    index == 0 -> 0L
                    index % 2 == 1 -> 65L
                    index % (count * 2) == 0 -> 240L
                    else -> 75L
                }
            }
        if (pulseOnly) {
            if (vibrate) runCatching { pulse(ctx, pattern, strength) }
            return
        }
        val id = CHAT_ID
        val tag = try {
            Shared.db(ctx).alertTag(chatId)
        } catch (_: Exception) {
            newMessage(ctx)
            return
        }
        val safeTitle = if (maskMessages) ctx.getString(R.string.app_name) else title
        val safeBody = if (maskMessages || maskBody) ctx.getString(R.string.new_message) else body
        val generic = builder(ctx, CH_MESSAGES)
            .setContentTitle(ctx.getString(R.string.app_name))
            .setContentText(ctx.getString(R.string.new_message))
            .build()
        val custom = vibrate && (pattern !== buzzPattern || strength != "default")
        fun plain() = builder(ctx, if (vibrate) CH_BUZZ else CH_MESSAGES)
            .setSilent(buzz && (!vibrate || custom))
            .setContentTitle(safeTitle)
            .setContentText(safeBody)
            .setStyle(NotificationCompat.BigTextStyle().bigText(safeBody))
            .setAutoCancel(true)
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setCategory(NotificationCompat.CATEGORY_MESSAGE)
            .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
            .setPublicVersion(generic)
            .setContentIntent(openChat(ctx, id, chatId, null, tag))
        val notice = plain()
        try {
            NotificationManagerCompat.from(ctx).notify(tag, id, notice.build())
            if (custom) runCatching { if (buzzAllowed(ctx)) pulse(ctx, pattern, strength) }
        } catch (_: SecurityException) {
            // Permission may have been revoked since allowed().
        }
    }

    fun invite(ctx: Context, id: String, name: String?) {
        message(ctx, id, ctx.getString(R.string.invite_title), ctx.getString(R.string.invite_text, name))
    }

    fun groupNotice(ctx: Context, remaining: Long) {
        val manager = NotificationManagerCompat.from(ctx)
        if (remaining <= 0L) {
            manager.cancel(4111)
            return
        }
        if (!allowed(ctx)) return
        createChannels(ctx)
        val notice = builder(ctx, CH_CALLS)
            .setContentTitle(ctx.getString(R.string.app_name))
            .setContentText(ctx.getString(R.string.incoming_call))
            .setContentIntent(open(ctx)).setAutoCancel(true)
            .setOnlyAlertOnce(true).setTimeoutAfter(remaining.coerceAtMost(40000L))
            .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
            .build()
        try {
            manager.notify(4111, notice)
        } catch (_: SecurityException) {
            Diag.w("group call notification permission revoked")
        }
    }

    fun incomingCall(ctx: Context, offer: IncomingRing.Offer, token: String, remaining: Long): Boolean {
        if (!allowed(ctx) || !NotificationManagerCompat.from(ctx).areNotificationsEnabled()) return false
        val (peerId, callId, title) = offer
        createChannels(ctx)
        val manager = ctx.getSystemService(NotificationManager::class.java) ?: return false
        if (manager.getNotificationChannel(CH_CALLS)?.importance == NotificationManager.IMPORTANCE_NONE) return false
        val screen = Intent(ctx, CallActivity::class.java).setFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_NO_USER_ACTION)
            .putExtra(CallActivity.EXTRA_TITLE, if (offer.relay) ctx.getString(R.string.app_name) else title)
            .putExtra(CallActivity.EXTRA_UNTIL, offer.until).putExtra(CallActivity.EXTRA_CALL, callId)
            .putExtra(CallActivity.EXTRA_PEER, peerId).putExtra(CallActivity.EXTRA_TOKEN, token)
        val show = PendingIntent.getActivity(ctx, ID_CALL, screen, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_CANCEL_CURRENT)
        val answer = openChat(ctx, ID_CALL + 1, peerId, token)
        val decline = PendingIntent.getBroadcast(
            ctx, ID_CALL + 2,
            Intent(ctx, CallActionReceiver::class.java).setAction(CallActionReceiver.DECLINE).putExtra("callId", callId)
                .putExtra(CallActivity.EXTRA_PEER, peerId).putExtra(CallActivity.EXTRA_TOKEN, token),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_CANCEL_CURRENT
        )
        val generic = builder(ctx, CH_CALLS)
            .setContentTitle(ctx.getString(R.string.app_name))
            .setContentText(ctx.getString(R.string.incoming_call))
            .build()
        val n = builder(ctx, CH_CALLS)
            .setContentTitle(title)
            .setContentText(ctx.getString(R.string.incoming_call))
            .setCategory(NotificationCompat.CATEGORY_CALL)
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
            .setPublicVersion(generic)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setTimeoutAfter(remaining)
            .apply {
                if (Build.VERSION.SDK_INT < 34 || manager.canUseFullScreenIntent()) setFullScreenIntent(show, true)
            }
            .setContentIntent(show)
            .addAction(NotificationCompat.Action.Builder(0, ctx.getString(R.string.call_answer), answer).setAuthenticationRequired(offer.relay).build())
            .addAction(0, ctx.getString(R.string.call_decline), decline)
            .build()
        return try {
            NotificationManagerCompat.from(ctx).notify(ID_CALL, n)
            true
        } catch (e: SecurityException) {
            false
        }
    }

    fun cancelCall(ctx: Context) {
        NotificationManagerCompat.from(ctx).cancel(ID_CALL)
        CallActivity.dismiss()
    }

    fun missedCall(ctx: Context, name: String?, peerId: String) {
        message(ctx, peerId, name, ctx.getString(R.string.missed_call))
    }

    fun updated(ctx: Context) {
        if (!allowed(ctx)) return
        createChannels(ctx)
        val n = builder(ctx, CH_MESSAGES)
            .setContentTitle(ctx.getString(R.string.app_name))
            .setContentText(ctx.getString(R.string.updated_text))
            .setAutoCancel(true)
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setContentIntent(open(ctx))
            .build()
        try {
            NotificationManagerCompat.from(ctx).notify(ID_UPDATED, n)
        } catch (ignored: SecurityException) {
        }
    }

    private fun post(ctx: Context, id: Int, text: String, target: PendingIntent?): Boolean {
        if (!allowed(ctx) || !NotificationManagerCompat.from(ctx).areNotificationsEnabled()) return false
        createChannels(ctx)
        val manager = ctx.getSystemService(NotificationManager::class.java) ?: return false
        if (manager.getNotificationChannel(CH_UPDATES)?.importance == NotificationManager.IMPORTANCE_NONE) {
            return false
        }
        val n = builder(ctx, CH_UPDATES)
            .setContentTitle(ctx.getString(R.string.app_name))
            .setContentText(text)
            .setAutoCancel(true)
            .setPriority(NotificationCompat.PRIORITY_DEFAULT)
            .setContentIntent(target)
            .build()
        return try {
            NotificationManagerCompat.from(ctx).notify(id, n)
            true
        } catch (ignored: SecurityException) {
            false
        }
    }

    fun updateAvailable(ctx: Context, tag: String) {
        post(ctx, ID_UPDATE_INFO, ctx.getString(R.string.update_available, tag), open(ctx))
    }

    fun updateReady(ctx: Context, confirm: Intent, session: Int, automatic: Boolean): Boolean {
        val pi = PendingIntent.getActivity(ctx, session, confirm,
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        return post(ctx, if (automatic) ID_AUTO_CONFIRM else ID_MANUAL_CONFIRM,
            ctx.getString(R.string.update_ready), pi)
    }

    fun cancelManualConfirm(ctx: Context) {
        NotificationManagerCompat.from(ctx).cancel(ID_MANUAL_CONFIRM)
    }

    fun cancelAutoConfirm(ctx: Context) {
        NotificationManagerCompat.from(ctx).cancel(ID_AUTO_CONFIRM)
    }

    fun cancelUpdated(ctx: Context) {
        NotificationManagerCompat.from(ctx).cancel(ID_UPDATE_INFO)
        NotificationManagerCompat.from(ctx).cancel(ID_UPDATED)
    }

    fun alertStatus(ctx: Context, test: Boolean, romanian: Boolean, preview: org.json.JSONObject?): org.json.JSONObject {
        val result = org.json.JSONObject()
        val manager = ctx.getSystemService(NotificationManager::class.java) ?: return result
        createChannels(ctx)
        val enabled = allowed(ctx) && manager.areNotificationsEnabled()
        fun usable(id: String): Boolean {
            val channel = manager.getNotificationChannel(id) ?: return false
            return enabled && channel.importance != NotificationManager.IMPORTANCE_NONE &&
                channel.group?.let { manager.getNotificationChannelGroup(it)?.isBlocked } != true
        }
        val messages = usable(CH_MESSAGES)
        result.put("messages", messages)
        result.put("calls", usable(CH_CALLS))
        val vibrator = ctx.getSystemService(android.os.VibratorManager::class.java)?.defaultVibrator
        result.put("vibrator", vibrator?.hasVibrator() == true)
        result.put("amplitude", vibrator?.hasAmplitudeControl() == true)
        result.put("buzz", messages && usable(CH_BUZZ) && buzzAllowed(ctx))
        if (preview != null && result.optBoolean("buzz") && result.optBoolean("vibrator")) {
            message(ctx, "", null, null, true, true, preview.optInt("buzzPulses", 3),
                preview.optInt("buzzRounds", 3), preview.optString("buzzStrength", "default"))
        }
        if (test && messages) {
            val notice = builder(ctx, CH_MESSAGES)
                .setContentTitle("Messenger")
                .setContentText(if (romanian) "Notificare de test" else "Test notification")
                .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
                .setAutoCancel(true)
                .setTimeoutAfter(15000L)
                .setContentIntent(open(ctx))
                .build()
            NotificationManagerCompat.from(ctx).notify("messenger.alert.test", 4207, notice)
            result.put("posted", true)
        }
        return result
    }

    fun newMessage(ctx: Context) {
        if (!allowed(ctx)) return
        createChannels(ctx)
        val n = builder(ctx, CH_MESSAGES)
            .setContentTitle(ctx.getString(R.string.app_name))
            .setContentText(ctx.getString(R.string.new_message))
            .setAutoCancel(true)
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setCategory(NotificationCompat.CATEGORY_MESSAGE)
            .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
            .setContentIntent(open(ctx))
            .build()
        try {
            NotificationManagerCompat.from(ctx).notify(ID_MESSAGE, n)
        } catch (ignored: SecurityException) {
        }
    }
}
