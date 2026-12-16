package io.github.nahida4479.ripplo.transport.lora

import org.junit.Assert.*
import org.junit.Test
import org.junit.Rule
import org.junit.rules.TemporaryFolder

class RadioPhotosTest {
    @get:Rule val temp = TemporaryFolder()
    private val source = "503c" + "12".repeat(2448)
    private val digest = "f1".repeat(32)
    private val sender = RadioPhotos()
    private val receiver = RadioPhotos()
    private fun start(): List<RadioPhotos.Frame> {
        assertTrue(sender.action(43,1,"start","",source,digest))
        assertFalse(sender.action(43,1,"start","",source,digest))
        val frames = generateSequence { sender.next()?.also { sender.written(it) } }.toList()
        assertEquals(13, frames.size)
        assertTrue(frames.all { it.bytes.size <= 218 })
        return frames
    }

    @Test fun reorderDropReportRepairConfirmAndRequestOriginal() {
        val frames = start()
        val id = frames.first().id
        for (f in frames.reversed()) if (f.op !in setOf(0,7,12)) {
            assertTrue(receiver.receive(42,1,f.bytes,123))
            assertFalse(receiver.receive(42,1,f.bytes,123))
        }
        assertEquals("",receiver.snapshot(false).getJSONObject(0).getString("data"))
        val rx = RadioPhotos().apply { restore(receiver.snapshot(true)) { true } }
        fun report(action: String) {
            assertTrue(rx.action(42,1,action,id,"",""))
            val f = rx.next()!!
            assertFalse(sender.receive(44,1,f.bytes,555))
            assertFalse(sender.receive(43,2,f.bytes,555))
            assertTrue(sender.receive(43,1,f.bytes,555))
            rx.written(f)
            assertNull(sender.next())
        }
        assertFalse(rx.action(42,1,"original",id,"",""))
        report("report")
        assertTrue(sender.action(43,1,"repair",id,"",""))
        for (i in listOf(0,7,12)) {
            val f = sender.next()!!
            assertEquals(i,f.op)
            sender.written(f)
            rx.receive(42,1,f.bytes,777)
        }
        assertNull(sender.next())
        assertEquals(source,rx.snapshot(false).getJSONObject(0).getString("data"))
        assertFalse(rx.snapshot(false).toString().contains(digest))
        report("report")
        assertTrue(sender.snapshot(false).getJSONObject(0).getBoolean("confirmed"))
        assertFalse(sender.action(43,1,"repair",id,"",""))
        report("original")
        assertTrue(sender.snapshot(false).getJSONObject(0).getBoolean("requested"))
    }

    @Test fun rejectCorruptTruncatedAndUnboundedFrames() {
        val frames = start()
        val f = frames.first().bytes
        for (bad in listOf(ByteArray(0),f.copyOf(37),f+1.toByte(),f.clone().apply { this[3]=13 },
            f.clone().apply { this[4]=100 },f.clone().apply { this[0]=1 })) {
            assertFalse(receiver.receive(42,1,bad,555))
        }
        frames.last().bytes[30]=99
        for (part in frames) receiver.receive(42,1,part.bytes,1)
        val info = receiver.snapshot(false).getJSONObject(0)
        assertTrue(info.getBoolean("corrupt"))
        assertEquals("",info.getString("data"))
        assertNull(receiver.next())
        for (i in 1L..40L) receiver.receive(i,1,f,1)
        assertEquals(12,receiver.snapshot(false).length())
    }

    private fun box(me: Long, marker: Int = 1) = RadioInbox().apply {
        channel(LoraProto.InChannel(1,2,"RO",false,byteArrayOf(marker.toByte())))
        restore(RadioHistory(temp.root) { ByteArray(32) },me)
    }
    private fun RadioInbox.key() = snapshot(42,true).getString("session")
    @Test fun sessionAndChannelBoundEncryptedResume() {
        val b = box(42)
        val peer = 43L
        b.receive(LoraProto.InPacket(peer,1,"x".toByteArray(),42,1,123,null,null,false,0,0),42,11)
        assertFalse(b.photo(b.key(),1,LoraProto.BROADCAST,"start","",source,digest))
        assertFalse(b.photo("old",1,peer,"start","",source,digest))
        assertTrue(b.photo(b.key(),1,peer,"start","",source,digest))
        val f = b.nextPhoto()!!
        b.photoWritten(f)
        assertFalse(temp.root.listFiles()!!.single().readText().contains(digest))
        val c = box(42)
        assertNull(c.nextPhoto())
        assertTrue(c.photo(c.key(),1,peer,"resume",f.id,"",""))
        assertEquals(1,c.nextPhoto()!!.op)
        assertTrue(c.photo(c.key(),1,peer,"pause",f.id,"",""))
        assertNull(c.nextPhoto())
        assertFalse(box(42,2).photo(c.key(),1,peer,"resume",f.id,"",""))
        assertEquals(0,box(42,2).snapshot(42,true).getJSONArray("photos").length())
    }

    @Test fun onlyDirectAndNoMqttAndArchiveCanBeErased() {
        val b = box(43)
        val frames = start()
        fun deliver(to: Long, channel: Int, mqtt: Boolean, i: Int = 0) {
            b.receive(LoraProto.InPacket(42,256,frames[i].bytes,to,channel,123,null,null,mqtt,0,0),43,1000)
        }
        deliver(43,1,true)
        deliver(44,1,false)
        deliver(LoraProto.BROADCAST,1,false)
        deliver(43,2,false)
        assertEquals(0,b.snapshot(43,true).getJSONArray("photos").length())
        for (i in frames.indices) deliver(43,1,false,i)
        val store = RadioHistory(temp.root) { ByteArray(32) }
        assertEquals(1,store.list().getJSONArray("items").getJSONObject(0).getInt("photos"))
        assertEquals(source,store.messages(43).getJSONArray("photos").getJSONObject(0).getString("data"))
        assertFalse(b.snapshot(43,false).has("photos"))
        assertTrue(b.clear(store,43))
        assertEquals(0,store.list().getJSONArray("items").length())
    }

    @Test fun rateLimitAndRetryCeiling() {
        val pace = PhotoPacer()
        assertTrue(pace.take(10))
        assertFalse(pace.take(30009))
        assertTrue(pace.take(30010))
        val id = start().first().id
        repeat(2) {
            assertTrue(sender.action(43,1,"repair",id,"",""))
            repeat(13) { sender.written(sender.next()!!) }
        }
        assertFalse(sender.action(43,1,"repair",id,"",""))
        assertTrue(sender.action(43,1,"remove",id,"",""))
        assertEquals(0,sender.snapshot(false).length())
    }

    @Test fun directPrivatePortMatchesMeshtasticProtobuf() {
        fun hex(s: String) = s.chunked(2).map { it.toInt(16).toByte() }.toByteArray()
        val sent = hex("0a63152b00000018012253088002124e4d5031000034000102030405060786e338e217cbee593c1a7fcc0202000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f202122232425262728292a2b2c2d2e2f012335d20400004803")
        val received = hex("12680d2a000000152b00000018012253088002124e4d5031000034000102030405060786e338e217cbee593c1a7fcc0202000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f202122232425262728292a2b2c2d2e2f012335d20400004803")
        val m = LoraProto.parse(received) as LoraProto.InPacket
        assertEquals(256, m.port)
        assertArrayEquals(sent,LoraProto.userPacket(1,43,1234,LoraProto.PORT_APP,m.payload,3))
        assertTrue(receiver.receive(m.from,m.channel,m.payload,10))
        assertEquals("0202000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f202122232425262728292a2b2c2d2e2f0123",receiver.snapshot(false).getJSONObject(0).getString("data"))
    }

    @Test fun scheduledPhotoGoesOnlyToTheReviewedNode() {
        fun hex(s: String) = s.chunked(2).map { it.toInt(16).toByte() }.toByteArray()
        val tx = java.util.concurrent.LinkedBlockingQueue<ByteArray>()
        val r = object : LoraRadio {
            override val name = "Test"
            override val id = "usb:test"
            override val link = "usb"
            override fun write(message: ByteArray) { if (message.size > 100) tx.add(message) }
            override fun close() {}
        }
        val s = LoraSession(true, {}, { fail() }, {}, history = RadioHistory(temp.root) { ByteArray(32) }, configId = 123)
        try {
            s.attach(r,r.id)
            for (p in listOf("1a02082a","521d08011217120c4e455645525f4558504f52541a054d756e746528011802",
                "22190881feabed0d12061204416c65783207084e1548e182404802","387b")) s.onFromRadio(hex(p))
            val state = org.json.JSONObject().also { s.addSurvey(it) }.getJSONObject("meshtastic")
            assertTrue(s.photo(state.getString("session"),1,0xddaaff01L,"start","",source,digest))
            val frame = tx.poll(9,java.util.concurrent.TimeUnit.SECONDS)!!.apply { this[0]=18 }
            val decoded = LoraProto.parse(frame) as LoraProto.InPacket
            assertEquals(256, decoded.port)
            assertEquals(1,decoded.channel)
            assertEquals(0xddaaff01L, decoded.to)
            assertTrue(receiver.receive(42,1,decoded.payload,1))
            assertEquals(1,receiver.snapshot(false).getJSONObject(0).getInt("have"))
        } finally { s.end() }
    }

    @Test fun telemetryBlocksOnlyPhotosOnABusyChannel() {
        val b = box(42)
        val now = System.currentTimeMillis()
        b.receive(LoraProto.InPacket(43,1,"x".toByteArray(),42,1,123,null,null,false,0,0),42,now)
        assertTrue(b.photo(b.key(),1,43,"start","",source,digest))
        fun load(pct: Float) {
            val raw = java.nio.ByteBuffer.allocate(7).order(java.nio.ByteOrder.LITTLE_ENDIAN)
                .put(18).put(5).put(29).putFloat(pct).array()
            b.receive(LoraProto.InPacket(42,67,raw,42,1,123,null,null,false,0,0),42,now)
        }
        load(35f)
        assertNull(b.nextPhoto())
        b.enqueue(b.key(),42,43,1,17,"text")
        assertTrue(b.sending(17))
        load(5f)
        assertNotNull(b.nextPhoto())
    }
}
