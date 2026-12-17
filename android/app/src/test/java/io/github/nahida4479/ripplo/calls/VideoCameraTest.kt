package io.github.nahida4479.ripplo.calls

import java.nio.ByteBuffer
import org.junit.Assert.*
import org.junit.Test

class VideoCameraTest {
    @Test fun pacedJpegConvergesAndHoldsNearItsBudget() {
        assertEquals(71, VideoPlane.pacedQuality(76, 55000, 41000, true))
        assertEquals(74, VideoPlane.pacedQuality(76, 42500, 41000, true))
        assertEquals(76, VideoPlane.pacedQuality(76, 39000, 41000, true))
        assertEquals(79, VideoPlane.pacedQuality(76, 22000, 41000, true))
        var quality = 85
        repeat(30) { quality = VideoPlane.pacedQuality(quality, quality * 700, 41000, true) }
        assertTrue(quality * 700 in 36900..41000)
    }

    @Test fun pacedJpegBoundsDetailAndHandlesOversizeFrames() {
        assertEquals(44, VideoPlane.pacedQuality(45, 60001, 41000, true))
        assertEquals(38, VideoPlane.pacedQuality(39, 20000, 5000, false))
        assertEquals(80, VideoPlane.pacedQuality(79, 2000, 10000, false))
        assertEquals(85, VideoPlane.pacedQuality(85, 2000, 41000, true))
        assertEquals(64, VideoPlane.pacedQuality(76, 61000, Int.MAX_VALUE, true))
    }

    @Test fun hdUsesAvailableSpaceWithoutCrossingQualityCaps() {
        assertEquals(85, VideoPlane.nextQuality(84, 30000))
        assertEquals(76, VideoPlane.nextQuality(76, 55000))
        assertEquals(73, VideoPlane.nextQuality(76, 59000))
        assertEquals(64, VideoPlane.nextQuality(76, 64000))
        assertEquals(44, VideoPlane.nextQuality(46, 70000))
    }

    @Test fun retryTracksActualOverflow() {
        assertEquals(62, VideoPlane.retryQuality(80, 61000))
        assertEquals(52, VideoPlane.retryQuality(80, 80000))
        assertEquals(40, VideoPlane.retryQuality(80, 200000))
    }

    @Test fun hdRequiresNegotiationAndARealCameraMode() {
        val sizes = listOf(1920 to 1080, 640 to 480, 1280 to 720, 320 to 240)
        assertEquals(1280 to 720, VideoPlane.choose(sizes, true))
        assertEquals(640 to 480, VideoPlane.choose(sizes, false))
        assertEquals(640 to 480, VideoPlane.choose(sizes - (1280 to 720), true))
        assertNull(VideoPlane.choose(listOf(4000 to 3000), true))
    }

    @Test fun hdFallsBackWithoutStretchingOrUpscaling() {
        assertEquals(1, VideoPlane.sample(1280, 720, 3))
        assertEquals(2, VideoPlane.sample(1280, 720, 2))
        assertEquals(4, VideoPlane.sample(1280, 720, 1))
        assertEquals(1, VideoPlane.sample(640, 480, 3))
        assertEquals(2, VideoPlane.sample(1280, 960, 3))
    }

    @Test fun bulkCopyPreservesDirectBufferPositionAndSkipsPadding() {
        val src = ByteBuffer.allocateDirect(10)
        src.put(byteArrayOf(0, 1, 2, 3, 0, 0, 4, 5, 6, 0))
        src.position(1)
        val out = ByteArray(6)
        VideoPlane.copy(src, 5, 1, 1, 3, 2, out, 0, 1)
        assertEquals(1, src.position())
        assertArrayEquals(byteArrayOf(1, 2, 3, 4, 5, 6), out)
    }

    @Test fun paddedPlanesRespectRowOrderAndChromaStride() {
        val dst = ByteArray(6)
        val y = ByteBuffer.wrap(byteArrayOf(0, 1, 2, 0, 3, 4))
        y.position(1)
        VideoPlane.copy(y, 3, 1, 1, 2, 2, dst, 0, 1)
        val uv = ByteBuffer.wrap(byteArrayOf(6, 5))
        VideoPlane.copy(uv, 2, 2, 1, 1, 1, dst, 5, 2)
        uv.position(1)
        VideoPlane.copy(uv, 2, 2, 1, 1, 1, dst, 4, 2)
        assertArrayEquals(byteArrayOf(1, 2, 3, 4, 5, 6), dst)
    }

    @Test fun interleavedChromaWithPaddingAndNoFinalPadding() {
        val src = ByteBuffer.allocateDirect(18)
        for (i in 0 until 18) src.put(i, i.toByte())
        src.position(1)
        val out = ByteArray(8)
        VideoPlane.copy(src, 6, 2, 2, 2, 2, out, 1, 2, ByteArray(1280))
        assertEquals(1, src.position())
        assertArrayEquals(byteArrayOf(0, 1, 0, 5, 0, 13, 0, 17), out)
    }

    @Test fun correctionIsExactlyHalfATurnForEveryOrientationAndLens() {
        for (sensor in listOf(0, 90, 180, 270)) for (display in 0..3) for (front in listOf(true, false)) {
            val normal = Math.floorMod(sensor / 90 + if (front) display else -display, 4)
            assertEquals((normal + 2) % 4, VideoPlane.turns(sensor, display, front))
        }
    }

    @Test fun rotationAndLowResolutionPreserveLeftToRightOrder() {
        val dst = ByteArray(4)
        VideoPlane.copy(ByteBuffer.wrap(ByteArray(16) { it.toByte() }), 4, 1, 2, 2, 2, dst, 0, 1)
        assertArrayEquals(byteArrayOf(0, 2, 8, 10), dst)
        assertEquals(2, VideoPlane.turns(270, 1, true))
        assertEquals(2, VideoPlane.turns(90, 1, false))
        assertEquals(1, VideoPlane.turns(270, 0, true))
    }
}
