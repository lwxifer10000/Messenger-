package io.github.nahida4479.ripplo.transport.lora

import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit

class RadioFieldTest {
    private fun hex(value: String) = value.chunked(2).map { it.toInt(16).toByte() }.toByteArray()
    // Python meshtastic 2.7.11. The PSK and passkey are dummy values used only in tests.
    private val reportFrame = hex("5226080112201210787878787878787878787878787878781a04436f7274280130013a02080d1802")
    private val beforeFrame = hex("1226080112201210787878787878787878787878787878781a04436f7274280130013a02080d1802aa060974656d706f72617279")
    private val readFrame = hex("0a16152a0000002208080612020802180135d20400005001")
    private val afterFrame = hex("1227080112211210787878787878787878787878787878781a07506f746563c48330013a02080d1802aa060974656d706f72617279")
    private val writeFrame = hex("0a48152a000000223a080612368a0227080112211210787878787878787878787878787878781a07506f746563c48330013a02080d1802aa060974656d706f7261727935d20400005001")
    private val original = LoraProto.parse(reportFrame) as LoraProto.InChannel

    @Test fun adminPacketsMatchIndependentEncodingAndPreserveSettings() {
        assertArrayEquals(readFrame, LoraProto.readChannel(42, 1234, 1))
        val raw = LoraProto.reviseSecondary(beforeFrame, original, "Potecă", true)
        assertArrayEquals(LoraProto.channelReply(afterFrame), raw)
        assertArrayEquals(writeFrame, LoraProto.writeChannel(42, 1234, raw, LoraProto.passkey(beforeFrame)))
        val snapshot = RadioInbox().apply { channel(original) }.snapshot(42, true).toString()
        assertFalse(snapshot.contains("xxxx"))
        assertFalse(snapshot.contains("temporary"))
        assertFalse(snapshot.contains("digest"))
    }

    @Test fun staleKeyPrimaryAndInvalidNamesNeverWrite() {
        val changed = beforeFrame.copyOf().apply { this[10] = 9 }
        assertThrows(IllegalArgumentException::class.java) {
            LoraProto.reviseSecondary(changed, original, "Potecă", false)
        }
        val primary = LoraProto.channelReply(beforeFrame).apply { this[lastIndex] = 1 }
        assertThrows(IllegalArgumentException::class.java) { LoraProto.writeChannel(42, 1, primary, null) }
        assertThrows(IllegalArgumentException::class.java) { LoraProto.readChannel(LoraProto.BROADCAST, 5, 1) }
        for (invalid in listOf("admin", "AdMin", "a\nb", "", "  ", "î".repeat(6))) {
            assertThrows(IllegalArgumentException::class.java) {
                LoraProto.reviseSecondary(beforeFrame, original, invalid, false)
            }
        }
    }

    private fun unpack(message: ByteArray) =
        LoraProto.parse(message.copyOf().apply { this[0] = 18 }) as LoraProto.InPacket

    private open class Radio(override val link: String = "usb") : LoraRadio {
        override val id = "$link:local"
        override val name = "Test"
        val output = LinkedBlockingQueue<ByteArray>()
        override fun write(message: ByteArray) { output.add(message) }
        override fun close() {}
    }

    private fun editTrial(peer: Long, verify: Boolean, expected: String, writes: Int) {
        val editor = ChannelEditor(60)
        val radio = object : Radio() {
            override fun write(message: ByteArray) {
                super.write(message)
                val m = unpack(message)
                assertEquals(42L, m.to)
                assertEquals(6, m.port)
                if (output.size == 2) return
                val result = if (verify && output.size == 3) afterFrame else beforeFrame
                editor.receive(LoraProto.InPacket(peer, 6, result, 42, 0, 4, null, null, false, m.id, 0))
            }
        }
        var committed = false
        val status = editor.edit(radio, 42, original, "Potecă", true, { true }) {
            committed = it.name == "Potecă" && !it.uplink
            committed
        }
        assertEquals(expected, status)
        assertEquals(writes, radio.output.size)
        assertEquals(status == "verified", committed)
    }

    @Test fun editRequiresReadBack() = editTrial(42, true, "verified", 3)
    @Test fun ackAloneIsNotSuccess() = editTrial(42, false, "unverified", 3)
    @Test fun ignoreAdminResponseFromOtherNode() = editTrial(43, true, "unchanged", 1)

    private fun fixed(n: Long) = ByteArray(4) { (n ushr (8 * it)).toByte() }
    private fun wrap(data: ByteArray) = byteArrayOf(18, data.size.toByte()) + data
    private fun snapshot(s: LoraSession) = JSONObject().also { s.addSurvey(it) }.getJSONObject("meshtastic")
    private fun boot(radio: Radio, me: Int, peer: Int): LoraSession {
        val session = LoraSession(true, {}, { fail("unexpected application message") }, {}, configId = 123)
        session.attach(radio, radio.id)
        assertNotNull(radio.output.poll())
        session.onFromRadio(byteArrayOf(26, 2, 8, me.toByte()))
        session.onFromRadio(reportFrame)
        session.onFromRadio(byteArrayOf(34, 2, 8, peer.toByte()))
        session.onFromRadio(hex("387b"))
        return session
    }

    @Test fun tcpDoesNotPermitEditing() {
        val r = Radio("tcp")
        val s = boot(r, 42, 43)
        try {
            val state = snapshot(s)
            assertFalse(state.getBoolean("canEdit"))
            assertFalse(s.editChannel(state.getString("session"), 1, "Alt", false) { fail() })
            assertTrue(r.output.isEmpty())
        } finally { s.end() }
    }

    @Test fun twoRadiosDirectRoundTripWithoutNetwork() {
        val a = Radio()
        val b = Radio()
        val left = boot(a, 42, 43)
        val right = boot(b, 43, 42)
        fun relay(source: LoraSession, wire: Radio, dest: LoraSession, body: String) {
            val own = snapshot(source)
            val to = snapshot(dest).getLong("self")
            val from = own.getLong("self")
            assertTrue(source.sendText(own.getString("session"), 1, to, body))
            val tx = wire.output.poll(2, TimeUnit.SECONDS)!!
            val pkt = unpack(tx)
            assertEquals(to, pkt.to)
            val frame = wrap(byteArrayOf(13) + fixed(from) + tx.copyOfRange(2, tx.size))
            repeat(2) { dest.onFromRadio(frame) }
            val rx = snapshot(dest).getJSONArray("messages")
            assertEquals(body, rx.getJSONObject(rx.length() - 1).getString("text"))
            assertEquals(1, (0 until rx.length()).count { rx.getJSONObject(it).getString("text") == body })
            // Routing ACK with the packet's request ID.
            source.onFromRadio(wrap(byteArrayOf(13) + fixed(to) + byteArrayOf(21) + fixed(from) +
                hex("1801220b08051202180035") + fixed(pkt.id)))
            val sent = snapshot(source).getJSONArray("messages")
            val last = sent.getJSONObject(sent.length() - 1)
            assertEquals("ack", last.getString("state"))
            assertTrue(last.getLong("ackMs") >= 0)
        }
        try {
            relay(left, a, right, "Mă auzi?")
            relay(right, b, left, "Da, recepție bună.")
        } finally { left.end(); right.end() }
    }

    @Test fun timeoutAllowsLateAckAndIgnoresLaterFailure() {
        var clock = 0L
        val inbox = RadioInbox { clock }
        inbox.channel(original)
        inbox.remember(LoraProto.parse(hex("2202082b")) as LoraProto.InNode)
        fun row() = inbox.snapshot(42, true).getJSONArray("messages").getJSONObject(0)
        inbox.enqueue(inbox.snapshot(42, true).getString("session"), 42, 43, 1, 5678, "test")
        inbox.sending(5678)
        inbox.written(5678, true)
        clock = 119999
        assertFalse(inbox.expire())
        clock++
        assertTrue(inbox.expire())
        assertEquals("unconfirmed", row().getString("state"))
        clock += 50
        fun route(error: Int) = inbox.receive(LoraProto.InPacket(43, 5, byteArrayOf(24, error.toByte()), 42, 1, 10, null, null, false, 5678, 0), 42, 0)
        route(0)
        route(1)
        assertEquals("ack", row().getString("state"))
        assertEquals(120050, row().getInt("ackMs"))
    }

    @Test fun sessionVerifiesThenInvalidatesEarlierDraft() {
        val radio = Radio("ble")
        val session = boot(radio, 42, 43)
        val results = LinkedBlockingQueue<String>()
        val token = snapshot(session).getString("session")
        fun answer(content: ByteArray) {
            val read = unpack(radio.output.poll(2, TimeUnit.SECONDS)!!)
            assertEquals(6, read.port)
            val payload = hex("080612") + content.size.toByte() + content + byteArrayOf(53) + fixed(read.id)
            session.onFromRadio(wrap(hex("0d2a000000152a00000022") + payload.size.toByte() + payload))
        }
        try {
            assertTrue(snapshot(session).getBoolean("canEdit"))
            assertFalse(session.editChannel("old", 1, "Alt", false) { fail() })
            assertFalse(session.editChannel(token, 0, "Alt", false) { fail() })
            assertTrue(radio.output.isEmpty())
            assertTrue(session.editChannel(token, 1, "Potecă", true) { results.add(it) })
            assertFalse(session.sendText(token, 1, 43, "old"))
            answer(beforeFrame)
            val write = unpack(radio.output.poll(2, TimeUnit.SECONDS)!!)
            assertArrayEquals(unpack(writeFrame).payload, write.payload)
            answer(afterFrame)
            assertEquals("verified", results.poll(2, TimeUnit.SECONDS))
            val current = snapshot(session)
            assertNotEquals(token, current.getString("session"))
            val c = current.getJSONArray("channels").getJSONObject(0)
            assertEquals("Potecă", c.getString("name"))
            assertFalse(c.getBoolean("uplink"))
            assertThrows(IllegalArgumentException::class.java) { session.sendText(token, 1, 43, "old") }
        } finally { session.end() }
    }
}
