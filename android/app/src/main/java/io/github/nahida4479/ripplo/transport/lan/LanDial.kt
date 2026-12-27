package io.github.nahida4479.ripplo.transport.lan

import java.io.IOException
import java.net.Inet4Address
import java.net.InetAddress

// Try one address per family within the existing five-second connection budget.
internal fun lanCandidates(addresses: List<InetAddress>, isLocal: (InetAddress) -> Boolean) =
    addresses.filterNot { it.isMulticastAddress || it.isAnyLocalAddress || it.isLoopbackAddress || isLocal(it) }
        .sortedBy { it.isLinkLocalAddress }
        .distinctBy { it is Inet4Address }
        .sortedBy { it !is Inet4Address }

internal fun dialLan(hosts: List<InetAddress>, connect: (InetAddress, Int) -> Unit) {
    require(hosts.isNotEmpty())
    for ((index, host) in hosts.withIndex()) {
        try {
            connect(host, 5000 / hosts.size)
            return
        } catch (e: IOException) {
            if (index == hosts.lastIndex) throw e
        }
    }
}
