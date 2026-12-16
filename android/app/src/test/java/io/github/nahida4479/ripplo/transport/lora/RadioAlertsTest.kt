package io.github.nahida4479.ripplo.transport.lora

import org.junit.Assert.*
import org.junit.Test
import org.junit.Rule
import org.junit.rules.TemporaryFolder

class RadioAlertsTest {
    @get:Rule val temp = TemporaryFolder()
    private val store by lazy { RadioHistory(temp.root) { ByteArray(32) } }
    private val events = mutableListOf<RadioEvent>()
    private fun box() = RadioInbox(onArrival = { events.add(it) }).apply {
        channel(LoraProto.InChannel(0,1,"Munte",false,byteArrayOf(1)))
        restore(store,42)
    }
    private fun RadioInbox.state() = snapshot(42,true)
    private fun RadioInbox.token() = state().getString("session")
    private fun RadioInbox.unread() = state().getJSONArray("messages").let { rows ->
        (0 until rows.length()).map { rows.getJSONObject(it).getString("unread") }.filter { it.isNotBlank() }
    }
    private fun RadioInbox.packet(id: Long, to: Long = 42, from: Long = 43, port: Int = 1,
                                  mqtt: Boolean = false, data: ByteArray = "Bună".toByteArray()) {
        receive(LoraProto.InPacket(from,port,data,to,0,id,null,null,mqtt,0,0),42,1234567)
    }

    @Test fun optInFiltersAndForeground() {
        for (event in RadioEvent.values()) {
            assertFalse(AlertPolicy().permits(event,600,false))
            assertFalse(AlertPolicy("all").permits(event,600,true))
            assertTrue(AlertPolicy("all").permits(event,600,false))
        }
        val direct = AlertPolicy("direct", photos=false)
        assertTrue(direct.permits(RadioEvent.DIRECT,123,false))
        assertFalse(direct.permits(RadioEvent.CHANNEL,123,false))
        assertFalse(direct.permits(RadioEvent.PHOTO,123,false))
        assertFalse(direct.permits(RadioEvent.REQUEST,123,false))
        assertTrue(direct.copy(photos=true).permits(RadioEvent.REQUEST,123,false))
        assertEquals(direct,AlertPolicy.parse(direct.json()))
        assertThrows(IllegalArgumentException::class.java) { direct.copy(mode="unknown") }
        assertThrows(IllegalArgumentException::class.java) { direct.copy(start=1440) }
        assertThrows(IllegalArgumentException::class.java) { direct.copy(start=direct.end) }
    }

    @Test fun overnightDaytimeAndRateLimit() {
        val night = AlertPolicy("direct",quiet=true)
        fun AlertPolicy.allowed(minute: Int) = permits(RadioEvent.DIRECT,minute,false)
        assertFalse(night.allowed(1320))
        assertFalse(night.allowed(0))
        assertFalse(night.allowed(419))
        assertTrue(night.allowed(420))
        assertTrue(night.allowed(1319))
        val day = night.copy(start=530,end=645)
        assertTrue(day.allowed(529))
        assertFalse(day.allowed(530))
        assertFalse(day.allowed(644))
        assertTrue(day.allowed(645))
        val pace = AlertPacer()
        assertTrue(pace.allow(30))
        assertFalse(pace.allow(30029))
        assertTrue(pace.allow(30030))
    }

    @Test fun markOnlyDisplayedMessagesAndNeverReplayUponReconnect() {
        val b = box()
        b.packet(1)
        val seen = b.unread().single()
        b.packet(1)
        b.packet(2,LoraProto.BROADCAST)
        assertEquals(listOf(RadioEvent.DIRECT,RadioEvent.CHANNEL),events)
        assertEquals(2,b.unread().size)
        assertEquals(2,b.unreadCount())
        assertFalse(b.markRead("old",setOf(seen)))
        assertTrue(b.markRead(b.token(),setOf(seen)))
        val newer = b.unread().single()
        assertNotEquals(seen,newer)
        val restored = box()
        restored.packet(2,LoraProto.BROADCAST)
        assertEquals(2,events.size)
        assertEquals(listOf(newer),restored.unread())
        assertFalse(restored.markRead(b.token(),setOf(newer)))
        assertTrue(restored.markRead(restored.token(),setOf(newer)))
        assertTrue(box().unread().isEmpty())
    }

    @Test fun ignoreForeignMqttBlankGpsSelfAndUnselectedTraffic() {
        val b = box()
        b.packet(1,to=56)
        b.packet(2,mqtt=true)
        b.packet(3,data=" ".toByteArray())
        b.packet(4,from=42)
        b.packet(5,port=3,data=LoraProto.positionBytes(456789000,123456000,1750000000))
        b.packet(6,port=5)
        b.detach()
        b.packet(7)
        assertTrue(b.unread().isEmpty())
        assertTrue(events.isEmpty())
    }

    @Test fun notifyOnlyOnceOnCompleteValidImageAndOncePerNewRequest() {
        val sender = RadioPhotos()
        assertTrue(sender.action(42,0,"start","","3024"+"00".repeat(912),"ff".repeat(32)))
        val parts = generateSequence { sender.next()?.also { sender.written(it) } }.toList()
        val b = box()
        for (f in parts.dropLast(1)) b.packet(1,port=256,data=f.bytes)
        assertTrue(events.isEmpty())
        val last = parts.last().bytes
        b.packet(2,port=256,data=last.clone().apply { this[lastIndex]=1 })
        assertTrue(events.isEmpty())
        for (f in parts.reversed()) repeat(2) { b.packet(3,port=256,data=f.bytes) }
        assertEquals(listOf(RadioEvent.PHOTO),events)
        val restored = box()
        assertEquals(1,restored.unreadCount())
        val photo = restored.state().getJSONArray("photos").getJSONObject(0)
        assertTrue(restored.markRead(restored.token(),setOf(photo.getString("unread"))))
        assertEquals("",box().state().getJSONArray("photos").getJSONObject(0).getString("unread"))
        assertEquals(0,restored.unreadCount())
        assertTrue(restored.photo(restored.token(),0,43,"original",photo.getString("id"),"",""))
        val request = restored.nextPhoto()!!
        repeat(2) { sender.receive(42,0,request.bytes,1000) { events.add(it) } }
        assertEquals(listOf(RadioEvent.PHOTO,RadioEvent.REQUEST),events)
    }
}
