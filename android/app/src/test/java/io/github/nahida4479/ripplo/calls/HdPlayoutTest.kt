package io.github.nahida4479.ripplo.calls

import org.junit.Assert.*
import org.junit.Test

class HdPlayoutTest {
    @Test fun sensorOnlyChangesOnSustainedPowerPressureAndStableRecovery() {
        val sensor = HdCapturePressure()
        assertFalse(sensor.reduced)
        assertFalse(sensor.sample(0, true))
        // Outbound stats arrive every two seconds but power data may be stale.
        assertFalse(sensor.sample(2000, true))
        assertFalse(sensor.sample(4000, true))
        assertFalse(sensor.sample(6000, false))
        assertFalse(sensor.sample(12000, true))
        assertTrue(sensor.sample(18000, true))
        assertTrue(sensor.reduced)
        assertFalse(sensor.sample(24000, true))
        repeat(3) { assertFalse(sensor.sample(30000L + it * 6000, false)) }
        assertTrue(sensor.reduced)
        assertTrue(sensor.sample(48000, false))
        assertFalse(sensor.reduced)
        assertFalse(sensor.sample(54000, false))
    }

    @Test fun cameraPauseAndMissingReadingsInvalidateThePowerStreak() {
        val sensor = HdCapturePressure()
        assertFalse(sensor.sample(0, true))
        sensor.pause()
        assertFalse(sensor.sample(6000, true))
        assertFalse(sensor.sample(30000, true))
        assertTrue(sensor.sample(36000, true))
        repeat(3) { assertFalse(sensor.sample(42000L + it * 6000, false)) }
        sensor.pause()
        assertFalse(sensor.sample(60000, false))
        assertTrue(sensor.reduced)
        // Neither one hot sample nor a timer gap can restore full speed.
        assertFalse(sensor.sample(66000, true))
        repeat(3) { assertFalse(sensor.sample(72000L + it * 6000, false)) }
        assertTrue(sensor.reduced)
    }

    @Test fun cameraPowerRangeMustMatchBothHardwareAndUnits() {
        val fast = 60 to 60
        val milli = 30000 to 60000
        val choices = listOf(15 to 60, 30 to 30, 15 to 30, 15 to 24, 15000 to 30000)
        assertEquals(30 to 30, HdProfile.reducedRange(fast, choices))
        assertEquals(15 to 30, HdProfile.reducedRange(fast, choices.drop(2)))
        assertEquals(15 to 24, HdProfile.reducedRange(fast, choices.drop(3)))
        assertEquals(15000 to 30000, HdProfile.reducedRange(milli, choices))
        assertNull(HdProfile.reducedRange(fast, listOf(fast, 15 to 60, 0 to 30, 30 to 5)))
        assertNull(HdProfile.reducedRange(milli, listOf(15 to 30000, 30000 to 30999)))
        assertNull(HdProfile.reducedRange(fast, emptyList()))
    }

    @Test fun batteryAndThermalLimitsWinOverFastNetwork() {
        val rate = HdCadence()
        assertNull(rate.sample("none", 10_000_000, true))
        assertEquals(30, rate.sample(null, null, true))
        repeat(8) { assertNull(rate.sample(null, null)) }
        repeat(4) { assertNull(rate.sample("none", 10_000_000)) }
        assertEquals(60, rate.sample("none", 10_000_000))
    }

    // Model the keyed render update in WebRTC's EglThread.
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
                assertEquals(17L, delay)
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

    @Test fun opusPreservesFecAndDoesNotTouchOtherPayloads() {
        val original = "v=0\r\nm=audio 9 RTP/SAVPF 108\r\na=rtpmap:108 opus/48000/2\r\n" +
            "a=fmtp:108 minptime=10;useinbandfec=1\r\nm=video 9 RTP/SAVPF 108\r\na=fmtp:108 other\r\n"
        val updated = HdProfile.voiceOffer(original)
        assertEquals(original.replace("fec=1", "fec=1;maxaveragebitrate=64000"), updated)
        assertEquals(updated, HdProfile.voiceOffer(updated))
        assertEquals("v=0", HdProfile.voiceOffer("v=0"))
    }

    @Test fun reportSentFramesInsteadOfLocalPreviewSpeed() {
        val meter = HdMeter()
        fun sample(t: Long, n: Int, bytes: Long, id: Int = 1) = meter.sample(t,
            mapOf("framesSent" to n, "bytesSent" to bytes, "ssrc" to id))
        assertNull(sample(0, 0, 0))
        assertEquals(25 to 2000, sample(2000, 50, 500000))
        assertEquals(60 to 6000, sample(4000, 170, 2000000))
        assertNull(sample(6000, 20, 2000, 2))
        assertNull(sample(8000, 0, 0, 2))
        meter.reset()
        assertNull(sample(10000, 50, 1000000, 2))
    }

    @Test fun hardwareCodecPreferenceRetainsFallback() {
        assertEquals("VP8", HdProfile.videoCodec(listOf("VP8", "H264")))
        assertEquals("H264", HdProfile.videoCodec(listOf("h264")))
        assertEquals("VP8", HdProfile.videoCodec(emptyList()))
        assertTrue(HdProfile.startRate(true) > HdProfile.startRate(false))
        assertTrue(HdProfile.startRate(true) < HdProfile.VIDEO_BPS)
    }

    @Test fun onlyExactHdCapture() {
        assertTrue(HdProfile.supports(1280, 720))
        assertEquals(60, HdProfile.FPS)
        for ((width, height) in listOf(640 to 360, 960 to 540, 1920 to 1080, 3840 to 2160)) {
            assertFalse(HdProfile.supports(width, height))
        }
    }

    @Test fun cameraRateUsesBothHdAndRegularCaptureCapabilities() {
        assertEquals(60, HdProfile.captureRate(120000, 120))
        assertEquals(60, HdProfile.captureRate(59940, 60))
        assertEquals(30, HdProfile.captureRate(60000, 30))
        assertEquals(30, HdProfile.captureRate(30000, 60))
        assertEquals(24, HdProfile.captureRate(24000, 30))
        assertEquals(30, HdProfile.captureRate(0, 60))
    }

    @Test fun preferNormalFixedSixtyOnlyForEligibleLenses() {
        val ranges = listOf(15 to 30, 30 to 60, 60 to 60, 120 to 120)
        assertEquals(60 to 60, HdProfile.fastRange(60, ranges))
        assertEquals(30 to 60, HdProfile.fastRange(60, ranges.take(2)))
        assertNull(HdProfile.fastRange(30, ranges))
        assertNull(HdProfile.fastRange(60, listOf(15 to 30, 30 to 120)))
        assertEquals(60000 to 60000, HdProfile.fastRange(60, listOf(60000 to 60000)))
        assertEquals(30, HdProfile.normalRate(30000))
    }

    @Test fun fastCaptureKeepsCamera2Orientation() {
        assertEquals(listOf(270, 0, 90, 180), (0..3).map { HdProfile.orientation(270, it, true) })
        assertEquals(listOf(90, 0, 270, 180), (0..3).map { HdProfile.orientation(90, it, false) })
    }

    @Test fun moderateUplinksRecoverToFortyFive() {
        val rate = HdCadence()
        repeat(2) { rate.sample("bandwidth", 2_000_000) }
        repeat(4) { assertNull(rate.sample("none", 3_500_000)) }
        assertEquals(45, rate.sample("none", 3_500_000))
        repeat(4) { assertNull(rate.sample("none", 5_200_000)) }
        assertEquals(60, rate.sample("none", 5_200_000))
        assertNull(rate.sample("bandwidth", 3_700_000))
        assertEquals(45, rate.sample("bandwidth", 3_700_000))
    }

    @Test fun avoidOscillationOnVariableUplinks() {
        val rate = HdCadence()
        assertNull(rate.sample("cpu", null))
        assertNull(rate.sample("none", 7_000_000))
        assertNull(rate.sample("bandwidth", null))
        assertEquals(30, rate.sample("none", 2_500_000))
        repeat(4) { assertNull(rate.sample("none", 6_000_000)) }
        assertNull(rate.sample("none", 3_300_000))
        repeat(4) { assertNull(rate.sample("none", 6_000_000)) }
        assertEquals(60, rate.sample("none", 6_000_000))
        assertNull(rate.sample("cpu", 8_000_000))
        assertEquals(30, rate.sample("cpu", 8_000_000))
    }

    @Test fun fullRateFpsIsMeasuredFromCompletedSwaps() {
        val p = HdPlayout()
        val fps = (0..600).map { p.rendered(it * 1000L / 60, true) }.filter { it > 0 }
        assertTrue(fps.size >= 10)
        assertTrue(fps.all { it == 60 })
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
