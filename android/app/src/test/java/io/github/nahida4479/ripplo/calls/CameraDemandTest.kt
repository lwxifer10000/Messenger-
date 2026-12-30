package io.github.nahida4479.ripplo.calls

import android.os.PowerManager
import org.junit.Assert.*
import org.junit.Test

class CameraDemandTest {
    @Test fun heatAndSaverCannotIncreaseTheNetworkResolution() {
        assertEquals(720, CameraDemand.heightLimit(PowerManager.THERMAL_STATUS_NONE, false))
        assertEquals(480, CameraDemand.heightLimit(PowerManager.THERMAL_STATUS_NONE, true))
        assertEquals(480, CameraDemand.heightLimit(PowerManager.THERMAL_STATUS_MODERATE, false))
        assertEquals(240, CameraDemand.heightLimit(PowerManager.THERMAL_STATUS_SEVERE, true))
        assertEquals(144, CameraDemand.heightLimit(PowerManager.THERMAL_STATUS_CRITICAL, false))
        assertEquals(144, minOf(144, CameraDemand.heightLimit(PowerManager.THERMAL_STATUS_MODERATE, true)))
    }

    @Test fun noFramesWhileIdleAndNoBufferedFrameOnReturn() {
        val demand = CameraDemand()
        assertFalse(demand.active(0))
        assertFalse(demand.request(100))
        assertTrue(demand.active(1000))
        assertFalse(demand.active(1001))
        assertFalse(demand.request(3000))
        assertTrue(demand.request(3035))
        assertTrue(demand.active(3935))
        assertFalse(demand.active(3936))
    }

    @Test fun normalPreviewDemandKeepsCaptureActive() {
        val demand = CameraDemand()
        demand.request(0)
        for (now in 200L..60_000L step 200L) {
            assertTrue(demand.request(now))
        }
    }

    @Test fun slowTorPreviewSkipsRedundantJpegsWithoutStallingLiveVideo() {
        val demand = CameraDemand()
        demand.request(100L)
        assertTrue(demand.shouldCapture(100L, null, true))
        assertFalse(demand.shouldCapture(190L, 100L, true))
        assertFalse(demand.shouldCapture(280L, 100L, true))
        assertTrue(demand.shouldCapture(280L, null, true))
        assertTrue(demand.shouldCapture(300L, 100L, true))
        assertFalse(demand.shouldCapture(300L, 100L, false))
        assertFalse(demand.shouldCapture(1001L, null, true))
        assertFalse(demand.shouldCapture(1001L, 100L, true))
    }

    @Test fun decodeAtSmallestPowerOfTwoThatPreservesTargetHeight() {
        assertEquals(4, CameraDemand.sampleSize(720, 144))
        assertEquals(2, CameraDemand.sampleSize(720, 240))
        assertEquals(1, CameraDemand.sampleSize(480, 720))
        for (source in listOf(144, 240, 360, 480, 540, 720)) {
            for (height in listOf(144, 240, 360, 480, 720)) {
                val sample = CameraDemand.sampleSize(source, height)
                assertEquals(1, Integer.bitCount(sample))
                assertTrue(source / sample >= minOf(source, height))
                assertTrue(source / (2 * sample) < height)
            }
        }
    }
}
