package io.github.nahida4479.ripplo.crypto

import java.security.MessageDigest
import javax.crypto.Cipher
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import org.signal.libsignal.protocol.IdentityKeyPair
import org.signal.libsignal.protocol.ecc.ECPublicKey
import org.signal.libsignal.protocol.kdf.HKDF
import org.signal.libsignal.protocol.message.CiphertextMessage
import org.signal.libsignal.protocol.message.PreKeySignalMessage
import org.signal.libsignal.protocol.message.SignalMessage

/** Exercise the real JNI library with disposable, in-memory peers. */
class SignalPostQuantumTest {
    private class Peer(var timestamp: Long = System.currentTimeMillis()) : SignalCore.Storage {
        val records = mutableMapOf<String, ByteArray>()
        var core = SignalCore(this) { timestamp }
        val bundle = core.init()
        val tag = MessageDigest.getInstance("SHA-256").digest(core.identityKey()).copyOf(16)
        override fun get(key: String) = records[key]
        override fun put(key: String, value: ByteArray) { records[key] = value }
        override fun delete(key: String) { records.remove(key) }

        // Inspect only the libsignal protocol header inside the test recipient's
        // routing envelope. SignalCore.open still authenticates the actual message.
        fun hasRatchetData(packet: ByteArray): Boolean {
            val identity = IdentityKeyPair(records.getValue("identity"))
            val sender = ECPublicKey.fromPublicKeyBytes(packet.copyOfRange(1, 33))
            val shared = identity.privateKey.calculateAgreement(sender)
            val key = HKDF.deriveSecrets(shared, tag, "ripplo-sealed-v2".toByteArray(), 32)
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.DECRYPT_MODE, SecretKeySpec(key, "AES"), GCMParameterSpec(128, packet, 33, 12))
            val inner = cipher.doFinal(packet, 45, packet.size - 45)
            val body = inner.copyOfRange(18, inner.size)
            val message = when (inner[17].toInt()) {
                CiphertextMessage.PREKEY_TYPE -> PreKeySignalMessage(body).whisperMessage
                CiphertextMessage.WHISPER_TYPE -> SignalMessage(body)
                else -> error("Unexpected test message type")
            }
            return message.pqRatchet.isNotEmpty()
        }
    }

    private fun rejected(block: () -> Unit) {
        try {
            block()
            fail("Expected request to be rejected")
        } catch (_: IllegalArgumentException) {}
    }

    private fun established(): Pair<Peer, Peer> {
        val (a, b) = listOf(Peer(), Peer()).sortedBy { SignalCore.hex(it.tag) }
        a.core.addContact(b.bundle)
        b.core.open(a.core.seal(b.tag, byteArrayOf(1)))
        a.core.open(b.core.seal(a.tag, byteArrayOf(2)))
        assertTrue(!a.core.usedSingle(b.core.identityKey()))
        assertTrue(!b.core.usedSingle(a.core.identityKey()))
        return a to b
    }

    @Test fun upgradeResumesAfterRestartAndOldTrafficCannotRollItBack() {
        val (a, b) = established()
        val ai = a.core.identityKey()
        val bi = b.core.identityKey()
        val code = a.core.safetyNumber(bi)
        val lateA = a.core.seal(b.tag, byteArrayOf(3))
        val lateB = b.core.seal(a.tag, byteArrayOf(4))
        val empty = ByteArray(0)
        val request = a.core.upgrade(bi, "hint", empty)!!
        assertEquals("request", request.first)
        assertEquals("ready", b.core.upgrade(ai, "hint", empty)!!.first)
        assertTrue(b.core.upgrade(ai, "ready", empty) == null)
        val offer = b.core.upgrade(ai, request.first, request.second)!!
        assertEquals("offer", offer.first)
        a.core = SignalCore(a)
        b.core = SignalCore(b)
        assertArrayEquals(request.second, a.core.upgrade(bi, "ready", empty)!!.second)
        assertArrayEquals(offer.second, b.core.upgrade(ai, "request", request.second)!!.second)
        assertTrue(b.core.upgrade(ai, "request", ByteArray(16)) == null)
        assertEquals(1, b.records.keys.count { it.startsWith("otk:") && it != "otk:index" })
        val previous = Peer()
        previous.records.clear()
        previous.records.putAll(b.records)
        previous.core = SignalCore(previous)
        assertEquals("finish", a.core.upgrade(bi, "offer", offer.second)!!.first)
        assertTrue(a.core.upgrade(bi, "offer", offer.second) == null)
        assertTrue(a.core.usedSingle(bi))
        assertTrue(!b.core.usedSingle(ai))
        // Drop the initial finish packet. The next prekey message must suffice.
        val lost = a.core.seal(b.tag, byteArrayOf(5))
        b.core.open(a.core.seal(b.tag, byteArrayOf(6)))
        assertTrue(b.core.usedSingle(ai))
        assertTrue(b.records.keys.none { it.startsWith("otk:") && it != "otk:index" })
        assertEquals("ok", b.core.upgrade(ai, "finish", empty)!!.first)
        a.core.open(b.core.seal(a.tag, byteArrayOf(7)))
        assertArrayEquals(byteArrayOf(5), b.core.open(lost).plaintext)
        assertArrayEquals(byteArrayOf(3), b.core.open(lateA).plaintext)
        assertArrayEquals(byteArrayOf(4), a.core.open(lateB).plaintext)
        a.core = SignalCore(a)
        b.core = SignalCore(b)
        assertTrue(a.core.usedSingle(bi) && b.core.usedSingle(ai))
        assertEquals(code, a.core.safetyNumber(bi))
        assertTrue(a.core.upgrade(bi, "hint", empty) == null)
        assertTrue(b.core.upgrade(ai, "request", request.second) == null)
        val next = a.core.seal(b.tag, byteArrayOf(8))
        rejected { previous.core.open(next) }
        assertArrayEquals(byteArrayOf(8), b.core.open(next).plaintext)
        try {
            b.core.open(next)
            fail("Replay accepted")
        } catch (e: SignalCore.Failed) {
            assertEquals(SignalCore.DUPLICATE, e.message)
        }
        assertTrue(b.core.usedSingle(ai))
        a.core.forget(b.tag)
        assertTrue(!a.core.usedSingle(bi))
        assertTrue(a.core.upgrade(bi, "offer", offer.second) == null)
    }

    @Test fun staleSwappedOrInvalidUpgradeLeavesConversationIntact() {
        val (a, b) = established()
        val ai = a.core.identityKey()
        val bi = b.core.identityKey()
        val empty = ByteArray(0)
        val other = Peer()
        assertTrue(a.core.upgrade(other.core.identityKey(), "hint", empty) == null)
        val request = a.core.upgrade(bi, "hint", empty)!!.second
        val offer = b.core.upgrade(ai, "request", request)!!.second
        assertTrue(a.core.upgrade(bi, "offer", offer.clone().also { it[0]++ }) == null)
        assertTrue(a.core.upgrade(bi, "offer", request + other.core.inviteBundle(ai)) == null)
        assertTrue(a.core.upgrade(bi, "offer", empty) == null)
        a.timestamp += 48L * 3600000
        assertTrue(a.core.upgrade(bi, "offer", offer) == null)
        val fresh = a.core.upgrade(bi, "hint", empty)!!.second
        assertTrue(!fresh.contentEquals(request))
        rejected { a.core.upgrade(bi, "offer", fresh + b.bundle) }
        val again = a.core.upgrade(bi, "hint", empty)!!.second
        val tampered = again + b.core.inviteBundle(ai)
        tampered[tampered.lastIndex]++
        rejected { a.core.upgrade(bi, "offer", tampered) }
        assertTrue(!a.core.usedSingle(bi))
        assertArrayEquals(byteArrayOf(9), b.core.open(a.core.seal(b.tag, byteArrayOf(9))).plaintext)
        assertArrayEquals(byteArrayOf(10), a.core.open(b.core.seal(a.tag, byteArrayOf(10))).plaintext)
        assertTrue(SignalPreKeys.backup(b).keys.none { it.startsWith("pq-upgrade:") })
        assertEquals("finish", a.core.upgrade(bi, "offer", again + b.core.inviteBundle(ai))!!.first)
        b.core.open(a.core.seal(b.tag, byteArrayOf(11)))
        assertTrue(b.core.usedSingle(ai))
        // Recovery with a reusable card must invalidate any old indication.
        a.core.forget(b.tag)
        a.core.addContact(b.bundle)
        b.core.open(a.core.seal(b.tag, byteArrayOf(12)))
        assertTrue(!b.core.usedSingle(ai))
    }

    @Test fun localIndicatorTracksBothEndsAndResetWithoutDependingOnUi() {
        val (a, b) = established()
        val ai = a.core.identityKey()
        val bi = b.core.identityKey()
        val eventsA = mutableListOf<String>()
        val eventsB = mutableListOf<String>()
        a.core.onSessionChanged = { eventsA.add(it) }
        b.core.onSessionChanged = { eventsB.add(it) }
        val request = a.core.upgrade(bi, "hint", ByteArray(0))!!
        val offer = b.core.upgrade(ai, request.first, request.second)!!
        assertTrue(eventsA.isEmpty() && eventsB.isEmpty())
        a.core.upgrade(bi, offer.first, offer.second)
        assertEquals(listOf(SignalCore.hex(b.tag)), eventsA)
        assertTrue(a.core.usedSingle(bi))
        assertTrue(!b.core.usedSingle(ai) && eventsB.isEmpty())
        b.core.open(a.core.seal(b.tag, byteArrayOf(1)))
        assertTrue(b.core.usedSingle(ai))
        a.core.open(b.core.seal(a.tag, byteArrayOf(2)))
        b.core.open(a.core.seal(b.tag, byteArrayOf(3)))
        assertEquals(51, a.core.signalEvidence(bi))
        assertEquals(51, b.core.signalEvidence(ai))
        assertEquals(List(3) { SignalCore.hex(a.tag) }, eventsB)
        a.core.forget(b.tag)
        assertEquals(4, eventsA.size)
        assertEquals(0, a.core.signalEvidence(bi))
        assertTrue(!a.core.usedSingle(bi))
        a.core.onSessionChanged = { error("View already closed") }
        a.core.addContact(b.bundle)
        b.core.open(a.core.seal(b.tag, byteArrayOf(4)))
        assertEquals(5, eventsB.size)
        assertEquals(34, b.core.signalEvidence(ai))
        assertTrue(!b.core.usedSingle(ai))
    }

    @Test fun invitationKeyIsBoundConsumedAndNeverReused() {
        val a = Peer()
        val b = Peer()
        val other = Peer()
        val single = b.core.inviteBundle(a.core.identityKey())
        val another = b.core.inviteBundle(a.core.identityKey())
        assertTrue(!single.contentEquals(another))
        rejected { a.core.addContact(single) }
        rejected { a.core.acceptInvite(b.bundle, b.bundle) }
        rejected { a.core.acceptInvite(other.bundle, single) }
        rejected { a.core.acceptInvite(b.bundle, single.clone().also { it[it.lastIndex]++ }) }
        other.core.acceptInvite(b.bundle, single)
        rejected { b.core.open(other.core.seal(b.tag, byteArrayOf(9))) }
        assertEquals(2, b.records.keys.count { it.startsWith("otk:") && it != "otk:index" })
        a.core.acceptInvite(b.bundle, single)
        assertTrue(a.core.sessionProtected(b.core.identityKey()))
        assertTrue(!a.core.sessionProtected(other.core.identityKey()))
        val first = a.core.seal(b.tag, byteArrayOf(1))
        val second = a.core.seal(b.tag, byteArrayOf(2))
        b.core = SignalCore(b)
        assertArrayEquals(byteArrayOf(1), b.core.open(first).plaintext)
        assertEquals(1, b.records.keys.count { it.startsWith("otk:") && it != "otk:index" })
        assertArrayEquals(byteArrayOf(2), b.core.open(second).plaintext)
        assertTrue(b.core.sessionProtected(a.core.identityKey()))
        b.core.forget(a.tag)
        assertTrue(!b.core.sessionProtected(a.core.identityKey()))
        rejected { b.core.open(first) }
    }

    @Test fun rotatingTheCardPreservesIdentitySessionsAndDelayedMessages() {
        val a = Peer()
        val b = Peer()
        val waiting = Peer()
        val old = b.bundle
        a.core.addContact(old)
        waiting.core.addContact(old)
        b.core.open(a.core.seal(b.tag, byteArrayOf(6)))
        val delayed = waiting.core.seal(b.tag, byteArrayOf(4))
        b.timestamp += SignalPreKeys.PERIOD - 1
        assertArrayEquals(old, b.core.init())
        b.timestamp++
        val fresh = b.core.init()
        assertTrue(!fresh.contentEquals(old))
        assertTrue(b.core.validateCard(fresh))
        assertArrayEquals(old.copyOfRange(5, 38), fresh.copyOfRange(5, 38))
        assertArrayEquals(byteArrayOf(4), b.core.open(delayed).plaintext)
        assertArrayEquals(byteArrayOf(7), b.core.open(a.core.seal(b.tag, byteArrayOf(7))).plaintext)
        val restored = Peer(b.timestamp)
        restored.records.clear()
        restored.records.putAll(SignalPreKeys.backup(b))
        restored.core = SignalCore(restored) { restored.timestamp }
        assertArrayEquals(fresh, restored.core.init())
        assertTrue(!restored.core.sessionProtected(a.core.identityKey()))
        val late = Peer()
        late.core.addContact(old)
        b.timestamp += SignalPreKeys.GRACE
        b.core.init()
        rejected { b.core.open(late.core.seal(b.tag, byteArrayOf(9))) }
        assertArrayEquals(byteArrayOf(8), b.core.open(a.core.seal(b.tag, byteArrayOf(8))).plaintext)
    }

    @Test fun unusedInvitationExpiresAndDoesNotTravelInBackup() {
        val a = Peer()
        val b = Peer()
        val single = b.core.inviteBundle(a.core.identityKey())
        a.core.acceptInvite(b.bundle, single)
        val packet = a.core.seal(b.tag, byteArrayOf(8))
        assertTrue(SignalPreKeys.backup(b).keys.none { it.startsWith("otk:") })
        b.timestamp += SignalPreKeys.GRACE
        b.core.init()
        rejected { b.core.open(packet) }
        assertTrue(b.records.keys.none { it.startsWith("otk:") && it != "otk:index" })
    }

    @Test
    fun firstMessageRequiresTheSignedKyberKey() {
        val sender = Peer()
        val recipient = Peer()
        sender.core.addContact(recipient.bundle)
        val first = sender.core.seal(recipient.tag, byteArrayOf(1))
        val kyber = recipient.records.remove("kyber:1")!!
        recipient.core = SignalCore(recipient)
        try {
            recipient.core.open(first)
            fail("Missing Kyber pre-key must not lead to classical-only acceptance")
        } catch (_: SignalCore.Failed) {
            assertTrue(recipient.records.keys.none { it.startsWith("session:") })
        }
        recipient.put("kyber:1", kyber)
        assertArrayEquals(byteArrayOf(1), recipient.core.open(first).plaintext)
    }

    @Test
    fun lateMessagesOpenOnceAndDuplicatesStayRejectedAfterReload() {
        val a = Peer()
        val b = Peer()
        a.core.addContact(b.bundle)
        val first = a.core.seal(b.tag, byteArrayOf(1))
        assertArrayEquals(byteArrayOf(1), b.core.open(first).plaintext)
        assertArrayEquals(byteArrayOf(2), a.core.open(b.core.seal(a.tag, byteArrayOf(2))).plaintext)
        val late = a.core.seal(b.tag, byteArrayOf(3))
        val ahead = a.core.seal(b.tag, byteArrayOf(4))
        assertArrayEquals(byteArrayOf(4), b.core.open(ahead).plaintext)
        b.core = SignalCore(b)
        assertArrayEquals(byteArrayOf(3), b.core.open(late).plaintext)
        b.core = SignalCore(b)
        for (packet in listOf(first, late, ahead)) {
            try {
                b.core.open(packet)
                fail("A message was accepted twice in a persisted session")
            } catch (_: SignalCore.Failed) {
                // Only an already delivered message is refused.
            }
        }
        val next = a.core.seal(b.tag, byteArrayOf(5))
        assertArrayEquals(byteArrayOf(5), b.core.open(next).plaintext)
    }

    @Test fun liveEvidenceNeedsBothDirectionsAndRejectsTamper() {
        val a = Peer()
        val b = Peer()
        val ai = a.core.identityKey()
        val bi = b.core.identityKey()
        a.core.addContact(b.bundle)
        assertEquals(32, a.core.signalEvidence(bi))
        val msg = a.core.seal(b.tag, byteArrayOf(1))
        assertEquals(33, a.core.signalEvidence(bi))
        b.core.open(msg)
        assertEquals(34, b.core.signalEvidence(ai))
        val response = b.core.seal(a.tag, byteArrayOf(2))
        val broken = response.clone().also { it[it.lastIndex] = (it.last() + 1).toByte() }
        rejected { a.core.open(broken) }
        assertEquals(33, a.core.signalEvidence(bi))
        a.core.open(response)
        assertEquals(35, a.core.signalEvidence(bi))
        assertEquals(35, b.core.signalEvidence(ai))
        assertEquals(0, a.core.signalEvidence(Peer().core.identityKey()))
        a.core = SignalCore(a)
        assertEquals(32, a.core.signalEvidence(bi))
    }

    @Test
    fun ratchetDataInBothDirectionsBeforeAndAfterReload() {
        val a = Peer()
        val b = Peer()
        a.core.addContact(b.bundle)
        repeat(2) { phase ->
            if (phase == 1) {
                a.core = SignalCore(a)
                b.core = SignalCore(b)
            }
            val counts = IntArray(2)
            repeat(32) { index ->
                for ((direction, peers) in listOf(a to b, b to a).withIndex()) {
                    val (sender, recipient) = peers
                    val text = byteArrayOf(phase.toByte(), direction.toByte(), index.toByte())
                    val packet = sender.core.seal(recipient.tag, text)
                    if (recipient.hasRatchetData(packet)) counts[direction]++
                    assertArrayEquals(text, recipient.core.open(packet).plaintext)
                }
            }
            assertTrue("No ratchet data in one direction in phase $phase", counts.all { it > 0 })
            println("SPQR phase $phase: A to B ${counts[0]}/32, B to A ${counts[1]}/32")
        }
    }
}
