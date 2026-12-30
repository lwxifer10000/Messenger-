package io.github.nahida4479.ripplo.data

import android.database.sqlite.SQLiteException
import android.util.Base64
import androidx.test.platform.app.InstrumentationRegistry
import java.util.UUID
import org.junit.Assert.*
import org.junit.Test

class FileTransactionDeviceTest {
    @Test fun sqliteAbortRollsBackEveryFileRowAndHonorsExpectedRevisions() {
        val ctx = InstrumentationRegistry.getInstrumentation().targetContext
        val name = "test-intent-" + UUID.randomUUID().toString()
        val native = NativeStore(ctx, name)
        try {
            val db = native.writableDatabase
            val id = "1".repeat(32)
            val key = "xftp229/$id"
            val message = ByteArray(72) { 1 }
            val marker = ByteArray(32) { 2 }
            val next = ByteArray(96) { 3 }
            fun abort(store: String, action: () -> Unit) {
                db.execSQL("CREATE TRIGGER interrupt BEFORE INSERT ON rows WHEN NEW.store='$store' " +
                    "BEGIN SELECT RAISE(ABORT, 'interrupted'); END")
                try {
                    action()
                    fail("missing injected failure")
                } catch (_: SQLiteException) {
                    // The preceding statements of the same transaction must roll back.
                } finally {
                    db.execSQL("DROP TRIGGER interrupt")
                }
            }
            fun stage() = native.xftpIntent(id, "peer", message, marker, key, null, next, false)
            abort("kv") { stage() }
            assertEquals(0L, native.count())
            assertTrue(stage())
            assertEquals(3L, native.count())
            assertFalse(stage())
            assertTrue(native.xftpIntent(id, "peer", message, marker, key, null, next, true))
            assertEquals(0L, native.count())

            native.put("messages", id, "peer", message)
            fun insert() = native.restoreMissingBlob("b", marker, id, "peer", message, next)
            abort("messages") { insert() }
            assertFalse(native.has("blobs", "b"))
            assertEquals(Base64.encodeToString(message, Base64.NO_WRAP), native.get("messages", id))
            assertFalse(native.restoreMissingBlob("b", marker, id, "peer", next, message))
            assertTrue(insert())
            assertEquals(Base64.encodeToString(next, Base64.NO_WRAP), native.get("messages", id))
            assertFalse(native.restoreMissingBlob("b", next, id, "peer", next, null))
            assertEquals(Base64.encodeToString(marker, Base64.NO_WRAP), native.get("blobs", "b"))
        } finally {
            native.close()
            ctx.deleteDatabase(name)
        }
    }
}
