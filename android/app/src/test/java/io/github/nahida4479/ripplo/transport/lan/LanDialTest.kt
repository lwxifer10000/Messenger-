package io.github.nahida4479.ripplo.transport.lan

import java.io.IOException
import java.net.InetAddress
import org.junit.Assert.*
import org.junit.Test

class LanDialTest {
    private val v4 = InetAddress.getByName("192.168.1.15")
    private val v6 = InetAddress.getByName("fd00::15")

    @Test fun dualStackTriesOtherFamilyOnFailure() {
        val own = InetAddress.getByName("192.168.1.1")
        val hosts = lanCandidates(listOf(own, v6, v4, v4, InetAddress.getLoopbackAddress())) { it == own }
        val tried = mutableListOf<InetAddress>()
        dialLan(hosts) { address, timeout ->
            assertEquals(2500, timeout)
            tried.add(address)
            if (address == v4) throw IOException()
        }
        assertEquals(listOf(v4, v6), tried)
    }

    @Test fun successStopsAndFailuresPropagate() {
        var count = 0
        dialLan(listOf(v4, v6)) { _, _ -> count++ }
        assertEquals(1, count)
        assertThrows(IOException::class.java) {
            dialLan(listOf(v6)) { _, timeout ->
                assertEquals(5000, timeout)
                throw IOException()
            }
        }
    }
}
