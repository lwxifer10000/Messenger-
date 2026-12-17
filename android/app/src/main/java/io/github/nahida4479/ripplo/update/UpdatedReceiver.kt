package io.github.nahida4479.ripplo.update

import android.app.NotificationManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import io.github.nahida4479.ripplo.MainActivity
import io.github.nahida4479.ripplo.platform.Notifier

class UpdatedReceiver : BroadcastReceiver() {
    override fun onReceive(ctx: Context?, intent: Intent?) {
        if (Intent.ACTION_MY_PACKAGE_REPLACED != intent!!.action) return
        if (UpdateEngine.autoEnabled(ctx!!)) UpdateJobService.schedule(ctx)
        // Old notification channels survive an APK upgrade. Retire only
        // those created by the removed inbox, never the system message store.
        runCatching {
            val manager = ctx.getSystemService(NotificationManager::class.java) ?: return@runCatching
            for (channel in manager.notificationChannels) {
                if (channel.id == "messenger.sms" || channel.id.startsWith("messenger.sms.")) {
                    manager.deleteNotificationChannel(channel.id)
                }
            }
        }
        // Discard the old address-book preferences and number indexes only.
        // Leave the user's messages and drafts alone.
        for (name in listOf("sms-contacts", "sms-folders", "sms-recent", "sms-results", "sms-warnings")) {
            runCatching { ctx.deleteSharedPreferences(name) }
        }
        Notifier.updated(ctx)
        try {
            ctx.startActivity(Intent(ctx, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        } catch (ignored: RuntimeException) {
        }
    }
}
