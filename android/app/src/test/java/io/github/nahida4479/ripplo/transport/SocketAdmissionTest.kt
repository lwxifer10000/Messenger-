package io.github.nahida4479.ripplo.transport

import java.io.Closeable
import java.io.IOException
import java.net.InetAddress
import java.net.ServerSocket
import java.net.Socket
import org.junit.Assert.*
import org.junit.Test

class SocketAdmissionTest {
    @Test fun failedPeerDoesNotStrandListenerOrLeakSocket() {
        val loop = InetAddress.getLoopbackAddress()
        ServerSocket(0, 4, loop).use { server ->
            server.soTimeout = 1500
            Socket(loop, server.localPort).use { first ->
                Socket(loop, server.localPort).use { second ->
                    first.soTimeout = 1500
                    second.soTimeout = 1500
                    var attempts = 0
                    val reports = mutableListOf<String>()
                    acceptPeers({ !server.isClosed }, server::accept, { reports.add(it) }) { peer ->
                        if (++attempts == 1) throw IOException("synthetic private address")
                        peer.use { it.getOutputStream().write(42) }
                        server.close()
                    }
                    assertEquals(2, attempts)
                    assertEquals(-1, first.getInputStream().read())
                    assertEquals(42, second.getInputStream().read())
                    assertEquals(1, reports.size)
                    assertFalse(reports.first().contains("private"))
                }
            }
        }
    }

    @Test fun interruptedRetryAndRevokedPermissionStopListener() {
        for (error in listOf(IOException(), SecurityException())) {
            var attempts = 0
            var paused = false
            try {
                acceptPeers<Socket>(
                    { attempts < 3 }, { attempts++; throw error }, {},
                    { paused = true; throw InterruptedException() },
                ) { fail() }
                assertEquals(1, attempts)
                assertEquals(error is IOException, paused)
                assertEquals(paused, Thread.currentThread().isInterrupted)
            } finally {
                Thread.interrupted()
            }
        }
    }

    @Test fun failedConnectClosesAndSuccessTransfersOwnership() {
        var closed = 0
        val resource = Closeable { closed++ }
        assertSame(resource, resource.handoff { it })
        assertEquals(0, closed)
        assertThrows(IOException::class.java) {
            resource.handoff { throw IOException() }
        }
        assertEquals(1, closed)
    }

    @Test fun stopDuringAcceptClosesLatePeerWithoutAdoption() {
        var active = true
        var closed = false
        acceptPeers({ active }, { active = false; Closeable { closed = true } }, {}) { fail() }
        assertTrue(closed)
    }
}
