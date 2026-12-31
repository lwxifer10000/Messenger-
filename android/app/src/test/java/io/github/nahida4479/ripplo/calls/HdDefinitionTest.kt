package io.github.nahida4479.ripplo.calls

import org.junit.Assert.*
import org.junit.Test

class HdDefinitionTest {
    @Test fun ordinaryCameraAndNegotiatedLevelMustBeSufficient() {
        assertTrue(HdDefinition.sensor60(16_666_667L, 60000))
        assertFalse(HdDefinition.sensor60(0L, 60000))
        assertFalse(HdDefinition.sensor60(33_333_333L, 60000))
        assertFalse(HdDefinition.sensor60(16_666_667L, 30000))
        assertEquals(1, HdDefinition.codec("video/vp8", null))
        assertEquals(0, HdDefinition.codec("video/H264", null))
        assertEquals(0, HdDefinition.codec("video/H264", "profile-level-id=42e01f"))
        assertEquals(2, HdDefinition.codec("video/H264", "packetization-mode=1; profile-level-id=42e02a"))
        assertEquals(0, HdDefinition.codec("video/VP9", null))
    }

    @Test fun activeEncoderMustBeHardwareEvenOnCapablePhones() {
        assertEquals(0, HdDefinition.supported(listOf("AV1")))
        assertEquals(3, HdDefinition.supported(listOf("vp8", "H264")))
        assertFalse(HdDefinition.hardware(null, null))
        assertFalse(HdDefinition.hardware(false, "HardwareVideoEncoder"))
        assertFalse(HdDefinition.hardware(true, "libvpx"))
        assertFalse(HdDefinition.hardware(true, "OpenH264"))
        assertTrue(HdDefinition.hardware(null, "HardwareVideoEncoder"))
        assertTrue(HdDefinition.hardware(true, null))
    }

    private val video = HdDefinition()
    private var time = 0L
    private fun sample(codec: Int = 1, reason: String? = "none", bps: Long? = 7300000L,
                       conserve: Boolean = false, fps: Int? = 59,
                       height: Int? = 1080): HdDefinition.Output {
        time += 2000L
        return video.sample(time, codec, reason, bps, conserve, fps, height)
    }

    @Test fun pauseAndSwitchRequireFreshSamplesAndRetainTheLowerCap() {
        repeat(3) { sample() }
        assertFalse(video.reset(false).full)
        repeat(2) { assertFalse(sample().full) }
        assertTrue(sample().full)
        repeat(2) { sample(bps = 1800000L) }
        repeat(5) { assertEquals(30, sample(bps = 1800000L).fps) }
        assertEquals(HdDefinition.Output(false, 30), video.reset(false))
        assertEquals(HdDefinition.Output(false, 30), sample())
    }

    @Test fun legacyReceiverInsufficientBandwidthAndMissingStatsStayHd() {
        repeat(5) { assertFalse(sample(codec = 0).full) }
        repeat(5) { assertFalse(sample(bps = 6800000L).full) }
        repeat(5) { assertFalse(sample(reason = null).full) }
        repeat(5) { assertFalse(sample(fps = null).full) }
        repeat(5) { assertFalse(sample(bps = null).full) }
        repeat(5) { assertFalse(sample(fps = 30).full) }
    }

    @Test fun stableSamplesRaiseResolutionAndPressureImmediatelyRestoresHd30() {
        repeat(2) { assertFalse(sample().full) }
        time += 10000L
        repeat(2) { assertFalse(sample().full) }
        val high = sample()
        assertEquals(1920, high.width)
        assertEquals(1080, high.height)
        assertEquals(60, high.fps)
        val low = sample(conserve = true)
        assertEquals(1280, low.width)
        assertEquals(720, low.height)
        assertEquals(30, low.fps)
        repeat(5) { assertFalse(sample().full) }
        assertTrue(sample().full)
        assertEquals(HdDefinition.Output(false, 30), sample(reason = "bandwidth"))
    }

    @Test fun sensorFollowsTheSenderAndWaitsBeforeRetryingAnIgnoredPromotion() {
        repeat(5) { assertFalse(sample(height = null).full) }
        repeat(5) { assertFalse(sample(height = 360).full) }
        repeat(2) { assertFalse(sample(height = 720).full) }
        assertTrue(sample(height = 720).full)
        assertTrue(sample(height = 720).full) // one report in flight
        repeat(3) { assertTrue(sample(height = 1080).full) }
        assertTrue(sample(height = 720).full)
        assertFalse(sample(height = 720).full)
        repeat(29) { assertFalse(sample(height = 720).full) }
        repeat(2) { assertFalse(sample(height = 720).full) }
        assertTrue(sample(height = 720).full)
        assertTrue(sample(height = null).full)
        assertFalse(sample(height = null).full)
    }

    @Test fun slowEncoderAndCodecChangeFallBackWithoutReopeningCamera() {
        repeat(3) { sample() }
        assertTrue(sample(fps = 20).full)
        assertEquals(HdDefinition.Output(false, 30), sample(fps = 20))
        repeat(6) { sample() }
        assertTrue(sample().full)
        assertEquals(HdDefinition.Output(false, 30), sample(codec = 2))
    }
}
