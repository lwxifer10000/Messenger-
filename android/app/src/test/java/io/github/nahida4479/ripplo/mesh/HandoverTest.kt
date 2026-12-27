package io.github.nahida4479.ripplo.mesh

import io.github.nahida4479.ripplo.bridge.RouteChanges
import io.github.nahida4479.ripplo.transport.lora.LoraLink
import org.junit.Assert.*
import org.junit.Test

class HandoverTest {
    private val radio = Packet.hex(LoraLink.TAG)
    private val links = mutableListOf("phone", "peer", radio)
    private val refused = mutableSetOf<String>()
    private val sent = mutableListOf<String>()
    private val received = mutableListOf<Int>()
    private var forced: String? = null
    private val router = Router(object : Router.Host {
        override fun send(to: String, p: Packet): Boolean = sent.add(to) && to !in refused
        override fun sendOn(to: String, p: Packet, medium: String): Boolean =
            sent.add("$medium/$to") && medium !in refused
        override fun neighbors(): List<String> = links
        override fun onlyVia(): String? = forced
        override fun deliver(p: Packet, from: String) { received.add(p.type) }
        override fun acceptData(p: Packet, from: String) = true
    }, ByteArray(16))
    @Test
    fun localDataHasOneRecipientAndIsAcknowledgedOnlyAfterAcceptance() {
        for (accepted in listOf(true, false)) {
            val events = mutableListOf<String>()
            val local = Router(object : Router.Host {
                override fun neighbors() = emptyList<String>()
                override fun send(to: String, p: Packet) = events.add("send:${p.type}")
                override fun acceptData(p: Packet, from: String): Boolean {
                    events.add("accept")
                    return accepted
                }
                override fun deliver(p: Packet, from: String) = error("second delivery")
            }, ByteArray(16))
            local.onPacket(Packet.make(Packet.DATA, ByteArray(16), byteArrayOf(1)), "peer")
            val reply = if (accepted) Packet.ACK else Packet.DEAD_END
            assertEquals(listOf("accept", "send:$reply"), events)
        }
    }

    private fun message() = Packet.make(Packet.DATA, ByteArray(16) { 1 }, byteArrayOf(1))

    @Test
    fun refusedWifiDoesNotSilentlySendViaBluetoothOrRadio() {
        refused.add("localWifi")
        assertEquals(0, router.onPacket(message(), Router.SELF, "localWifi/peer"))
        assertEquals(listOf("localWifi/peer"), sent)
        assertEquals(1, router.onPacket(message(), Router.SELF, "bluetooth/peer"))
        assertEquals(listOf("localWifi/peer", "bluetooth/peer"), sent)
        forced = radio
        assertEquals(0, router.onPacket(message(), Router.SELF, "bluetooth/peer"))
        assertEquals(2, sent.size)
    }

    @Test
    fun directSupersedesCachedRadioAndNeverFloods() {
        val p = message()
        router.onPacket(p, Router.SELF, "radio")
        assertEquals(listOf(radio), sent)
        router.onPacket(Packet.make(Packet.ACK, p.id, byteArrayOf()), radio)
        sent.clear()
        router.onPacket(message(), Router.SELF, "phone")
        assertEquals(listOf("phone"), sent)
        links.remove("phone")
        sent.clear()
        router.onPacket(message(), Router.SELF, "phone")
        assertTrue(sent.isEmpty())
        assertEquals(Packet.DEAD_END, received.last())
    }

    @Test
    fun localDiscoverySkipsRadioEvenWithCachedRoute() {
        val p = message()
        router.onPacket(p, Router.SELF, "radio")
        router.onPacket(Packet.make(Packet.ACK, p.id, byteArrayOf()), radio)
        sent.clear()
        router.onPacket(message(), Router.SELF, "local")
        assertEquals(listOf("phone", "peer"), sent)
    }

    @Test
    fun explicitRadioOnlyAndMissingStation() {
        forced = radio
        router.onPacket(message(), Router.SELF, "radio")
        assertEquals(listOf(radio), sent)
        links.remove(radio)
        sent.clear()
        router.onPacket(message(), Router.SELF, "local")
        assertTrue(sent.isEmpty())
        assertEquals(Packet.DEAD_END, received.single())
    }

    @Test
    fun radioOnlyCannotRedirectLocalChunks() {
        forced = radio
        router.onPacket(message(), Router.SELF, "local")
        router.onPacket(message(), Router.SELF, "phone")
        assertTrue(sent.isEmpty())
        assertEquals(listOf(Packet.DEAD_END, Packet.DEAD_END), received)
        router.onPacket(message(), Router.SELF)
        assertEquals(listOf(radio), sent)
    }

    @Test fun sameNetworkAddressChangesAndBlockedRecoveryTriggerRebindOnlyOnce() {
        val changes = RouteChanges()
        repeat(20) { link ->
            assertTrue(changes.update(4, "mobile", true, link))
            repeat(10) { assertFalse(changes.update(4, "mobile", true, link)) }
            assertTrue(changes.update(4, "mobile", false, link))
            assertTrue(changes.update(4, "mobile", true, link))
        }
        assertEquals(60L, changes.generation)
    }

    @Test
    fun callbacksOnlyAdvanceOnMeaningfulChanges() {
        val events = RouteChanges()
        assertTrue(events.update(1, "wifi", false))
        assertTrue(events.update(1, "wifi", true))
        repeat(30) { assertFalse(events.update(1, "wifi", true)) }
        assertTrue(events.update(2, "wifi", true))
        assertTrue(events.update(3, "mobile", true))
        assertTrue(events.update(null, "none", false))
        assertFalse(events.update(null, "none", false))
        assertEquals(5L, events.generation)
    }

    private fun reply(p: Packet, node: String, type: Int = Packet.ACK) =
        router.onPacket(Packet.make(type, p.id, byteArrayOf()), node)

    @Test fun cachedRejectionTriesLocalAlternativeButNeverRadioOrPinnedTraffic() {
        val p = message()
        router.onPacket(p, Router.SELF, "phone")
        reply(p, "phone")
        refused.add("phone")
        sent.clear()
        assertEquals(1, router.onPacket(message(), Router.SELF))
        assertEquals(listOf("phone", "peer"), sent)
        sent.clear()
        assertEquals(0, router.onPacket(message(), Router.SELF, "phone"))
        assertEquals(listOf("phone"), sent)
    }

    @Test fun duplicateFailureOrUnrelatedAckCannotFinishAnotherBranch() {
        val p = message()
        router.onPacket(p, Router.SELF, "local")
        reply(p, "phone", Packet.DEAD_END)
        reply(p, "phone", Packet.DEAD_END)
        reply(p, radio)
        reply(p, "phone")
        assertTrue(received.isEmpty())
        reply(p, "peer")
        reply(p, "peer")
        assertEquals(listOf(Packet.ACK), received)
    }

    @Test fun disconnectOnlyFailsWhenFinalBranchDisappears() {
        val p = message()
        router.onPacket(p, Router.SELF, "local")
        router.linkDown("phone")
        assertTrue(received.isEmpty())
        router.linkDown("peer")
        reply(p, "peer")
        assertEquals(listOf(Packet.DEAD_END), received)
    }

    @Test fun lateFailurePreservesNewerRoute() {
        val first = message()
        router.onPacket(first, Router.SELF, "phone")
        reply(first, "phone")
        val old = message()
        router.onPacket(old, Router.SELF, "local")
        val newer = message()
        router.onPacket(newer, Router.SELF, "peer")
        reply(newer, "peer")
        reply(old, "phone", Packet.DEAD_END)
        sent.clear()
        router.onPacket(message(), Router.SELF, "local")
        assertEquals(listOf("peer"), sent)
    }

    @Test fun deadEndInvalidatesOnlyTheBrokenLearnedRoute() {
        val first = message()
        router.onPacket(first, Router.SELF, "phone")
        reply(first, "phone")
        val next = message()
        router.onPacket(next, Router.SELF, "local")
        reply(next, "phone", Packet.DEAD_END)
        sent.clear()
        router.onPacket(message(), Router.SELF, "local")
        assertEquals(listOf("phone", "peer"), sent)
    }
}
