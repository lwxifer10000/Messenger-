package io.github.nahida4479.ripplo.calls

import org.junit.Assert.*
import org.junit.Test

class HdPlayoutTest {
    // Model the keyed render update in RingRTC 2.78.2's EglThread.
    // A held window replaces the last swap, it never queues a frame list.
    private class Surface {
        var open = true
        var scheduled: Runnable? = null
        var pending: Int? = null
        val displayed = mutableListOf<Int>()
        val gate = HdSwapGate(
            hold = { open = false },
            release = {
                open = true
                pending?.let { displayed.add(it) }
                pending = null
            },
            schedule = { task, delay ->
                assertNull(scheduled)
                assertEquals(34L, delay)
                scheduled = task
            },
            cancel = { task ->
                assertSame(scheduled, task)
                scheduled = null
            },
        )
        fun draw(id: Int) {
            if (open) {
                displayed.add(id)
                gate.swapped()
            } else pending = id
        }
        fun consumed() {
            val flush = pending != null
            gate.consumed()
            if (flush) gate.swapped()
        }
    }

    @Test fun remoteBurstShowsLatestPictureWhenFlutterIsReady() {
        val s = Surface()
        s.draw(0)
        s.consumed()
        for (frame in 1..6) s.draw(frame)
        assertEquals(listOf(0, 1), s.displayed)
        s.consumed()
        assertEquals(listOf(0, 1, 6), s.displayed)
        s.consumed()
        assertTrue(s.open)
        assertNull(s.scheduled)
    }

    @Test fun remoteFullRateNeverWaitsForTheNextFrame() {
        val s = Surface()
        repeat(1800) { frame ->
            s.draw(frame)
            assertEquals(frame, s.displayed.last())
            s.consumed()
        }
        assertEquals(1800, s.displayed.size)
        assertNull(s.scheduled)
    }

    @Test fun missingConsumptionFailsOpenAndDoesNotStarveTheDecoder() {
        val s = Surface()
        s.draw(1)
        s.consumed()
        s.draw(2)
        s.draw(3)
        val timeout = s.scheduled!!
        s.scheduled = null
        timeout.run()
        s.gate.swapped()
        for (frame in 4..20) s.draw(frame)
        assertEquals((1..20).toList(), s.displayed)
        assertNull(s.scheduled)
    }

    @Test fun oldTimerCannotReleaseANewWindowAfterReconnection() {
        val s = Surface()
        s.consumed()
        s.draw(1)
        val stale = s.scheduled!!
        s.gate.reset()
        assertTrue(s.open)
        s.draw(2)
        s.consumed()
        s.draw(3)
        s.draw(4)
        stale.run()
        assertFalse(s.open)
        assertEquals(listOf(1, 2, 3), s.displayed)
        s.consumed()
        assertEquals(listOf(1, 2, 3, 4), s.displayed)
    }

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
            assertTrue(p.submitPreview(now, true))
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
        assertTrue(p.submitPreview(1, false))
        assertTrue(p.submitPreview(34, false))
        assertFalse(p.submitPreview(67, false))
        assertFalse(p.submitPreview(99, false))
        p.consumed(100)
        assertTrue(p.submitPreview(101, false))
    }

    @Test fun orientationAndMissingCallbacksRecoverImmediately() {
        val p = HdPlayout()
        p.consumed(0)
        assertTrue(p.submitPreview(1, false))
        assertTrue(p.submitPreview(2, false))
        assertTrue(p.submitPreview(3, true))
        assertTrue(p.submitPreview(4, true))
        assertFalse(p.submitPreview(5, true))
        for (n in 101L..500L step 33) assertTrue(p.submitPreview(n, true))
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
