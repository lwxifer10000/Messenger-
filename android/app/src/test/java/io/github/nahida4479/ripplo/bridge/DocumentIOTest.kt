package io.github.nahida4479.ripplo.bridge

import java.io.IOException
import org.junit.Assert.*
import org.junit.Test

class DocumentIOTest {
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
