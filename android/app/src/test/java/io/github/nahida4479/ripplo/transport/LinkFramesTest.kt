package io.github.nahida4479.ripplo.transport

import io.github.nahida4479.ripplo.mesh.Packet
import java.util.concurrent.FutureTask
import java.util.concurrent.TimeUnit
import org.junit.Assert.*
import org.junit.Test

class LinkFramesTest {
    @Test fun boundedGroupFramesKeepBluetoothVoiceAheadOfPictures() {
        for (medium in listOf("ble", "l2cap")) {
            assertTrue(io.github.nahida4479.ripplo.mesh.allowsCallFrame(medium, 7, 4096))
            assertFalse(io.github.nahida4479.ripplo.mesh.allowsCallFrame(medium, 7, 8193))
            assertFalse(io.github.nahida4479.ripplo.mesh.allowsCallFrame(medium, 4, 256))
        }
        assertFalse(io.github.nahida4479.ripplo.mesh.allowsCallFrame("lora", 7, 64))
        assertTrue(io.github.nahida4479.ripplo.mesh.allowsCallFrame("wifi-direct", 7, 60000))
        val q = LinkFrames()
        val picture = ByteArray(Packet.HEADER + 4096).apply {
            this[1] = Packet.APP.toByte()
            this[Packet.HEADER] = 7
        }
        val voice = picture.copyOf(Packet.HEADER + 200)
        assertTrue(q.offer(picture))
        assertFalse(q.offer(picture))
        assertTrue(q.offer(voice))
        assertEquals(voice.size + 4, q.take()!!.size)
        assertEquals(picture.size + 4, q.take()!!.size)
    }

    @Test fun onlyOnePendingVideoFrameAndVoiceGoesFirst() {
        val q = LinkFrames()
        val video = ByteArray(Packet.HEADER + 5).apply { this[1] = Packet.APP.toByte(); this[Packet.HEADER] = 4 }
        val voice = video.clone().apply { this[Packet.HEADER] = 1 }
        assertTrue(q.offer(video))
        assertFalse(q.offer(video))
        assertTrue(q.offer(voice))
        assertEquals(1, q.take()!![Packet.HEADER + 4].toInt())
        assertEquals(4, q.take()!![Packet.HEADER + 4].toInt())
        assertTrue(q.offer(video))
    }

    @Test fun queuedFramesAreCopiedAndPrioritizeSmallMessages() {
        val q = LinkFrames()
        val bulk = ByteArray(4097).also { it[1] = Packet.DATA.toByte() }
        val msg = byteArrayOf(1, 2)
        assertTrue(q.offer(bulk))
        assertTrue(q.offer(msg))
        msg[1] = 3
        assertTrue(q.offer(msg))
        assertArrayEquals(byteArrayOf(0, 0, 0, 2, 1, 2), q.take())
        assertArrayEquals(byteArrayOf(0, 0, 0, 2, 1, 3), q.take())
        assertArrayEquals(byteArrayOf(0, 0, 16, 1) + bulk, q.take())
    }

    @Test fun budgetIncludesInFlightAndCloseDiscardsPending() {
        val q = LinkFrames(6)
        assertTrue(q.offer(ByteArray(2)))
        val f = q.take()!!
        assertFalse(q.offer(ByteArray(1)))
        q.written(f.size)
        assertTrue(q.offer(ByteArray(2)))
        q.close()
        assertNull(q.take())
        assertFalse(q.offer(ByteArray(1)))
    }

    @Test fun sleepingWriterWakesOnSendAndClose() {
        val q = LinkFrames()
        fun waitForFrame(): FutureTask<ByteArray?> {
            val result = FutureTask { q.take() }
            val writer = Thread(result).apply { isDaemon = true; start() }
            val deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(2)
            while (writer.state != Thread.State.WAITING && System.nanoTime() < deadline) Thread.sleep(1)
            assertEquals(Thread.State.WAITING, writer.state)
            return result
        }
        val first = waitForFrame()
        q.offer(byteArrayOf(1))
        assertEquals(5, first.get(2, TimeUnit.SECONDS)!!.size)
        val second = waitForFrame()
        q.close()
        assertNull(second.get(2, TimeUnit.SECONDS))
    }
}
