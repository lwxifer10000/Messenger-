package io.github.nahida4479.ripplo.transport.lora

import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit

class RadioHistoryTest {
    @get:Rule val temp = TemporaryFolder()
    private val secret = ByteArray(32) { it.toByte() }
    private fun store() = RadioHistory(temp.root) { secret }
    private fun hex(s: String) = s.chunked(2).map { it.toInt(16).toByte() }.toByteArray()
    private val channel = hex("521d08011217120c4e455645525f4558504f52541a054d756e746528011802")
    private val message = hex("122d0d01ffaadd15ffffffff1801220a0801120642756ec48321351e000000450000d8c06094ffffffffffffffff01")
    private val peer = 0xddaaff01L
    private val point = hex("0d080c3a1b150036a4f82580e14e68b80120")
    private val sendPoint = hex("0a28152b00000018012216080312120d080c3a1b150036a4f82580e14e68b8012035d204000048035001")
    private val receivePoint = hex("122d0d2a000000152b00000018012216080312120d080c3a1b150036a4f82580e14e68b8012035d204000048035001")
    private fun box(id: Long = 42, config: ByteArray = channel) = RadioInbox().apply {
        channel(LoraProto.parse(config) as LoraProto.InChannel)
        remember(LoraProto.parse(hex("22190881feabed0d12061204416c65783207084e1548e182404802")) as LoraProto.InNode)
        restore(store(), id)
    }
    private fun RadioInbox.rows() = snapshot(42, true).getJSONArray("messages")
    private fun RadioInbox.key() = snapshot(42, true).getString("session")
    private fun RadioInbox.transmit() {
        enqueue(key(), 42, peer, 1, 1234, "Mesaj privat")
        sending(1234)
        written(1234, true)
    }

    @Test fun encryptedHistoryReopensPerRadioWithoutReplaying() {
        val b = box()
        b.transmit()
        b.receive(LoraProto.parse(message) as LoraProto.InPacket, 42, 10000000)
        val f = temp.root.listFiles()!!.single()
        val raw = f.readBytes().toString(Charsets.ISO_8859_1)
        assertFalse(raw.contains("Mesaj privat"))
        assertFalse(raw.contains("NEVER_EXPORT"))
        val restored = box()
        restored.receive(LoraProto.parse(message) as LoraProto.InPacket, 42, 10000001)
        assertEquals(2, restored.rows().length())
        assertEquals("unconfirmed", restored.rows().getJSONObject(1).getString("state"))
        assertEquals("Bună!", restored.rows().getJSONObject(0).getString("text"))
        assertEquals(0, box(43).rows().length())
        assertEquals(1, store().list().getJSONArray("items").length())
        assertFalse(store().messages(42).toString().contains("channels"))
        assertTrue(restored.clear(store(), 42))
        assertEquals(0, box().rows().length())
        assertEquals(0, store().list().getJSONArray("items").length())
    }

    @Test fun corruptedArchiveNeverBecomesPlaintextOrGetsOverwritten() {
        box().transmit()
        val f = temp.root.listFiles()!!.single()
        val broken = f.readBytes().apply { this[lastIndex] = (this[lastIndex].toInt() xor 1).toByte() }
        f.writeBytes(broken)
        val b = box()
        assertTrue(b.snapshot(42, true).getBoolean("historyError"))
        assertEquals(0, b.rows().length())
        b.transmit()
        assertArrayEquals(broken, f.readBytes())
        assertTrue(store().list().getBoolean("unavailable"))
    }

    @Test fun changedChannelAndOtherIdentityCannotAccessOldMessages() {
        box().transmit()
        assertNull(RadioHistory(temp.root) { ByteArray(32) }.load(42))
        assertEquals(0, box(config = channel.copyOf().apply { this[10] = 9 }).rows().length())
        assertNull(store().load(42))
    }

    @Test fun retryIsExplicitBoundedAndUsesOriginalDestination() {
        box().transmit()
        val b = box()
        assertNull(b.retry("stale", 42, peer, 1, 1234))
        assertNull(b.retry(b.key(), 42, 43, 1, 1234))
        assertNull(b.retry(b.key(), 42, LoraProto.BROADCAST, 1, 1234))
        repeat(2) {
            assertEquals("Mesaj privat", b.retry(b.key(), 42, peer, 1, 1234))
            assertNull(b.retry(b.key(), 42, peer, 1, 1234))
            assertTrue(b.sending(1234))
            b.written(1234, false)
        }
        val again = box()
        assertNull(again.retry(again.key(), 42, peer, 1, 1234))
        assertEquals(1, again.rows().length())
    }

    @Test fun incompleteHandshakeDoesNotEraseHistory() {
        box().transmit()
        val offline = RadioInbox()
        offline.restore(store(), 42)
        assertTrue(offline.snapshot(42, true).getBoolean("historyError"))
        assertEquals(1, box().rows().length())
    }

    @Test fun delayedAckCancelsQueuedRetry() {
        box().transmit()
        val b = box()
        assertNotNull(b.retry(b.key(), 42, peer, 1, 1234))
        b.receive(LoraProto.InPacket(peer, 5, byteArrayOf(24,0),42,1,7,null,null,false,1234,0),42,1000)
        assertFalse(b.sending(1234))
        assertEquals("ack", box().rows().getJSONObject(0).getString("state"))
    }

    @Test fun positionMatchesOfficialPacketsAndDoesNotPersist() {
        assertArrayEquals(point, LoraProto.positionBytes(456789000, -123456000, 1750000000))
        assertArrayEquals(sendPoint, LoraProto.userPacket(1,43,1234,3,point,3))
        val b = box(43)
        repeat(2) { b.receive(LoraProto.parse(receivePoint) as LoraProto.InPacket,43,1750000010000) }
        assertEquals(1,b.rows().length())
        assertEquals("geo:45.6789000,-12.3456000", b.rows().getJSONObject(0).getString("text"))
        assertNull(store().load(43))
        assertEquals(0,box(43).rows().length())
        assertNull(LoraProto.coordinates(hex("0d01000000")))
        assertNull(LoraProto.coordinates(hex("0d000000001500000000")))
        assertThrows(IllegalArgumentException::class.java) { LoraProto.positionBytes(900000001,10,1) }
        val other = box()
        other.receive(LoraProto.parse(receivePoint) as LoraProto.InPacket,44,1750000010000)
        assertEquals(0,other.rows().length())
    }

    @Test fun reconnectionDoesNotAutomaticallySendAndManualRetryReusesId() {
        box().transmit()
        val queue = LinkedBlockingQueue<ByteArray>()
        val r = object : LoraRadio {
            override val name = "Test"
            override val id = "usb:test"
            override val link = "usb"
            override fun write(message: ByteArray) { queue.add(message) }
            override fun close() {}
        }
        val s = LoraSession(true, {}, { fail() }, {}, history = store(), configId = 123)
        try {
            s.attach(r,r.id)
            queue.take()
            for (p in listOf(hex("1a02082a"),channel,hex("22190881feabed0d12061204416c65783207084e1548e182404802"),hex("387b"))) s.onFromRadio(p)
            val state = JSONObject().also { s.addSurvey(it) }.getJSONObject("meshtastic")
            assertEquals(1,state.getJSONArray("messages").length())
            assertTrue(queue.isEmpty())
            assertTrue(s.retryText(state.getString("session"),1,peer,1234))
            val tx = queue.poll(2,TimeUnit.SECONDS)!!.apply { this[0] = 18 }
            val decoded = LoraProto.parse(tx) as LoraProto.InPacket
            assertEquals(1234L,decoded.id)
            assertEquals(peer,decoded.to)
            assertFalse(s.retryText(state.getString("session"),1,peer,1234))
        } finally { s.end() }
    }
}
