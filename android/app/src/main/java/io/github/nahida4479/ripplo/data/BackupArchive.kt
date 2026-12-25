package io.github.nahida4479.ripplo.data

import io.github.nahida4479.ripplo.mesh.Shared
import java.io.OutputStream
import java.nio.ByteBuffer
import org.json.JSONObject

/** Production v1 serializer, independent of SQLite and SAF. */
internal object BackupArchive {
    // A configured contact must not silently revert to direct WebRTC after
    // a restore. Keep an explicit opt-out instead of copying TURN passwords.
    fun portable(store: String, name: String, value: ByteArray, key: ByteArray): ByteArray =
        if (store == "kv" && name.startsWith("rtcCalls/"))
            Shared.seal(key, """{"v":1,"mode":"off"}""".toByteArray(), "$store/$name")
        else value

    fun write(
        out: OutputStream, meta: String, dbKey: ByteArray, key: ByteArray,
        header: BackupFormat.Header, identity: Map<String, ByteArray>,
        rows: ((String, String, String?, ByteArray) -> Unit) -> Unit
    ) {
        val id = RestorePolicy.identity(identity)
        val info = JSONObject(meta)
        if (info.has("ripploId") && info.getString("ripploId") != id) {
            throw BackupFormat.BackupException("invalid_source")
        }
        val writer = BackupFormat.Writer(out, header, key)
        try {
            writer.record(1, meta.toByteArray())
            writer.record(2, dbKey)
            for ((name, value) in identity) {
                val k = name.toByteArray()
                val entry = ByteBuffer.allocate(2 + k.size + value.size)
                    .putShort(k.size.toShort()).put(k).put(value).array()
                try { writer.record(3, entry) } finally { entry.fill(0) }
            }
            var profile = false
            rows { store, name, idx, original ->
                if (!RestorePolicy.omit(store, name)) {
                    val value = portable(store, name, original, dbKey)
                    // Never retire a restorable backup in favour of a corrupt
                    // local row or an archive that our own reader rejects.
                    try {
                        RestorePolicy.authenticateRow(dbKey, store, name, idx, value)
                    } catch (e: BackupFormat.BackupException) {
                        throw BackupFormat.BackupException("invalid_source").also { it.initCause(e) }
                    }
                    if (store == "kv" && name == "profile") profile = true
                    val a = store.toByteArray()
                    val b = name.toByteArray()
                    val i = idx?.toByteArray()
                    val size = 6L + a.size + b.size + (i?.size ?: 0) + value.size
                    if (size > BackupFormat.MAX_RECORD || a.size > 65535 ||
                        b.size > 65535 || (i?.size ?: 0) >= 65535) {
                        throw BackupFormat.BackupException("invalid_source")
                    }
                    val row = ByteBuffer.allocate(size.toInt())
                    row.putShort(a.size.toShort()).put(a).putShort(b.size.toShort()).put(b)
                        .putShort((i?.size ?: 0xFFFF).toShort())
                    if (i != null) row.put(i)
                    writer.record(4, row.put(value).array())
                }
            }
            if (!profile) throw BackupFormat.BackupException("invalid_source")
            writer.close()
        } catch (failure: Exception) {
            try { writer.abort() } catch (close: Exception) { failure.addSuppressed(close) }
            throw failure
        }
    }
}
