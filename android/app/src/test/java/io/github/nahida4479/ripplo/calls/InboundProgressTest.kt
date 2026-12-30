package io.github.nahida4479.ripplo.calls

import org.junit.Assert.assertEquals
import org.junit.Test

class InboundProgressTest {
    @Test fun voiceQualityUsesOnlyRecentIncrementsOfTheSameStream() {
        val meter = VoiceQuality()
        val baseline = meter.sample(0, "a", 900, 100, 0.008, 0.151)
        assertEquals(mapOf("voiceJitterMs" to 8, "roundTripMs" to 151), baseline)
        assertEquals(mapOf("lossPercent" to 10),
            meter.sample(2000, "a", 990, 110, Double.NaN, -1.0))
        assertEquals(emptyMap<String, Int>(), meter.sample(4000, "a", 990, 110, null, null))
        assertEquals(emptyMap<String, Int>(), meter.sample(6000, "b", 1200, 115, null, null))
        assertEquals(emptyMap<String, Int>(), meter.sample(8000, "b", 2, 0, null, null))
        assertEquals(emptyMap<String, Int>(), meter.sample(15000, "b", 102, 0, null, null))
        assertEquals(mapOf("lossPercent" to 0), meter.sample(17000, "b", 202, 0, null, null))
    }

    private val progress = InboundProgress()
    private fun video(second: Int, frames: Long?, id: String? = "video") =
        progress.sample(second * 1000L, null, null, null, id, frames)
    private fun audio(second: Int, sent: Long?, received: Long = 2) =
        progress.sample(second * 1000L, "audio", received, sent, null, null)

    @Test fun firstFrameTimeoutRequiresContinuousActiveCamera() {
        for (i in 0..10 step 2) assertEquals(0L, video(i, 0))
        assertEquals(12000L, video(12, 0))
        assertEquals(0L, video(14, 1))
        for (i in 16..40 step 2) assertEquals(0L, video(i, 0, null))
    }

    @Test fun frozenFramesDespiteActiveControl() {
        for (i in 0..10 step 2) assertEquals(0L, video(i, 0))
        for (i in 12..16 step 2) assertEquals(0L, video(i, 25))
        assertEquals(6000L, video(18, 25))
        assertEquals(0L, video(20, 26))
    }

    @Test fun gapsCameraPauseAndNewStreamResetObservation() {
        for (i in listOf(0, 2, 4, 12, 14)) assertEquals(0L, video(i, 20))
        assertEquals(0L, video(16, 20, null))
        for (i in 18..22 step 2) assertEquals(0L, video(i, 20))
        assertEquals(0L, video(24, 20, "replacement"))
        progress.reset()
        for (i in 26..30 step 2) assertEquals(0L, video(i, 20, "replacement"))
    }

    @Test fun silenceMissingReportsAndReceptionDoNotTriggerRecovery() {
        for (i in 0..20 step 2) assertEquals(0L, audio(i, null))
        for (i in 22..42 step 2) assertEquals(0L, audio(i, 9))
        for (i in 44..64 step 2) assertEquals(0L, audio(i, i.toLong(), i.toLong()))
    }

    @Test fun sparseReportsStillProveOngoingTransmission() {
        for (i in 0..14 step 2) assertEquals(0L, audio(i, i / 8L))
        assertEquals(8000L, audio(16, 2))
        assertEquals(0L, audio(18, 3, 5))
        for (i in 20..60 step 2) assertEquals(0L, audio(i, null))
    }

    @Test fun reportsCanDisappearBetweenUpdates() {
        for (i in 0..14 step 2) assertEquals(0L, audio(i, if (i % 8 == 0) i.toLong() else null))
        assertEquals(8000L, audio(16, 16))
        assertEquals(0L, audio(18, null))
        assertEquals(0L, audio(20, 20, 8))
    }

    @Test fun audioRequiresRepeatedEvidenceAcrossSixSeconds() {
        for (i in 0..6 step 2) assertEquals(0L, audio(i, i.toLong()))
        assertEquals(6000L, audio(8, 8))
        for (i in 10..20 step 2) assertEquals(0L, audio(i, 8))
        assertEquals(0L, audio(22, 10))
        assertEquals(0L, audio(24, 12, 4))
    }
}
