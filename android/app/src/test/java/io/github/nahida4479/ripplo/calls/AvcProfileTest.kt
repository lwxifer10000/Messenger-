package io.github.nahida4479.ripplo.calls

import org.junit.Assert.*
import org.junit.Test

class AvcProfileTest {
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
