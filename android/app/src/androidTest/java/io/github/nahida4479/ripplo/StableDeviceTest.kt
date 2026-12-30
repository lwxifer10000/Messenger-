package io.github.nahida4479.ripplo

import android.os.SystemClock
import androidx.test.platform.app.InstrumentationRegistry
import io.github.nahida4479.ripplo.platform.IncomingRing
import io.github.nahida4479.ripplo.bridge.XftpFile
import java.io.ByteArrayOutputStream
import java.security.MessageDigest
import org.junit.Assert.*
import org.junit.Test

class StableDeviceTest {
    @Test fun notificationOnlyRedeemsOnce() {
        val ring = IncomingRing { SystemClock.elapsedRealtime() }
        val offer = IncomingRing.Offer("peer", "call", "Messenger", true,
            SystemClock.elapsedRealtime() + 5000L)
        assertTrue(ring.show(offer, "current"))
        assertNull(ring.take("old", "peer", "call"))
        assertEquals(offer, ring.take("current", "peer", "call"))
        assertNull(ring.take("current", "peer", "call"))
    }

    @Test fun authenticatedFileRoundTripWithAndroidProvider() {
        val ctx = InstrumentationRegistry.getInstrumentation().targetContext
        val file = java.io.File.createTempFile("device-test", ".bin", ctx.cacheDir)
        try {
            val bytes = ByteArray(XftpFile.BLOCK + 13) { it.toByte() }
            val size = bytes.size.toLong()
            val key = file.outputStream().use { XftpFile.seal(bytes.inputStream(), it, size) }
            val digest = file.inputStream().use { XftpFile.digest(it, key, size) }
            assertArrayEquals(MessageDigest.getInstance("SHA-256").digest(bytes), digest)
            val target = ByteArrayOutputStream()
            XftpFile.export(file, key, size) { target }
            assertArrayEquals(bytes, target.toByteArray())
        } finally {
            file.delete()
        }
    }
}
