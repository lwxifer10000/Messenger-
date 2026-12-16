package io.github.nahida4479.ripplo.sms

import android.app.Activity
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.database.sqlite.SQLiteDatabase
import android.graphics.BitmapFactory
import android.net.Uri
import android.os.Build
import android.provider.Telephony.Sms
import android.telephony.SmsManager
import androidx.core.content.FileProvider
import io.github.nahida4479.ripplo.bridge.SimInput
import java.io.File
import java.security.MessageDigest
import java.util.UUID

/** Serialized on SmsStore.io. Data lives in private, non-backed-up storage.
 * Only one random cache file per transaction is shared with Android telephony. */
internal object MmsStore {
    private const val TIMEOUT = 15 * 60 * 1000L
    private fun cache(ctx: Context, token: String): File {
        require(UUID.fromString(token).toString() == token)
        return File(ctx.cacheDir, "mms-$token.pdu")
    }
    private fun changed(ctx: Context) {
        SmsStore.warnings(ctx).edit().putLong("mmsChanged", System.nanoTime()).apply()
    }
    private fun db(ctx: Context): SQLiteDatabase {
        val db = SQLiteDatabase.openOrCreateDatabase(File(ctx.noBackupFilesDir, "mms.db"), null)
        db.setForeignKeyConstraintsEnabled(true)
        db.execSQL("""CREATE TABLE IF NOT EXISTS messages (
            id TEXT PRIMARY KEY, address TEXT NOT NULL, sim INTEGER NOT NULL,
            date INTEGER NOT NULL, size INTEGER NOT NULL, state TEXT NOT NULL,
            body TEXT DEFAULT '', photo BLOB, location TEXT, expires INTEGER DEFAULT 0,
            token TEXT UNIQUE, started INTEGER, partial INTEGER DEFAULT 0)""")
        // The first photo stays in messages.photo so 0.66.7 needs no data migration.
        db.execSQL("""CREATE TABLE IF NOT EXISTS extra_photos (
            message TEXT NOT NULL REFERENCES messages(id) ON DELETE CASCADE,
            position INTEGER NOT NULL CHECK(position > 0), photo BLOB NOT NULL,
            PRIMARY KEY(message, position))""")
        return db
    }

    private inline fun SQLiteDatabase.atomic(block: () -> Unit) {
        beginTransaction()
        try {
            block()
            setTransactionSuccessful()
        } finally { endTransaction() }
    }

    private fun SQLiteDatabase.storeExtras(id: String, images: List<ByteArray>) {
        for (i in 1 until images.size) {
            insertOrThrow("extra_photos", null, ContentValues().apply {
                put("message", id); put("position", i); put("photo", images[i])
            })
        }
    }
    private fun limit(manager: SmsManager): Int {
        val config = manager.carrierConfigValues
        if (!config.getBoolean(SmsManager.MMS_CONFIG_MMS_ENABLED, true)) return 0
        return config.getInt(SmsManager.MMS_CONFIG_MAX_MESSAGE_SIZE, 300 * 1024).coerceIn(0, MmsPdu.MAX)
    }
    fun limit(ctx: Context, sim: Int) = limit(SmsStore.manager(ctx, sim))

    private fun validImage(bytes: ByteArray): Boolean {
        if (bytes.size !in 4..MmsPdu.MAX) return false
        val options = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, options)
        return options.outMimeType in setOf("image/jpeg", "image/png") &&
            options.outWidth in 1..4096 && options.outHeight in 1..4096 &&
            options.outWidth * options.outHeight <= 8_000_000
    }

    fun notice(ctx: Context, sub: Int, bytes: ByteArray) {
        if (bytes.size >= 2 && bytes[0].toInt() == -116 && (bytes[1].toInt() and 255) in 0x86..0x88) return
        val now = System.currentTimeMillis()
        val n = MmsPdu.notice(bytes, now)
        val hash = MessageDigest.getInstance("SHA-256").digest("$sub|${n.url}".toByteArray())
        val id = java.math.BigInteger(1, hash).toString(16)
        db(ctx).use { db ->
            if (db.rawQuery("SELECT 1 FROM messages WHERE id=?", arrayOf(id)).use { it.moveToFirst() }) return
            db.insertOrThrow("messages", null, ContentValues().apply {
                put("id", id); put("date", now); put("sim", sub); put("state", "waiting")
                put("address", n.sender); put("size", n.size); put("location", n.url); put("expires", n.expires)
            })
        }
        changed(ctx)
        if (SmsFolders.snapshot(ctx).alerts(n.sender, "")) {
            SmsNotice.show(ctx, "MMS", SmsNotice.text(ctx,
                "Deschide SMS → MMS pentru a alege dacă descarci mesajul.",
                "Open SMS → MMS to review the download."), id = 4164)
        }
    }

    fun list(ctx: Context, count: Int): List<Map<String, Any>> {
        check(SmsStore.ready(ctx))
        val now = System.currentTimeMillis()
        val rows = mutableListOf<Map<String, Any>>()
        db(ctx).use { db ->
            db.rawQuery("SELECT token FROM messages WHERE token IS NOT NULL AND started < ?",
                arrayOf((now - TIMEOUT).toString())).use { c ->
                val stale = mutableListOf<String>()
                while (c.moveToNext()) stale.add(c.getString(0))
                for (token in stale) {
                    fail(db, token)
                    cache(ctx, token).delete()
                }
            }
            db.execSQL("""UPDATE messages SET state='expired', location=NULL
                WHERE token IS NULL AND location IS NOT NULL AND expires<=?""", arrayOf(now))
            db.rawQuery("""SELECT id,address,sim,date,size,state,body,photo IS NOT NULL,
                location,expires,partial,
                (SELECT COUNT(*) FROM extra_photos p WHERE p.message=messages.id)
                FROM messages ORDER BY date DESC,rowid DESC LIMIT ?""",
                arrayOf(count.coerceIn(1, 1000).toString())).use { c ->
                while (c.moveToNext()) rows.add(mapOf(
                    "id" to c.getString(0), "address" to c.getString(1), "sim" to c.getInt(2),
                    "date" to c.getLong(3), "size" to c.getLong(4), "state" to c.getString(5),
                    "body" to c.getString(6), "photos" to (c.getInt(7) + c.getInt(11)),
                    "host" to if (c.isNull(8)) "" else MmsPdu.host(c.getString(8)),
                    "expires" to c.getLong(9), "partial" to (c.getInt(10) != 0)
                ))
            }
        }
        check(SmsStore.ready(ctx))
        return rows
    }

    fun photo(ctx: Context, id: String, index: Int): ByteArray {
        require(index in 0 until MmsPdu.MAX_PARTS)
        check(SmsStore.ready(ctx))
        return db(ctx).use { db ->
            val cursor = if (index == 0) db.rawQuery("SELECT photo FROM messages WHERE id=?", arrayOf(id))
                else db.rawQuery("SELECT photo FROM extra_photos WHERE message=? AND position=?",
                    arrayOf(id, index.toString()))
            cursor.use {
                check(it.moveToFirst() && !it.isNull(0) && SmsStore.ready(ctx))
                it.getBlob(0)
            }
        }
    }

    fun remove(ctx: Context, id: String) {
        check(SmsStore.ready(ctx))
        db(ctx).use { check(it.delete("messages", "id=? AND token IS NULL", arrayOf(id)) == 1) }
        changed(ctx)
    }

    fun send(ctx: Context, address: String, body: String, sim: Int, images: List<ByteArray>) {
        val manager = SmsStore.manager(ctx, sim)
        val token = UUID.randomUUID().toString()
        val number = requireNotNull(SimInput.number(address))
        val pdu = MmsPdu.send(number, body, images, token, limit(manager))
        require(images.all(::validImage))
        db(ctx).use { db ->
            val now = System.currentTimeMillis()
            db.atomic {
                db.insertOrThrow("messages", null, ContentValues().apply {
                    put("id", token); put("token", token); put("address", number); put("sim", sim)
                    put("date", now); put("started", now); put("state", "sending")
                    put("size", pdu.size); put("body", body); put("photo", images.first())
                })
                db.storeExtras(token, images)
            }
            transfer(ctx, db, token, manager, null, pdu)
        }
    }

    fun download(ctx: Context, id: String, sim: Int) {
        val manager = SmsStore.manager(ctx, sim)
        val max = limit(manager)
        check(max > 0)
        val token = UUID.randomUUID().toString()
        db(ctx).use { db ->
            val now = System.currentTimeMillis()
            val location = db.rawQuery("""SELECT location,size,expires FROM messages
                WHERE id=? AND sim=? AND state IN ('waiting','retry')""",
                arrayOf(id, sim.toString())).use {
                check(it.moveToFirst() && it.getLong(1) in 0..max.toLong() && it.getLong(2) > now)
                it.getString(0).also { url -> MmsPdu.host(url) }
            }
            check(db.update("messages", ContentValues().apply {
                put("state", "downloading"); put("token", token); put("started", now)
            }, "id=? AND token IS NULL", arrayOf(id)) == 1)
            transfer(ctx, db, token, manager, location, null)
        }
    }

    private fun transfer(ctx: Context, db: SQLiteDatabase, token: String, manager: SmsManager,
                         location: String?, pdu: ByteArray?) {
        val file = cache(ctx, token)
        try {
            check(file.createNewFile() && SmsStore.ready(ctx))
            if (pdu != null) file.writeBytes(pdu)
            val uri = FileProvider.getUriForFile(ctx, ctx.packageName + ".fileprovider", file)
            // Telephony fills in M-Send.conf. Component and operation ID are already fixed.
            val callback = Intent(ctx, MmsResultReceiver::class.java).setData(Uri.parse("messenger://mms/$token"))
            val flags = PendingIntent.FLAG_ONE_SHOT or if (Build.VERSION.SDK_INT >= 31) PendingIntent.FLAG_MUTABLE else 0
            val result = PendingIntent.getBroadcast(ctx, 0, callback, flags)
            if (location == null) manager.sendMultimediaMessage(ctx, uri, null, null, result)
            else manager.downloadMultimediaMessage(ctx, location, uri, null, result)
        } catch (e: Exception) {
            fail(db, token)
            file.delete()
            throw e
        } finally { changed(ctx) }
    }

    private fun fail(db: SQLiteDatabase, token: String) {
        db.execSQL("""UPDATE messages SET token=NULL,
            state=CASE WHEN location IS NULL THEN 'unknown' ELSE 'retry' END WHERE token=?""", arrayOf(token))
    }

    fun finish(ctx: Context, token: String, ok: Boolean, response: ByteArray?) {
        val file = cache(ctx, token)
        try {
            db(ctx).use { db ->
                val (id, incoming) = db.rawQuery("SELECT id,state FROM messages WHERE token=?", arrayOf(token)).use {
                    if (!it.moveToFirst()) return
                    it.getString(0) to (it.getString(1) == "downloading")
                }
                try {
                    check(ok && SmsStore.ready(ctx))
                    val values = ContentValues().apply { putNull("token") }
                    var images = emptyList<ByteArray>()
                    if (incoming) {
                        require(file.length() in 1..MmsPdu.MAX.toLong())
                        val bytes = file.readBytes()
                        val msg = MmsPdu.retrieve(bytes)
                        images = msg.photos.filter(::validImage)
                        check(images.isNotEmpty() || msg.body.isNotBlank())
                        values.put("state", "received")
                        if (msg.sender.isNotBlank()) values.put("address", msg.sender)
                        values.put("size", bytes.size)
                        values.put("body", msg.body)
                        values.put("partial", msg.partial || images.size != msg.photos.size)
                        values.put("photo", images.firstOrNull())
                        values.putNull("location")
                    } else {
                        values.put("state", when {
                            response == null -> "submitted"
                            MmsPdu.accepted(response, token) -> "accepted"
                            else -> "unknown"
                        })
                    }
                    db.atomic {
                        check(db.update("messages", values, "token=?", arrayOf(token)) == 1)
                        db.storeExtras(id, images)
                    }
                } catch (_: Exception) { fail(db, token) }
            }
        } finally { file.delete(); changed(ctx) }
    }
}

class MmsNoticeReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != Sms.Intents.WAP_PUSH_DELIVER_ACTION ||
            intent.type != "application/vnd.wap.mms-message" || !SmsStore.owns(context)) return
        val ctx = context.applicationContext
        val pending = goAsync()
        SmsStore.io.execute {
            try {
                val sim = intent.getIntExtra("android.telephony.extra.SUBSCRIPTION_INDEX",
                    intent.getIntExtra("subscription", -1))
                MmsStore.notice(ctx, sim, requireNotNull(intent.getByteArrayExtra("data")))
            } catch (_: Exception) {
                SmsStore.warn(ctx, "mms")
                SmsNotice.show(ctx, "MMS", SmsNotice.text(ctx,
                    "Nu am putut salva notificarea MMS.", "Could not save an MMS notification."), id = 4164)
            } finally { pending.finish() }
        }
    }
}

class MmsResultReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val token = intent.data?.lastPathSegment ?: return
        val ok = resultCode == Activity.RESULT_OK
        val ctx = context.applicationContext
        val pending = goAsync()
        SmsStore.io.execute {
            try { MmsStore.finish(ctx, token, ok, intent.getByteArrayExtra(SmsManager.EXTRA_MMS_DATA)) }
            catch (_: Exception) { /* Stale operations are reconciled on the next list. */ }
            finally { pending.finish() }
        }
    }
}
