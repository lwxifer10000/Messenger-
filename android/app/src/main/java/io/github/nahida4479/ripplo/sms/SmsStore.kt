package io.github.nahida4479.ripplo.sms

import android.Manifest
import android.app.PendingIntent
import android.content.ContentUris
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.Telephony.Sms
import android.telephony.SmsManager
import android.telephony.SubscriptionManager
import io.github.nahida4479.ripplo.bridge.SimInput
import io.github.nahida4479.ripplo.R
import java.util.UUID
import java.util.concurrent.Executors

internal object SmsRules {
    const val PAGE = 60
    const val LIMIT = 1000
    fun validText(text: String?) = !text.isNullOrBlank() && text.length <= LIMIT && SimInput.body(text)
    fun allowedSim(chosen: Int, active: List<Int>?, defaultId: Int): Boolean =
        chosen >= 0 && (active?.contains(chosen) ?: (chosen == defaultId))

    // One callback per segment, possibly out of order or repeated. Failure is terminal.
    fun progress(pending: String, part: Int, ok: Boolean): String {
        if (part !in pending.indices || pending[part] != '0') return pending
        if (!ok) return "failed"
        return pending.replaceRange(part, part + 1, "1")
    }

    fun join(parts: List<Pair<String, String>>): Pair<String, String>? {
        val sender = parts.firstOrNull()?.first ?: return null
        if (parts.any { it.first != sender }) return null
        return sender to parts.joinToString("") { it.second }
    }
}

@Suppress("DEPRECATION")
internal object SmsStore {
    val io = Executors.newSingleThreadExecutor()
    // History scans must not delay the broadcast receiver saving incoming SMS.
    val reader = Executors.newSingleThreadExecutor()
    val permissions = arrayOf(Manifest.permission.READ_SMS, Manifest.permission.RECEIVE_SMS, Manifest.permission.SEND_SMS)
    fun granted(ctx: Context, key: String) = ctx.checkSelfPermission(key) == PackageManager.PERMISSION_GRANTED
    fun owns(ctx: Context) = Sms.getDefaultSmsPackage(ctx) == ctx.packageName
    fun ready(ctx: Context) = owns(ctx) && permissions.all { granted(ctx, it) }
    fun subscriptions(ctx: Context): List<Map<String, Int>>? {
        if (!granted(ctx, Manifest.permission.READ_PHONE_STATE)) return null
        return try {
            ctx.getSystemService(SubscriptionManager::class.java)?.activeSubscriptionInfoList?.map {
                mapOf("id" to it.subscriptionId, "slot" to (it.simSlotIndex + 1))
            }
        } catch (_: RuntimeException) { null }
    }

    // A warning survives disabled notifications and process death. Never retain
    // an MMS location, payload, sender or message text in the warning store.
    fun warnings(ctx: Context) = ctx.getSharedPreferences("sms-warnings", Context.MODE_PRIVATE)

    fun warn(ctx: Context, kind: String) {
        val prefs = warnings(ctx)
        val stamp = maxOf(System.currentTimeMillis(), prefs.getLong(kind, 0) + 1)
        prefs.edit().putLong(kind, stamp).commit()
    }

    fun acknowledge(ctx: Context, kind: String, stamp: Long) {
        require(kind == "mms" || kind == "lostSms")
        check(ready(ctx))
        val prefs = warnings(ctx)
        if (stamp > 0 && prefs.getLong(kind, 0) == stamp) {
            check(prefs.edit().remove(kind).commit())
        }
    }

    fun status(ctx: Context): Map<String, Any> {
        val role = owns(ctx)
        val active = if (role) subscriptions(ctx) else null
        val defaultId = if (role) SubscriptionManager.getDefaultSmsSubscriptionId() else -1
        return mapOf(
            "available" to ctx.packageManager.hasSystemFeature(PackageManager.FEATURE_TELEPHONY),
            "role" to role, "ready" to ready(ctx),
            "mmsReceive" to (role && granted(ctx, Manifest.permission.RECEIVE_MMS)),
            "warnings" to if (ready(ctx)) warnings(ctx).all else emptyMap<String, Long>(),
            "filter" to (role && SmsFolders.snapshot(ctx).filter),
            "contacts" to (role && SmsContacts.allowed(ctx)),
            "channels" to (Build.VERSION.SDK_INT >= 26),
            "pins" to if (role) SmsFolders.snapshot(ctx).pins.toList() else emptyList<Long>(),
            "phone" to granted(ctx, Manifest.permission.READ_PHONE_STATE),
            "defaultId" to defaultId,
            "sims" to (active ?: if (defaultId >= 0) listOf(mapOf("id" to defaultId, "slot" to 0)) else emptyList())
        )
    }

    // Fetch the latest eligible row for each pin independently of ordinary
    // pagination, including quiet threads outside the newest 60 messages.
    fun pinned(ctx: Context, query: String): List<Map<String, Any>> {
        check(ready(ctx))
        return SmsFolders.snapshot(ctx).pins.mapNotNull { thread ->
            rows(ctx, thread, 0, "inbox", query, 1).firstOrNull()
        }.sortedByDescending { it["id"] as Long }
    }

    fun rows(ctx: Context, thread: Long, before: Long, folder: String, query: String,
             limit: Int = SmsRules.PAGE): List<Map<String, Any>> {
        check(ready(ctx))
        require(folder in SmsFolders.folders)
        val rules = SmsFolders.snapshot(ctx)
        val where = mutableListOf("type IN (1,2,4,5,6)")
        val args = mutableListOf<String>()
        if (thread > 0) { where.add("thread_id = ?"); args.add(thread.toString()) }
        if (before > 0) { where.add("_id < ?"); args.add(before.toString()) }
        val out = ArrayList<Map<String, Any>>()
        val columns = arrayOf("_id", "thread_id", "address", "body", "date", "type", "read", "sub_id", "status", "creator")
        val cursor = ctx.contentResolver.query(Sms.CONTENT_URI, columns, where.joinToString(" AND "),
            args.toTypedArray(), "_id DESC") ?: error("provider")
        cursor.use {
            while (out.size < limit && it.moveToNext()) {
                val address = it.getString(2).orEmpty()
                val body = it.getString(3).orEmpty()
                if (!SmsFolders.matches(query, address, body)) continue
                if (rules.folder(it.getLong(1), address, body, it.getInt(5) == 1) != folder) continue
                out.add(mapOf(
                    "rule" to rules.rule(address), "muted" to rules.muted(address),
                    "id" to it.getLong(0), "thread" to it.getLong(1),
                    "address" to address, "body" to body,
                    "date" to it.getLong(4), "type" to it.getInt(5),
                    "read" to (it.getInt(6) != 0), "sim" to it.getInt(7),
                    "status" to if (!it.isNull(8) && it.getString(9) == ctx.packageName)
                        it.getInt(8) else Sms.STATUS_NONE
                ))
            }
        }
        check(ready(ctx))
        return out
    }

    fun read(ctx: Context, thread: Long, through: Long, ids: List<Number>) {
        check(ready(ctx) && thread > 0 && through > 0)
        for (page in ids.map { it.toLong() }.filter { it in 1..through }.distinct().chunked(100)) {
            val slots = page.joinToString(",") { "?" }
            ctx.contentResolver.update(Sms.CONTENT_URI, ContentValues().apply { put("read", 1); put("seen", 1) },
                "thread_id = ? AND type = 1 AND read = 0 AND _id IN ($slots)",
                (listOf(thread) + page).map { it.toString() }.toTypedArray())
        }
    }

    fun receive(ctx: Context, sender: String, body: String, sentAt: Long, sub: Int, fingerprint: String) {
        check(owns(ctx))
        val prefs = ctx.getSharedPreferences("sms-recent", Context.MODE_PRIVATE)
        val now = System.currentTimeMillis()
        if (now - prefs.getLong(fingerprint, 0) in 0..300000L) return
        val values = ContentValues().apply {
            put("address", sender)
            put("body", body)
            put("date", now)
            put("date_sent", sentAt)
            put("read", 0)
            put("seen", 0)
            if (sub >= 0) put("sub_id", sub)
        }
        checkNotNull(ctx.contentResolver.insert(Sms.Inbox.CONTENT_URI, values))
        val edit = prefs.edit()
        prefs.all.entries.sortedByDescending { it.value as Long }.forEachIndexed { index, e ->
            if (index >= 127 || now - (e.value as Long) > 300000) edit.remove(e.key)
        }
        edit.putLong(fingerprint, now).commit()
        if (SmsFolders.snapshot(ctx).alerts(sender, body)) {
            val suffix = SimInput.number(sender)?.takeIf { it.length >= 7 }?.takeLast(4)
            SmsNotice.show(ctx, if (suffix == null) "SMS" else "SMS · ••••$suffix",
                ctx.getString(R.string.new_message), sender = sender)
        }
    }

    internal fun manager(ctx: Context, sub: Int): SmsManager {
        check(ready(ctx))
        val active = subscriptions(ctx)?.mapNotNull { it["id"] }
        require(SmsRules.allowedSim(sub, active, SubscriptionManager.getDefaultSmsSubscriptionId()))
        return if (Build.VERSION.SDK_INT >= 31) {
            checkNotNull(ctx.getSystemService(SmsManager::class.java)).createForSubscriptionId(sub)
        } else SmsManager.getSmsManagerForSubscriptionId(sub)
    }

    fun segments(ctx: Context, sub: Int, body: String): Int {
        require(SmsRules.validText(body))
        return manager(ctx, sub).divideMessage(body).size
    }

    // Only the explicit confirmation in the SMS screen calls this method.
    // Store a single row in Android's provider regardless of segment count.
    fun send(ctx: Context, address: String, body: String, sub: Int, expected: Int, report: Boolean): Long {
        val number = requireNotNull(SimInput.number(address))
        require(SmsRules.validText(body))
        val sms = manager(ctx, sub)
        val parts = sms.divideMessage(body)
        require(parts.isNotEmpty() && parts.size == expected)
        val created = System.currentTimeMillis()
        val values = ContentValues().apply {
            put("address", number); put("body", body); put("sub_id", sub)
            put("date", created); put("read", 1); put("seen", 1)
            put("status", if (report) Sms.STATUS_PENDING else Sms.STATUS_NONE)
            put("type", Sms.MESSAGE_TYPE_OUTBOX)
        }
        val uri = checkNotNull(ctx.contentResolver.insert(Sms.Outbox.CONTENT_URI, values))
        val id = ContentUris.parseId(uri)
        val token = UUID.randomUUID().toString()
        val prefs = ctx.getSharedPreferences("sms-results", Context.MODE_PRIVATE)
        try {
            val callbacks = ArrayList<PendingIntent>()
            for (i in parts.indices) {
                val intent = Intent(ctx, SmsResultReceiver::class.java)
                    .setData(Uri.parse("messenger-result://sent/$id/$token/$i"))
                callbacks.add(PendingIntent.getBroadcast(ctx, 0, intent,
                    PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_ONE_SHOT))
            }
            val key = "$id/$token"
            val reports = if (report) SmsReports.callbacks(ctx, key, parts.size) else null
            val bits = "0".repeat(parts.size)
            val edit = prefs.edit().putString(key, bits)
            if (report) edit.putString("report:$key", "$created:$bits")
            for ((k, value) in prefs.all) {
                if (!k.startsWith("report:")) continue
                val date = (value as? String)?.substringBefore(':')?.toLongOrNull() ?: 0L
                if (!SmsReports.current(date, created)) edit.remove(k)
            }
            check(edit.commit())
            check(ready(ctx))
            if (parts.size == 1) sms.sendTextMessage(number, null, body, callbacks.first(), reports?.first())
            else sms.sendMultipartTextMessage(number, null, parts, callbacks, reports)
        } catch (e: RuntimeException) {
            prefs.edit().remove("$id/$token").remove("report:$id/$token").commit()
            finish(ctx, id, false)
            throw e
        }
        // A provider lookup failure after dispatch must never invite a duplicate send.
        return try {
            ctx.contentResolver.query(ContentUris.withAppendedId(Sms.CONTENT_URI, id),
                arrayOf("thread_id"), null, null, null)?.use { if (it.moveToFirst()) it.getLong(0) else 0L } ?: 0L
        } catch (_: RuntimeException) { 0L }
    }

    private fun finish(ctx: Context, id: Long, ok: Boolean) {
        if (!owns(ctx)) return
        val type = if (ok) Sms.MESSAGE_TYPE_SENT else Sms.MESSAGE_TYPE_FAILED
        ctx.contentResolver.update(Sms.CONTENT_URI, ContentValues().apply { put("type", type) },
            "_id = ? AND type = 4", arrayOf(id.toString()))
    }

    fun result(ctx: Context, data: Uri, ok: Boolean) {
        val path = data.pathSegments
        if (path.size != 3 || data.scheme != "messenger-result" || data.host != "sent") return
        val id = path[0].toLongOrNull() ?: return
        val key = "$id/${path[1]}"
        val prefs = ctx.getSharedPreferences("sms-results", Context.MODE_PRIVATE)
        val old = prefs.getString(key, null) ?: return
        val next = SmsRules.progress(old, path[2].toIntOrNull() ?: return, ok)
        if (next == old) return
        if ('0' in next) prefs.edit().putString(key, next).commit()
        else {
            finish(ctx, id, ok)
            val edit = prefs.edit().remove(key)
            if (!ok) edit.remove("report:$key")
            edit.commit()
        }
    }
}
