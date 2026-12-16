package io.github.nahida4479.ripplo.bridge

import org.junit.Assert.*
import org.junit.Test

class VideoPreviewTest {
    @Test fun decoderCanSeekAndReadPartialBlocks() {
        val source = PreviewSource(byteArrayOf(1, 2, 3, 4))
        val buffer = ByteArray(5)
        assertEquals(4L, source.size)
        assertEquals(2, source.readAt(2, buffer, 1, 4))
        assertArrayEquals(byteArrayOf(0, 3, 4, 0, 0), buffer)
        assertEquals(1, source.readAt(0, buffer, 0, 1))
        assertEquals(0, source.readAt(1, buffer, 0, 0))
        assertEquals(-1, source.readAt(4, buffer, 0, 1))
        assertEquals(-1, source.readAt(Long.MAX_VALUE, buffer, 0, 1))
        assertEquals(-1, source.readAt(-1, buffer, 0, 1))
    }

    @Test fun olderPhonesSkipLargeOriginalFrames() {
        assertTrue(PreviewFrame.canDecode(1080, 1920, false))
        assertFalse(PreviewFrame.canDecode(3840, 2160, false))
        assertTrue(PreviewFrame.canDecode(3840, 2160, true))
        assertFalse(PreviewFrame.canDecode(Int.MAX_VALUE, 2, true))
        assertFalse(PreviewFrame.canDecode(1920, 0, true))
    }
}
