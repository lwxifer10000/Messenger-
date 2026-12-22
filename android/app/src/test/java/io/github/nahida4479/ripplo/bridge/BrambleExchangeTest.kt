package io.github.nahida4479.ripplo.bridge

import java.io.*
import org.briarproject.bramble.api.crypto.SecretKey
import java.util.concurrent.*
import org.briarproject.bramble.api.sync.*
import org.junit.Test
import org.junit.Assert.*

class BrambleExchangeTest {
    @Test fun corruptedStreamDoesNotReachPersistence() {
        val group = GroupId(ByteArray(32))
        val up = BrambleExchange.Direction(1, SecretKey(ByteArray(32) { 4 }))
        val down = BrambleExchange.Direction(2, SecretKey(ByteArray(32) { 5 }))
        val bytes = ByteArrayOutputStream()
        val sender = BrambleExchange(ByteArrayInputStream(byteArrayOf()), bytes, group, down, up)
        // No peer reply is available. Capture only the encrypted version negotiation.
        assertTrue(runCatching { sender.offer(byteArrayOf(1, 2), 42) }.isFailure)
        val wire = bytes.toByteArray()
        assertTrue(wire.size > 32)
        wire[wire.lastIndex] = (wire.last().toInt() xor 1).toByte()
        val receiver = BrambleExchange(ByteArrayInputStream(wire), ByteArrayOutputStream(), group, up, down)
        assertThrows(IOException::class.java) {
            receiver.receive({ error("unexpected lookup") }) { _, _ -> error("unexpected persistence") }
        }
        assertThrows(IllegalArgumentException::class.java) {
            BrambleExchange(ByteArrayInputStream(wire), bytes, group, up, up)
        }
    }

    @Test fun retransmissionAndPersistenceFailure() {
        val group = GroupId(ByteArray(32) { 7 })
        val frames = mutableMapOf<MessageId, ByteArray>()
        val pool = Executors.newSingleThreadExecutor()
        try {
            for (attempt in 0..2) {
                val a = PipedInputStream(32768)
                val b = PipedInputStream(32768)
                val up = BrambleExchange.Direction(attempt.toLong(), SecretKey(ByteArray(32) { 4 }))
                val down = BrambleExchange.Direction(attempt.toLong(), SecretKey(ByteArray(32) { 5 }))
                val sender = BrambleExchange(a, PipedOutputStream(b), group, down, up)
                val response = PipedOutputStream(a)
                val receiver = BrambleExchange(b, response, group, up, down)
                val packet = byteArrayOf(1, 2, 3)
                val sent = pool.submit<MessageId> { sender.offer(packet, 42) }
                val accepted = runCatching {
                    response.use {
                        receiver.receive(frames::containsKey) { id, data ->
                            if (attempt == 0) false else {
                                check(attempt == 1)
                                frames[id] = data
                                true
                            }
                        }
                    }
                }
                if (attempt == 0) {
                    assertTrue(accepted.isFailure)
                    assertThrows(ExecutionException::class.java) { sent.get(3, TimeUnit.SECONDS) }
                } else {
                    accepted.getOrThrow()
                    assertArrayEquals(packet, frames[sent.get(3, TimeUnit.SECONDS)])
                }
            }
            assertEquals(1, frames.size)
        } finally { pool.shutdownNow() }
    }
}
