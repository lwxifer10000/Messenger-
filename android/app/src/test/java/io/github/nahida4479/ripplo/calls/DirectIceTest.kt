package io.github.nahida4479.ripplo.calls

import org.junit.Assert.*
import org.junit.Test

class DirectIceTest {
    @Test fun directCallsNeverProvisionExternalIceServers() {
        for (policy in listOf(direct, direct.copy(adaptive = true), IcePolicy(true))) {
            assertTrue(policy.turnUrls().isEmpty())
            assertTrue(DirectIce.configuration(policy).iceServers.isEmpty())
            assertEquals(3500L, policy.gatheringBudgetMs())
        }
    }

    @Test fun adaptiveRoutesArePublicAndScrubbed() {
        val policy = direct.copy(adaptive = true)
        assertTrue(runCatching { turn.copy(adaptive = true) }.isFailure)
        for (type in listOf("srflx", "relay")) {
            val item = "a=candidate:3 1 udp 5 1.1.1.1 5555 typ $type"
            if (type == "relay") {
                assertFalse(DirectIce.candidate(item, policy))
                refuses { DirectIce.description(header + file + item + "\r\n", policy, false, true) }
                continue
            }
            val raw = header + file + item + " raddr 10.1.2.3 rport 1234 network-id 2\r\n"
            val clean = DirectIce.description(raw, policy, false, false)
            assertEquals(header + file + item + "\r\n", clean)
            refuses { DirectIce.description(raw, policy, false, true) }
            refuses { DirectIce.description(clean, direct, false, true) }
            assertFalse(DirectIce.candidate(item.replace("1.1.1.1","100.64.1.1"), policy))
        }
    }

    @Test fun networkDiscoveryRejectsForeignTargetsAndBadPackets() {
        assertNull(NetworkTurn.domain("bad.onion"))
        assertEquals("isp.example", NetworkTurn.domain("ISP.Example."))
        fun answer(target: String, port: Int): ByteArray {
            val out = java.io.ByteArrayOutputStream()
            val w = java.io.DataOutputStream(out)
            fun name(value: String) {
                for (part in value.split('.')) { w.writeByte(part.length); w.writeBytes(part) }
                w.writeByte(0)
            }
            for (n in listOf(1,0x8180,1,1,0,0)) w.writeShort(n)
            name("_turns._tcp.isp.example")
            for (n in listOf(33,1,0xc00c,33,1,0,60,target.length+8,1,1,port)) w.writeShort(n)
            name(target)
            return out.toByteArray()
        }
        val ok = answer("relay.isp.example", 5349)
        assertEquals("turns:relay.isp.example:5349?transport=tcp", NetworkTurn.parse(ok, "isp.example"))
        for (n in ok.indices) assertNull(NetworkTurn.parse(ok.copyOf(n), "isp.example"))
        assertNull(NetworkTurn.parse(answer("external.example",443), "isp.example"))
        assertNull(NetworkTurn.parse(answer("relay.isp.example",80), "isp.example"))
    }

    private val turn = IcePolicy(false, "turn.example:5349", "alice", "hidden")
    private val direct = IcePolicy(false, direct = true)
    private val mobile = "a=candidate:1 1 udp 100 2001:db8:1::1 51000 typ host"
    private val wifi = "a=candidate:2 1 udp 50 192.168.10.3 50000 typ host"
    private val header = "v=0\r\no=- 1 1 IN IP4 127.0.0.1\r\na=fingerprint:sha-256 01:02\r\n"
    private val file = "m=application 9 UDP/DTLS/SCTP webrtc-datachannel\r\n"
    private val voice = "m=audio 9 UDP/TLS/RTP/SAVPF 111\r\n"
    private val video = "m=video 9 UDP/TLS/RTP/SAVPF 96\r\n"
    private fun refuses(block: () -> String) = assertTrue(runCatching(block).isFailure)

    @Test fun directRequiresExplicitModeWithoutIceServers() {
        assertFalse(direct.lan)
        assertFalse(direct.relayOnly)
        assertTrue(direct.turnUrls().isEmpty())
        assertTrue(runCatching { direct.copy(lan = true) }.isFailure)
        assertTrue(runCatching { direct.copy(user = "unused") }.isFailure)
        assertTrue(runCatching { direct.copy(plainTurn = true) }.isFailure)
        assertTrue(runCatching { turn.copy(direct = true) }.isFailure)
        assertTrue(runCatching { direct.copy(direct = false) }.isFailure)
    }

    @Test fun publicDirectDescriptionsKeepOnlyGlobalUdpCandidates() {
        val v6 = mobile.replace("2001:db8:1::1", "2606:4700:4700::1111")
        val v4 = wifi.replace("192.168.10.3", "1.1.1.1").replace("host", "prflx")
        val raw = header + file + "c=IN IP4 192.168.10.3\r\n" +
            "$wifi\r\n$v6 network-id 2 network-cost 900\r\n$v4\r\n" +
            v6.replace("host", "relay") + "\r\n" + v6.replace("host", "srflx") + "\r\n"
        val safe = DirectIce.description(raw, direct, false, false)
        assertTrue(safe.contains(v6) && safe.contains(v4))
        assertFalse(safe.contains("192.168.") || safe.contains("network-"))
        assertFalse(safe.contains("relay") || safe.contains("srflx"))
        assertEquals(safe, DirectIce.description(safe, direct, false, true))
        assertTrue(StagedIce.usable(safe, direct))
        assertFalse(StagedIce.usable(safe, turn))
        assertFalse(StagedIce.usable(safe, IcePolicy(true)))
        refuses { DirectIce.description(raw, direct, false, true) }
        refuses { DirectIce.description(safe, turn, false, true) }
        refuses { DirectIce.description(safe, IcePolicy(true), false, true) }
        for (invalid in listOf(v6.replace("udp", "tcp"), v6.replace("host", "srflx"),
            v6.replace("host", "relay"), "$v4 raddr 10.1.1.1 rport 50000")) {
            refuses { DirectIce.description(safe + invalid, direct, false, true) }
        }
    }

    @Test fun directRefusesPrivateAndSpecialAddressesIncludingLateCandidates() {
        for (ip in listOf("127.0.0.1", "localhost", "10.0.0.2", "100.64.0.1", "100.127.255.1",
            "169.254.1.2", "172.16.0.1", "192.168.1.2", "198.18.1.2", "203.0.113.1",
            "224.0.0.1", "::", "::1", "fd00::1", "fe80::a", "2001:db8::1", "2002::1",
            "::ffff:c0a8:101", "64:ff9b::a01:101", "ff02::1", "3fff:123::1")) {
            val bad = wifi.replace("192.168.10.3", ip)
            val sdp = header + file + bad
            assertFalse(ip, StagedIce.usable(sdp, direct))
            refuses { DirectIce.description(sdp, direct, false, true) }
            val store = LocalIce()
            store.add(0, null, bad)
            assertTrue(ip, runCatching { store.description(header + file, direct, false) }
                .exceptionOrNull() is NoIceAddress)
        }
    }

    @Test fun supplementalIceNeedsTheSameSessionAndUsefulAddresses() {
        val base = header + file + "a=mid:data\r\na=ice-ufrag:abc\r\na=ice-pwd:secret\r\n" + wifi + "\r\n"
        val relay = "a=candidate:4 1 udp 30 198.51.100.3 50000 typ relay"
        val full = base + relay + "\r\n"
        val policy = IcePolicy(false, server = "turn.test:443", user = "a", password = "b")
        assertFalse(StagedIce.usable(base, policy))
        assertTrue(StagedIce.usable(full, policy))
        assertTrue(StagedIce.usable(base, IcePolicy(true)))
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
        refuses { DirectIce.description(raw, turn, true, true) }
    }

    @Test fun rejectsRelaysInLocalAndUnconfiguredOutgoingDescriptions() {
        val valid = header + file + wifi + "\r\n"
        refuses { DirectIce.description(valid, turn, false, true) }
        for (type in listOf("srflx", "prflx", "relay", "host raddr 10.1.1.1")) {
            val raw = valid + mobile.replace("host",type) + "\r\n"
            refuses { DirectIce.description(raw, IcePolicy(true), false, true) }
            refuses { DirectIce.description(raw, turn, false, true) }
        }
        refuses { DirectIce.description(valid, turn, true, true) }
        refuses { DirectIce.description(header + file, turn, false, true) }
        refuses { DirectIce.description(header + file + mobile, IcePolicy(true), false, false) }
    }

    @Test fun internetStripsUnnecessaryAddressHints() {
        val raw = header.replace("127.0.0.1", "10.0.0.21") + file +
            "c=IN IP4 10.0.0.21\r\na=rtcp:4500 IN IP4 10.0.0.21\r\n" +
            mobile.replace("host", "relay") + " RADDR 10.0.0.21 rport 4500 network-id 2 network-cost 900\r\n"
        val out = DirectIce.description(raw, turn, false, false)
        assertTrue(out.contains("typ relay"))
        assertFalse(out.contains("10.0.0.21") || out.contains("4500") || out.contains("network-"))
    }

    @Test fun internetRequiresRelayInBothDirections() {
        val public = mobile.replace("host", "srflx") + " raddr 10.1.1.6 rport 50000"
        val relay = mobile.replace("host", "relay") + " raddr 10.1.1.7 rport 51000"
        val raw = header + file + "$wifi\r\n$public\r\n$relay\r\n"
        assertFalse(turn.toString().contains("hidden"))
        refuses { DirectIce.description(raw, turn, false, true) }
        val out = DirectIce.description(raw, turn, false, false)
        assertEquals(out, DirectIce.description(out, turn, false, true))
        assertTrue(out.contains("typ relay"))
        assertFalse(out.contains("raddr") || out.contains("typ host") || out.contains("typ srflx"))
        refuses { DirectIce.description(header + file + wifi, turn, false, false) }
        assertTrue(runCatching { turn.copy(lan = true) }.isFailure)
        assertTrue(runCatching { IcePolicy(false) }.isFailure)
    }

    @Test fun explicitTurnSupportsUdpAndTcpWithoutDowngradingTlsProfiles() {
        val tls = IcePolicy(false, "example.org:443", "user", "password")
        assertEquals(listOf("turns:example.org:443?transport=tcp"), tls.turnUrls())
        val dual = tls.copy(server = "example.org:3478", plainTurn = true)
        assertEquals(listOf("turn:example.org:3478?transport=udp", "turn:example.org:3478?transport=tcp"), dual.turnUrls())
        assertTrue(dual.relayOnly)
        assertTrue(dual.gatheringBudgetMs() > IcePolicy(true).gatheringBudgetMs())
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
        val forced = turn
        val raw = header + file
        val out = local.description(raw, forced, false)
        assertTrue(out.contains("typ relay"))
        assertFalse(out.contains("raddr") || out.contains("rport") || out.contains("typ srflx") || out.contains("typ host"))

    }
}
