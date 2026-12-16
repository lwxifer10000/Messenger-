package io.github.nahida4479.ripplo.sms

import android.app.Activity
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.IBinder
import android.provider.Telephony.Sms
import android.util.Base64
import io.github.nahida4479.ripplo.MainActivity
import io.github.nahida4479.ripplo.R
import java.security.MessageDigest

internal object SmsNotice {
    const val OPEN = "org.meshchat.messenger.OPEN_SMS"
    private const val CHANNEL = "messenger.sms"
    fun text(ctx: Context, ro: String, en: String): String =
        if (ctx.resources.configuration.locales[0].language == "ro") ro else en

    @Suppress("DEPRECATION")
    fun show(ctx: Context, title: String, body: String, draft: Intent? = null, id: Int = 4163) {
        try {
            val nm = ctx.getSystemService(NotificationManager::class.java) ?: return
            val builder = if (Build.VERSION.SDK_INT >= 26) {
                nm.createNotificationChannel(NotificationChannel(CHANNEL, "SMS", NotificationManager.IMPORTANCE_HIGH))
                Notification.Builder(ctx, CHANNEL)
            } else Notification.Builder(ctx)
            val open = (draft ?: Intent(ctx, MainActivity::class.java).setAction(OPEN))
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
            val pi = PendingIntent.getActivity(ctx, id, open,
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
            nm.notify(id, builder.setSmallIcon(R.drawable.ic_stat_ripplo)
                .setContentTitle(title).setContentText(body)
                .setCategory(Notification.CATEGORY_MESSAGE).setVisibility(Notification.VISIBILITY_SECRET)
                .setStyle(Notification.BigTextStyle().bigText(body)).setAutoCancel(true)
                .setContentIntent(pi).build())
        } catch (_: RuntimeException) { /* Notification access is optional. */ }
    }
}

class SmsInboxReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != Sms.Intents.SMS_DELIVER_ACTION) return
        val ctx = context.applicationContext
        val pending = goAsync()
        SmsStore.io.execute {
            try {
                if (!SmsStore.owns(ctx)) return@execute
                val messages = Sms.Intents.getMessagesFromIntent(intent)
                val (sender, body) = checkNotNull(SmsRules.join(messages.map {
                    it.originatingAddress.orEmpty() to it.messageBody.orEmpty()
                }))
                val sub = intent.getIntExtra("android.telephony.extra.SUBSCRIPTION_INDEX",
                    intent.getIntExtra("subscription", -1))
                val digest = MessageDigest.getInstance("SHA-256")
                digest.update(sub.toString().toByteArray())
                messages.forEach { digest.update(it.pdu) }
                SmsStore.receive(ctx, sender, body, messages.first().timestampMillis, sub,
                    Base64.encodeToString(digest.digest(), Base64.NO_WRAP))
            } catch (_: Exception) {
                SmsStore.warn(ctx, "lostSms")
                SmsNotice.show(ctx, "SMS", SmsNotice.text(ctx,
                    "Un SMS primit nu a putut fi salvat.", "An incoming SMS could not be saved."), id = 4166)
            } finally { pending.finish() }
        }
    }
}

class SmsResultReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val uri = intent.data ?: return
        val sent = resultCode == Activity.RESULT_OK
        val ctx = context.applicationContext
        val pending = goAsync()
        SmsStore.io.execute {
            try {
                if (uri.host == "delivery") {
                    if (sent) SmsReports.result(ctx, intent)
                } else SmsStore.result(ctx, uri, sent)
            } catch (_: RuntimeException) {
                // A role change can revoke access between sending and the callback.
            } finally { pending.finish() }
        }
    }
}

// Android requires a WAP handler for the SMS role. This release has no MMS
// downloader. Warn before the role request and on arrival, without opening URLs.
class MmsNoticeReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != Sms.Intents.WAP_PUSH_DELIVER_ACTION || !SmsStore.owns(context)) return
        val ctx = context.applicationContext
        val pending = goAsync()
        SmsStore.io.execute {
            try { SmsStore.warn(ctx, "mms") } finally { pending.finish() }
        }
        SmsNotice.show(context, "MMS", SmsNotice.text(context,
            "MMS nedescărcat. Alege o aplicație cu suport MMS și cere retrimiterea.",
            "MMS not downloaded. Choose an MMS app and ask the sender to resend."), id = 4164)
    }
}

// The system's reject-call action creates a draft. It never silently spends credit.
class SmsResponseService : Service() {
    override fun onBind(intent: Intent?): IBinder? = null
    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        try {
            if (intent?.action == "android.intent.action.RESPOND_VIA_MESSAGE" && SmsStore.owns(this)) {
                val draft = Intent(this, MainActivity::class.java).setAction(Intent.ACTION_SENDTO)
                    .setData(intent.data).putExtra("sms_body", intent.getStringExtra(Intent.EXTRA_TEXT).orEmpty())
                SmsNotice.show(this, "SMS", SmsNotice.text(this, "Confirmă răspunsul prin SMS",
                    "Confirm your SMS reply"), draft, 4165)
            }
        } finally { stopSelf(startId) }
        return START_NOT_STICKY
    }
}
