package io.github.nahida4479.ripplo.calls

import org.junit.Assert.*
import org.junit.Test

class AvcProfileTest {
    @Test fun onlyMatchingProfilesCanConsumeAPreparedEncoderOnce() {
        val released = mutableListOf<Int>()
        val slot = AvcStandby<String, Int> { released.add(it) }
        val id = slot.begin("front-1080-30")
        assertTrue(slot.offer(id, 1))
        assertFalse(slot.offer(id, 2))
        assertNull(slot.take("front-1080-60"))
        assertEquals(listOf(2, 1), released)
        assertTrue(slot.offer(slot.begin("back-720-30"), 3))
        slot.clear(id)
        assertEquals(3, slot.take("back-720-30"))
        assertNull(slot.take("back-720-30"))
        assertEquals(listOf(2, 1), released)
    }

    @Test fun stopTimeoutAndColdStartInvalidateLatePreparations() {
        val released = mutableListOf<Int>()
        val slot = AvcStandby<Int, Int> { released.add(it) }
        val stopped = slot.begin(4)
        slot.clear()
        assertFalse(slot.offer(stopped, 1))
        val slow = slot.begin(5)
        assertNull(slot.take(5))
        assertFalse(slot.offer(slow, 2))
        val current = slot.begin(6)
        assertTrue(slot.offer(current, 3))
        slot.clear(current)
        slot.clear(current)
        assertNull(slot.take(6))
        assertEquals(listOf(1, 2, 3), released)
    }

    @Test fun surfaceFlipAndCropDoNotCountAsAPhoneRotation() {
        fun matrix(a: Float, b: Float, c: Float, d: Float) = FloatArray(16).apply {
            this[0] = a; this[1] = b; this[4] = c; this[5] = d
        }
        assertEquals(0, FrameTurns.applied(matrix(1f, 0f, 0f, 1f)))
        assertEquals(0, FrameTurns.applied(matrix(.999f, 0f, 0f, -.96f)))
        assertEquals(1, FrameTurns.applied(matrix(0f, .98f, 1f, 0f)))
        assertEquals(3, FrameTurns.applied(matrix(0f, -1f, -.9f, 0f)))
    }

    @Test fun delayedFramesUseTheirOwnOrientationAcrossAChangeOfCadence() {
        val turns = FrameTurns()
        turns.queued(0L, 3)
        turns.queued(33333L, 3)
        turns.queued(66666L, 0)
        assertEquals(3, turns.released(33333L, 0))
        assertEquals(3, turns.released(0L, 0))
        assertEquals(0, turns.released(66666L, 3))
        assertEquals(1, turns.released(0L, 1))
    }

    @Test fun rotationHistoryIsBoundedEvenIfDecoderSkipsPictures() {
        val turns = FrameTurns()
        for (i in 0L..79L) turns.queued(i, 1)
        assertEquals(3, turns.released(47, 3))
        assertEquals(1, turns.released(48, 3))
        assertEquals(1, turns.released(79, 3))
    }

    @Test fun neverInventIntermediateResolutions() {
        assertEquals(80, AvcProfile.mask { it.height == 1080 || it.height == 2160 })
        assertEquals(0, AvcProfile.mask { false })
        assertEquals(124, AvcProfile.mask { true })
    }
    @Test fun cameraAndCodecUseTheSameGeometry() {
        assertEquals(listOf(640, 1280, 1920, 2560, 3840), AvcProfile.all.map { it.width })
        assertEquals(listOf(360, 720, 1080, 1440, 2160), AvcProfile.all.map { it.height })
        for (p in AvcProfile.all) assertTrue(p.bitrate / 24 / 8 < 56000)
    }

    @Test fun masksSeparateCadenceAndKeepLegacyPeersAt24() {
        assertEquals(112, AvcProfile.capabilities(false) { _, _ -> true })
        val caps = AvcProfile.capabilities(true) { p, rate ->
            rate <= 30 || p.height <= 1080
        }
        assertEquals(112, caps and 255)
        assertEquals(124, (caps shr 8) and 255)
        assertEquals(28, caps shr 16)
        assertEquals(0, AvcProfile.capabilities(true) { _, fps -> fps == 60 })
    }

    @Test fun frameDurationLimitsBothCameraSurfaces() {
        assertTrue(AvcProfile.fits(60, 16_683_333))
        assertFalse(AvcProfile.fits(60, 33_333_333))
        assertTrue(AvcProfile.fits(30, 33_366_667))
        assertFalse(AvcProfile.fits(30, 41_666_667))
    }

    @Test fun timestampUsesTheCurrentCadenceWithoutAccumulatingRoundingErrors() {
        for (rate in listOf(24,30,60)) {
            assertEquals(60_000_000L, AvcProfile.nextTimestamp(60L * rate, rate))
        }
        assertEquals(16_666L, AvcProfile.nextTimestamp(1L,60))
        assertEquals(33_333L, AvcProfile.nextTimestamp(1L,30))
    }

    @Test fun encoderReservesSpaceForMoreFramesWithinBandwidthLimits() {
        for (p in AvcProfile.all) {
            assertEquals(p.bitrate, p.bitrateAt(30))
            assertTrue(p.bitrateAt(60) > p.bitrateAt(30))
            assertTrue(p.bitrateAt(60) <= 10_000_000)
        }
    }
}
