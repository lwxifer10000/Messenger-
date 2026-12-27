package io.github.nahida4479.ripplo.calls

import android.content.Context
import livekit.org.webrtc.PeerConnection
import livekit.org.webrtc.PeerConnectionFactory
import java.net.InetAddress

/** One ICE policy shared by audio, video, and the control and file channels.
 * LAN calls never use public services. Only the internet path can opt in. */
internal data class IcePolicy(
    val lan: Boolean,
    val stun: Boolean = false,
    val server: String? = null,
    val user: String? = null,
    val password: String? = null,
    val relayOnly: Boolean = false,
    val plainTurn: Boolean = false,
) {
    init {
        require(!lan || !stun && server == null)
        require(!plainTurn || server != null)
        require(!relayOnly || server != null && !stun)
        if (server != null) {
            require(Regex("""[A-Za-z0-9.-]{1,253}:[0-9]{1,5}""").matches(server))
            require(server.substringAfter(':').toInt() in 1..65535)
            require(!user.isNullOrBlank() && !password.isNullOrEmpty())
        }
    }

    // A numeric port alone historically meant TURN over TLS. Only an
    // explicit turn: URI opts in to the provider's plain UDP/TCP listeners.
    fun turnUrls(): List<String> {
        val host = server ?: return emptyList()
        return if (plainTurn) listOf("turn:$host?transport=udp", "turn:$host?transport=tcp")
        else listOf("turns:$host?transport=tcp")
    }

    // Avoid publishing a host-only description while a slow mobile network
    // is still gathering a usable public or relay candidate.
    fun gatheringBudgetMs() = when {
        server != null -> 8000L
        stun -> 5500L
        else -> 3500L
    }

    override fun toString() = "IcePolicy(lan=$lan, stun=$stun, turn=${server != null}, relayOnly=$relayOnly)"

    companion object {
        fun from(call: io.flutter.plugin.common.MethodCall, local: Boolean) =
            if (local) IcePolicy(true) else IcePolicy(false, call.argument<Boolean>("stun") == true,
                call.argument("server"), call.argument("user"), call.argument("password"),
                call.argument<Boolean>("relayOnly") == true, call.argument<Boolean>("plainTurn") == true)
    }
}

internal object DirectIce {
    private var ready = false

    @Synchronized fun initialize(context: Context) {
        if (ready) return
        val init = PeerConnectionFactory.InitializationOptions.builder(context.applicationContext)
            .setNativeLibraryName("lkjingle_peerconnection_so").createInitializationOptions()
        PeerConnectionFactory.initialize(init)
        ready = true
    }

    fun configuration(policy: IcePolicy): PeerConnection.RTCConfiguration {
        val servers = mutableListOf<PeerConnection.IceServer>()
        if (policy.stun) servers += PeerConnection.IceServer.builder("stun:stun.cloudflare.com:3478").createIceServer()
        policy.turnUrls().forEach { url ->
            servers += PeerConnection.IceServer.builder(url)
                .setUsername(requireNotNull(policy.user)).setPassword(requireNotNull(policy.password)).createIceServer()
        }
        return PeerConnection.RTCConfiguration(servers).apply {
            if (policy.relayOnly) iceTransportsType = PeerConnection.IceTransportsType.RELAY
            // Some Android networks expose only a default route. Allow ICE
            // gathering on that route, never advertise a wildcard address.
            enableIceGatheringOnAnyAddressPorts = true
            disableIPv6OnWifi = false
            maxIPv6Networks = 5
            sdpSemantics = PeerConnection.SdpSemantics.UNIFIED_PLAN
            tcpCandidatePolicy = PeerConnection.TcpCandidatePolicy.DISABLED
            bundlePolicy = PeerConnection.BundlePolicy.MAXBUNDLE
        }
    }

    private val v4 = Regex("""(?:0|[1-9]\d{0,2})(?:\.(?:0|[1-9]\d{0,2})){3}""")
    private val v6 = Regex("[0-9a-fA-F:]{2,39}")

    fun allowed(host: String, lan: Boolean): Boolean {
        // Parse numeric addresses only. Never resolve a candidate via DNS.
        if (v4.matches(host)) {
            val p = host.split('.').map { it.toInt() }
            if (p.any { it > 255 } || p[0] == 0 || p[0] == 127 || p[0] >= 224 ||
                p[3] == 255) return false
            return !lan || p[0] == 10 || p[0] == 172 && p[1] in 16..31 ||
                p[0] == 192 && p[1] == 168 || p[0] == 169 && p[1] == 254
        }
        if (!host.contains(':') || !v6.matches(host)) return false
        val ip = runCatching { InetAddress.getByName(host) }.getOrNull() ?: return false
        if (ip.address.size != 16 || ip.isAnyLocalAddress || ip.isLoopbackAddress ||
            ip.isMulticastAddress) return false
        val b = ip.address
        if (ip.isLinkLocalAddress) return b[1].toInt() == -128 && (2..7).all { b[it].toInt() == 0 }
        val high = b[0].toInt() and 255
        return high in 252..253 || !lan && high in 32..63
    }

    private fun candidate(line: String, policy: IcePolicy, inbound: Boolean): Boolean {
        val fields = line.trimEnd().split(Regex(""" +"""))
        if (fields.size < 8 || fields[1] != "1" || !fields[2].equals("udp", true) ||
            fields[5].toIntOrNull() !in 1..65535 || fields[6] != "typ" || !allowed(fields[4], policy.lan)) return false
        if (policy.lan || fields[7] == "host") {
            return fields[7] == "host" && (inbound || !policy.relayOnly) &&
                fields.none { it.equals("raddr", true) || it.equals("rport", true) }
        }
        // A peer may choose its own relay. Credentials never cross the wire.
        return when (fields[7]) {
            "srflx" -> inbound || !policy.relayOnly && (policy.stun || policy.server != null)
            "relay" -> inbound || policy.server != null
            else -> false
        }
    }

    // Wait for gathering and send a single authenticated description. Never
    // copy a public default candidate into a LAN-only SDP connection line.
    fun description(raw: String, policy: IcePolicy, media: Boolean, inbound: Boolean): String {
        require(raw.length in 1..32768 && raw.startsWith("v=0") && '\u0000' !in raw)
        var hosts = 0
        val tracks = mutableListOf<String>()
        val lines = raw.lineSequence().filter { it.isNotEmpty() }.mapNotNull { line ->
            require(line.all { it.code in 32..126 })
            when {
                line.startsWith("a=candidate:", true) -> {
                    val ok = line.startsWith("a=candidate:") && candidate(line, policy, inbound)
                    require(!inbound || ok)
                    if (ok) {
                        hosts++
                        val canonical = line.trimEnd().replace(Regex(""" +"""), " ")
                        if (inbound) canonical else canonical.replace(
                            Regex(""" (?i:raddr|rport|network-id|network-cost) [^ ]+"""), ""
                        )
                    } else null
                }
                line.startsWith("a=remote-candidates:", true) -> null
                line.startsWith("m=") -> {
                    tracks += line.substringBefore(' ')
                    line
                }
                !inbound && line.startsWith("o=") ->
                    line.replace(Regex(""" IN IP[46] [^ ]+$"""), " IN IP4 127.0.0.1")
                !inbound && line.startsWith("c=IN ") -> "c=IN IP4 0.0.0.0"
                !inbound && line.startsWith("a=rtcp:") -> "a=rtcp:9 IN IP4 0.0.0.0"
                else -> line
            }
        }.toList()
        if (hosts==0) throw NoIceAddress()
        require(hosts <= 64 && lines.any { it.startsWith("a=fingerprint:sha-256 ") })
        require(tracks == if (media) listOf("m=audio","m=video","m=application") else listOf("m=application"))
        return lines.joinToString("\r\n", postfix = "\r\n").also {
            require(it.length <= if (media) 16384 else 8192)
        }
    }
}

/**
 * WebRTC may deliver a candidate only to the observer, only in the local
 * description, or both. Keep these records within one peer connection. All
 * access is serialized by the owning session. The usual ICE policy applies
 * after the merge, including LAN isolation and removal of TURN related IPs.
 */
internal class LocalIce {
    private data class Entry(val index: Int, val mid: String?, val line: String)
    private val pending = linkedSetOf<Entry>()
    private val removed = linkedSetOf<Entry>()

    private fun entry(index: Int, mid: String?, value: String): Entry? {
        val raw = value.trim().removePrefix("a=")
        if (!raw.startsWith("candidate:") || raw.length !in 12..1024 ||
            !raw.all { it.code in 32..126 } || index !in -1..2) return null
        val id = mid?.takeIf { it.isNotBlank() }
        if (index < 0 && id == null) return null
        return Entry(index, id, "a=$raw")
    }

    fun add(index: Int, mid: String?, value: String) {
        val item = entry(index, mid, value) ?: return
        removed.remove(item)
        if (pending.size < 128) pending.add(item)
    }

    fun remove(index: Int, mid: String?, value: String) {
        val item = entry(index, mid, value) ?: return
        pending.remove(item)
        if (removed.size < 128) removed.add(item)
    }

    private fun Entry.matches(i: Int, id: String?) =
        if (mid != null && id != null) mid == id else index == i

    fun merge(raw: String): String {
        if (pending.isEmpty() && removed.isEmpty()) return raw
        require(raw.length in 1..32768)
        val lines = raw.lineSequence().filter { it.isNotEmpty() }.toList()
        val starts = lines.indices.filter { lines[it].startsWith("m=") }
        require(starts.size in 1..3)
        val out = lines.take(starts.first()).toMutableList()
        for ((i, start) in starts.withIndex()) {
            val part = lines.subList(start, starts.getOrNull(i+1) ?: lines.size)
            val mid = part.firstOrNull { it.startsWith("a=mid:") }?.substringAfter(':')
            val deleted = removed.filter { it.matches(i,mid) }.map { it.line }.toSet()
            val inline = part.filter { it.startsWith("a=candidate:") }.toMutableSet()
            val extra = pending.filter { it.matches(i,mid) && it.line !in deleted && inline.add(it.line) }
            // Keep SDP field order and place candidates before end-of-candidates.
            part.filterTo(out) { it !in deleted && it != "a=end-of-candidates" }
            extra.forEach { out.add(it.line) }
            if ("a=end-of-candidates" in part) out.add("a=end-of-candidates")
        }
        return out.joinToString("\r\n", postfix="\r\n")
    }

    fun description(raw: String, policy: IcePolicy, media: Boolean): String =
        DirectIce.description(merge(raw), policy, media, false)
}

internal class NoIceAddress : IllegalArgumentException()

// A negotiated initial call may send usable addresses before ICE completes.
// Never sacrifice the configured TURN/STUN path to publish a host address.
internal object StagedIce {
    private fun candidates(sdp: String) = sdp.lineSequence()
        .filter { it.startsWith("a=candidate:") }.toSet()

    fun usable(sdp: String, policy: IcePolicy): Boolean {
        val lines = candidates(sdp)
        return when {
            policy.server != null -> lines.any { it.split(' ').getOrNull(7) == "relay" }
            policy.stun -> lines.any { it.split(' ').getOrNull(7) == "srflx" }
            else -> lines.isNotEmpty()
        }
    }

    // Both descriptions have already passed DirectIce.description. Bind
    // supplements to the same fingerprint, ICE credentials and media id.
    fun additions(first: String, latest: String): List<String> {
        for (attr in listOf("a=ice-ufrag:", "a=ice-pwd:", "a=mid:", "a=fingerprint:")) {
            val a = first.lines().filter { it.startsWith(attr) }
            if (a.size != 1 || a != latest.lines().filter { it.startsWith(attr) }) return emptyList()
        }
        return (candidates(latest) - candidates(first)).take(32)
    }
}
