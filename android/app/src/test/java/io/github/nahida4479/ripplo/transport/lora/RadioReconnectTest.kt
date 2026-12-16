package io.github.nahida4479.ripplo.transport.lora

import java.io.DataInputStream
import java.net.InetAddress
import java.net.ServerSocket
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import org.junit.Assert.*
import org.junit.Test

class RadioReconnectTest {
    @Test fun loopbackRadioRebootsAndReconnectsWithANewConfigRequest() {
        val plan = RadioRecovery()
        val host = InetAddress.getByName("127.0.0.1")
        ServerSocket(0, 1, host).use { server ->
            server.soTimeout = 4000
            repeat(2) { attempt ->
                val now = attempt * 16_000L
                assertTrue(plan.due(now))
                plan.begin()
                val ready = CountDownLatch(1)
                val closed = CountDownLatch(1)
                val s = LoraSession(true, {
                    plan.connected(now)
                    ready.countDown()
                }, {}, {
                    plan.failed("radio_dropped", now + 1000, now + 1000)
                    closed.countDown()
                })
                try {
                    val radio = LoraTcp.connect("127.0.0.1", server.localPort, s)
                    server.accept().use { peer ->
                        peer.soTimeout = 4000
                        s.attach(radio, radio.id)
                        val input = DataInputStream(peer.getInputStream())
                        assertEquals(0x94c3, input.readUnsignedShort())
                        val request = ByteArray(input.readUnsignedShort())
                        input.readFully(request)
                        assertEquals(0x18, request.first().toInt())
                        val output = peer.getOutputStream()
                        output.write(SerialFrames.frame(byteArrayOf(26, 2, 8, 42)))
                        // Encode FromRadio.config_complete_id with the exact request nonce.
                        val completion = request.copyOf().apply { this[0] = 0x38 }
                        output.write(SerialFrames.frame(completion))
                        output.flush()
                        assertTrue(ready.await(4, TimeUnit.SECONDS))
                        assertTrue(s.ready)
                    }
                    assertTrue(closed.await(4, TimeUnit.SECONDS))
                    assertFalse(s.ready)
                    assertFalse(plan.due(now + 15999))
                    assertEquals(attempt + 1, plan.describe(now + 1000, now + 1000).getInt("drops"))
                } finally { s.end() }
            }
        }
    }
}
