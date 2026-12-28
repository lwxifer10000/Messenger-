package io.github.nahida4479.ripplo.calls

import org.junit.Assert.*
import org.junit.Test

class RtcLaneTest {
    @Test fun reliableChatAndFilesNeverShareTheMediaLane() {
        val chat = RtcLane.select(true, false, false, false)
        val file = RtcLane.select(false, true, false, false)
        val group = RtcLane.select(false, false, true, false)
        val probe = RtcLane.select(false, false, false, true)
        val call = RtcLane.select(false, false, false, false)
        assertEquals(5, setOf(chat, file, group, probe, call).size)
        assertTrue(chat.reliable && file.reliable)
        assertFalse(call.reliable || group.reliable)
    }

    @Test fun conflictingLanesAreRejected() {
        for (mask in 1..15) {
            if (Integer.bitCount(mask) < 2) continue
            assertTrue(runCatching {
                RtcLane.select((mask and 1) != 0, (mask and 2) != 0,
                    (mask and 4) != 0, (mask and 8) != 0)
            }.isFailure)
        }
    }
}
