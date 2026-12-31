package io.github.nahida4479.ripplo.data

import io.github.nahida4479.ripplo.mesh.Shared
import android.content.Context
import android.database.Cursor
import android.database.DatabaseUtils
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteOpenHelper
import android.util.Base64
import java.io.ByteArrayOutputStream

class NativeStore(ctx: Context, name: String) : SQLiteOpenHelper(ctx.applicationContext, name, null, 2) {
    private val privateIndex = PrivateIndex(Shared.metadataKey(ctx))

    companion object {
        private const val CHUNK = 262144
        private const val COLS = "key, length(value), substr(value, 1, $CHUNK), idx, meta"
        private const val INSERT = "INSERT OR REPLACE INTO rows (store, key, idx, value, meta) VALUES (?, ?, ?, ?, ?)"
    }

    fun interface RowSink {
        @Throws(Exception::class)
        fun row(store: String, key: String, idx: String?, value: ByteArray)
    }

    class Row internal constructor(val key: String, val value: String)

    init {
        setWriteAheadLoggingEnabled(true)
    }

    override fun onConfigure(db: SQLiteDatabase) {
        super.onConfigure(db)
        db.rawQuery("PRAGMA secure_delete=ON", null).use { it.moveToFirst() }
    }

    override fun onCreate(db: SQLiteDatabase) = createRows(db, "rows_idx")

    private fun createRows(db: SQLiteDatabase, index: String) {
        db.execSQL("CREATE TABLE rows (store TEXT NOT NULL, key TEXT NOT NULL, idx TEXT, value BLOB NOT NULL, meta BLOB NOT NULL, PRIMARY KEY (store, key))")
        db.execSQL("CREATE INDEX $index ON rows (store, idx)")
    }

    override fun onUpgrade(db: SQLiteDatabase, oldVersion: Int, newVersion: Int) {
        if (oldVersion >= 2) return
        // SQLiteOpenHelper wraps the whole migration in one transaction. Never
        // materialize the value column or mutate a still-open selection.
        db.execSQL("ALTER TABLE rows ADD COLUMN meta BLOB")
        var cursor = 0L
        while (true) {
            val batch = mutableListOf<Array<Any?>>()
            db.rawQuery("SELECT rowid,store,key,idx FROM rows WHERE rowid > ? ORDER BY rowid LIMIT 256",
                arrayOf(cursor.toString())).use { c ->
                while (c.moveToNext()) {
                    cursor = c.getLong(0)
                    val store = c.getString(1)
                    val key = c.getString(2)
                    val idx = c.getString(3)
                    val id = privateIndex.key(store, key)
                    val group = privateIndex.index(store, idx)
                    batch.add(arrayOf(id, group, privateIndex.seal(store, id, group, key, idx), cursor))
                }
            }
            if (batch.isEmpty()) break
            for (args in batch) db.execSQL("UPDATE rows SET key=?, idx=?, meta=? WHERE rowid=?", args)
        }
    }

    override fun onOpen(db: SQLiteDatabase) {
        super.onOpen(db)
        // Never interpret an unavailable/wrong wrapping key as an empty profile.
        // The candidate may itself be unreadable. On cold start validate
        // the recoverable history before opening a provisional table.
        val source = if (DatabaseUtils.longForQuery(db,
                "SELECT count(*) FROM sqlite_master WHERE type='table' AND name='previous_rows'", null) == 1L)
            "previous_rows" else "rows"
        db.rawQuery("SELECT store,key,idx,meta FROM $source LIMIT 1", null).use { c ->
            if (c.moveToFirst()) privateIndex.open(c.getString(0), c.getString(1), c.getString(2), c.getBlob(3))
        }
    }

    private fun write(db: SQLiteDatabase, store: String, key: String, idx: String?, value: ByteArray) {
        val id = privateIndex.key(store, key)
        val group = privateIndex.index(store, idx)
        db.execSQL(INSERT, arrayOf(store, id, group, value, privateIndex.seal(store, id, group, key, idx)))
    }

    fun put(store: String, key: String, idx: String?, value: ByteArray) {
        write(writableDatabase, store, key, idx, value)
    }

    // Compare the reviewed encrypted revision inside the writer transaction.
    // Bind bytes directly in SQLite, without a CursorWindow or a plaintext key.
    private fun matches(db: SQLiteDatabase, store: String, key: String, idx: String?,
                        expected: ByteArray?): Boolean {
        val lookup = privateIndex.key(store, key)
        if (expected == null) return DatabaseUtils.longForQuery(db,
            "SELECT count(*) FROM rows WHERE store=? AND key=?", arrayOf(store, lookup)) == 0L
        db.compileStatement("SELECT count(*) FROM rows WHERE store=? AND key=? AND idx IS ? AND value=?").use { s ->
            s.bindString(1, store)
            s.bindString(2, lookup)
            val group = privateIndex.index(store, idx)
            if (group == null) s.bindNull(3) else s.bindString(3, group)
            s.bindBlob(4, expected)
            return s.simpleQueryForLong() == 1L
        }
    }

    internal class RecoveryRow(val key: String, val sealed: ByteArray, val id: String,
                               val peer: String, val expected: ByteArray, val updated: ByteArray?)

    internal fun restoreMissingBlob(key: String, sealed: ByteArray, id: String, peer: String,
                                    expected: ByteArray, updated: ByteArray?): Boolean =
        restoreMissingBlobs(listOf(RecoveryRow(key, sealed, id, peer, expected, updated)))

    /** Check every target before the first insert. Cancellation, a stale
     * revision, a racing download or a disk failure cannot split the batch. */
    internal fun restoreMissingBlobs(rows: List<RecoveryRow>): Boolean {
        require(rows.size in 1..BackupInspection.MAX_FILES)
        require(rows.map { it.id }.toSet().size == rows.size &&
            rows.map { it.key }.toSet().size == rows.size)
        var remaining = BackupInspection.MAX_BYTES
        for (row in rows) {
            require(row.key.isNotBlank() && row.sealed.size in 29..(remaining + 28))
            require(row.id.isNotBlank() && row.peer.isNotBlank() && row.expected.size >= 29 &&
                (row.updated == null || row.updated.size >= 29))
            remaining -= row.sealed.size - 28
        }
        var inserted = false
        transaction { db ->
            for (row in rows) {
                val id = row.id
                if (!matches(db, "messages", id, row.peer, row.expected) ||
                    !matches(db, "blobs", row.key, null, null) ||
                    !matches(db, "transfers", "send/$id", null, null) ||
                    !matches(db, "transfers", "xf219/$id", null, null) ||
                    !matches(db, "kv", "outbox/$id", null, null)) return@transaction
            }
            for (row in rows) {
                write(db, "blobs", row.key, null, row.sealed)
                if (row.updated != null) write(db, "messages", row.id, row.peer, row.updated)
            }
            inserted = true
        }
        return inserted
    }

    /** The SDK lookup, encrypted message and series checkpoint must survive together. */
    internal fun xftpIntent(id: String, peer: String, message: ByteArray,
                            marker: ByteArray, key: String, previous: ByteArray?,
                            next: ByteArray, undo: Boolean): Boolean {
        require(id.matches(Regex("[a-f0-9]{32}")) && peer.isNotBlank() &&
            key.matches(Regex("xftp229/[a-f0-9]{32}")))
        require(message.size in 29..65536 && marker.size in 29..128 &&
            next.size in 29..4096 && (previous == null || previous.size in 29..4096))
        val transfer = "xf219/$id"
        var committed = false
        transaction { db ->
            if (!matches(db, "messages", id, peer, if (undo) message else null) ||
                !matches(db, "transfers", transfer, null, if (undo) marker else null) ||
                !matches(db, "kv", key, null, if (undo) next else previous)) return@transaction
            if (undo) {
                fun remove(store: String, name: String) {
                    check(db.delete("rows", "store=? AND key=?",
                        arrayOf(store, privateIndex.key(store, name))) == 1)
                }
                remove("messages", id)
                remove("transfers", transfer)
                if (previous == null) remove("kv", key)
                else write(db, "kv", key, null, previous)
            } else {
                write(db, "messages", id, peer, message)
                write(db, "transfers", transfer, null, marker)
                write(db, "kv", key, null, next)
            }
            committed = true
        }
        return committed
    }

    fun putMany(rows: List<Array<String?>>): Int {
        val db = writableDatabase
        db.beginTransaction()
        try {
            for (r in rows) write(db, r[0]!!, r[1]!!, r[2], Base64.decode(r[3]!!, Base64.NO_WRAP))
            db.setTransactionSuccessful()
        } finally {
            db.endTransaction()
        }
        return rows.size
    }

    fun del(store: String, key: String) {
        writableDatabase.execSQL("DELETE FROM rows WHERE store = ? AND key = ?", arrayOf(store, privateIndex.key(store, key)))
    }

    private fun value(db: SQLiteDatabase, store: String, key: String, c: Cursor): ByteArray {
        val len = c.getLong(1)
        val first = c.getBlob(2)
        if (len <= CHUNK) return first ?: ByteArray(0)
        val out = ByteArrayOutputStream(minOf(len, (Int.MAX_VALUE - 8).toLong()).toInt())
        out.write(first, 0, first.size)
        var off = first.size.toLong()
        while (off < len) {
            db.rawQuery(
                "SELECT substr(value, ?, ?) FROM rows WHERE store = ? AND key = ?",
                arrayOf((off + 1).toString(), CHUNK.toString(), store, key)
            ).use { p ->
                if (!p.moveToFirst()) throw IllegalStateException("storage")
                val b = p.getBlob(0)
                check(b.isNotEmpty() && b.size <= len - off) { "storage" }
                out.write(b, 0, b.size)
                off += b.size
            }
        }
        return out.toByteArray()
    }

    private fun text(b: ByteArray): String = Base64.encodeToString(b, Base64.NO_WRAP)

    // Duplicates and pending chunks only need a presence check. Never transfer
    // an entire attachment into a CursorWindow or over the Flutter channel.
    fun has(store: String, key: String): Boolean =
        readableDatabase.rawQuery("SELECT 1 FROM rows WHERE store = ? AND key = ? LIMIT 1",
            arrayOf(store, privateIndex.key(store, key))).use { it.moveToFirst() }

    internal fun alertTag(chat: String) = privateIndex.alertTag(chat)

    fun get(store: String, key: String, galleryHeader: Boolean = false): String? {
        val db = readableDatabase
        return db.rawQuery("SELECT $COLS FROM rows WHERE store = ? AND key = ?", arrayOf(store, privateIndex.key(store, key))).use { c ->
            if (!c.moveToFirst()) null
            else if (galleryHeader && c.getLong(1) > 131072) null
            else text(value(db, store, c.getString(0), c))
        }
    }

    // Used only on a finished staging database. Do not materialize all
    // message bodies or move full file contents through a CursorWindow.
    internal fun inspectStagedRows(sink: RowSink) {
        val db = readableDatabase
        for (store in listOf("chats", "messages")) {
            db.rawQuery("SELECT $COLS FROM rows WHERE store = ?", arrayOf(store)).use { c ->
                while (c.moveToNext()) {
                    val id = c.getString(0)
                    val (key, idx) = privateIndex.open(store, id, c.getString(3), c.getBlob(4))
                    sink.row(store, key, idx, value(db, store, id, c))
                }
            }
        }
    }

    internal fun stagedBlobSize(key: String): Long? =
        readableDatabase.rawQuery("SELECT length(value) FROM rows WHERE store='blobs' AND key=?",
            arrayOf(privateIndex.key("blobs", key))).use { c ->
            // stage() authenticated every value. V1 uses a 12-byte nonce and 16-byte tag.
            if (c.moveToFirst()) c.getLong(0) - 12L - 16L else null
        }

    fun keys(store: String, prefix: String?): List<String> {
        val out = ArrayList<String>()
        val db = readableDatabase
        db.rawQuery("SELECT key,idx,meta FROM rows WHERE store = ?", arrayOf(store)).use { c ->
            while (c.moveToNext()) {
                val key = privateIndex.open(store, c.getString(0), c.getString(1), c.getBlob(2)).first
                if (prefix.isNullOrEmpty() || key.startsWith("$prefix/")) out.add(key)
            }
        }
        out.sort()
        return out
    }

    fun all(store: String): List<Row> = query("store = ?", arrayOf(store), store)

    fun byIdx(store: String, idx: String): List<Row> = query("store = ? AND idx = ?", arrayOf(store, privateIndex.index(store, idx)!!), store)

    // A hit requires the exact sealed revision, including the message body,
    // not just a timestamp, nonce or rowid. Never move message contents over
    // the bridge for an unchanged page. An oversized row gets the normal
    // chunked history read instead of exceeding the CursorWindow.
    internal fun fileVersions(peer: String, ids: List<String>): List<String> {
        require(ids.size in 1..64)
        val store = "messages"
        val keys = ids.map { privateIndex.key(store, it) }
        val slots = keys.joinToString(",") { "?" }
        val group = privateIndex.index(store, peer)!!
        val versions = HashMap<String, String>()
        val sha = java.security.MessageDigest.getInstance("SHA-256")
        readableDatabase.rawQuery(
            "SELECT key, value FROM rows WHERE store=? AND idx=? AND key IN ($slots) AND length(value) <= $CHUNK",
            (listOf(store, group) + keys).toTypedArray()
        ).use { cursor ->
            while (cursor.moveToNext()) {
                versions[cursor.getString(0)] = text(sha.digest(cursor.getBlob(1)))
            }
        }
        return keys.map { versions[it].orEmpty() }
    }

    // A replacement may change rowid, but the blinded primary key of a
    // message is stable. Resume strictly after it, without holding a cursor
    // or a transaction across Flutter calls.
    fun messagePage(idx: String?, after: String?): Pair<List<Row>, String?> {
        val store = "messages"
        val db = readableDatabase
        val rows = ArrayList<Row>()
        val page = HistoryPage(after)
        // The ownership scan includes every message, even hidden or orphaned
        // conversations. It uses the same bounded cursor as one-chat history.
        val filter = if (idx == null) "store = ?" else "store = ? AND idx = ?"
        val args = if (idx == null) arrayOf(store, after.orEmpty())
            else arrayOf(store, privateIndex.index(store, idx)!!, after.orEmpty())
        db.rawQuery(
            "SELECT $COLS FROM rows WHERE $filter AND key > ? ORDER BY key LIMIT ${HistoryPage.LIMIT + 1}",
            args
        ).use { c ->
            while (c.moveToNext()) {
                val id = c.getString(0)
                if (!page.add(id, c.getLong(1))) return rows to page.last
                val key = privateIndex.open(store, id, c.getString(3), c.getBlob(4)).first
                rows.add(Row(key, text(value(db, store, id, c))))
            }
        }
        return rows to null
    }

    private fun query(where: String, args: Array<String>, store: String): List<Row> {
        val out = ArrayList<Row>()
        val db = readableDatabase
        db.rawQuery("SELECT $COLS FROM rows WHERE $where", args).use { c ->
            while (c.moveToNext()) {
                val id = c.getString(0)
                val key = privateIndex.open(store, id, c.getString(3), c.getBlob(4)).first
                out.add(Row(key, text(value(db, store, id, c))))
            }
            out.sortBy { it.key }
        }
        return out
    }

    fun count(): Long = DatabaseUtils.queryNumEntries(readableDatabase, "rows")

    @Throws(Exception::class)
    fun forEachRow(backup: Boolean = false, sink: RowSink) {
        val db = readableDatabase
        // A CursorWindow refill or a second substr() must see the same
        // snapshot. WAL permits concurrent writers on API 35+. On older
        // versions the bridge spools locally, away from slow SAF providers.
        if (android.os.Build.VERSION.SDK_INT >= 35) db.beginTransactionReadOnly()
        else db.beginTransactionNonExclusive()
        try {
            // Process chats and messages before related blobs in the same snapshot.
            val ranges = if (backup) listOf("WHERE store='chats'", "WHERE store='messages'",
                "WHERE store NOT IN ('chats','messages','gallery231')") else listOf("")
            for (range in ranges) db.rawQuery("SELECT $COLS, store FROM rows $range ORDER BY store, key", null).use { c ->
                while (c.moveToNext()) {
                    val store = c.getString(5)
                    val id = c.getString(0)
                    val (key, idx) = privateIndex.open(store, id, c.getString(3), c.getBlob(4))
                    sink.row(store, key, idx, value(db, store, id, c))
                }
            }
            db.setTransactionSuccessful()
        } finally {
            db.endTransaction()
        }
    }

    internal data class Restore(val token: String, val key: String, val backup: String, val accepted: Boolean)

    internal fun pendingRestore(): Restore? {
        val db = readableDatabase
        if (DatabaseUtils.longForQuery(db, "SELECT count(*) FROM sqlite_master WHERE type='table' AND name='restore_state'", null) == 0L) return null
        return db.rawQuery("SELECT token,wrapped,backup,accepted FROM restore_state", null).use {
            check(it.moveToFirst())
            Restore(it.getString(0), it.getString(1), it.getString(2), it.getInt(3) == 1)
        }
    }

    private fun transaction(block: (SQLiteDatabase) -> Unit) {
        val db = writableDatabase
        db.beginTransaction()
        try {
            block(db)
            db.setTransactionSuccessful()
        } finally {
            db.endTransaction()
        }
    }

    // Rename instead of copying the previous history. The rows, private
    // indexes and both wrapped candidate keys share one SQLite decision.
    internal fun trialRestore(src: NativeStore, token: String, key: String, backup: String) = transaction { db ->
        db.execSQL("CREATE TABLE restore_state (token TEXT, wrapped TEXT, backup TEXT, accepted INTEGER)")
        db.execSQL("INSERT INTO restore_state VALUES (?,?,?,0)", arrayOf(token, key, backup))
        db.execSQL("ALTER TABLE rows RENAME TO previous_rows")
        // Preserve the original index too. Rollback must not need free
        // space to rebuild a large index when the device is almost full.
        val nextIndex = if (DatabaseUtils.longForQuery(db,
                "SELECT count(*) FROM sqlite_master WHERE type='index' AND name='rows_idx'", null) == 0L)
            "rows_idx" else "rows_alt_idx"
        createRows(db, nextIndex)
        src.forEachRow { s, k, i, v -> write(db, s, k, i, v) }
    }

    internal fun rollbackRestore() = transaction { db ->
        check(pendingRestore()?.accepted == false)
        db.execSQL("DROP TABLE rows")
        db.execSQL("ALTER TABLE previous_rows RENAME TO rows")
        db.execSQL("DROP TABLE restore_state")
    }

    internal fun acceptRestore(token: String) = transaction { db ->
        val state = checkNotNull(pendingRestore())
        check(state.token == token && !state.accepted)
        db.execSQL("DROP TABLE previous_rows")
        db.execSQL("UPDATE restore_state SET accepted=1")
    }

    internal fun finishRestore() {
        check(pendingRestore()?.accepted == true)
        writableDatabase.execSQL("DROP TABLE restore_state")
    }
}
