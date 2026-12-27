package io.github.nahida4479.ripplo.calls

import org.junit.Assert.*
import org.junit.Test

class DirectIceTest {
    private val mobile = "a=candidate:1 1 udp 100 2001:db8:1::1 51000 typ host"
    private val wifi = "a=candidate:2 1 udp 50 192.168.10.3 50000 typ host"
    private val header = "v=0\r\no=- 1 1 IN IP4 127.0.0.1\r\na=fingerprint:sha-256 01:02\r\n"
    private val file = "m=application 9 UDP/DTLS/SCTP webrtc-datachannel\r\n"
    private val voice = "m=audio 9 UDP/TLS/RTP/SAVPF 111\r\n"
    private val video = "m=video 9 UDP/TLS/RTP/SAVPF 96\r\n"
    private fun refuses(block: () -> String) = assertTrue(runCatching(block).isFailure)

    @Test fun supplementalIceNeedsTheSameSessionAndUsefulAddresses() {
        val base = header + file + "a=mid:data\r\na=ice-ufrag:abc\r\na=ice-pwd:secret\r\n" + wifi + "\r\n"
        val relay = "a=candidate:4 1 udp 30 198.51.100.3 50000 typ relay"
        val full = base + relay + "\r\n"
        val policy = IcePolicy(false, server = "turn.test:443", user = "a", password = "b")
        assertFalse(StagedIce.usable(base, policy))
        assertTrue(StagedIce.usable(full, policy))
        assertFalse(StagedIce.usable(base, IcePolicy(false, stun = true)))
        assertTrue(StagedIce.usable(base, IcePolicy(false)))
        assertEquals(listOf(relay), StagedIce.additions(base, full))
        assertTrue(StagedIce.additions(base, base).isEmpty())
        for (old in listOf("abc", "data", "01:02", "secret")) {
            assertTrue(StagedIce.additions(base, full.replace(old, "other")).isEmpty())
        }
    }

    @Test fun numericAddressesOnly() {
        for (ip in listOf("127.0.0.1", "::", "::1", "ff01::1", "fe80::a%wlan0", "224.1.1.1",
            "host.local", "12.33.1.550", "::ffff:7f00:1", "10.0.0.1\n")) {
            assertFalse(ip, DirectIce.allowed(ip, false))
        }
        for (ip in listOf("172.31.0.2", "10.20.30.40", "192.168.0.1", "fe80::1", "fd00::1")) {
            assertTrue(ip, DirectIce.allowed(ip, true))
        }
        for (ip in listOf("2001:db8::1", "203.0.113.11")) {
            assertTrue(ip, DirectIce.allowed(ip, false))
            assertFalse(ip, DirectIce.allowed(ip, true))
        }
    }

    @Test fun lanNeverAdvertisesPublicDefaultsOrCandidates() {
        val raw = header + voice + "c=IN IP6 2001:db8::9\r\n$mobile\r\n$wifi\r\n" + video + file
        val sdp = DirectIce.description(raw, IcePolicy(true), true, false)
        assertFalse(sdp.contains("2001:db8"))
        assertTrue(sdp.contains(wifi))
        assertEquals(sdp, DirectIce.description(sdp, IcePolicy(true), true, true))
        refuses { DirectIce.description(raw, IcePolicy(true), true, true) }
        assertEquals(raw, DirectIce.description(raw, IcePolicy(false), true, true))
    }

    @Test fun rejectsRelaysInLocalAndUnconfiguredOutgoingDescriptions() {
        val valid = header + file + wifi + "\r\n"
        assertEquals(valid, DirectIce.description(valid, IcePolicy(false), false, true))
        for (type in listOf("srflx", "prflx", "relay", "host raddr 10.1.1.1")) {
            val raw = valid + mobile.replace("host",type) + "\r\n"
            refuses { DirectIce.description(raw, IcePolicy(true), false, true) }
            assertEquals(valid, DirectIce.description(raw, IcePolicy(false), false, false))
        }
        refuses { DirectIce.description(valid, IcePolicy(false), true, true) }
        refuses { DirectIce.description(header + file, IcePolicy(false), false, true) }
        refuses { DirectIce.description(header + file + mobile, IcePolicy(true), false, false) }
    }

    @Test fun internetStripsUnnecessaryAddressHints() {
        val raw = header.replace("127.0.0.1", "10.0.0.21") + file +
            "c=IN IP4 10.0.0.21\r\na=rtcp:4500 IN IP4 10.0.0.21\r\n" +
            mobile.replace("host", "srflx") + " RADDR 10.0.0.21 rport 4500 network-id 2 network-cost 900\r\n"
        val out = DirectIce.description(raw, IcePolicy(false, stun = true), false, false)
        assertTrue(out.contains("typ srflx"))
        assertFalse(out.contains("10.0.0.21") || out.contains("4500") || out.contains("network-"))
    }

    @Test fun internetStunAndTurnRemainOptionalAndScoped() {
        val public = mobile.replace("host", "srflx") + " raddr 10.1.1.6 rport 50000"
        val relay = mobile.replace("host", "relay") + " raddr 10.1.1.7 rport 51000"
        val raw = header + file + "$wifi\r\n$public\r\n$relay\r\n"
        val stun = DirectIce.description(raw, IcePolicy(false, stun = true), false, false)
        assertTrue(stun.contains("typ srflx"))
        assertFalse(stun.contains("typ relay"))
        val turn = IcePolicy(false, true, "turn.example:5349", "alice", "hidden")
        assertFalse(turn.toString().contains("hidden"))
        val filtered = DirectIce.description(raw, turn, false, false)
        assertTrue(filtered.contains("typ relay") && filtered.contains("typ srflx") && filtered.contains(wifi))
        assertFalse(filtered.contains("raddr") || filtered.contains("rport") || filtered.contains("10.1.1."))
        assertEquals(filtered, DirectIce.description(filtered, turn, false, true))
        val forced = turn.copy(stun = false, relayOnly = true)
        val out = DirectIce.description(raw, forced, false, false)
        assertTrue(out.contains("typ relay"))
        assertFalse(out.contains("raddr") || out.contains("typ host") || out.contains("typ srflx"))
        refuses { DirectIce.description(header + file + wifi, forced, false, false) }
        assertTrue(runCatching { IcePolicy(true, stun=true) }.isFailure)
        assertTrue(runCatching { IcePolicy(false, relayOnly=true) }.isFailure)
    }

    @Test fun explicitTurnSupportsUdpAndTcpWithoutDowngradingTlsProfiles() {
        val tls = IcePolicy(false, false, "example.org:443", "user", "password", true)
        assertEquals(listOf("turns:example.org:443?transport=tcp"), tls.turnUrls())
        val dual = tls.copy(server = "example.org:3478", plainTurn = true)
        assertEquals(listOf("turn:example.org:3478?transport=udp", "turn:example.org:3478?transport=tcp"), dual.turnUrls())
        assertTrue(dual.relayOnly)
        assertTrue(dual.gatheringBudgetMs() > IcePolicy(false, true).gatheringBudgetMs())
        assertTrue(IcePolicy(true).turnUrls().isEmpty())
        assertTrue(runCatching { IcePolicy(true, plainTurn = true) }.isFailure)
    }

    @Test fun delayedObserverCandidatesRecoverEmptyLocalDescription() {
        val store = LocalIce()
        val raw = header + file + "a=mid:data\r\na=end-of-candidates\r\n"
        assertTrue(runCatching { store.description(raw, IcePolicy(true), false) }.exceptionOrNull() is NoIceAddress)
        store.add(0, "data", wifi.removePrefix("a="))
        store.add(0, "data", wifi)
        val out = store.description(raw, IcePolicy(true), false)
        assertTrue(out.contains("$wifi\r\na=end-of-candidates"))
        assertEquals(1, out.lineSequence().count { it.startsWith("a=candidate:") })
        assertEquals(out, store.description(out, IcePolicy(true), false))
        store.remove(0, "data", wifi)
        refuses { store.description(out, IcePolicy(true), false) }
    }

    @Test fun mediaCandidatesFollowMidAndRespectLocalIsolation() {
        val raw = header + voice + "a=mid:a\r\n" + video + "a=mid:v\r\n" + file + "a=mid:d\r\n"
        val store = LocalIce()
        store.add(2, "a", wifi)
        store.add(1, "v", mobile)
        store.add(0, "missing", wifi.replace("50000", "50001"))
        store.add(1, "v", "$wifi\r\na=ice-pwd:bad")
        val out = store.description(raw, IcePolicy(true), true)
        assertTrue(out.contains("a=mid:a\r\n$wifi\r\nm=video"))
        assertFalse(out.contains("50001") || out.contains("bad") || out.contains("2001:db8"))
        assertEquals(out, DirectIce.description(out, IcePolicy(true), true, true))
    }

    @Test fun observerCannotBypassRelayOrStunRestrictions() {
        val local = LocalIce()
        local.add(0, null, wifi)
        local.add(0, null, mobile.replace("host","srflx"))
        local.add(0, null, mobile.replace("host","relay") + " raddr 10.1.1.6 rport 51000")
        val forced = IcePolicy(false, false,"relay.example:443","test","secret",true)
        val raw = header + file
        val out = local.description(raw, forced, false)
        assertTrue(out.contains("typ relay"))
        assertFalse(out.contains("raddr") || out.contains("rport") || out.contains("typ srflx") || out.contains("typ host"))
        val direct = local.description(raw, IcePolicy(false), false)
        assertFalse(direct.contains("typ srflx") || direct.contains("typ relay"))
        val stun = local.description(raw, IcePolicy(false, stun=true), false)
        assertTrue(stun.contains("typ srflx") && !stun.contains("typ relay"))
    }
}
