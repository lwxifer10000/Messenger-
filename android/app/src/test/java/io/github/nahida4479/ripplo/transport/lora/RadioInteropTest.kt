package io.github.nahida4479.ripplo.transport.lora

import org.junit.Assert.*
import org.junit.Test

class RadioInteropTest {
    // Encoded independently with meshtastic 2.7.11's generated Python protobufs.
    private fun hex(value: String) = value.chunked(2).map { it.toInt(16).toByte() }.toByteArray()
    private val peer = 0xddaaff01L
    private val channel = hex("521d08011217120c4e455645525f4558504f52541a054d756e746528011802")
    private val node = hex("22190881feabed0d12061204416c65783207084e1548e182404802")
    private val text = hex("122d0d01ffaadd15ffffffff1801220a0801120642756ec48321351e000000450000d8c06094ffffffffffffffff01")
    private val direct = hex("122d0d01ffaadd152a0000001801220a0801120642756ec48321351e000000450000d8c06094ffffffffffffffff01")
    private val other = hex("122d0d01ffaadd154d0000001801220a0801120642756ec48321351e000000450000d8c06094ffffffffffffffff01")
    private val mqtt = hex("122f0d01ffaadd15ffffffff1801220a0801120642756ec48321351e000000450000d8c06094ffffffffffffffff017001")
    private val tele = hex("122b0d01ffaadd152a000000180122080843120412020865351e000000450000d8c06094ffffffffffffffff01")
    private val ack = hex("122e0d01ffaadd152a0000001801220b08051202180035d2040000351e000000450000d8c06094ffffffffffffffff01")
    private fun received(raw: ByteArray) = LoraProto.parse(raw) as LoraProto.InPacket
    private fun inbox() = RadioInbox().apply {
        channel(LoraProto.parse(channel) as LoraProto.InChannel)
        remember(LoraProto.parse(node) as LoraProto.InNode)
    }

    @Test fun directMatchesOfficialBytes() {
        val expected = hex("0a1c1501ffaadd1801220a0801120642756ec4832135d204000048035001")
        assertArrayEquals(expected, LoraProto.textPacket(1, peer, 1234, "Bună!", 3))
    }

    @Test fun rejectOversizeOrInvalidDestination() {
        LoraProto.textPacket(0, LoraProto.BROADCAST, 1, "ă".repeat(100), 0)
        assertThrows(IllegalArgumentException::class.java) { LoraProto.textPacket(0, peer, 1, "ă".repeat(101), 3) }
        assertThrows(IllegalArgumentException::class.java) { LoraProto.textPacket(8, peer, 1, "x", 3) }
        assertThrows(IllegalArgumentException::class.java) { LoraProto.textPacket(0, 0, 1, "x", 3) }
    }

    @Test fun readsMetricsAndDoesNotExportChannelKey() {
        val inbox = inbox()
        inbox.receive(received(text), 42, 500)
        val snapshot = inbox.snapshot(42, true)
        val node = snapshot.getJSONObject("nodes").getJSONObject(peer.toString())
        assertEquals("Alex", node.getString("name"))
        assertEquals(78, node.getInt("battery"))
        assertEquals(4.09, node.getDouble("voltage"), .001)
        assertEquals(-108, node.getInt("rssi"))
        assertEquals(-6.75, node.getDouble("snr"), .001)
        assertEquals(2, node.getInt("hops"))
        assertFalse(snapshot.toString().contains("NEVER_EXPORT"))
        val ch = snapshot.getJSONArray("channels").getJSONObject(0)
        assertEquals("Munte", ch.getString("name"))
        assertTrue(ch.getBoolean("uplink"))
        inbox.receive(received(tele), 42, 999)
        assertEquals(101, inbox.snapshot(42,true).getJSONObject("nodes").getJSONObject(peer.toString()).getInt("battery"))
    }

    @Test fun filtersMqttOtherRecipientsAndDuplicateFrames() {
        val inbox = inbox()
        for (f in listOf(other, mqtt, direct, direct)) inbox.receive(received(f), 42, 1000)
        val rows = inbox.snapshot(42, true).getJSONArray("messages")
        assertEquals(1, rows.length())
        assertEquals(42, rows.getJSONObject(0).getInt("to"))
        assertEquals("Bună!", rows.getJSONObject(0).getString("text"))
        assertEquals(0, inbox.snapshot(42, false).getJSONArray("messages").length())
    }

    @Test fun validatesSessionChannelAndAddressThenTracksAck() {
        val inbox = inbox()
        val key = inbox.snapshot(42,true).getString("session")
        assertThrows(IllegalArgumentException::class.java) { inbox.enqueue("stale",42,peer,1,1234,"x") }
        assertThrows(IllegalArgumentException::class.java) { inbox.enqueue(key,42,peer,0,1234,"x") }
        assertThrows(IllegalArgumentException::class.java) { inbox.enqueue(key,42,123,1,1234,"x") }
        inbox.enqueue(key,42,peer,1,1234,"x")
        fun status() = inbox.snapshot(42,true).getJSONArray("messages").getJSONObject(0).getString("state")
        assertEquals("queued",status())
        inbox.written(1234,true)
        assertEquals("radio",status())
        inbox.receive(received(ack),42,1000)
        assertEquals("ack",status())
    }

    @Test fun serialFramesResynchronizeAcrossReads() {
        val stream = hex("009494c3ffff") + SerialFrames.frame(text) + SerialFrames.frame(direct)
        val decoder = SerialFrames()
        val packets = mutableListOf<ByteArray>()
        for (byte in stream) decoder.feed(byteArrayOf(byte), 1) { packets.add(it) }
        assertEquals(2,packets.size)
        assertArrayEquals(text,packets[0])
        assertArrayEquals(direct,packets[1])
    }

    @Test fun sessionSeparatesMessengerFromRadioAndRejectsFallback() {
        for (selected in listOf("usb:test", "ble:other")) {
            val writes = java.util.concurrent.LinkedBlockingQueue<ByteArray>()
            val radio = object : LoraRadio {
                override val id = "usb:test"
                override val name = "Test"
                override val link = "usb"
                override fun write(message: ByteArray) { writes.add(message) }
                override fun close() {}
            }
            val session = LoraSession(true, {}, { fail("Unexpected Messenger packet") }, {}, configId = 123)
            fun state() = org.json.JSONObject().also { session.addSurvey(it) }.getJSONObject("meshtastic")
            try {
                session.attach(radio, selected)
                assertNotNull(writes.poll()) // wantConfig
                for (frame in listOf(hex("1a02082a"), channel, node, hex("387b"), direct)) {
                    session.onFromRadio(frame)
                }
                assertTrue(session.ready)
                val token = state().getString("session")
                if (selected != radio.id) {
                    assertFalse(state().getBoolean("enabled"))
                    assertEquals(0, state().getJSONArray("messages").length())
                    assertFalse(session.sendText(token, 1, peer, "Bună!"))
                    continue
                }
                assertEquals(1, state().getJSONArray("messages").length())
                assertTrue(session.sendText(token, 1, peer, "Bună!"))
                val sent = writes.poll(2, java.util.concurrent.TimeUnit.SECONDS)!!
                assertEquals(10, sent[0].toInt()) // ToRadio.packet
                sent[0] = 18 // FromRadio.packet
                val frame = received(sent)
                assertEquals(LoraProto.PORT_TEXT, frame.port)
                assertEquals(peer, frame.to)
                assertEquals("Bună!", frame.payload.toString(Charsets.UTF_8))
                session.onFromRadio(channel)
                assertNotEquals(token, state().getString("session"))
                assertThrows(IllegalArgumentException::class.java) { session.sendText(token, 1, peer, "old") }
            } finally {
                session.end()
            }
        }
    }

    @Test fun limitsSessionToOneHundredMessages() {
        val inbox = inbox()
        val key = inbox.snapshot(42,true).getString("session")
        for (id in 1L..110L) inbox.enqueue(key,42,peer,1,id,"message")
        val messages = inbox.snapshot(42,true).getJSONArray("messages")
        assertEquals(100,messages.length())
        assertEquals(11,messages.getJSONObject(0).getInt("id"))
    }
}
