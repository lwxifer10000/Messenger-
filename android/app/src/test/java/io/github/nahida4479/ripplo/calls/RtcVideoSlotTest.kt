package io.github.nahida4479.ripplo.calls

import org.junit.Assert.*
import org.junit.Test

class RtcVideoSlotTest {
    private val video = RtcVideoSlot()
    private val sent = mutableListOf<ByteArray>()
    private val replies = mutableListOf<Boolean>()
    private val bytes = ByteArray(56040)

    @Test fun roomForWholeFragmentIsRequiredAndItIsSentOnce() {
        val timeout = video.hold(bytes, 10L) { replies.add(it) }
        val room = RtcVideoSlot.LIMIT - bytes.size
        video.drain(11, room + 1) { sent.add(it) }
        assertTrue(video.waiting)
        assertTrue(sent.isEmpty())
        video.drain(39, room) { sent.add(it) }
        video.drain(39, 0) { sent.add(it) }
        timeout()
        assertFalse(video.waiting)
        assertSame(bytes, sent.single())
        assertEquals(listOf(true), replies)
    }

    @Test fun staleTimeoutCannotCancelNextMessageAndNoFrameSurvivesItsDeadline() {
        val old = video.hold(bytes, 0) { replies.add(it) }
        video.cancel()
        val latest = video.hold(bytes, 1) { replies.add(it) }
        old()
        assertTrue(video.waiting)
        video.drain(31, 0) { sent.add(it) }
        latest()
        assertTrue(sent.isEmpty())
        assertFalse(video.waiting)
        assertEquals(listOf(false, false), replies)
    }

    @Test fun whenBufferNeverDrainsAndWhenSendFailsThereIsNoRetry() {
        val timeout = video.hold(bytes, 10) { replies.add(it) }
        timeout()
        timeout()
        video.hold(bytes, 45) { replies.add(it) }
        video.drain(54, 1000) { sent.add(it); false }
        video.drain(55, 0) { sent.add(it) }
        assertEquals(1, sent.size)
        assertEquals(listOf(false, false), replies)
    }
}
