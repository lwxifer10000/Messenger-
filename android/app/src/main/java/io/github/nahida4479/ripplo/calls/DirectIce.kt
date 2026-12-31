package io.github.nahida4479.ripplo.calls

import android.content.Context
import livekit.org.webrtc.PeerConnection
import livekit.org.webrtc.PeerConnectionFactory
import java.net.InetAddress

/** Local, direct internet and relay-only are disjoint. A missing relay
 * configuration must never silently enable a direct connection. */
internal data class IcePolicy(
    val lan: Boolean,
    val server: String? = null,
    val user: String? = null,
    val password: String? = null,
    val plainTurn: Boolean = false,
    val direct: Boolean = false,
    val adaptive: Boolean = false,
) {
    val relayOnly get() = !lan && !direct
    init {
        require(!(lan && direct))
        require(!adaptive || direct)
        require(relayOnly == (server != null))
        require(server != null || (user == null && password == null))
        require(!plainTurn || server != null)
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
        else -> 3500L
    }

    override fun toString() = "IcePolicy(lan=$lan, direct=$direct, relayOnly=$relayOnly)"

    companion object {
        fun from(call: io.flutter.plugin.common.MethodCall, local: Boolean): IcePolicy {
            val direct = call.argument<Boolean>("direct") == true
            require(!direct || (!local && call.argument<Boolean>("relayOnly") != true))
            return if (local) IcePolicy(true) else IcePolicy(false,
                call.argument("server"), call.argument("user"), call.argument("password"),
                call.argument<Boolean>("plainTurn") == true, direct,
                direct && call.argument<Boolean>("chat") != true && call.argument<String>("file") == null)
        }
    }
}

internal object DirectIce {
    private var ready = false

    @Synchronized fun initialize(context: Context) {
        if (ready) return
        // JNI_OnLoad aborts the Android process if the R8-shrunk APK lacks a
        // named helper. Refuse setup before entering native code; the existing
        // RtcBridge LinkageError path reports unavailable and can fall back.
        try {
            val loader = DirectIce::class.java.classLoader
            for (name in listOf("livekit.org.jni_zero.JniZero", "livekit.org.jni_zero.CommonApis")) {
                Class.forName(name, false, loader)
            }
        } catch (missing: ClassNotFoundException) {
            throw LinkageError("WebRTC JNI helper unavailable", missing)
        }
        val init = PeerConnectionFactory.InitializationOptions.builder(context.applicationContext)
            .setNativeLibraryName("lkjingle_peerconnection_so").createInitializationOptions()
        PeerConnectionFactory.initialize(init)
        ready = true
    }

    fun configuration(policy: IcePolicy): PeerConnection.RTCConfiguration {
        val servers = mutableListOf<PeerConnection.IceServer>()
        // A legacy peer may send a public srflx candidate. Never query a
        // discovery service ourselves. Direct and LAN policies have no relay.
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

    // Called after numeric validation. Do not expose private interface
    // addresses to a remote contact or accept them as internet destinations.
    private fun publicAddress(host: String): Boolean {
        if (':' !in host) {
            val (a, b, c) = host.split('.').map { it.toInt() }
            return when (a) {
                10 -> false
                100 -> b !in 64..127
                169 -> b != 254
                172 -> b !in 16..31
                192 -> b != 168 && !(b == 0 && c in listOf(0, 2)) && !(b == 88 && c == 99)
                198 -> b !in 18..19 && !(b == 51 && c == 100)
                203 -> !(b == 0 && c == 113)
                else -> true
            }
        }
        // Restrict to native global unicast. Exclude transition mechanisms,
        // protocol assignments and documentation ranges.
        val bytes = InetAddress.getByName(host).address
        val first = ((bytes[0].toInt() and 255) shl 8) or (bytes[1].toInt() and 255)
        val second = ((bytes[2].toInt() and 255) shl 8) or (bytes[3].toInt() and 255)
        return first in 0x2000..0x3fff &&
            !(first == 0x2001 && (second <= 0x01ff || second == 0x0db8)) &&
            first != 0x2002 && first != 0x3ffe && !(first == 0x3fff && second < 0x1000)
    }

    fun candidate(line: String, policy: IcePolicy): Boolean {
        val fields = line.trimEnd().split(Regex(""" +"""))
        if (fields.size < 8 || fields[1] != "1" || !fields[2].equals("udp", true) ||
            fields[5].toIntOrNull() !in 1..65535 || fields[6] != "typ" || !allowed(fields[4], policy.lan)) return false
        if (policy.relayOnly) return fields[7] == "relay"
        if (policy.direct) {
            return (fields[7] == "host" || fields[7] == "prflx" ||
                (policy.adaptive && fields[7] == "srflx")) && publicAddress(fields[4]) &&
                fields.none { it.equals("raddr", true) || it.equals("rport", true) }
        }
        return fields[7] == "host" &&
            fields.none { it.equals("raddr", true) || it.equals("rport", true) }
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
                    val clean = if (!inbound && policy.adaptive)
                        line.replace(Regex(""" (?i:raddr|rport) [^ ]+"""), "") else line
                    val ok = line.startsWith("a=candidate:") && candidate(clean, policy)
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
// Never sacrifice a configured relay path to publish a host address.
internal object StagedIce {
    private fun candidates(sdp: String) = sdp.lineSequence()
        .filter { it.startsWith("a=candidate:") }.toSet()

    fun usable(sdp: String, policy: IcePolicy): Boolean =
        candidates(sdp).any { DirectIce.candidate(it, policy) }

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
