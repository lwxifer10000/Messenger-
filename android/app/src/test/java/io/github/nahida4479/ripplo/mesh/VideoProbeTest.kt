package io.github.nahida4479.ripplo.mesh

import org.junit.Assert.*
import org.junit.Test

class VideoProbeTest {
    @Test fun activeCameraRechecksEvenWhenNormalProbeIsNotDue() {
        val now = 12_000_000_000L
        assertEquals(0, VideoProbe.filler(now, 0, 1000, false))
        assertEquals(16384, VideoProbe.filler(now, now - 5_000_000_000L, 1000, false))
        assertEquals(0, VideoProbe.filler(now, now - 5_000_000_001L, 8000, false))
        assertEquals(16384, VideoProbe.filler(now, 0, 8000, true))
    }

    @Test fun recoversFromSlowInitialProbeAndShrinksAgain() {
        fun sample(speed: Long) = VideoProbe.filler(100, 99, speed, false)
        fun kbps(bytes: Int, ms: Int) = (bytes + Packet.HEADER + 20) * 8L / ms
        val initial = kbps(16384, 70)
        assertTrue(initial < 2000)
        val next = kbps(sample(initial), 45)
        assertEquals(32768, sample(next))
        val fast = kbps(sample(next), 30)
        assertTrue(fast >= 8000)
        assertEquals(49152, sample(fast))
        assertTrue(sample(fast) + 16 + Packet.HEADER <= Packet.MAX_PACKET)
        assertEquals(16384, sample(kbps(sample(fast), 210)))
    }
}
