package io.github.nahida4479.ripplo.crypto

import java.nio.ByteBuffer
import java.security.MessageDigest
import java.security.SecureRandom
import javax.crypto.Cipher
import javax.crypto.Mac
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec
import org.signal.libsignal.protocol.DuplicateMessageException
import org.signal.libsignal.protocol.IdentityKey
import org.signal.libsignal.protocol.IdentityKeyPair
import org.signal.libsignal.protocol.InvalidKeyIdException
import org.signal.libsignal.protocol.NoSessionException
import org.signal.libsignal.protocol.SessionBuilder
import org.signal.libsignal.protocol.SessionCipher
import org.signal.libsignal.protocol.SignalProtocolAddress
import org.signal.libsignal.protocol.UntrustedIdentityException
import org.signal.libsignal.protocol.ecc.ECKeyPair
import org.signal.libsignal.protocol.ecc.ECPublicKey
import org.signal.libsignal.protocol.fingerprint.NumericFingerprintGenerator
import org.signal.libsignal.protocol.kdf.HKDF
import org.signal.libsignal.protocol.kem.KEMKeyPair
import org.signal.libsignal.protocol.kem.KEMKeyType
import org.signal.libsignal.protocol.kem.KEMPublicKey
import org.signal.libsignal.protocol.message.CiphertextMessage
import org.signal.libsignal.protocol.message.PreKeySignalMessage
import org.signal.libsignal.protocol.message.SignalMessage
import org.signal.libsignal.protocol.state.IdentityKeyStore
import org.signal.libsignal.protocol.state.IdentityKeyStore.Direction
import org.signal.libsignal.protocol.state.IdentityKeyStore.IdentityChange
import org.signal.libsignal.protocol.state.KyberPreKeyRecord
import org.signal.libsignal.protocol.state.KyberPreKeyStore
import org.signal.libsignal.protocol.state.PreKeyBundle
import org.signal.libsignal.protocol.state.PreKeyRecord
import org.signal.libsignal.protocol.state.PreKeyStore
import org.signal.libsignal.protocol.state.SessionRecord
import org.signal.libsignal.protocol.state.SessionStore
import org.signal.libsignal.protocol.state.SignedPreKeyRecord
import org.signal.libsignal.protocol.state.SignedPreKeyStore

class SignalCore @JvmOverloads constructor(
    private val storage: Storage,
    private val clock: () -> Long = System::currentTimeMillis,
) {
    // Notify only on session transitions. The UI must still query the pinned
    // session before showing anything. No key material or message is emitted.
    internal var onSessionChanged: ((String) -> Unit)? = null

    private fun sessionChanged(tag: ByteArray) {
        runCatching { onSessionChanged?.invoke(hex(tag)) }
    }

    private val keys = SignalPreKeys(storage, clock)
    private var opening: ByteArray? = null
    private var openedWith: Int? = null
    interface Storage {
        fun get(key: String): ByteArray?
        fun put(key: String, value: ByteArray)
        fun delete(key: String)
    }

    class Failed internal constructor(message: String?, val tag: ByteArray) : IllegalArgumentException(message)

    class Opened internal constructor(val tag: ByteArray, val ik: ByteArray, val plaintext: ByteArray)

    private val store = Store()
    private lateinit var identity: IdentityKeyPair
    private var registrationId = 0
    private lateinit var myTag: ByteArray
    private lateinit var localAddress: SignalProtocolAddress

    private fun addr(tag: ByteArray?): SignalProtocolAddress {
        if (tag == null || tag.size != 16) throw IllegalArgumentException(BAD_MESSAGE)
        return SignalProtocolAddress(hex(tag), 1)
    }

    private fun cipher(remote: SignalProtocolAddress) = SessionCipher(store, store, store, store, store, localAddress, remote)

    private fun ensure() {
        if (::identity.isInitialized) return
        var raw = storage.get("identity")
        if (raw == null) {
            val ikp = IdentityKeyPair.generate()
            val priv = ikp.privateKey
            val now = clock()
            val spk = ECKeyPair.generate()
            val spr = SignedPreKeyRecord(1, now, spk, priv.calculateSignature(spk.publicKey.serialize()))
            val kem = KEMKeyPair.generate(KEMKeyType.KYBER_1024)
            val kpr = KyberPreKeyRecord(1, now, kem, priv.calculateSignature(kem.publicKey.serialize()))
            storage.put("spk:1", spr.serialize())
            storage.put("kyber:1", kpr.serialize())
            storage.put("regid", ByteBuffer.allocate(4).putInt(1 + RNG.nextInt(16380)).array())
            storage.put("identity", ikp.serialize())
            raw = ikp.serialize()
        }
        identity = IdentityKeyPair(raw)
        registrationId = ByteBuffer.wrap(storage.get("regid")).getInt()
        myTag = tagOf(identity.publicKey.serialize())
        localAddress = SignalProtocolAddress(hex(myTag), 1)
    }

    @Synchronized
    @Throws(Exception::class)
    fun init(): ByteArray {
        ensure()
        val pair = keys.current(identity)
        return bundle(pair.ec, pair.pq)
    }

    @Synchronized
    fun inviteBundle(peer: ByteArray): ByteArray {
        ensure()
        val pair = keys.current(identity)
        return bundle(pair.ec, keys.issue(identity, IdentityKey(peer).serialize()))
    }

    private fun bundle(spr: SignedPreKeyRecord, kpr: KyberPreKeyRecord): ByteArray {
        val b = ByteBuffer.allocate(BUNDLE_LEN)
        b.put(2.toByte()).putInt(registrationId).put(identity.publicKey.serialize())
        b.putInt(spr.id).put(spr.keyPair.publicKey.serialize()).put(spr.signature)
        b.putInt(kpr.id).put(kpr.keyPair.publicKey.serialize()).put(kpr.signature)
        if (b.position() != BUNDLE_LEN) throw IllegalStateException()
        return b.array()
    }

    @Synchronized
    @Throws(Exception::class)
    fun identityKey(): ByteArray {
        ensure()
        return identity.publicKey.serialize()
    }

    @Synchronized
    @Throws(Exception::class)
    fun addContact(bundle: ByteArray?): ByteArray = install(bundle, false)

    @Synchronized
    fun acceptInvite(card: ByteArray, single: ByteArray): ByteArray {
        validateCard(card)
        // The two signed bundles must share the registration, identity
        // and signed EC key. Only the invitation's Kyber key differs.
        require(single.size == BUNDLE_LEN && card.copyOfRange(0, 139).contentEquals(single.copyOfRange(0, 139))) { BAD_BUNDLE }
        return install(single, true)
    }

    @Synchronized
    fun validateCard(card: ByteArray): Boolean {
        require(card.size == BUNDLE_LEN && card[0].toInt() == 2) { BAD_BUNDLE }
        val view = ByteBuffer.wrap(card)
        val signing = IdentityKey(card.copyOfRange(5, 38)).publicKey
        val id = view.getInt(38)
        require(id in 1 until SignalPreKeys.SINGLE && view.getInt(139) == id &&
            signing.verifySignature(card.copyOfRange(42, 75), card.copyOfRange(75, 139)) &&
            signing.verifySignature(card.copyOfRange(143, 1712), card.copyOfRange(1712, BUNDLE_LEN))) { BAD_BUNDLE }
        return true
    }

    @Synchronized
    fun sessionProtected(peer: ByteArray): Boolean {
        ensure()
        val address = addr(tagOf(peer))
        if (store.getIdentity(address)?.serialize()?.contentEquals(peer) != true) return false
        val session = store.loadSession(address)
        // Let libsignal obtain the current instant in its own time namespace.
        // Android may desugar java.time to j$.time in a different DEX.
        return session.hasSenderChain() &&
            session.sessionVersion >= 4 &&
            session.remoteIdentityKey?.serialize()?.contentEquals(peer) == true
    }

    // Private to this installation. Backups and contact cards never include the
    // pending challenge, a pending offer, or evidence of an earlier exchange.
    private fun upgradeKey(tag: ByteArray) = "pq-upgrade:" + hex(tag)

    // Process-local evidence for the last successful operation in each direction.
    // 1/2 = SPQR present when sealing/opening, 4/8 = absent. No transcript.
    private val observed = mutableMapOf<String, Int>()

    @Synchronized
    fun signalEvidence(peer: ByteArray): Int {
        if (!sessionProtected(peer)) return 0
        val tag = tagOf(peer)
        val single = storage.get(upgradeKey(tag))?.contentEquals(byteArrayOf(1)) == true
        return 32 or (if (single) 16 else 0) or (observed[hex(tag)] ?: 0)
    }

    private fun observe(tag: ByteArray, outbound: Boolean, msg: CiphertextMessage) {
        val key = hex(tag)
        val old = observed[key] ?: 0
        val present = runCatching {
            when (msg) {
                is SignalMessage -> msg.pqRatchet.isNotEmpty()
                is PreKeySignalMessage -> msg.whisperMessage.pqRatchet.isNotEmpty()
                else -> null
            }
        }.getOrNull()
        val bit = if (outbound) 1 else 2
        val next = (old and (bit * 5).inv()) or when (present) {
            true -> bit
            false -> bit * 4
            null -> 0
        }
        if (next != old) {
            observed[key] = next
            sessionChanged(tag)
        }
    }

    private fun recordExchange(tag: ByteArray, single: Boolean) {
        observed.remove(hex(tag))
        // This is bookkeeping, never a reason to discard a decrypted message.
        runCatching {
            val name = upgradeKey(tag)
            if (single) storage.put(name, byteArrayOf(1))
            else if (storage.get(name) != null) storage.delete(name)
        }
        sessionChanged(tag)
    }

    @Synchronized
    fun usedSingle(peer: ByteArray): Boolean =
        sessionProtected(peer) && storage.get(upgradeKey(tagOf(peer)))?.contentEquals(byteArrayOf(1)) == true

    /**
     * Called only for a capability or control authenticated by an existing
     * session. Select exactly one initiator, even for simultaneous messages.
     * Only public data leaves this class. SessionBuilder keeps previous
     * receiver chains for out-of-order delivery. Never forget a working peer.
     */
    @Synchronized
    fun upgrade(peer: ByteArray, step: String, data: ByteArray): Pair<String, ByteArray>? {
        if (peer.size != 33 || !sessionProtected(peer)) return null
        val tag = tagOf(peer)
        val initiator = hex(myTag) < hex(tag)
        val key = upgradeKey(tag)
        val state = storage.get(key)
        val empty = ByteArray(0)
        if (state?.contentEquals(byteArrayOf(1)) == true) {
            return if (!initiator && step == "finish" && data.isEmpty()) "ok" to empty else null
        }
        val now = clock()
        val age = if (state != null && state.size >= 24) now - ByteBuffer.wrap(state).long else -1L
        val recent = age in 0 until 48L * 3600000
        fun save(bytes: ByteArray) {
            storage.put(key, ByteBuffer.allocate(8 + bytes.size).putLong(now).put(bytes).array())
        }
        when (step) {
            "hint", "ready" -> {
                if (data.isNotEmpty()) return null
                if (!initiator) return if (step == "hint") "ready" to empty else null
                if (recent && state?.size == 24) return "request" to state.copyOfRange(8, 24)
                val challenge = ByteArray(16).also { RNG.nextBytes(it) }
                save(challenge)
                return "request" to challenge
            }
            "request" -> {
                if (initiator || data.size != 16) return null
                if (recent && state?.size == 24 + BUNDLE_LEN) {
                    if (state.copyOfRange(8, 24).contentEquals(data)) {
                        return "offer" to state.copyOfRange(8, state.size)
                    }
                    // Bound issuance per identity even for a misbehaving contact.
                    if (age < 86400000L) return null
                }
                val offer = data + inviteBundle(peer)
                save(offer)
                return "offer" to offer
            }
            "offer" -> {
                if (!initiator || !recent || state?.size != 24 || data.size != 16 + BUNDLE_LEN ||
                    !state.copyOfRange(8, 24).contentEquals(data.copyOfRange(0, 16))) return null
                val single = data.copyOfRange(16, data.size)
                if (!peer.contentEquals(single.copyOfRange(5, 38))) return null
                // Verify both signatures through libsignal before committing.
                // Consume the challenge before installing, including on a crash.
                val sessionKey = "session:" + hex(tag)
                val before = storage.get(sessionKey)
                storage.delete(key)
                try {
                    install(single, true)
                } catch (failure: IllegalArgumentException) {
                    // A rejected signature must not consume the valid challenge.
                    if (before != null && before.contentEquals(storage.get(sessionKey))) storage.put(key, state)
                    throw failure
                }
                return "finish" to empty
            }
            else -> return null
        }
    }

    private fun install(bundle: ByteArray?, single: Boolean): ByteArray {
        ensure()
        try {
            if (bundle == null || bundle.size != BUNDLE_LEN || bundle[0] != 2.toByte()) throw IllegalArgumentException()
            val b = ByteBuffer.wrap(bundle)
            b.get()
            val reg = b.getInt()
            val ikRaw = ByteArray(33)
            b.get(ikRaw)
            val spkId = b.getInt()
            val spkRaw = ByteArray(33)
            b.get(spkRaw)
            val spkSig = ByteArray(64)
            b.get(spkSig)
            val kId = b.getInt()
            require(spkId in 1 until SignalPreKeys.SINGLE)
            require(if (single) kId >= SignalPreKeys.SINGLE else kId == spkId)
            val kRaw = ByteArray(KYBER_PUB_LEN)
            b.get(kRaw)
            val kSig = ByteArray(64)
            b.get(kSig)
            val tag = tagOf(ikRaw)
            if (tag.contentEquals(myTag)) throw IllegalArgumentException()
            val pb = PreKeyBundle(
                reg, 1, PreKeyBundle.NULL_PRE_KEY_ID, null, spkId,
                ECPublicKey(spkRaw), spkSig, IdentityKey(ikRaw), kId, KEMPublicKey(kRaw), kSig
            )
            SessionBuilder(store, store, store, store, addr(tag), localAddress).process(pb)
            recordExchange(tag, single)
            return tag
        } catch (e: Exception) {
            throw IllegalArgumentException(BAD_BUNDLE)
        }
    }

    @Synchronized
    @Throws(Exception::class)
    fun seal(tag: ByteArray?, plaintext: ByteArray?): ByteArray {
        ensure()
        val remote = addr(tag)
        val rik = store.getIdentity(remote) ?: throw IllegalArgumentException(NO_SESSION)
        val msg = try {
            cipher(remote).encrypt(plaintext)
        } catch (e: NoSessionException) {
            throw IllegalArgumentException(NO_SESSION)
        } catch (e: UntrustedIdentityException) {
            throw IllegalArgumentException(UNTRUSTED)
        }
        val inner = concat(byteArrayOf(2), myTag, byteArrayOf(msg.type.toByte()), msg.serialize())
        val eph = ECKeyPair.generate()
        val shared = eph.privateKey.calculateAgreement(rik.publicKey)
        val key = HKDF.deriveSecrets(shared, tag!!, SEALED_INFO, 32)
        val nonce = ByteArray(12)
        RNG.nextBytes(nonce)
        val c = Cipher.getInstance("AES/GCM/NoPadding")
        c.init(Cipher.ENCRYPT_MODE, SecretKeySpec(key, "AES"), GCMParameterSpec(128, nonce))
        return concat(byteArrayOf(1), eph.publicKey.publicKeyBytes, nonce, c.doFinal(inner)).also { observe(tag, true, msg) }
    }

    @Synchronized
    @Throws(Exception::class)
    fun open(sealed: ByteArray?): Opened {
        ensure()
        val inner = try {
            if (sealed == null || sealed.size < 1 + 32 + 12 + 16 || sealed[0] != 1.toByte()) throw IllegalArgumentException()
            val eph = ECPublicKey.fromPublicKeyBytes(sealed.copyOfRange(1, 33))
            val shared = identity.privateKey.calculateAgreement(eph)
            val key = HKDF.deriveSecrets(shared, myTag, SEALED_INFO, 32)
            val c = Cipher.getInstance("AES/GCM/NoPadding")
            c.init(Cipher.DECRYPT_MODE, SecretKeySpec(key, "AES"), GCMParameterSpec(128, sealed, 33, 12))
            c.doFinal(sealed, 45, sealed.size - 45)
        } catch (e: Exception) {
            throw IllegalArgumentException(BAD_MESSAGE)
        }
        if (inner.size < 19 || inner[0] != 2.toByte()) throw IllegalArgumentException(BAD_MESSAGE)
        val tag = inner.copyOfRange(1, 17)
        val type = inner[17].toInt() and 0xff
        val body = inner.copyOfRange(18, inner.size)
        val remote = addr(tag)
        val sc = cipher(remote)
        val (ik, plain) = try {
            when (type) {
                CiphertextMessage.PREKEY_TYPE -> {
                    val pm = PreKeySignalMessage(body)
                    val senderIk = pm.identityKey.serialize()
                    if (!tagOf(senderIk).contentEquals(tag)) throw IllegalArgumentException(BAD_MESSAGE)
                    opening = senderIk
                    try {
                        val plaintext = sc.decrypt(pm)
                        openedWith?.let { recordExchange(tag, it >= SignalPreKeys.SINGLE) }
                        observe(tag, false, pm)
                        senderIk to plaintext
                    } finally {
                        openedWith = null
                        opening = null
                    }
                }
                CiphertextMessage.WHISPER_TYPE -> {
                    val message = SignalMessage(body)
                    val decrypted = sc.decrypt(message)
                    val known = store.getIdentity(remote) ?: throw IllegalArgumentException(NO_SESSION)
                    observe(tag, false, message)
                    known.serialize() to decrypted
                }
                else -> throw IllegalArgumentException(BAD_MESSAGE)
            }
        } catch (e: IllegalArgumentException) {
            throw Failed(e.message, tag)
        } catch (e: DuplicateMessageException) {
            // A retransmission must never trigger the Dart session repair path.
            throw Failed(DUPLICATE, tag)
        } catch (e: NoSessionException) {
            throw Failed(NO_SESSION, tag)
        } catch (e: UntrustedIdentityException) {
            throw Failed(UNTRUSTED, tag)
        } catch (e: Exception) {
            throw Failed(BAD_MESSAGE, tag)
        }
        return Opened(tag, ik, plain)
    }

    @Synchronized
    @Throws(Exception::class)
    fun proof(otherIk33: ByteArray?, n: ByteArray?, challengerTag: ByteArray?, proverTag: ByteArray?): ByteArray {
        ensure()
        try {
            val shared = identity.privateKey.calculateAgreement(ECPublicKey(otherIk33!!))
            val k = HKDF.deriveSecrets(shared, n!!, PROOF_INFO, 32)
            val m = Mac.getInstance("HmacSHA256")
            m.init(SecretKeySpec(k, "HmacSHA256"))
            for (p in arrayOf(PROOF_INFO, n, challengerTag, proverTag)) m.update(p)
            return m.doFinal()
        } catch (e: Exception) {
            throw IllegalArgumentException(BAD_MESSAGE)
        }
    }

    @Synchronized
    @Throws(Exception::class)
    fun safetyNumber(theirIk33: ByteArray?): String {
        ensure()
        try {
            val theirs = IdentityKey(theirIk33)
            return NumericFingerprintGenerator(5200)
                .createFor(1, myTag, identity.publicKey, tagOf(theirIk33!!), theirs)
                .displayableFingerprint.displayText
        } catch (e: Exception) {
            throw IllegalArgumentException(BAD_MESSAGE)
        }
    }

    @Synchronized
    @Throws(Exception::class)
    fun forget(tag: ByteArray?) {
        ensure()
        if (tag == null || tag.size != 16) throw IllegalArgumentException(BAD_MESSAGE)
        val h = hex(tag)
        observed.remove(h)
        storage.delete("session:$h")
        storage.delete("ident:$h")
        storage.delete(upgradeKey(tag))
        sessionChanged(tag)
    }

    private inner class Store : IdentityKeyStore, SessionStore, PreKeyStore, SignedPreKeyStore, KyberPreKeyStore {
        override fun getIdentityKeyPair(): IdentityKeyPair = identity

        override fun getLocalRegistrationId(): Int = registrationId

        private fun tagMatches(a: SignalProtocolAddress, ik: IdentityKey): Boolean {
            val encoded = ik.serialize()
            return hex(tagOf(encoded)) == a.name &&
                storage.get("ident:" + a.name)?.contentEquals(encoded) != false
        }

        override fun saveIdentity(a: SignalProtocolAddress, ik: IdentityKey): IdentityChange {
            if (!tagMatches(a, ik)) return IdentityChange.NEW_OR_UNCHANGED
            val old = storage.get("ident:" + a.name)
            val now = ik.serialize()
            if (old != null && old.contentEquals(now)) return IdentityChange.NEW_OR_UNCHANGED
            storage.put("ident:" + a.name, now)
            return if (old == null) IdentityChange.NEW_OR_UNCHANGED else IdentityChange.REPLACED_EXISTING
        }

        override fun isTrustedIdentity(a: SignalProtocolAddress, ik: IdentityKey, d: Direction) = tagMatches(a, ik)

        override fun getIdentity(a: SignalProtocolAddress): IdentityKey? {
            val raw = storage.get("ident:" + a.name) ?: return null
            try {
                return IdentityKey(raw)
            } catch (e: Exception) {
                throw IllegalStateException(e)
            }
        }

        override fun loadSession(a: SignalProtocolAddress): SessionRecord {
            val raw = storage.get("session:" + a.name) ?: return SessionRecord()
            try {
                return SessionRecord(raw)
            } catch (e: Exception) {
                throw IllegalStateException(e)
            }
        }

        override fun loadExistingSessions(addresses: List<SignalProtocolAddress>): List<SessionRecord> =
            addresses.map { a ->
                if (storage.get("session:" + a.name) == null) throw NoSessionException("no session for " + a.name)
                loadSession(a)
            }

        override fun getSubDeviceSessions(name: String): List<Int> = emptyList()

        override fun storeSession(a: SignalProtocolAddress, r: SessionRecord) {
            storage.put("session:" + a.name, r.serialize())
        }

        override fun containsSession(a: SignalProtocolAddress) = storage.get("session:" + a.name) != null

        override fun deleteSession(a: SignalProtocolAddress) {
            storage.delete("session:" + a.name)
        }

        override fun deleteAllSessions(name: String) {
            storage.delete("session:$name")
        }

        override fun loadPreKey(id: Int): PreKeyRecord = throw InvalidKeyIdException("no one-time prekeys")

        override fun storePreKey(id: Int, r: PreKeyRecord) {}

        override fun containsPreKey(id: Int) = false

        override fun removePreKey(id: Int) {}

        override fun loadSignedPreKey(id: Int) = keys.lookup(id)?.ec
            ?: throw InvalidKeyIdException("unknown signed prekey")
        override fun loadSignedPreKeys() = listOf(keys.current(identity).ec)
        override fun containsSignedPreKey(id: Int) = keys.lookup(id) != null
        override fun storeSignedPreKey(id: Int, r: SignedPreKeyRecord) = error("managed signed key")
        override fun removeSignedPreKey(id: Int) = error("managed signed key")

        override fun loadKyberPreKey(id: Int): KyberPreKeyRecord =
            if (id >= SignalPreKeys.SINGLE) keys.single(id, opening)
            else keys.lookup(id)?.pq ?: throw InvalidKeyIdException("unknown kyber prekey")
        override fun loadKyberPreKeys() = listOf(keys.current(identity).pq)
        override fun containsKyberPreKey(id: Int) = try {
            loadKyberPreKey(id)
            true
        } catch (_: InvalidKeyIdException) { false }
        override fun storeKyberPreKey(id: Int, r: KyberPreKeyRecord) = error("managed Kyber key")
        override fun markKyberPreKeyUsed(kyberId: Int, signedId: Int, baseKey: ECPublicKey) {
            keys.consume(kyberId)
            openedWith = kyberId
        }
    }

    companion object {
        const val DUPLICATE = "duplicate_message"
        const val BAD_BUNDLE = "bad_bundle"
        const val NO_SESSION = "no_session"
        const val BAD_MESSAGE = "bad_message"
        const val UNTRUSTED = "untrusted_identity"

        private const val BUNDLE_LEN = 1776
        private const val KYBER_PUB_LEN = 1569
        private val SEALED_INFO = "ripplo-sealed-v2".toByteArray(Charsets.UTF_8)
        private val PROOF_INFO = "ripplo-proof-v1".toByteArray(Charsets.UTF_8)
        private val RNG = SecureRandom()

        fun hex(b: ByteArray): String {
            val sb = StringBuilder(b.size * 2)
            for (x in b) sb.append(Character.forDigit((x.toInt() shr 4) and 15, 16)).append(Character.forDigit(x.toInt() and 15, 16))
            return sb.toString()
        }

        fun unhex(s: String?): ByteArray {
            if (s == null || s.length % 2 != 0) throw IllegalArgumentException(BAD_MESSAGE)
            return ByteArray(s.length / 2) { i ->
                val hi = Character.digit(s[i * 2], 16)
                val lo = Character.digit(s[i * 2 + 1], 16)
                if (hi < 0 || lo < 0) throw IllegalArgumentException(BAD_MESSAGE)
                (hi shl 4 or lo).toByte()
            }
        }

        private fun sha256(b: ByteArray): ByteArray =
            try {
                MessageDigest.getInstance("SHA-256").digest(b)
            } catch (e: Exception) {
                throw IllegalStateException(e)
            }

        private fun tagOf(ik33: ByteArray) = sha256(ik33).copyOf(16)

        private fun concat(vararg parts: ByteArray): ByteArray {
            val out = ByteArray(parts.sumOf { it.size })
            var o = 0
            for (p in parts) {
                System.arraycopy(p, 0, out, o, p.size)
                o += p.size
            }
            return out
        }
    }
}
