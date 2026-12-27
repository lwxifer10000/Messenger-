package io.github.nahida4479.ripplo.bridge

import java.net.InetAddress
import java.net.ServerSocket
import java.net.SocketTimeoutException
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import org.junit.Assert.*
import org.junit.Test

class OnionDeadlineTest {
    @Test fun fragmentedSocksReplyCannotExtendRendezvous() {
        val pool = Executors.newSingleThreadExecutor()
        try {
            ServerSocket(0, 1, InetAddress.getByName("127.0.0.1")).use { server ->
                server.soTimeout = 3000
                val result = pool.submit<Boolean> {
                    try {
                        BrambleOnion.dial(server.localPort, "a".repeat(56), 80,
                            deadline = System.nanoTime() + 1_000_000_000L).close()
                        false
                    } catch (_: SocketTimeoutException) { true }
                }
                server.accept().use { socket ->
                    socket.soTimeout = 3000
                    val input = socket.getInputStream()
                    val out = socket.getOutputStream()
                    assertEquals(3, input.readNBytes(3).size)
                    out.write(byteArrayOf(5, 2))
                    assertEquals(20, input.readNBytes(20).size)
                    out.write(byteArrayOf(1, 0))
                    assertEquals(69, input.readNBytes(69).size)
                    out.write(byteArrayOf(5, 0, 0, 1))
                    Thread.sleep(600)
                    out.write(127)
                    assertTrue(result.get(700, TimeUnit.MILLISECONDS))
                    assertEquals(-1, input.read())
                }
            }
        } finally { pool.shutdownNow() }
    }
}
