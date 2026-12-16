package io.github.nahida4479.ripplo.transport.lora

import org.junit.Assert.*
import org.junit.Test

class RadioAtlasTest {
    private fun hex(value: String) = value.chunked(2).map { it.toInt(16).toByte() }.toByteArray()
    private val raw = hex("221e087b1a120dc029371b15a0c6430f18fa042580e14e683206084c28b1a803")
    private val env = hex("1a0f0d000020c01500006a421d00906b44")
    private val inbox = RadioInbox()
    private fun node(enabled: Boolean = true, atlas: Boolean = true) =
        inbox.snapshot(42, enabled, atlas).getJSONObject("nodes").getJSONObject("123")
    private val channel = LoraProto.InChannel(0, 1, "RO", false, byteArrayOf(1))
    private fun packet(id: Long, port: Int = 67, payload: ByteArray = env, to: Long = 42, mqtt: Boolean = false) =
        LoraProto.InPacket(123, port, payload, to, 0, id, -3.25f, -93, mqtt, 0, 0)

    @Test fun cachedStationFixOnlyInSelectedAtlas() {
        inbox.remember(LoraProto.parse(raw) as LoraProto.InNode)
        assertFalse(node(atlas = false).has("geo"))
        assertFalse(node(enabled = false).has("geo"))
        assertEquals("geo:45.6600000,25.6100000", node().getString("geo"))
        assertEquals(1750000000000L, node().getLong("fixAt"))
        assertEquals(634, node().getInt("altitude"))
        assertEquals(54321L, node().getLong("uptime"))
        assertEquals(76, node().getInt("battery"))
    }

    @Test fun environmentDoesNotReplaceDeviceMetrics() {
        inbox.remember(LoraProto.parse(raw) as LoraProto.InNode)
        inbox.receive(packet(1), 42, 1000)
        val n = node()
        assertEquals(-2.5, n.getDouble("temperature"), .001)
        assertEquals(58.5, n.getDouble("humidity"), .001)
        assertEquals(942.25, n.getDouble("pressure"), .001)
        assertEquals(1000L, n.getLong("environmentAt"))
        assertEquals(76, n.getInt("battery"))
    }

    @Test fun boundSamplesAndIgnoreDuplicatesAndMqtt() {
        for (i in 1L..40L) repeat(2) { inbox.receive(packet(i),42,i) }
        inbox.receive(packet(41, mqtt = true),42,41)
        assertFalse(node(atlas = false).has("samples"))
        val points = node().getJSONArray("samples")
        assertEquals(32, points.length())
        assertEquals(9L, points.getJSONArray(0).getLong(0))
        assertEquals(40L, points.getJSONArray(31).getLong(0))
        assertEquals(-93, points.getJSONArray(0).getInt(1))
        assertEquals(-3.25, points.getJSONArray(0).getDouble(2), .01)
    }

    @Test fun wrongRecipientAndMqttNeverAddPositions() {
        inbox.channel(channel)
        val data = LoraProto.positionBytes(460000000, 250000000, 1760000000)
        inbox.receive(packet(1,3,data,55),42,1760000000000L)
        inbox.receive(packet(2,3,data,mqtt=true),42,1760000000000L)
        assertFalse(node().has("geo"))
        inbox.receive(packet(3,3,data),42,1760000000000L)
        inbox.remember(LoraProto.parse(raw) as LoraProto.InNode)
        assertEquals("geo:46.0000000,25.0000000", node().getString("geo"))
        assertEquals(0, inbox.snapshot(42, true, true).getJSONArray("messages").length())
        inbox.channel(channel, true)
        assertFalse(node().has("geo"))
    }

    @Test fun missingOrOutOfRangeCoordinatesAreNotZeroMarkers() {
        assertNull(LoraProto.fix(byteArrayOf(), 1))
        assertNull(LoraProto.fix(hex("0d000000001500000000"), 1))
        assertNull(LoraProto.fix(hex("0dffffff7f1500000000"), 1))
        assertEquals(0L, LoraProto.fix(LoraProto.positionBytes(11, -22, 1750000000),1)!!.at)
    }
}
