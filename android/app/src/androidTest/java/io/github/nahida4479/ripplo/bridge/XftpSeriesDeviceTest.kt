package io.github.nahida4479.ripplo.bridge

import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.*
import org.junit.Test
import java.io.File
import java.io.InputStream

/** Stream deterministic data with a different value in every slice. Keep
 * only one encrypted slice on disk, even at the 8 GiB boundary. */
class XftpSeriesDeviceTest {
    private class Synthetic(private val size: Long) : InputStream() {
        var offset = 0L
        override fun read(): Int {
            if (offset >= size) return -1
            return (offset++ / XftpFile.SLICE).toInt()
        }

        override fun read(dst: ByteArray, off: Int, len: Int): Int {
            if (len == 0) return 0
            if (offset >= size) return -1
            val n = minOf(len.toLong(), size - offset, XftpFile.SLICE - offset % XftpFile.SLICE).toInt()
            dst.fill((offset / XftpFile.SLICE).toByte(), off, off + n)
            offset += n
            return n
        }

        override fun skip(count: Long): Long {
            val n = minOf(count, size - offset)
            offset += n
            return n
        }
    }

    private fun exercise(total: Long, start: Long) {
        val ctx = InstrumentationRegistry.getInstrumentation().targetContext
        val unit = XftpFile.SLICE
        val hashes = XftpFile.fingerprints(Synthetic(total), total, unit)
        assertEquals(32L * ((total + unit - 1) / unit), hashes.size.toLong())
        val target = File.createTempFile("xftp-android-", ".mxf", ctx.cacheDir)
        val input = Synthetic(total)
        val gate = XftpGate()
        var opens = 0
        try {
            XftpFile.Parts(total, start, hashes, unit).use { parts ->
                var offset = start
                while (offset < total) {
                    val count = minOf(unit, total - offset)
                    val key = target.outputStream().use { out ->
                        parts.sealNext(offset, count, out) {
                            opens++
                            gate.wrap(input)
                        }
                    }
                    assertEquals(XftpFile.wireSize(count), target.length())
                    val verified = target.inputStream().use { XftpFile.digest(it, key, count) }
                    val index = (offset / unit).toInt() * 32
                    assertArrayEquals(hashes.copyOfRange(index, index + 32), verified)
                    offset += count
                }
            }
            assertEquals(1, opens)
            assertEquals(total, input.offset)
        } finally {
            gate.cancel()
            target.delete()
        }
    }

    @Test fun oneGiBSeriesRoundTripWithPartialTail() {
        exercise(1024L * 1024 * 1024 + 13, 0)
    }

    @Test fun verifyEightGiBAndReopenAtFinalSlice() {
        exercise(XftpFile.MAX_TOTAL, XftpFile.MAX_TOTAL - XftpFile.SLICE)
    }
}
