package io.github.nahida4479.ripplo.bridge

import java.io.IOException
import org.junit.Assert.*
import org.junit.Test

class DocumentIOTest {
    @Test fun videoPlayerUsesOnlyKnownHostsAndIdentifiers() {
        assertTrue(VideoProvider.embed("youtube", "qxX-9_ghdEr")!!.startsWith("https://www.youtube-nocookie.com/embed/"))
        assertTrue(VideoProvider.embed("tiktok", "1234567890123456789")!!.startsWith("https://www.tiktok.com/player/v1/"))
        assertNull(VideoProvider.embed("youtube", "javascript:alert(1)"))
        assertNull(VideoProvider.embed("youtube", "../bad?x=15"))
        assertNull(VideoProvider.embed("tiktok", "12"))
        assertFalse(VideoProvider.sameSite("tiktok", "www.tiktok.com.example.org"))
        assertFalse(VideoProvider.sameSite("youtube", "youtube.invalid"))
    }

    @Test fun galleryBoundariesAreIndependentOfTheWifiDocumentLimit() {
        assertFalse(DocumentIO.galleryStream(DocumentIO.LIMIT.toLong()))
        assertTrue(DocumentIO.galleryStream(DocumentIO.LIMIT + 1L))
        assertTrue(DocumentIO.galleryStream(1_999_999_999L))
        assertTrue(DocumentIO.galleryStream(2_000_000_000L))
        assertThrows(DocumentIO.TooLarge::class.java) { DocumentIO.galleryStream(2_000_000_001L) }
        assertThrows(DocumentIO.TooLarge::class.java) { DocumentIO.galleryStream(Long.MAX_VALUE) }
    }

    @Test fun galleryCacheRejectsTruncationAndUnboundedProviders() {
        val bytes = ByteArray(DocumentIO.LIMIT + 1)
        val out = java.io.OutputStream.nullOutputStream()
        assertEquals(7L, DocumentIO.cacheInline(bytes.inputStream(0, 7), out, -1))
        assertThrows(IOException::class.java) { DocumentIO.cacheInline(bytes.inputStream(0, 7), out, 8) }
        assertThrows(IOException::class.java) { DocumentIO.cacheInline(bytes.inputStream(), out, -1) }
    }

    @Test fun unknownSizeAndZeroLengthAreValid() {
        val bytes = ByteArray(65537) { it.toByte() }
        assertArrayEquals(bytes, DocumentIO.read(bytes.inputStream(), null))
        assertEquals(0, DocumentIO.read(byteArrayOf().inputStream(), 0).size)
    }
    @Test fun exactlyTwentyMiBAndOneByteTooMany() {
        val bytes = ByteArray(DocumentIO.LIMIT + 1)
        assertEquals(DocumentIO.LIMIT, DocumentIO.read(bytes.inputStream(0,DocumentIO.LIMIT), null).size)
        assertThrows(DocumentIO.TooLarge::class.java) { DocumentIO.read(bytes.inputStream(), 1) }
    }
    @Test fun rejectsOversizeMetadataAndTruncatedStreams() {
        assertThrows(DocumentIO.TooLarge::class.java) {
            DocumentIO.read(byteArrayOf().inputStream(), DocumentIO.LIMIT + 1L)
        }
        assertThrows(IOException::class.java) { DocumentIO.read(byteArrayOf(1).inputStream(), 5) }
    }
}
