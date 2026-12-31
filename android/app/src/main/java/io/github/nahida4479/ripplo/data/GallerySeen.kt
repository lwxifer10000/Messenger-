package io.github.nahida4479.ripplo.data

import android.content.Context
import android.database.sqlite.SQLiteDatabase
import java.io.File
import java.security.SecureRandom
import javax.crypto.Mac
import javax.crypto.spec.SecretKeySpec

/** Per-scan overflow for exact duplicate accounting. Store only opaque tags
 * under a fresh, memory-only key. No gallery names or IDs reach the file.
 * This database is independent of messages and backup/restore transactions. */
internal class GallerySeen(ctx: Context) : AutoCloseable {
    private val mac = Mac.getInstance("HmacSHA256").apply {
        init(SecretKeySpec(ByteArray(32).also { SecureRandom().nextBytes(it) }, "HmacSHA256"))
    }
    private val path = allocate(ctx)
    private val db = try {
        SQLiteDatabase.openOrCreateDatabase(path, null)
    } catch (e: Exception) {
        release(path)
        throw e
    }

    init {
        try {
            // Keep the scratch page cache small, even for long histories.
            db.execSQL("PRAGMA cache_size=-512")
            db.execSQL("CREATE TABLE seen (tag BLOB PRIMARY KEY NOT NULL)")
        } catch (e: Exception) {
            close()
            throw e
        }
    }

    fun mark(ids: List<String>): List<Boolean> {
        require(ids.size in 1..192)
        db.beginTransaction()
        try {
            val result = db.compileStatement("INSERT OR IGNORE INTO seen(tag) VALUES(?)").use { insert ->
                ids.map { id ->
                    insert.bindBlob(1, mac.doFinal(id.toByteArray(Charsets.UTF_8)))
                    insert.executeInsert() == -1L
                }
            }
            db.setTransactionSuccessful()
            return result
        } finally {
            db.endTransaction()
        }
    }

    override fun close() {
        try { db.close() } finally { release(path) }
    }

    companion object {
        private val live = mutableSetOf<File>()

        @Synchronized private fun allocate(ctx: Context): File {
            val dir = File(ctx.cacheDir, "gallery-scans").apply { mkdirs() }
            // After a process death there is no key to reuse a previous set.
            dir.listFiles()?.filter { it.name.endsWith(".db") && it !in live }
                ?.forEach { SQLiteDatabase.deleteDatabase(it) }
            return File.createTempFile("seen-", ".db", dir).also { live.add(it) }
        }

        @Synchronized private fun release(path: File) {
            live.remove(path)
            SQLiteDatabase.deleteDatabase(path)
        }
    }
}
