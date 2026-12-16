package io.github.nahida4479.ripplo.sms

import android.app.PendingIntent
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Telephony.Sms
import android.telephony.SmsMessage

/** Delivery and submission are independent. Never infer delivery from RESULT_OK alone. */
internal object SmsReports {
    private const val WINDOW = 7L * 24 * 60 * 60 * 1000

    // TP-ST (3GPP TS 23.040) and bearer-data MESSAGE_STATUS (3GPP2).
    // Forwarded, temporary, reserved and unknown statuses are not proof of receipt.
    fun outcome(format: String?, status: Int, report: Boolean): Boolean? {
        if (!report) return null
        return when (format) {
            "3gpp" -> when (status) {
                0 -> true
                in 0x40..0x7f -> false
                else -> null
            }
            "3gpp2" -> when (status ushr 16) {
                2 -> true
                in 0x300..0x33f -> false
                else -> null
            }
            else -> null
        }
    }

    fun current(created: Long, now: Long) = created > 0 && now - created in 0..WINDOW

    fun callbacks(ctx: Context, key: String, count: Int): ArrayList<PendingIntent> {
        // Android fills in the PDU and format. Keep each mutable intent explicit,
        // private and bound to an unpredictable message token and segment index.
        // Interim reports can precede the final one, so these are not one-shot.
        val flags = if (Build.VERSION.SDK_INT >= 31) PendingIntent.FLAG_MUTABLE else 0
        return (0 until count).mapTo(ArrayList()) { i ->
            val intent = Intent(ctx, SmsResultReceiver::class.java)
                .setAction("org.meshchat.messenger.SMS_DELIVERY")
                .setData(Uri.parse("messenger-result://delivery/$key/$i"))
            PendingIntent.getBroadcast(ctx, 0, intent, flags)
        }
    }

    fun result(ctx: Context, intent: Intent) {
        val uri = intent.data ?: return
        val path = uri.pathSegments
        if (uri.scheme != "messenger-result" || uri.host != "delivery" || path.size != 3 ||
            intent.action != "org.meshchat.messenger.SMS_DELIVERY") return
        val id = path[0].toLongOrNull() ?: return
        val part = path[2].toIntOrNull() ?: return
        val key = "report:${id}/${path[1]}"
        val prefs = ctx.getSharedPreferences("sms-results", Context.MODE_PRIVATE)
        val state = prefs.getString(key, null) ?: return
        val created = state.substringBefore(':').toLongOrNull() ?: return
        if (!current(created, System.currentTimeMillis()) || !SmsStore.owns(ctx)) {
            prefs.edit().remove(key).commit()
            return
        }
        val bits = state.substringAfter(':')
        if (part !in bits.indices || bits[part] != '0') return
        val format = intent.getStringExtra("format") ?: return
        if (format != "3gpp" && format != "3gpp2") return
        val pdu = intent.getByteArrayExtra("pdu") ?: return
        if (pdu.size !in 1..512) return
        val sms = SmsMessage.createFromPdu(pdu, format) ?: return
        val ok = outcome(format, sms.status, sms.isStatusReportMessage) ?: return
        val next = SmsRules.progress(bits, part, ok)
        if ('0' in next) {
            prefs.edit().putString(key, "$created:$next").commit()
            return
        }
        // A report may arrive before the send callback. The UI only displays
        // delivery for rows that also transition to MESSAGE_TYPE_SENT.
        val status = if (ok) Sms.STATUS_COMPLETE else Sms.STATUS_FAILED
        ctx.contentResolver.update(Sms.CONTENT_URI, ContentValues().apply { put("status", status) },
            "_id = ? AND date = ? AND type IN (2,4) AND status = ?",
            arrayOf(id.toString(), created.toString(), Sms.STATUS_PENDING.toString()))
        prefs.edit().remove(key).commit()
    }
}
