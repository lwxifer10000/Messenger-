package io.github.nahida4479.ripplo.calls

import org.junit.Assert.*
import org.junit.Test

class HdPlayoutTest {
    @Test fun onlyExactHdCapture() {
        assertTrue(HdProfile.supports(1280, 720))
        assertEquals(30, HdProfile.FPS)
        for ((width, height) in listOf(640 to 360, 960 to 540, 1920 to 1080, 3840 to 2160)) {
            assertFalse(HdProfile.supports(width, height))
        }
    }

    @Test fun noAddedDelayAtFullRate() {
        val p = HdPlayout()
        val fps = mutableListOf<Int>()
        for (frame in 0..300) {
            val now = frame * 1000L / 30
            assertTrue(p.submit(now, true))
            val rate = p.rendered(now + 4, true)
            if (rate >= 0) fps.add(rate)
            p.consumed(now + 15)
        }
        assertEquals(0, fps.first())
        assertEquals(10, fps.size - 1)
        assertTrue(fps.drop(1).all { it == 30 })
    }

    @Test fun slowFlutterDoesNotBuildUpAQueue() {
        val p = HdPlayout()
        p.consumed(0)
        assertTrue(p.submit(1, false))
        assertTrue(p.submit(34, false))
        assertFalse(p.submit(67, false))
        assertFalse(p.submit(99, false))
        p.consumed(100)
        assertTrue(p.submit(101, false))
    }

    @Test fun orientationAndMissingCallbacksRecoverImmediately() {
        val p = HdPlayout()
        p.consumed(0)
        assertTrue(p.submit(1, false))
        assertTrue(p.submit(2, false))
        assertTrue(p.submit(3, true))
        assertTrue(p.submit(4, true))
        assertFalse(p.submit(5, true))
        for (n in 101L..500L step 33) assertTrue(p.submit(n, true))
    }

    @Test fun fpsTracksRenderedFramesAndResetsAfterAPause() {
        val p = HdPlayout()
        assertEquals(0, p.rendered(0, true))
        for (n in 1L..23L) assertEquals(-1, p.rendered(n * 40, true))
        assertEquals(25, p.rendered(960, true))
        assertEquals(25, p.rendered(1000, false))
        assertEquals(0, p.rendered(3500, false))
    }

    @Test fun immediateCameraRestartReportsTheFirstBuffer() {
        val p = HdPlayout()
        assertEquals(0, p.rendered(30, true))
        assertEquals(-1, p.rendered(63, true))
        p.restart()
        assertEquals(0, p.rendered(160, true))
        assertEquals(-1, p.rendered(193, true))
    }
}
