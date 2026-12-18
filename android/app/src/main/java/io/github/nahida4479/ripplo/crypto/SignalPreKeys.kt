package io.github.nahida4479.ripplo.crypto

import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.DataInputStream
import java.io.DataOutputStream
import java.nio.ByteBuffer
import java.security.SecureRandom
import org.signal.libsignal.protocol.IdentityKeyPair
import org.signal.libsignal.protocol.InvalidKeyIdException
import org.signal.libsignal.protocol.ecc.ECKeyPair
import org.signal.libsignal.protocol.kem.KEMKeyPair
import org.signal.libsignal.protocol.kem.KEMKeyType
import org.signal.libsignal.protocol.state.KyberPreKeyRecord
import org.signal.libsignal.protocol.state.SignedPreKeyRecord

/** Accessed only by the synchronized SignalCore. SignalFileStore encrypts
 * each record and replaces it atomically. No ratchets or invitation secrets
 * are exported with the current public-card key pair. */
internal class SignalPreKeys(
    private val storage: SignalCore.Storage,
    private val clock: () -> Long,
) {
    data class Keys(val ec: SignedPreKeyRecord, val pq: KyberPreKeyRecord, val retired: Long = 0) {
        init { require(ec.id == pq.id && ec.id in 1 until SINGLE) }
    }

    private var cache: List<Keys>? = null
    private val rng = SecureRandom()

    private fun keys(): List<Keys> = cache ?: read(storage).also { cache = it }

    private fun save(keys: List<Keys>) {
        val bytes = ByteArrayOutputStream()
        DataOutputStream(bytes).use { out ->
            out.writeInt(keys.size)
            for (record in keys) {
                out.writeLong(record.retired)
                for (value in listOf(record.ec.serialize(), record.pq.serialize())) {
                    out.writeInt(value.size)
                    out.write(value)
                }
            }
        }
        // Commit the pair in one write before retiring the legacy files.
        storage.put(RING, bytes.toByteArray())
        cache = keys
    }

    private fun kem(id: Int, now: Long, identity: IdentityKeyPair): KyberPreKeyRecord {
        val pair = KEMKeyPair.generate(KEMKeyType.KYBER_1024)
        return KyberPreKeyRecord(id, now, pair, identity.privateKey.calculateSignature(pair.publicKey.serialize()))
    }

    fun current(identity: IdentityKeyPair): Keys {
        val now = clock()
        val all = keys()
        val head = all.first()
        val keep = all.drop(1).filter { now - it.retired < GRACE }
        if (now - head.ec.timestamp >= PERIOD) {
            val id = head.ec.id + 1
            require(id < SINGLE)
            val ec = ECKeyPair.generate()
            val signed = SignedPreKeyRecord(id, now, ec, identity.privateKey.calculateSignature(ec.publicKey.serialize()))
            save(listOf(Keys(signed, kem(id, now, identity)), head.copy(retired = now)) + keep)
        } else if (keep.size + 1 != all.size) {
            save(listOf(head) + keep)
        }
        if (storage.get(RING) != null) {
            if (storage.get("spk:1") != null) storage.delete("spk:1")
            if (storage.get("kyber:1") != null) storage.delete("kyber:1")
        }
        purge(now)
        return keys().first()
    }

    fun lookup(id: Int): Keys? = keys().firstOrNull {
        it.ec.id == id && (it.retired == 0L || clock() - it.retired < GRACE)
    }

    // Only IDs and expiry times live in the index. Losing a key never
    // causes a fallback to the reusable Kyber key.
    private fun purge(now: Long): MutableMap<Int, Long> {
        val valid = mutableMapOf<Int, Long>()
        val raw = storage.get(INDEX) ?: return valid
        val b = ByteBuffer.wrap(raw)
        while (b.hasRemaining()) {
            val id = b.int
            val expires = b.long
            require(id >= SINGLE)
            if (expires <= now) storage.delete("otk:$id")
            else valid[id] = expires
        }
        if (valid.size * 12 != raw.size) storeIndex(valid)
        return valid
    }

    private fun storeIndex(entries: Map<Int, Long>) {
        val buf = ByteBuffer.allocate(entries.size * 12)
        for ((id, expires) in entries) buf.putInt(id).putLong(expires)
        storage.put(INDEX, buf.array())
    }

    fun issue(identity: IdentityKeyPair, recipient: ByteArray): KyberPreKeyRecord {
        require(recipient.size == 33)
        val now = clock()
        val valid = purge(now)
        check(valid.size < 256) { "Too many pending invitations" }
        var id: Int
        do { id = SINGLE + rng.nextInt(SINGLE) } while (id in valid || storage.get("otk:$id") != null)
        val key = kem(id, now, identity)
        valid[id] = now + GRACE
        storeIndex(valid)
        storage.put("otk:$id", recipient + key.serialize())
        return key
    }

    fun single(id: Int, sender: ByteArray?): KyberPreKeyRecord {
        val raw = storage.get("otk:$id")
        if (sender == null || raw == null || !sender.contentEquals(raw.copyOfRange(0, 33))) {
            throw InvalidKeyIdException("unknown invitation key")
        }
        val record = KyberPreKeyRecord(raw.copyOfRange(33, raw.size))
        if (record.id != id || clock() - record.timestamp >= GRACE) {
            throw InvalidKeyIdException("expired invitation key")
        }
        return record
    }

    fun consume(id: Int) {
        if (id < SINGLE) return
        storage.delete("otk:$id")
        val remaining = purge(clock())
        if (remaining.remove(id) != null) storeIndex(remaining)
    }

    companion object {
        const val SINGLE = 0x40000000
        const val PERIOD = 30L * 86400000
        const val GRACE = 90L * 86400000
        private const val RING = "prekeys:v2"
        private const val INDEX = "otk:index"

        private fun read(storage: SignalCore.Storage): List<Keys> {
            val ring = storage.get(RING) ?: return listOf(Keys(
                SignedPreKeyRecord(checkNotNull(storage.get("spk:1"))),
                KyberPreKeyRecord(checkNotNull(storage.get("kyber:1"))),
            ))
            return DataInputStream(ByteArrayInputStream(ring)).use { input ->
                fun bytes(): ByteArray {
                    val size = input.readInt()
                    require(size in 1..8192)
                    return ByteArray(size).also { input.readFully(it) }
                }
                val count = input.readInt()
                require(count in 1..5)
                List(count) {
                    val retired = input.readLong()
                    Keys(SignedPreKeyRecord(bytes()), KyberPreKeyRecord(bytes()), retired)
                }.also { require(input.available() == 0 && it.first().retired == 0L) }
            }
        }

        fun backup(storage: SignalCore.Storage): Map<String, ByteArray> = synchronized(storage) {
            val keys = read(storage).first()
            mapOf(
                "identity" to checkNotNull(storage.get("identity")),
                "regid" to checkNotNull(storage.get("regid")),
                "spk:1" to keys.ec.serialize(),
                "kyber:1" to keys.pq.serialize(),
            )
        }
    }
}
