package io.github.nahida4479.ripplo.bridge

import org.junit.Assert.*
import org.junit.Test

class PeerRangingTest {
    @Test fun onlyRecentReliablePeerMeasurements() {
        fun measure(mm: Int = 4000, sd: Int = 300, n: Int = 6, at: Long = 1100, now: Long = 1350) =
            PeerDistance.checked(mm, sd, n, at, 1000, now)
        assertEquals(4000, measure()?.mm)
        assertNull(measure(0))
        assertNull(measure(15001))
        assertNull(measure(1800, 380))
        assertNull(measure(sd = 751))
        assertNull(measure(sd = -1))
        assertNull(measure(n = 3))
        assertNull(measure(at = 999))
        assertNull(measure(at = 1400))
        assertNull(measure(now = 3001))
    }

    @Test fun timeAlignmentWithBluetooth() {
        val d = PeerDistance(3400, 4500)
        assertTrue(d.matches(4200, 5500))
        assertFalse(d.matches(3300, 5500))
        assertFalse(d.matches(5900, 6200))
        assertFalse(d.matches(4500, 6800))
    }
}
