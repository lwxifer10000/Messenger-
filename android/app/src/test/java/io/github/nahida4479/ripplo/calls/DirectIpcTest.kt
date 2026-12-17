package io.github.nahida4479.ripplo.calls

import io.flutter.plugin.common.MethodCall
import org.junit.Assert.*
import org.junit.Test

class DirectIpcTest {
    @Test fun preservesSignedIdsAndBinarySignals() {
        val ice = listOf(byteArrayOf(0, -1, 123), ByteArray(32) { it.toByte() })
        val original = MethodCall("signal", mapOf("id" to Long.MIN_VALUE, "data" to ice))
        val decoded = DirectIpc.decode(DirectIpc.encode(original))
        assertEquals("signal", decoded.method)
        assertEquals(Long.MIN_VALUE, decoded.argument<Long>("id"))
        val data = requireNotNull(decoded.argument<List<ByteArray>>("data"))
        assertEquals(ice.size, data.size)
        ice.indices.forEach { assertArrayEquals(ice[it], data[it]) }
    }

    @Test fun rejectsOversizeAndTruncatedControlMessages() {
        val encoded = DirectIpc.encode(MethodCall("camera", mapOf("enable" to true)))
        assertTrue(runCatching { DirectIpc.decode(encoded.copyOf(encoded.size - 1)) }.isFailure)
        assertTrue(runCatching { DirectIpc.encode(MethodCall("start", ByteArray(65536))) }.isFailure)
        assertTrue(runCatching { DirectIpc.decode(ByteArray(65537)) }.isFailure)
    }
}
