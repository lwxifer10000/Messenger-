package io.github.nahida4479.ripplo.calls

import android.content.Intent
import android.graphics.BitmapFactory
import android.os.SystemClock
import androidx.test.platform.app.InstrumentationRegistry
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicReference
import org.junit.Assert.*
import org.junit.Test

/** Only the disposable emulator's virtual camera: no contact or network. */
class ReserveCameraDeviceTest {
    @Test fun onionCodecHardwareDiscoveryAndBoundedEnvelope() {
        val mask = OnionVideoCodec.capabilities()
        assertTrue(mask in 0..7)
        assertEquals(1, OnionVideoCodec.cameraTurns(90, 0, false))
        assertEquals(0, OnionVideoCodec.cameraTurns(90, 90, false))
        assertEquals(3, OnionVideoCodec.cameraTurns(270, 0, true))
        assertEquals(0, OnionVideoCodec.cameraTurns(270, 90, true))
        assertEquals(2, OnionVideoCodec.cameraTurns(90, 270, false))
        assertEquals(90, OnionVideoCodec.physicalDisplayDegrees(null, 270))
        assertEquals(0, OnionVideoCodec.physicalDisplayDegrees(0, 50))
        assertEquals(270, OnionVideoCodec.physicalDisplayDegrees(0, 70))
        assertEquals(90, OnionVideoCodec.physicalDisplayDegrees(90, -1))
        fun matrix(a: Float, b: Float, c: Float, d: Float) = FloatArray(16).apply {
            this[0] = a; this[1] = b; this[4] = c; this[5] = d; this[10] = 1f; this[15] = 1f
        }
        assertEquals(OnionVideoCodec.SurfacePose(0, false), OnionVideoCodec.surfacePose(matrix(.9f, 0f, 0f, -.8f)))
        assertEquals(OnionVideoCodec.SurfacePose(1, false), OnionVideoCodec.surfacePose(matrix(0f, .8f, .9f, 0f)))
        assertEquals(OnionVideoCodec.SurfacePose(2, false), OnionVideoCodec.surfacePose(matrix(-1f, 0f, 0f, 1f)))
        assertEquals(OnionVideoCodec.SurfacePose(3, false), OnionVideoCodec.surfacePose(matrix(0f, -1f, -1f, 0f)))
        assertEquals(OnionVideoCodec.SurfacePose(0, true), OnionVideoCodec.surfacePose(matrix(-1f, 0f, 0f, -1f)))
        assertEquals(OnionVideoCodec.SurfacePose(1, true), OnionVideoCodec.surfacePose(matrix(0f, -1f, 1f, 0f)))
        assertNull(OnionVideoCodec.surfacePose(FloatArray(16)))
        assertNull(OnionVideoCodec.surfacePose(matrix(.7f, .7f, .7f, -.7f)))
        assertTrue(OnionVideoCodec.periodicKeyMs(32) > OnionVideoCodec.periodicKeyMs(200))
        assertTrue(OnionVideoCodec.shouldUpdateBitrate(32, 39))
        assertFalse(OnionVideoCodec.shouldUpdateBitrate(32, 33))
        assertTrue(OnionVideoCodec.shouldUpdateBitrate(100, 85))
        assertFalse(OnionVideoCodec.shouldUpdateBitrate(100, 105))
        assertTrue(OnionVideoCodec.shouldUpdateBitrate(100, 110))
        assertTrue(OnionVideoCodec.visibleSizeMatches(320, 240, 320, 256, 0, 0, 319, 239))
        assertFalse(OnionVideoCodec.visibleSizeMatches(320, 240, 320, 256, 0, 0, 319, 255))
        assertFalse(OnionVideoCodec.visibleSizeMatches(320, 240, 320, 256, -1, 0, 318, 239))
        android.util.Log.i("MessengerCodecTest", "Hardware codec mask=$mask (zero means JPEG fallback)")
        val data = byteArrayOf(42)
        val packet = requireNotNull(OnionVideoCodec.packet(1, true, 1, 320, 240, 1, 0,
            listOf(byteArrayOf(7, 8)), data))
        assertEquals(23, packet.size)
        assertEquals(246, packet[0].toInt() and 255)
        assertEquals(42, packet.last().toInt())
        assertNull(OnionVideoCodec.packet(3, true, 1, 320, 240, 1, 0, emptyList(), data))
        assertNull(OnionVideoCodec.packet(1, false, 1, 320, 240, 1, 0, listOf(data), data))
        assertNull(OnionVideoCodec.packet(1, true, 1, 1920, 1080, 1, 0, emptyList(), data))
        assertNull(OnionVideoCodec.packet(1, true, 1, 320, 240, 1, 0, emptyList(), ByteArray(60000)))
    }

    @Test fun reserveCameraProducesRealJpegAndCancels() {
        val instrument = InstrumentationRegistry.getInstrumentation()
        val context = instrument.targetContext
        val host = instrument.startActivitySync(Intent().setClassName(
            context, "io.github.nahida4479.ripplo.calls.CameraTestHost")
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        val media = GroupMedia()
        fun next(maxBytes: Int = 60000): Pair<Any?, String?> {
            val done = CountDownLatch(1)
            val value = AtomicReference<Any?>()
            val error = AtomicReference<String?>()
            instrument.runOnMainSync {
                media.reserveImage(240, object : MethodChannel.Result {
                    override fun success(result: Any?) { value.set(result); done.countDown() }
                    override fun error(code: String, message: String?, details: Any?) {
                        error.set(code + ":" + message); done.countDown()
                    }
                    override fun notImplemented() { error.set("unimplemented"); done.countDown() }
                }, maxBytes)
            }
            assertTrue("camera request timed out", done.await(3, TimeUnit.SECONDS))
            return value.get() to error.get()
        }
        try {
            instrument.waitForIdleSync()
            // Exercise both the normal configuration and the bounded smaller
            // supported configuration, using the same front lens.
            for (smaller in listOf(false, true)) {
                instrument.runOnMainSync { media.start(host, true, adaptive = true, smaller = smaller) }
                val deadline = SystemClock.elapsedRealtime() + 15000
                var image: Map<*, *>? = null
                while (image == null && SystemClock.elapsedRealtime() < deadline) {
                    val (frame, problem) = next(if (smaller) 3400 else 60000)
                    assertNull(problem, problem)
                    image = frame as? Map<*, *>
                    if (image == null) SystemClock.sleep(60)
                }
                val captured = requireNotNull(image) { "Camera2 never delivered a JPEG" }
                val bytes = captured["bytes"] as ByteArray
                assertTrue(bytes.size in 5..60000)
                if (smaller) {
                    // A soft byte target cannot force Q12 pixelation. Even
                    // a complex virtual scene must return a legible JPEG
                    // or use the hard packet-cap fallback at much larger sizes.
                    assertTrue((captured["jpegQuality"] as Int) >= 40)
                }
                assertTrue(bytes[0].toInt() in 0..3)
                assertEquals(255, bytes[1].toInt() and 255)
                assertEquals(216, bytes[2].toInt() and 255)
                val decoded = requireNotNull(BitmapFactory.decodeByteArray(bytes, 1, bytes.size - 1))
                try {
                    assertEquals(captured["width"], decoded.width)
                    assertEquals(captured["height"], decoded.height)
                    assertTrue(decoded.height <= 240)
                } finally { decoded.recycle() }
                instrument.runOnMainSync { media.stop() }
                assertFalse(media.retryable())
                assertTrue(next().second?.startsWith("cameraCancelled") == true)
                SystemClock.sleep(250)
            }
        } finally {
            instrument.runOnMainSync { media.close(); host.finish() }
        }
    }
}
