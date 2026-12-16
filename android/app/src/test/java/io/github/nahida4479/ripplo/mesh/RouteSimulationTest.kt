package io.github.nahida4479.ripplo.mesh

import io.github.nahida4479.ripplo.transport.lora.LoraLink
import java.util.ArrayDeque
import org.junit.Test

class RouteSimulationTest {
    @Test fun localFallbackAcceptsEveryPacketExactlyOnce() {
        val radio = Packet.hex(LoraLink.TAG)
        val queue = ArrayDeque<Triple<String,String,Packet>>()
        val destination = ByteArray(16) { 4 }
        val delivered = mutableSetOf<String>()
        val receipts = mutableListOf<Int>()
        var refused = false
        val phones = listOf("ana", "pod", "dan")
        val routers = phones.associateWith { node ->
            Router(object : Router.Host {
                override fun neighbors() = when (node) {
                    "ana" -> listOf("pod", "dan", radio)
                    "pod" -> listOf("ana", "dan")
                    else -> listOf("ana", "pod")
                }
                override fun send(to: String, p: Packet): Boolean {
                    check(to != radio)
                    if (refused && node == "ana" && to == "dan" && p.type == Packet.DATA) return false
                    queue.add(Triple(node,to,p))
                    return true
                }
                override fun acceptData(p: Packet, from: String): Boolean {
                    check(node == "dan")
                    check(delivered.add(Packet.hex(p.id)))
                    return true
                }
                override fun deliver(p: Packet, from: String) {
                    check(node == "ana")
                    receipts.add(p.type)
                }
            }, if (node == "dan") destination else ByteArray(16) { node.length.toByte() })
        }
        fun drain() {
            var count = 0
            while (queue.isNotEmpty()) {
                check(++count < 24)
                val (from,to,p) = queue.removeFirst()
                routers.getValue(to).onPacket(Packet.decode(p.encode()), from)
            }
        }
        // Cycle through a pinned direct send, queue refusal with a local
        // alternative, a learned relay path and removal of that path.
        repeat(1000) { i ->
            receipts.clear()
            val ana = routers.getValue("ana")
            val packet = Packet.make(Packet.DATA, destination, byteArrayOf(1))
            refused = i % 4 == 1
            val choice = if (i % 4 == 0) "dan" else "local"
            if (i % 4 == 3) ana.linkDown("pod")
            check(ana.onPacket(packet, Router.SELF, choice) > 0)
            drain()
            check(receipts == listOf(Packet.ACK))
            check(delivered.size == i + 1)
        }
    }
}
