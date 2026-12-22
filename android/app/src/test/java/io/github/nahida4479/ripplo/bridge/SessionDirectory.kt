package io.github.nahida4479.ripplo.bridge

import java.net.InetAddress
import org.json.JSONArray

internal object SessionDirectory {
    fun consensus(replies: List<JSONArray>, derive: (String) -> String): List<SessionSwarm.Node> {
        val votes = mutableMapOf<List<String>, Int>()
        for (reply in replies) {
            require(reply.length() <= 10000)
            val unique = mutableSetOf<List<String>>()
            for (i in 0 until reply.length()) {
                val n = reply.getJSONObject(i)
                unique.add(listOf(n.optString("public_ip"), n.optString("storage_port"),
                    n.optString("pubkey_ed25519"), n.optString("pubkey_x25519")))
            }
            unique.forEach { votes[it] = (votes[it] ?: 0) + 1 }
        }
        return votes.filterValues { it >= 2 }.keys.mapNotNull { (ip, port, ed, x) ->
            val n = try { SessionSwarm.Node(ip, port.toInt(), ed, x) }
                catch (_: IllegalArgumentException) { return@mapNotNull null }
            val a = InetAddress.getByAddress(ip.split('.').map { it.toInt().toByte() }.toByteArray())
            if (a.isAnyLocalAddress || a.isSiteLocalAddress || a.isLoopbackAddress ||
                a.isLinkLocalAddress || a.isMulticastAddress || ip.startsWith("0.") ||
                ip.substringBefore('.').toInt() >= 224 ||
                (ip.startsWith("100.") && ip.split('.')[1].toInt() in 64..127)) return@mapNotNull null
            n.takeIf { derive(ed) == x }
        }.also { check(it.size >= 6) }
    }

}
