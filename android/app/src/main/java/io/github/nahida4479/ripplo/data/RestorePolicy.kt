package io.github.nahida4479.ripplo.data

import io.github.nahida4479.ripplo.mesh.Ids
import java.io.File
import java.nio.ByteBuffer
import java.security.MessageDigest
import org.signal.libsignal.protocol.IdentityKeyPair
import org.signal.libsignal.protocol.state.KyberPreKeyRecord
import org.signal.libsignal.protocol.state.SignedPreKeyRecord

/** Keep the long-lived identity and signed invitation keys, never a live ratchet. */
internal object RestorePolicy {
    const val RESET = "needsSessionReset"
    val identityFields = listOf("identity", "regid", "spk:1", "kyber:1")

    fun identity(records: Map<String, ByteArray>): String {
        try {
            val reg = records.getValue("regid")
            require(reg.size == 4 && ByteBuffer.wrap(reg).int > 0)
            val pair = IdentityKeyPair(records.getValue("identity"))
            val pub = pair.publicKey.publicKey
            val check = "Messenger restore identity check".toByteArray()
            require(pub.verifySignature(check, pair.privateKey.calculateSignature(check)))
            val sp = SignedPreKeyRecord(records.getValue("spk:1"))
            val pq = KyberPreKeyRecord(records.getValue("kyber:1"))
            require(sp.id in 1 until io.github.nahida4479.ripplo.crypto.SignalPreKeys.SINGLE && pq.id == sp.id)
            require(pub.verifySignature(sp.keyPair.publicKey.serialize(), sp.signature))
            require(pub.verifySignature(pq.keyPair.publicKey.serialize(), pq.signature))
            return Ids.ripploId(MessageDigest.getInstance("SHA-256").digest(pub.serialize()).copyOf(16))
        } catch (_: Exception) {
            throw BackupFormat.BackupException(BackupFormat.BAD_FILE)
        }
    }

    // Check inner authentication and conversation membership in staging,
    // before replacing the active database. The archive MAC alone cannot
    // detect a row that was already damaged when the backup was written.
    fun authenticateRow(key: ByteArray, store: String, id: String, idx: String?, value: ByteArray) {
        try {
            val plain = io.github.nahida4479.ripplo.mesh.Shared.open(key, value, "$store/$id")
            try {
                if (store == "kv" && (id == "profile" || id == "settings")) {
                    val row = org.json.JSONObject(String(plain, Charsets.UTF_8))
                    if (id == "profile") require(row.getString("name").isNotBlank())
                }
                if (store == "contacts" || store == "chats") {
                    val row = org.json.JSONObject(String(plain, Charsets.UTF_8))
                    // Legacy rows may rely on the outer key alone.
                    require(id.isNotBlank() && (!row.has("id") || row.getString("id") == id))
                }
                if (store == "messages") {
                    val row = org.json.JSONObject(String(plain, Charsets.UTF_8))
                    require(!idx.isNullOrEmpty() && row.getString("chatId") == idx && row.getString("id") == id)
                }
            } finally { plain.fill(0) }
        } catch (_: Exception) {
            throw BackupFormat.BackupException(BackupFormat.BAD_FILE)
        }
    }

    // Local relay queues and pairing state cannot be moved to another device.
    fun omit(store: String, key: String): Boolean =
        store == "kv" && (key == RESET || key.startsWith("xfSource231/") || key.startsWith("ultraVault/") || key.startsWith("smpFallback/") ||
            key.startsWith("nostr-reserve-v1/") || key.startsWith("btReference/") || key.startsWith("smpReceipts/") || key.startsWith("resetPeer/"))

    // Before acceptance the original key is still in Keystore-backed
    // preferences. Restore its directory before removing the SQLite journal.
    fun undoTrial(files: File, restoreRows: () -> Unit) {
        val active = File(files, "signal")
        val next = File(files, "signal.restore")
        val previous = File(files, "signal.old")
        if (previous.isDirectory) {
            if (active.exists()) check(!next.exists() && active.renameTo(next))
            check(previous.renameTo(active))
        }
        check(active.isDirectory)
        check(!next.exists() || next.deleteRecursively())
        restoreRows()
    }

    fun beginTrial(files: File) {
        val active = File(files, "signal")
        val next = File(files, "signal.restore")
        val previous = File(files, "signal.old")
        check(next.isDirectory && active.isDirectory && !previous.exists())
        check(active.renameTo(previous))
        check(next.renameTo(active))
    }

    // The SQLite commit is the decision point. This is safe to repeat after
    // either directory rename; the journal is cleared only with the new key.
    fun finish(files: File, committed: Boolean, adopt: (() -> Unit)? = null, commitKey: () -> Unit) {
        val active = File(files, "signal")
        val next = File(files, "signal.restore")
        val previous = File(files, "signal.old")
        if (committed) {
            if (next.isDirectory) {
                if (active.exists()) check(!previous.exists() && active.renameTo(previous))
                check(next.renameTo(active))
            }
            check(active.isDirectory)
            // Adoption precedes clearing the key journal. A failed write must
            // leave the marker and old identity available for the next launch.
            adopt?.invoke()
        } else {
            check(!next.exists() || next.deleteRecursively())
        }
        commitKey()
        if (committed) previous.deleteRecursively()
    }
}
