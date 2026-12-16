package io.github.nahida4479.ripplo.calls

import java.nio.ByteBuffer
import org.junit.Assert.*
import org.junit.Test

class VideoCameraTest {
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

    @Test fun rotationAndLowResolutionPreserveLeftToRightOrder() {
        val dst = ByteArray(4)
        VideoPlane.copy(ByteBuffer.wrap(ByteArray(16) { it.toByte() }), 4, 1, 2, 2, 2, dst, 0, 1)
        assertArrayEquals(byteArrayOf(0, 2, 8, 10), dst)
        assertEquals(0, VideoPlane.turns(270, 1, true))
        assertEquals(0, VideoPlane.turns(90, 1, false))
        assertEquals(3, VideoPlane.turns(270, 0, true))
    }
}
