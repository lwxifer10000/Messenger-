package io.github.nahida4479.ripplo.platform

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
    const val CH_UPDATES = "updates"
    const val ID_RELAY = 4101
    const val ID_MESSAGE = 4102
    const val ID_UPDATED = 4103
    const val ID_UPDATE_INFO = 4104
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

    fun inboxStatus(ctx: Context): Notification {
        val channel = "messages_secondary_listener"
        ctx.getSystemService(NotificationManager::class.java)!!.createNotificationChannel(
            NotificationChannel(channel, ctx.getString(R.string.relay_text), NotificationManager.IMPORTANCE_LOW)
                .apply { setShowBadge(false) })
        return builder(ctx, channel)
            .setContentTitle(ctx.getString(R.string.app_name))
            .setContentText(ctx.getString(R.string.relay_text))
            .setContentIntent(open(ctx)).setOngoing(true)
            .setVisibility(NotificationCompat.VISIBILITY_SECRET).build()
    }

    fun secondary(ctx: Context, action: String): Boolean {
        val nm = ctx.getSystemService(NotificationManager::class.java) ?: return false
        val channel = "messages_secondary"
        val id = 4182
        val ringing = 4184
        if (action == "clear" || action == "silence") nm.cancel(ringing)
        if (action == "silence") return true
        if (action == "clear") {
            ctx.stopService(Intent(ctx, SecondaryInboxService::class.java))
            nm.cancel(id)
            return true
        }
        if (!allowed(ctx) || !NotificationManagerCompat.from(ctx).areNotificationsEnabled()) return false
        nm.createNotificationChannel(NotificationChannel(channel,
            ctx.getString(R.string.channel_messages) + " II", NotificationManager.IMPORTANCE_DEFAULT).apply {
            lockscreenVisibility = Notification.VISIBILITY_SECRET
            setShowBadge(false)
        })
        if (nm.getNotificationChannel(channel)?.importance == NotificationManager.IMPORTANCE_NONE) return false
        if (action.startsWith("ring:")) {
            val remaining = action.substringAfter(':').toLongOrNull() ?: return false
            if (remaining !in 1L..60000L || !SecondaryInboxService.running) return false
            val calls = "calls_secondary"
            nm.createNotificationChannel(NotificationChannel(calls,
                ctx.getString(R.string.channel_calls) + " II", NotificationManager.IMPORTANCE_HIGH).apply {
                setShowBadge(false)
                lockscreenVisibility = Notification.VISIBILITY_PUBLIC
                setSound(android.provider.Settings.System.DEFAULT_RINGTONE_URI,
                    android.media.AudioAttributes.Builder()
                        .setUsage(android.media.AudioAttributes.USAGE_NOTIFICATION_RINGTONE).build())
            })
            if (nm.getNotificationChannel(calls)?.importance == NotificationManager.IMPORTANCE_NONE) return false
            nm.notify(ringing, builder(ctx, calls)
                .setContentTitle(ctx.getString(R.string.app_name))
                .setContentText(ctx.getString(R.string.incoming_call))
                .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
                .setCategory(NotificationCompat.CATEGORY_CALL)
                .setContentIntent(open(ctx)).setAutoCancel(true)
                .setTimeoutAfter(remaining).build())
            return true
        }
        if (action == "start") {
            ContextCompat.startForegroundService(ctx, Intent(ctx, SecondaryInboxService::class.java))
            return true
        }
        if (action == "running") return SecondaryInboxService.running
        if (action == "notify") nm.notify(id, builder(ctx,channel)
            .setContentTitle(ctx.getString(R.string.app_name))
            .setContentText(ctx.getString(R.string.new_message))
            .setVisibility(NotificationCompat.VISIBILITY_SECRET)
            .setContentIntent(open(ctx)).setAutoCancel(true).build())
        return true
    }

    fun createChannels(ctx: Context) {
        val nm = ctx.getSystemService(NotificationManager::class.java)!!
        nm.createNotificationChannel(
            NotificationChannel(CH_RELAY, ctx.getString(R.string.channel_relay), NotificationManager.IMPORTANCE_MIN).apply {
                setShowBadge(false)
            }
        )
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

    @Synchronized
    fun maskPreviews(ctx: Context, mask: Boolean) {
        maskMessages = mask
        if (!mask) return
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
    fun message(ctx: Context, chatId: String, title: String?, body: String?) {
        if (!allowed(ctx)) return
        createChannels(ctx)
        val id = CHAT_ID
        val tag = try {
            Shared.db(ctx).alertTag(chatId)
        } catch (_: Exception) {
            newMessage(ctx)
            return
        }
        val safeTitle = if (maskMessages) ctx.getString(R.string.app_name) else title
        val safeBody = if (maskMessages) ctx.getString(R.string.new_message) else body
        val generic = builder(ctx, CH_MESSAGES)
            .setContentTitle(ctx.getString(R.string.app_name))
            .setContentText(ctx.getString(R.string.new_message))
            .build()
        val n = builder(ctx, CH_MESSAGES)
            .setContentTitle(safeTitle)
            .setContentText(safeBody)
            .setStyle(NotificationCompat.BigTextStyle().bigText(safeBody))
            .setAutoCancel(true)
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setCategory(NotificationCompat.CATEGORY_MESSAGE)
            .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
            .setPublicVersion(generic)
            .setContentIntent(openChat(ctx, id, chatId, null, tag))
            .build()
        try {
            NotificationManagerCompat.from(ctx).notify(tag, id, n)
        } catch (ignored: SecurityException) {
        }
    }

    fun invite(ctx: Context, id: String, name: String?) {
        message(ctx, id, ctx.getString(R.string.invite_title), ctx.getString(R.string.invite_text, name))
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

    private fun post(ctx: Context, id: Int, text: String, target: PendingIntent?) {
        if (!allowed(ctx)) return
        createChannels(ctx)
        val n = builder(ctx, CH_UPDATES)
            .setContentTitle(ctx.getString(R.string.app_name))
            .setContentText(text)
            .setAutoCancel(true)
            .setPriority(NotificationCompat.PRIORITY_DEFAULT)
            .setContentIntent(target)
            .build()
        try {
            NotificationManagerCompat.from(ctx).notify(id, n)
        } catch (ignored: SecurityException) {
        }
    }

    fun updateAvailable(ctx: Context, tag: String) {
        post(ctx, ID_UPDATE_INFO, ctx.getString(R.string.update_available, tag), open(ctx))
    }

    fun updateReady(ctx: Context, confirm: Intent) {
        val pi = PendingIntent.getActivity(ctx, 1, confirm, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        post(ctx, ID_UPDATE_INFO, ctx.getString(R.string.update_ready), pi)
    }

    fun cancelUpdated(ctx: Context) {
        NotificationManagerCompat.from(ctx).cancel(ID_UPDATE_INFO)
        NotificationManagerCompat.from(ctx).cancel(ID_UPDATED)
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
