package io.github.nahida4479.ripplo.mesh

import io.github.nahida4479.ripplo.transport.lora.LoraLink

internal class Router(private val host: Host, private val selfTag: ByteArray) {
    interface Host {
        fun send(to: String, p: Packet): Boolean
        fun sendOn(to: String, p: Packet, medium: String): Boolean = false
        fun neighbors(): List<String>
        fun deliver(p: Packet, from: String)
        // Choose one recipient (UI or inbox) before acknowledging local DATA.
        fun acceptData(p: Packet, from: String): Boolean
        fun routed(dest: String, via: String) {}
        fun onlyVia(): String? = null
        fun relayAllowed(): Boolean = true
    }

    private class Rev(val prev: String, val dest: String, val t: Long) {
        val pending = HashSet<String>()
        var learned: Route? = null
        var done = false
    }

    private class Route(val n: String, val t: Long)

    companion object {
        const val SELF = "self"
        private val RADIO = Packet.hex(LoraLink.TAG)
        private const val EXPIRY_MS = 10 * 60 * 1000L
        private const val SEEN_CAP = 20000
    }

    private val seen = LinkedHashMap<String, Long>()
    private val reverse = LinkedHashMap<String, Rev>()
    private val routes = HashMap<String, Route>()

    @Synchronized
    fun linkDown(n: String) {
        routes.values.removeAll { it.n == n }
        // Only the last link to a node calls this. Keep other branches alive.
        val failed = reverse.filterValues { !it.done && it.pending.remove(n) && it.pending.isEmpty() }
        for (id in failed.keys) deadEnd(id)
    }

    @Synchronized
    fun onPacket(p: Packet, from: String, via: String? = null): Int {
        expire()
        val id = Packet.hex(p.id)
        val dest = Packet.hex(p.dest)
        val fromSelf = SELF == from
        when (p.type) {
            Packet.APP -> {
                host.deliver(p, from)
                return 0
            }
            Packet.DATA, Packet.DISCOVER -> {
                if (isSeen(p, id)) {
                    if (!fromSelf) sendDeadEnd(from, id)
                    return 0
                }
                markSeen(p, id)
                val r = Rev(from, dest, System.currentTimeMillis())
                reverse[id] = r
                if (p.type == Packet.DATA && p.dest.contentEquals(selfTag)) {
                    if (!host.acceptData(p, from)) {
                        deadEnd(id)
                        return 0
                    }
                    r.done = true
                    if (!fromSelf) send(from, Packet.ACK, p.id)
                    return 0
                }
                if (p.type == Packet.DISCOVER && !fromSelf) host.deliver(p, from)
                if (!fromSelf && !host.relayAllowed()) {
                    deadEnd(id)
                    return 0
                }
                val q = p.copy()
                if (!fromSelf) q.hops = minOf(p.hops + 1, 255)
                val route = if (p.type == Packet.DATA) routes[dest] else null
                // A local direct choice overrides an old learned route. Never
                // fan out a pinned send if its link vanished during encryption.
                val outgoing = fromSelf && p.type == Packet.DATA
                val pin = if (outgoing) via?.substringBefore('/')?.takeIf {
                    it == "localWifi" || it == "bluetooth"
                } else null
                val choice = if (outgoing) via?.substringAfter('/') else null
                val forced = if (outgoing) host.onlyVia() else null
                // A concurrent switch to radio-only must not redirect local
                // data (especially file chunks) onto the radio.
                if (forced != null && choice != null && choice != "radio") {
                    deadEnd(id)
                    return 0
                }
                val only = forced ?: when (choice) {
                    "local", null -> null
                    "radio" -> RADIO
                    else -> choice
                }
                val nb = host.neighbors().filter { only != null || choice != "local" || it != RADIO }
                val targets = when {
                    only != null -> nb.filter { it == only }
                    route != null && nb.contains(route.n) && route.n != from -> {
                        r.learned = route
                        listOf(route.n)
                    }
                    else -> nb.filter { it != from }
                }
                for (target in targets) {
                    val sent = if (pin == null) host.send(target, q) else host.sendOn(target, q, pin)
                    if (sent) r.pending.add(target)
                }
                if (r.pending.isEmpty() && r.learned != null) {
                    // A cached hop refused the frame before queueing it. Only
                    // unpinned local alternatives may take this same attempt.
                    forget(r)
                    for (n in nb) {
                        if (n != from && n != RADIO && n !in targets && host.send(n, q)) r.pending.add(n)
                    }
                }
                if (r.pending.isEmpty()) deadEnd(id)
                return r.pending.size
            }
            Packet.ACK, Packet.REPLY -> {
                if (isSeen(p, id)) return 0
                markSeen(p, id)
                val r = reverse[dest] ?: return 0
                if (p.type == Packet.ACK) {
                    if (r.done || from !in r.pending) return 0
                    if (!fromSelf) {
                        routes[r.dest] = Route(from, System.currentTimeMillis())
                        host.routed(r.dest, from)
                    }
                    r.done = true
                    r.pending.clear()
                    r.learned = null
                }
                val q = p.copy()
                q.hops = minOf(p.hops + 1, 255)
                if (SELF == r.prev) host.deliver(q, SELF) else host.send(r.prev, q)
                return 0
            }
            Packet.DEAD_END -> {
                if (isSeen(p, id)) return 0
                markSeen(p, id)
                val r = reverse[dest]
                if (r == null || r.done) return 0
                if (r.pending.remove(from) && r.pending.isEmpty()) deadEnd(dest)
                return 0
            }
            else -> return 0
        }
    }

    private fun forget(r: Rev) {
        // A delayed failure must never erase a more recently confirmed route.
        if (r.learned != null && routes[r.dest] === r.learned) routes.remove(r.dest)
        r.learned = null
    }

    private fun deadEnd(id: String) {
        val r = reverse[id] ?: return
        if (r.done) return
        forget(r)
        r.done = true
        r.pending.clear()
        if (SELF == r.prev) host.deliver(Packet.make(Packet.DEAD_END, Packet.unhex(id), ByteArray(0)), SELF)
        else sendDeadEnd(r.prev, id)
    }

    private fun sendDeadEnd(to: String, id: String) {
        send(to, Packet.DEAD_END, Packet.unhex(id))
    }

    private fun send(to: String, type: Int, dest: ByteArray) {
        host.send(to, Packet.make(type, dest, ByteArray(0)))
    }

    private fun isSeen(p: Packet, id: String): Boolean = seen.containsKey("${p.type}:$id")

    private fun markSeen(p: Packet, id: String) {
        seen["${p.type}:$id"] = System.currentTimeMillis()
        if (seen.size > SEEN_CAP) seen.remove(seen.keys.first())
    }

    private fun expire() {
        val cutoff = System.currentTimeMillis() - EXPIRY_MS
        val seenIt = seen.values.iterator()
        while (seenIt.hasNext()) {
            if (seenIt.next() > cutoff) break
            seenIt.remove()
        }
        val reverseIt = reverse.values.iterator()
        while (reverseIt.hasNext()) {
            if (reverseIt.next().t > cutoff) break
            reverseIt.remove()
        }
        routes.values.removeAll { it.t <= cutoff }
    }
}
